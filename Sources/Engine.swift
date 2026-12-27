import AppKit
import Carbon.HIToolbox
import os

/// Holds the person's keys during an edit. Tests supply their own.
protocol KeyGuard: AnyObject {
    var isHolding: Bool { get }
    var isAvailable: Bool { get }
    var isClear: Bool { get }
    var rest: Duration { get }
    @discardableResult func begin(limit: Double) -> Bool
    func end()
    func armReturn(_ armed: Bool)
}
extension KeyHold: KeyGuard {}

/// Reads the text around the cursor after every word, asks Gemma about each
/// sentence and applies the corrections. Every check starts from the text in
/// the field, so a missed key, a click or a failed edit never leaves the app
/// out of step with the field.
@MainActor
final class Engine {
    typealias Check = @Sendable (Sentence) async throws -> [Gemma.Edit]
    nonisolated static let gemma: Check = { sentence in try await Gemma.shared.correct(sentence) }
    private static let log = Logger(subsystem: Product.id, category: "fixes")
    private let focus: () throws -> Field
    private let check: Check
    private let report: (String) -> Void
    private var keys: KeyGuard?
    private var ownKeys: KeyHold?
    private var monitor: Any?, ownMonitor: Any?
    private var activation: NSObjectProtocol?
    private(set) var listening = false

    var timing = CorrectionTiming.smart { didSet { if oldValue != timing { reset() } } }
    var useOCR = false { didSet { if oldValue != useOCR { screen = nil } } }
    var pageStatus: ((String) -> Void)?
    private(set) var fixed = 0

    /// What the app knows about the field in use.
    private struct Session {
        let field: Field
        var text: String?                  // at the last look
        var partial = false
        var mine: Set<String> = []         // lines the person typed or edited
        var pasted: [String] = []
        var refused: Set<String> = []
        var made: [String: Int] = [:]      // corrections made in this message, and `erased` at that time
        var erased = 0                     // presses of Backspace
        var typed = 0                      // keys since the last look
        var fresh = 0                      // letters typed since the last look and not erased
        var longest = 0                    // length of this message at its longest
        var pasting = false
        var language: Language?            // of the last clear sentence
        var accents: Set<String> = []      // words that got an accent here: "mí"
    }
    private var session: Session?
    private struct Batch { let field: Field; let fixes: [Fix] }
    private var undo: [Batch] = []
    private var undone: [String: Int] = [:] // times each correction was undone
    private var input = InputRun()         // recent keys, for terminals
    /// Answers by sentence. A corrected word higher up does not call for
    /// another look at every sentence below.
    private struct Question: Hashable { let text: String; let refused, ours: Set<String>; let language: Language; let careful, settle: Bool }
    private var cache: [Question: [Gemma.Edit]] = [:]
    private var screen: (field: Field, words: [String: Int], at: ContinuousClock.Instant)?

    private enum Want: Int { case words = 1, pause, final }
    private var want: Want?
    private var working: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var failures = 0
    private var held: [String: Int] = [:]  // for the log: why corrections waited
    private func hold(_ reason: String) { held[reason, default: 0] += 1 }
    private var lastKey = ContinuousClock.now
    private var opening: Character?        // first letter of the current word
    /// An accent key waits for its letter, and a held key opens the accent
    /// menu. An edit at that moment would break the letter.
    private var composing: ContinuousClock.Instant?

    init(focus: @escaping () throws -> Field = Field.focused, keys: KeyGuard? = nil,
         check: @escaping Check = Engine.gemma,
         report: @escaping (String) -> Void) {
        self.focus = focus
        self.keys = keys
        self.check = check
        self.report = report
    }

    // MARK: Starting and stopping

    func start() {
        guard !listening else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) {
            [weak self] event in self?.handle(event)
        }
        guard monitor != nil else { report("macOS couldn’t start the typing monitor."); return }
        // The practice box belongs to this app, and other apps' events skip it.
        ownMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) {
            [weak self] event in self?.handle(event); return event
        }
        if keys == nil {
            let hold = KeyHold { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.returnPressed() } }
            }
            ownKeys = hold
            keys = hold
        }
        // Without the hold, the app waits for a short pause before each edit.
        _ = ownKeys?.start()
        listening = true
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appChanged() }
            }
        appChanged()
    }

    func stop() {
        for case let old? in [monitor, ownMonitor] { NSEvent.removeMonitor(old) }
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        monitor = nil
        ownMonitor = nil
        activation = nil
        listening = false
        ownKeys?.stop()
        reset()
    }

    func reset() {
        for task in [working, quiet, retry] { task?.cancel() }
        working = nil
        want = nil
        failures = 0
        session = nil
        input = InputRun()
        keys?.armReturn(false)
    }

    private func appChanged() {
        reset()
        if let app = NSWorkspace.shared.frontmostApplication { Field.requestEditorAccess(in: app) }
    }

    // MARK: Listening

    private func handle(_ event: NSEvent) {
        guard listening else { return }
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == Field.marker { return }
        composing = nil
        guard event.type == .keyDown else {
            // A click moves the cursor. The next look reads the new place.
            input = InputRun()
            opening = nil
            keys?.armReturn(false)
            return
        }
        guard !IsSecureEventInputEnabled() else { reset(); return }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        guard modifiers.isEmpty else {
            if modifiers == .option, [kVK_ANSI_A, kVK_ANSI_Z, kVK_ANSI_S].contains(Int(event.keyCode)) { return }
            if modifiers == .command, event.charactersIgnoringModifiers == "v" { session?.pasting = true }
            // Option types letters such as é. Every other combination may move
            // the cursor.
            if modifiers != .option { input = InputRun(); return }
            typed(event.characters ?? "", held: event.isARepeat)
            return
        }
        switch Int(event.keyCode) {
        case kVK_Delete: erased()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            input = InputRun()
            typed("\n")
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown,
             kVK_Escape, kVK_Tab, kVK_ForwardDelete:
            input = InputRun()
            opening = nil
        default: typed(event.characters ?? "", held: event.isARepeat)
        }
    }

    /// An accent key arrives as empty text.
    func typed(_ text: String, held: Bool = false) {
        composing = text.isEmpty || held && text.first?.isLetter == true ? .now : nil
        if text.isEmpty { lastKey = .now }
        guard timing != .manual, let character = text.first, text.count == 1,
              !character.unicodeScalars.contains(where: { $0.value >= 0xF700 && $0.value <= 0xF8FF }) else { return }
        lastKey = .now
        failures = 0
        session?.typed += text.utf16.count
        session?.fresh += text.utf16.count
        if !character.isNewline { input.record(text) }
        let boundary = character.isWhitespace || ".,;:!?".contains(character)
        if character.isWhitespace { opening = nil } else if opening == nil { opening = character }
        // Return waits for a last check only in web chat boxes. Everywhere else
        // Return goes straight to the app. Commands, mentions and tags open
        // menus that need Return at once.
        keys?.armReturn(timing == .smart && session?.field.marked == true && session?.field.surface == .ordinary
            && !(opening.map { "/@#:".contains($0) } ?? false))
        if boundary, timing == .smart { wake(.words) }
        listen()
    }

    func erased() {
        guard timing != .manual else { return }
        lastKey = .now
        session?.typed += 1
        session?.erased += 1
        if let fresh = session?.fresh, fresh > 0 { session?.fresh = fresh - 1 }
        input.backspace()
        listen()
    }

    /// A pause settles the last words, even without a following space.
    private func listen() {
        quiet?.cancel()
        let first = timing == .smart ? 0.35 : nil, last = timing.pause ?? 1
        quiet = Task { [weak self] in
            if let first {
                try? await Task.sleep(for: .seconds(first))
                guard !Task.isCancelled else { return }
                self?.wake(.words)
            }
            try? await Task.sleep(for: .seconds(last - (first ?? 0)))
            guard !Task.isCancelled else { return }
            self?.wake(.pause)
        }
    }

    /// Return is waiting. Check the final words, then let Return through.
    func returnPressed() {
        guard keys?.isHolding == true else { return }
        wake(.final)
    }

    // One check runs at a time. New keys never cancel a check. They ask for
    // another check afterwards.
    private func wake(_ next: Want) {
        if (want?.rawValue ?? 0) < next.rawValue { want = next }
        guard working == nil else { return }
        working = Task { [weak self] in
            while let self, let next = self.want, !Task.isCancelled {
                self.want = nil
                await self.look(next)
                if next == .final { self.keys?.end() }
            }
            if !Task.isCancelled { self?.working = nil }
        }
    }

    private func look(_ next: Want) async {
        do {
            var count = try await review(next)
            // One correction can make the next mistake clear.
            if count > 0, next != .words { count += try await review(next) }
            failures = 0
            if count > 0 { report(count == 1 ? "Fixed 1 word. ⌥Z undoes." : "Fixed \(count) words. ⌥Z undoes.") }
            else if next != .words { report("No typos found.") }
            if next == .pause { keys?.armReturn(false) }
        } catch is CancellationError {
        } catch {
            let problem = error as? FieldFailure
            Self.log.info("Check failed: \(String(describing: problem), privacy: .public)")
            report(problem?.description ?? "Gemma couldn’t check the sentence.")
            guard problem != .protectedField, problem != .selection else { return }
            if problem == .unavailable, let app = NSWorkspace.shared.frontmostApplication { Field.requestEditorAccess(in: app, again: true) }
            // Try again soon, without waiting for the next key.
            failures += 1
            guard failures <= 5 else { return }
            retry?.cancel()
            retry = Task { [weak self, failures] in
                try? await Task.sleep(for: .seconds(0.15 * pow(2, Double(failures))))
                if !Task.isCancelled { self?.wake(next == .final ? .pause : next) }
            }
        }
    }

    // MARK: Checking

    private func review(_ next: Want, everything: Bool = false) async throws -> Int {
        let started = ContinuousClock.now
        let field = try focus()
        if session?.field.same(as: field) != true { session = Session(field: field) }
        var page = try field.page(input)
        observe(page)
        let settle = next != .words
        let disliked = undone.filter { $0.value > 1 }.keys
        var made: [Fix] = []
        var failure: Error?
        held = [:]
        for piece in Piece.around(page, above: 6, everything: everything, settle: settle, surface: field.surface) {
            try Task.checkCancellation()
            guard everything || piece.current || session?.mine.contains(piece.line) == true else { continue }
            // A word the person wanted stays. No second guess replaces it.
            let refused = (session?.refused ?? []).union(disliked)
            let kept = refused.compactMap { $0.split(separator: ">").first.map(String.init) }.filter { !$0.contains(" ") }
            let (language, sure) = Language.of(piece.text, before: piece.before, usual: session?.language)
            if sure, piece.current { session?.language = language }
            let ours = language != .english ? session?.accents ?? [] : []
            let question = Question(text: piece.text, refused: refused, ours: ours.isEmpty ? [] : ours.intersection(Sentence.words(piece.text)), language: language,
                                    careful: language != .english && Sentence.careful(piece.text, before: piece.before, ours: ours, language),
                                    settle: settle)
            if cache[question]?.isEmpty == true { continue }
            let sentence = Sentence(piece.text, before: piece.before, keep: Set(kept), refused: refused, ours: ours, usual: session?.language, settle: settle)
            let edits: [Gemma.Edit]
            if let known = cache[question] { edits = known } else {
                edits = try await check(sentence)
                if cache.count > 400 { cache = [:] }
                cache[question] = edits
            }
            guard !edits.isEmpty else { continue }
            // Earlier corrections and new typing may have moved the sentence.
            guard let place = page.find(piece.text, near: piece.start) else { hold("moved"); continue }
            let moved = place - piece.start
            var fixes: [Fix] = []
            for edit in edits {
                let start = place + edit.range.location
                if piece.current, !settle, !sentence.isSettled(edit) { hold("early"); continue }
                if let typing = piece.typing, NSIntersectionRange(typing, NSRange(location: start - moved, length: edit.range.length)).length > 0 {
                    // The person may only have paused in the middle of a word.
                    guard settle, everything || next == .final || edit.gain >= (sentence.isKnown(edit.typed) ? 6 : edit.replacement.hasPrefix(edit.typed) ? 5 : 2.5) else { hold("typing"); continue }
                }
                // Old web addresses stay as they are, even with Option+S.
                if sentence.isAddress(edit), session?.mine.contains(piece.line) != true { hold("address"); continue }
                let fix = Fix(start: start, typed: edit.typed, replacement: edit.replacement, in: page.text)
                guard try await allows(fix, edit, sentence, field, page, everything) else { continue }
                fixes.append(fix)
            }
            guard !fixes.isEmpty else { continue }
            do {
                let result = try await apply(fixes, in: field)
                made += result.made
                page = result.page ?? page
            }
            catch {
                // Keep going. The other sentences do not depend on this one.
                failure = error
                if error as? FieldFailure == .selection || error is CancellationError { break }
            }
        }
        if !made.isEmpty {
            undo.append(Batch(field: field, fixes: made))
            if undo.count > 30 { undo.removeFirst() }
            fixed += made.count
        }
        let time = started.duration(to: .now).components
        let waiting = held.isEmpty ? "" : ", held back " + held.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
        let app = NSRunningApplication(processIdentifier: field.pid)?.bundleIdentifier ?? "?"
        Self.log.info("Checked \(page.length) letters, fixed \(made.count) in \(time.seconds * 1000 + time.attoseconds / 1_000_000_000_000_000) ms\(waiting, privacy: .public) (\(app, privacy: .public))")
        if let failure, made.isEmpty { throw failure }
        return made.count
    }

    /// Compare the text with the last look to learn which lines the person
    /// typed and which text arrived by pasting.
    private func observe(_ page: Page) {
        guard var now = session else { return }
        defer { session = now }
        let text = page.string
        func lines(_ range: NSRange) {
            text.substring(with: text.lineRange(for: range)).split(whereSeparator: \.isNewline).forEach { now.mine.insert(String($0)) }
        }
        if now.mine.count > 300 { now.mine = []; now.pasted = [] }
        // A sent message leaves an empty box. The next message starts fresh,
        // so the same typo gets fixed again.
        func startOver() { now.mine = []; now.pasted = []; now.made = [:]; now.refused = []; now.accents = []; now.erased = 0; now.longest = 0 }
        if page.text.allSatisfy(\.isWhitespace) { startOver() }
        // Everything in the box is new, so the person cleared a longer text.
        // After a word or two, an erased correction means "no" instead.
        if now.longest >= 20, now.fresh >= page.text.utf16.count(where: { $0 != 10 }) { startOver() }
        now.longest = max(now.longest, text.length)
        if let old = now.text as NSString?, old as String != page.text, now.partial == page.partial {
            let least = min(old.length, text.length)
            var left = 0, right = 0
            while left < least, old.character(at: left) == text.character(at: left) { left += 1 }
            while right < least - left, old.character(at: old.length - 1 - right) == text.character(at: text.length - 1 - right) { right += 1 }
            let added = NSRange(location: left, length: text.length - left - right)
            if left == 0, text.length * 2 < old.length { startOver() }
            if added.length > (now.pasting ? now.typed + 2 : now.typed + 24) {
                if now.pasted.count > 20 { now.pasted.removeFirst() }
                now.pasted.append(text.substring(with: added))
            } else { lines(added) }
        }
        lines(NSRange(location: page.caret, length: 0))
        now.text = page.text
        now.partial = page.partial
        now.typed = 0
        now.fresh = 0
        now.pasting = false
    }

    private func allows(_ fix: Fix, _ edit: Gemma.Edit, _ sentence: Sentence, _ field: Field,
                        _ page: Page, _ everything: Bool) async throws -> Bool {
        let trace = String(fix.context.suffix(14)) + fix.typed
        let copied = session?.pasted.contains { text in
            guard let from = page.find(text, near: fix.start) else { return text.contains(fix.context.suffix(8) + fix.typed) }
            return fix.start >= from && fix.start + fix.length <= from + text.utf16.count
        }
        if copied == true, !everything || sentence.isAddress(edit) { hold("pasted"); return false }
        // The person erased a correction and typed the same word back. Someone
        // who erases much more is writing the sentence again.
        if let session, let before = session.made[trace + ">" + fix.replacement], session.erased > before, session.erased <= before + 40 {
            self.session?.refused.insert(fix.pair)
            hold("retyped")
            return false
        }
        // A name on the page can look like a typo. Read the page only when
        // Gemma has doubts about an unknown word.
        guard useOCR, field.surface == .ordinary, edit.gain < 6, edit.typed != "/", !sentence.isKnown(edit.typed) else { return true }
        if screen == nil || !screen!.field.same(as: field) || screen!.at.duration(to: .now) > .seconds(20) {
            do {
                let words = try await PageContext.words(near: field, in: sentence.language)
                screen = (field, words, .now)
                pageStatus?("Read nearby text to protect names.")
            } catch {
                screen = (field, [:], .now)
                if let problem = error as? PageContext.Failure { pageStatus?(problem.status) }
            }
        }
        guard PageContext.isName(fix.typed, insteadOf: fix.replacement, in: screen?.words ?? [:]) else { return true }
        hold("name")
        return false
    }

    // MARK: Editing

    private func apply(_ fixes: [Fix], in field: Field, undoing: Bool = false) async throws -> (made: [Fix], page: Page?) {
        var made: [Fix] = [], left = fixes, last: Page?
        while !left.isEmpty {
            // Short batches keep any wait for the next key too small to notice.
            let batch = Array(left.suffix(4))
            left.removeLast(batch.count)
            let mine = keys?.isHolding != true
            if keys?.isAvailable == true {
                if mine { keys?.begin(limit: 0.45) }
            } else {
                while lastKey.duration(to: .now) < .milliseconds(350) { try await Task.sleep(for: .milliseconds(40)) }
            }
            defer { if mine { keys?.end() } }
            let began = lastKey
            func proceed() -> Bool {
                guard !Task.isCancelled else { return false }
                if keys?.isAvailable == true { guard keys?.isHolding == true else { return false } }
                else if lastKey != began { return false }
                return (try? focus())?.same(as: field) == true
            }
            // Let the last key reach the app before the look that decides
            // where each word is.
            let age = min(lastKey.duration(to: .now), keys?.rest ?? .seconds(1))
            if age < .milliseconds(35) { try await Task.sleep(for: .milliseconds(35) - age) }
            // iPad-style apps such as WhatsApp ignore a retyped letter while
            // the real key is still down. The release comes within moments.
            if field.route != .direct, !field.marked, let keys, keys.isAvailable {
                let limit = ContinuousClock.now.advanced(by: .milliseconds(220))
                while !keys.isClear, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(4)) }
                guard keys.isClear else { throw FieldFailure.stale }
                try await Task.sleep(for: .milliseconds(12))
            }
            if let composing, composing.duration(to: .now) < .seconds(3) { throw FieldFailure.stale }
            guard proceed() else { throw FieldFailure.stale }
            let page = try field.page(input)
            observe(page)
            let placed = batch.compactMap { fix in fix.locate(in: page).map { (fix, Patch(start: $0, old: fix.typed, new: fix.replacement)) } }
            guard !placed.isEmpty else { continue }
            let result = try await field.apply(placed.map(\.1), on: page, input: input, proceed: proceed)
            if field.surface == .terminal { input.reset(to: result.text) }
            session?.text = result.text
            last = result
            var shift = 0
            var inverse: [Fix] = []
            for (fix, patch) in placed.sorted(by: { $0.1.start < $1.1.start }) {
                let start = patch.start + shift
                shift += patch.delta
                let there = NSRange(location: start, length: patch.new.utf16.count)
                guard NSMaxRange(there) <= result.length, result.string.substring(with: there) == patch.new else { continue }
                inverse.append(Fix(start: start, typed: fix.replacement, replacement: fix.typed, in: result.text))
                session?.mine.formUnion(result.string.substring(with: result.string.lineRange(for: there)).split(whereSeparator: \.isNewline).map(String.init))
                let erased = session?.erased ?? 0
                if !undoing, !fix.replacement.allSatisfy(\.isASCII) { session?.accents.formUnion(Sentence.words(fix.replacement)) }
                if !undoing { session?.made[String(inverse.last!.context.suffix(14)) + fix.typed + ">" + fix.replacement] = erased }
            }
            made = inverse + made
            if mine, !left.isEmpty {
                keys?.end()
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        return (made, last)
    }

    // MARK: Shortcuts

    /// Option+S checks all text near the cursor, typed today or not.
    func checkSentence(result: ((String) -> Void)? = nil) {
        quiet?.cancel()
        retry?.cancel()
        let previous = working
        want = nil
        working = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            let message: String
            do {
                let count = try await self.review(.final, everything: true)
                message = count == 0 ? "No typos found" : count == 1 ? "Fixed 1 word" : "Fixed \(count) words"
            } catch { message = (error as? FieldFailure)?.description ?? "Gemma couldn’t check the text." }
            self.report(message)
            result?(message)
            self.finish()
        }
    }

    private func finish() {
        working = nil
        if let next = want { wake(next) }
    }

    /// Option+Z restores the last batch. Press again for the batch before.
    func undoLast(result: ((Bool) -> Void)? = nil) {
        quiet?.cancel()
        let previous = working
        want = nil
        working = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            var restored = 0
            if let field = try? self.focus() {
                while restored == 0, let batch = self.undo.popLast() {
                    guard batch.field.same(as: field) else { continue }
                    let pairs = batch.fixes.map { Fix.pair($0.replacement, $0.typed) }
                    // Leave the words alone in this field. After a second
                    // undo, leave the word alone everywhere.
                    pairs.forEach { self.undone[$0, default: 0] += 1 }
                    if self.session?.field.same(as: field) != true { self.session = Session(field: field) }
                    self.session?.refused.formUnion(pairs)
                    restored = (try? await self.apply(batch.fixes, in: field, undoing: true).made.count) ?? 0
                }
            }
            self.report(restored > 0 ? "Restored your spelling." : "Nothing to undo here.")
            result?(restored > 0)
            self.finish()
        }
    }
}
