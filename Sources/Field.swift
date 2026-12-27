import AppKit
import ApplicationServices
import Carbon.HIToolbox

enum FieldFailure: Error, Equatable {
    case unavailable, protectedField, selection, stale, refused, unconfirmed
    var description: String {
        switch self {
        case .unavailable: return "The current app doesn’t show its text to \(Product.name)."
        case .protectedField: return "\(Product.name) skips private fields."
        case .selection: return "\(Product.name) waits while text is selected."
        case .stale: return "The text moved. \(Product.name) will check again."
        case .refused: return "The current field declined the edit."
        case .unconfirmed: return "\(Product.name) couldn’t confirm the last edit."
        }
    }
}

/// One replacement at a place on a page.
struct Patch: Equatable {
    let start: Int
    let old: String
    let new: String
    var end: Int { start + old.utf16.count }
    var delta: Int { new.utf16.count - old.utf16.count }

    /// Only the letters that differ. Browsers need at least one letter to
    /// select, because an empty place between paragraphs is ambiguous.
    func trimmed(keeping least: Int = 0) -> Patch {
        let a = Array(old), b = Array(new)
        var left = 0, right = 0
        while left < min(a.count, b.count), a[left] == b[left] { left += 1 }
        while right < min(a.count, b.count) - left, a[a.count - 1 - right] == b[b.count - 1 - right] { right += 1 }
        while a.count - left - right < least {
            if left > 0 { left -= 1 } else if right > 0 { right -= 1 } else { break }
        }
        return Patch(start: start + String(a[..<left]).utf16.count,
                     old: String(a[left..<(a.count - right)]), new: String(b[left..<(b.count - right)]))
    }

    func applied(to text: String) -> String {
        (text as NSString).replacingCharacters(in: NSRange(location: start, length: old.utf16.count), with: new)
    }
}

struct Field {
    /// How an app accepts an edit.
    enum Route { case direct, typed, terminal }
    let element: Element
    let pid: pid_t
    let surface: Surface
    let route: Route
    let marked: Bool     // Chromium rich text: read through text markers
    let multiline: Bool
    static let marker: Int64 = 0x5459504F464958
    static let reach = 24 // letters the app retypes instead of selecting

    static func surface(for id: String) -> Surface {
        switch id.lowercased() {
        case "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
             "org.alacritty", "dev.warp.warp-stable", "com.github.wez.wezterm": return .terminal
        case "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.todesktop.230313mzl4w4u92",
             "com.apple.dt.xcode", "com.sublimetext.4", "dev.zed.zed", "com.exafunction.windsurf":
            return .editor
        default: return id.hasPrefix("com.jetbrains.") ? .editor : .ordinary
        }
    }

    /// Electron apps show their text only after a request. Every request
    /// rebuilds the app's text tree, and the setting always reads as off, so
    /// ask once and repeat only when the text stays hidden for a while.
    @MainActor private static var asked: [pid_t: ContinuousClock.Instant] = [:]
    @MainActor static func requestEditorAccess(in app: NSRunningApplication, again: Bool = false) {
        let pid = app.processIdentifier
        guard pid != getpid() else { return }
        if let last = asked[pid], !again || last.duration(to: .now) < .seconds(8) { return }
        let root = RemoteElement(AXUIElementCreateApplication(pid), pid: pid)
        wake(root)
        guard root.canSet("AXManualAccessibility") else { return }
        if asked.count > 200 { asked = [:] }
        asked[pid] = .now
        _ = root.set("AXManualAccessibility", kCFBooleanTrue)
    }

    /// Chrome shares its pages only after a program reads the app's role.
    /// Until then Chrome reports that nothing has the focus.
    private static func wake(_ root: RemoteElement) { _ = root.text(kAXRoleAttribute) }

    static func focused() throws -> Field {
        guard !IsSecureEventInputEnabled() else { throw FieldFailure.protectedField }
        guard let app = NSWorkspace.shared.frontmostApplication else {
            throw FieldFailure.unavailable
        }
        let pid = app.processIdentifier
        let root = RemoteElement(AXUIElementCreateApplication(pid), pid: pid)
        guard let value = root.get(kAXFocusedUIElementAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            wake(root)
            throw FieldFailure.unavailable
        }
        let element = value as! AXUIElement
        var owner: pid_t = -1
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { throw FieldFailure.unavailable }
        return try open(RemoteElement(element, pid: pid), pid: pid, surface: surface(for: app.bundleIdentifier ?? ""))
    }

    static func open(_ element: Element, pid: pid_t, surface: Surface) throws -> Field {
        guard let role = element.text(kAXRoleAttribute) else { throw FieldFailure.unavailable }
        let subrole = element.text(kAXSubroleAttribute)
        guard subrole != kAXSecureTextFieldSubrole, subrole != "AXPasswordField",
              element.get("AXProtectedContent") as? Bool != true,
              element.text("AXDOMInputType") != "password" else { throw FieldFailure.protectedField }
        guard [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role),
              element.get(kAXEnabledAttribute) as? Bool != false else { throw FieldFailure.unavailable }
        let chromium = element.names.contains("ChromeAXNodeId")
        let route: Route
        if surface == .terminal { route = .terminal }
        else if !element.canSet(kAXSelectedTextRangeAttribute) { throw FieldFailure.unavailable }
        else { route = chromium || !element.canSet(kAXSelectedTextAttribute) ? .typed : .direct }
        let marked = chromium && surface != .terminal && element.everything != nil && element.caretMarkers != nil
        return Field(element: element, pid: pid, surface: surface, route: route, marked: marked,
                     multiline: role == kAXTextAreaRole)
    }

    func same(as other: Field) -> Bool { pid == other.pid && element.same(as: other.element) }

    // Both AX and ScreenCaptureKit describe windows in top-left screen points.
    // Use the focused editor's own window, never another window of the same app.
    func pageGeometry() throws -> (window: CGRect, editor: CGRect) {
        guard surface == .ordinary, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw FieldFailure.stale }
        let app = RemoteElement(AXUIElementCreateApplication(pid), pid: pid)
        guard let focused = app.get(kAXFocusedWindowAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID(),
              let parent = element.get(kAXWindowAttribute), CFEqual(focused, parent),
              let window = RemoteElement(focused as! AXUIElement, pid: pid).screenFrame,
              let editor = element.screenFrame, window.intersects(editor) else { throw FieldFailure.unavailable }
        return (window, editor)
    }

    // MARK: Reading

    /// The text around the cursor. `input` verifies text in a terminal.
    func page(_ input: InputRun = InputRun()) throws -> Page {
        if surface == .terminal { return try terminalPage(input) }
        return try marked ? markedPage() : plainPage()
    }

    private func plainPage() throws -> Page {
        guard let selected = element.selection else { throw FieldFailure.unavailable }
        guard selected.length == 0 else { throw FieldFailure.selection }
        let caret = selected.location
        guard let total = element.get(kAXNumberOfCharactersAttribute) as? Int, total >= caret else {
            throw FieldFailure.unavailable
        }
        let from = max(0, caret - 6000), length = min(total, caret + 2000) - from
        var text = element.string(from, length)
        if text?.utf16.count != length {
            guard let value = element.text(kAXValueAttribute), value.utf16.count == total else {
                throw FieldFailure.unavailable
            }
            text = (value as NSString).substring(with: NSRange(location: from, length: length))
        }
        guard let text else { throw FieldFailure.unavailable }
        return Page(text: text, caret: caret - from, offset: from)
    }

    private func markedPage() throws -> Page {
        // Each question goes to the app separately, and a new letter can
        // arrive between two answers. Ask again when the answers disagree.
        for last in [false, false, false, true] {
            guard let all = element.everything, let caret = element.caretMarkers else { throw FieldFailure.unavailable }
            guard let selected = element.string(caret), let before = element.string(all.start, caret.start),
                  let content = element.string(all) else {
                if last { throw FieldFailure.unavailable }
                continue
            }
            guard selected.isEmpty else { throw FieldFailure.selection }
            let address = before.utf16.count, long = content.utf16.count > 30_000
            let paragraph = element.paragraph(caret.start)
            let left = paragraph.flatMap { element.string($0.start, caret.start) }
            if !long, let value = element.text(kAXValueAttribute),
               let page = Page(value: value, content: content, address: address, afterBreak: left?.isEmpty == true) {
                return page
            }
            guard long || last else { continue }
            // A long or unusual document. Read the cursor's own paragraph.
            guard let paragraph, let left, let text = element.string(paragraph) else { throw FieldFailure.unavailable }
            return Page(text: text, caret: left.utf16.count, offset: address - left.utf16.count, partial: true)
        }
        throw FieldFailure.unavailable
    }

    /// Terminals can show program output in the same text area. Accept only
    /// the exact keys typed since the last click, after a known prompt.
    private func terminalPage(_ input: InputRun) throws -> Page {
        guard let selected = element.selection else { throw FieldFailure.unavailable }
        guard selected.length == 0 else { throw FieldFailure.selection }
        let end = selected.location, length = input.length
        guard length > 0, end >= length, let total = element.get(kAXNumberOfCharactersAttribute) as? Int else {
            throw FieldFailure.stale
        }
        // iTerm2 omits the final space from its text and counts the space in
        // the cursor position.
        let hidden = total == end - 1
        let start = end - length
        guard var text = element.string(start, length - (hidden ? 1 : 0)) else { throw FieldFailure.unavailable }
        if hidden { text += " " }
        guard input.matches(text) else { throw FieldFailure.stale }
        let lookback = min(160, start)
        guard let prior = element.string(start - lookback, lookback) else { throw FieldFailure.unavailable }
        let line = prior.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last.map(String.init) ?? ""
        let prompt = line.trimmingCharacters(in: .whitespaces)
        guard line.last?.isWhitespace != false,
              ["", "❯", "›", ">", "»", "│", "┃", "✻", "•", "✦", "❱"].contains(prompt) else { throw FieldFailure.stale }
        if total > end {
            guard element.string(end, 1)?.first?.isNewline == true else { throw FieldFailure.stale }
        }
        return Page(text: text, caret: length, offset: start)
    }

    // MARK: Editing

    /// Apply patches from last to first and put the cursor back once. Never
    /// uses the clipboard, replaces a whole field or presses Return.
    @MainActor
    func apply(_ patches: [Patch], on page: Page, input: InputRun = InputRun(),
               proceed: () -> Bool) async throws -> Page {
        var now = page
        var saved: Caret?
        for patch in patches.sorted(by: { $0.start > $1.start }) {
            guard proceed() else { break }
            let goal = patch.applied(to: now.text)
            let before = now.caret, caret = before >= patch.end ? before + patch.delta : before
            if route != .direct, saved == nil, let events = retyping(patch, on: now) {
                for event in events { element.press(event) }
                var echo = input
                echo.reset(to: goal)
                now = try await settle(goal, caret: caret, input: echo)
                continue
            }
            guard route != .terminal else { throw FieldFailure.refused }
            if saved == nil { saved = remember(now) }
            do {
                if route == .direct { try await replaceDirectly(patch, on: now) }
                else { try await replaceByTyping(patch, on: now, proceed: proceed) }
                now = try await settle(goal, caret: nil).at(caret)
                if caret != before { saved?.moved(by: patch, element: element) }
            } catch {
                if let saved { try? await restore(saved, on: now) }
                throw error
            }
        }
        if let saved { try await restore(saved, on: now) }
        return now
    }

    /// A word just before the cursor. Backspace and retype the few letters
    /// after the mistake. The cursor never leaves the end of the text.
    private func retyping(_ patch: Patch, on page: Page) -> [CGEvent]? {
        guard page.caret >= patch.end, page.caret - patch.start <= (route == .terminal ? 80 : Self.reach) else { return nil }
        let a = Array(patch.old), b = Array(patch.new)
        var shared = 0
        while shared < min(a.count, b.count), a[shared] == b[shared] { shared += 1 }
        let from = patch.start + String(a[..<shared]).utf16.count
        let erase = page.string.substring(with: NSRange(location: from, length: page.caret - from))
        let after = page.string.substring(with: NSRange(location: patch.end, length: page.caret - patch.end))
        let type = String(b[shared...]) + after
        // Letters after the cursor on the same line mean the cursor is inside
        // the text. Retyping still works because Backspace only looks back.
        // One Backspace removes one letter, with or without its accent. An
        // emoji can take several.
        guard (erase + type).unicodeScalars.allSatisfy({ (32..<127).contains($0.value) || (0xA1..<0x180).contains($0.value) }) else { return nil }
        return Self.keys(erase: erase.count, type: type)
    }

    private static func keys(erase: Int, type: String) -> [CGEvent] {
        let map = KeyMap.current()
        var events: [CGEvent] = []
        for _ in 0..<erase {
            events += [true, false].compactMap { CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Delete), keyDown: $0) }
        }
        events.forEach { $0.flags = [] }
        for unit in type.utf16 { events += KeyMap.events(unit, on: map) }
        events.forEach { $0.setIntegerValueField(.eventSourceUserData, value: marker) }
        return events
    }

    @MainActor private func replaceDirectly(_ whole: Patch, on page: Page) async throws {
        let patch = whole.trimmed()
        let start = page.position(patch.start), length = patch.old.utf16.count
        guard element.select(start, length) else { throw FieldFailure.refused }
        try await until {
            element.selection == NSRange(location: start, length: length) &&
                (length == 0 || element.text(kAXSelectedTextAttribute) == patch.old)
        }
        guard element.set(kAXSelectedTextAttribute, patch.new as CFString) else { throw FieldFailure.refused }
    }

    @MainActor private func replaceByTyping(_ whole: Patch, on page: Page, proceed: () -> Bool) async throws {
        let patch = whole.trimmed(keeping: 1)
        let start = page.position(patch.start), length = patch.old.utf16.count
        // The end of a paragraph shares its position with the next paragraph.
        // Selecting through that position would join the two paragraphs.
        let final = marked && patch.end < page.length && page.string.character(at: patch.end) == 10
        guard element.select(start, final ? length - 1 : length) else { throw FieldFailure.refused }
        if final {
            try await until { try stands(at: start, length - 1) }
            guard let here = element.caretMarkers?.start, let paragraph = element.paragraph(here),
                  element.string(here, paragraph.end) == patch.old, element.select(here, paragraph.end) else {
                throw FieldFailure.refused
            }
        }
        try await until {
            guard try stands(at: start, length) else { return false }
            return element.text(kAXSelectedTextAttribute) == patch.old
        }
        guard proceed() else { throw FieldFailure.stale }
        for event in Self.keys(erase: patch.new.isEmpty ? 1 : 0, type: patch.new) { element.press(event) }
    }

    /// Whether the selection starts at a position and has a length.
    private func stands(at start: Int, _ length: Int) throws -> Bool {
        guard marked else { return element.selection == NSRange(location: start, length: length) }
        guard let all = element.everything, let selected = element.caretMarkers else { return false }
        return element.string(all.start, selected.start)?.utf16.count == start &&
            element.string(selected)?.utf16.count == length
    }

    private struct Caret {
        var address: Int
        var markers: AXTextMarkerRange?
        var place: CFTypeRef?      // the piece of text that holds the cursor
        let final: Bool            // at the end of a paragraph
        let afterBreak: Bool       // at the start of a paragraph
        var shifted = false

        // Editing the cursor's own piece of text moves the cursor's letter.
        mutating func moved(by patch: Patch, element: Element) {
            address += patch.delta
            guard let place, let now = element.caretMarkers?.start,
                  let current = element.ask("AXUIElementForTextMarker", now), CFEqual(place, current) else { return }
            shifted = true
            if final, let paragraph = element.paragraph(now) {
                markers = AXTextMarkerRangeCreate(kCFAllocatorDefault, paragraph.end, paragraph.end)
            } else { markers = nil }
        }
    }

    private func remember(_ page: Page) -> Caret {
        guard marked, let now = element.caretMarkers else {
            return Caret(address: page.position(page.caret), final: false, afterBreak: false)
        }
        let paragraph = element.paragraph(now.start)
        let before = element.everything.flatMap { element.string($0.start, now.start) }
        return Caret(address: before?.utf16.count ?? page.position(page.caret), markers: now,
                     place: element.ask("AXUIElementForTextMarker", now.start),
                     final: paragraph.flatMap { element.string(now.start, $0.end) }?.isEmpty == true,
                     afterBreak: paragraph.flatMap { element.string($0.start, now.start) }?.isEmpty == true)
    }

    @MainActor private func restore(_ caret: Caret, on page: Page) async throws {
        if let markers = caret.markers {
            _ = element.select(markers.start, markers.end)
        } else { element.select(caret.address, 0) }
        do {
            try await until { try stands(at: caret.address, 0) }
        } catch {
            element.select(caret.address, 0)
            try await until { try stands(at: caret.address, 0) }
        }
    }

    // MARK: Waiting for the app

    @MainActor private func settle(_ goal: String, caret: Int?, input: InputRun = InputRun()) async throws -> Page {
        var result: Page?
        try await until(0.3) {
            guard let page = try? self.page(input), page.text == goal, caret == nil || page.caret == caret else { return false }
            result = page
            return true
        }
        guard let result else { throw FieldFailure.unconfirmed }
        return result
    }

    @MainActor private func until(_ limit: Double = 0.18, _ ready: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(limit))
        while true {
            if try ready() { return }
            guard ContinuousClock.now < deadline else { throw FieldFailure.unconfirmed }
            try await Task.sleep(for: .milliseconds(3))
        }
    }
}
