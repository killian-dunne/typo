import AppKit
import Carbon.HIToolbox

/// Keeps the user's keystrokes in order while the app edits a word.
///
/// An edit takes a few hundredths of a second. A key pressed during an edit
/// waits here and reaches the app right after the edit, so typing can never
/// end up inside the corrected word. Keys pass straight through at all other
/// times. A watchdog releases every key if an edit takes too long.
///
/// A press and its release have to take the same path. macOS drops the release
/// of a real key when the press reached the app through the app. The app then
/// believes the key is still down. In WhatsApp, a Return stuck that way sent
/// every following letter as its own message.
final class KeyHold: @unchecked Sendable {
    static let replayed: Int64 = 0x5459504F4B4559
    static let released: Int64 = 0x5459504F4B4550
    private enum State { case open, holding, draining }
    private let lock = NSLock()
    private var state = State.open
    private var queue: [CGEvent] = []
    private var awaited = 0
    private var mine: Set<Int> = [] // keys pressed through the app and still down
    private var down: Set<Int> = [] // keys the app believes are down
    private var passed = ContinuousClock.now // the last key press that went to the app
    private var epoch = 0
    private var returnArmed = false
    private var tap: CFMachPort?
    private var loop: CFRunLoop?
    private let onReturn: @Sendable () -> Void

    init(onReturn: @escaping @Sendable () -> Void = {}) { self.onReturn = onReturn }

    var isHolding: Bool { lock.withLock { state == .holding } }
    var isAvailable: Bool { lock.withLock { tap != nil } }
    /// No key is down in the app.
    var isClear: Bool { lock.withLock { down.isEmpty } }

    /// Time since the last key press went to the app. The app needs a moment to
    /// show the letter. The app hears about a press later than this.
    var rest: Duration { lock.withLock { passed.duration(to: .now) } }

    /// Return waits for a last check when the final words are unchecked.
    func armReturn(_ armed: Bool) { lock.withLock { returnArmed = armed && tap != nil } }

    func start() -> Bool {
        if isAvailable { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return Unmanaged<KeyHold>.fromOpaque(context).takeUnretainedValue().receive(type, event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        lock.withLock { tap = port }
        // A separate thread keeps typing smooth when the app's main thread is busy.
        let thread = Thread { [weak self] in
            let source = CFMachPortCreateRunLoopSource(nil, port, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            self?.lock.withLock { self?.loop = CFRunLoopGetCurrent() }
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive
        thread.name = "Key hold"
        thread.start()
        return true
    }

    func stop() {
        end()
        lock.withLock {
            returnArmed = false
            if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
            if let loop { CFRunLoopStop(loop) }
            tap = nil
            loop = nil
            for event in queue { post(event, Self.released) }
            queue = []
            state = .open
            epoch += 1
            releaseAll()
            down = []
        }
    }

    @discardableResult
    func begin(limit: Double = 0.45) -> Bool {
        let ticket: Int? = lock.withLock {
            guard tap != nil, state != .draining else { return nil }
            if state == .holding { return epoch }
            // Another window can take a release. Believe the keyboard.
            down = down.filter { CGEventSource.keyState(.hidSystemState, key: CGKeyCode($0)) }
            state = .holding
            epoch += 1
            return epoch
        }
        guard let ticket else { return false }
        watch(ticket, limit)
        return true
    }

    func end() {
        lock.withLock {
            guard state == .holding else { return }
            epoch += 1
            state = .draining
            drain()
        }
    }

    private func watch(_ ticket: Int, _ limit: Double) {
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + limit) { [weak self] in
            guard let self, self.lock.withLock({ self.epoch == ticket }) else { return }
            self.end()
        }
    }

    // Called with the lock held. Replayed keys pass through this tap again.
    // New keys join the queue until every earlier key has gone by.
    private func drain() {
        guard !queue.isEmpty else { state = .open; awaited = 0; return }
        let batch = queue
        queue = []
        awaited = batch.count
        epoch += 1
        let ticket = epoch
        for event in batch { post(event, Self.replayed) }
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.lock.withLock {
                guard self.epoch == ticket, self.state == .draining else { return }
                self.drain()
            }
        }
    }

    private func post(_ event: CGEvent, _ mark: Int64) {
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if event.type == .keyDown { down.insert(code); passed = .now } else { down.remove(code) }
        event.setIntegerValueField(.eventSourceUserData, value: mark)
        event.post(tap: .cgSessionEventTap)
    }

    // Called with the lock held, when the app will not see the real releases.
    private func releaseAll() {
        for code in mine {
            if let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false) { post(event, Self.released) }
        }
        mine = []
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.withLock {
                if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
                if state == .open { releaseAll(); down = [] }
            }
            return pass
        }
        let mark = event.getIntegerValueField(.eventSourceUserData)
        if mark == Field.marker || mark == Self.released { return pass }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let again = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        lock.lock()
        if mark == Self.replayed {
            passed = .now
            if state == .draining {
                awaited -= 1
                if awaited <= 0 { epoch += 1; drain() }
            }
            lock.unlock()
            return pass
        }
        if type == .keyUp {
            // The app saw the real press, so the app gets the real release.
            guard mine.remove(code) != nil, let copy = event.copy() else { down.remove(code); lock.unlock(); return pass }
            let waiting = queue.contains { $0.type == .keyDown && Int($0.getIntegerValueField(.keyboardEventKeycode)) == code }
            if waiting { queue.append(copy) } else { post(copy, Self.released) }
            lock.unlock()
            return nil
        }
        if again {
            // A key that stays down. Repeats wait for nothing during an edit.
            guard state != .open || mine.contains(code) else { passed = .now; lock.unlock(); return pass }
            if state == .open, let copy = event.copy() { post(copy, Self.released) }
            lock.unlock()
            return nil
        }
        if state == .open {
            mine.remove(code)
            let plain = event.flags.intersection([.maskShift, .maskAlternate, .maskControl]).isEmpty
            guard returnArmed, plain, code == kVK_Return || code == kVK_ANSI_KeypadEnter, let copy = event.copy() else {
                down.insert(code)
                passed = .now
                lock.unlock()
                return pass
            }
            returnArmed = false
            state = .holding
            epoch += 1
            let ticket = epoch
            mine.insert(code)
            queue.append(copy)
            lock.unlock()
            watch(ticket, 0.4)
            onReturn()
            return nil
        }
        if let copy = event.copy() { mine.insert(code); queue.append(copy) }
        lock.unlock()
        return nil
    }
}
