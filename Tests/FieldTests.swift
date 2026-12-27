import AppKit

/// Reads and edits real text views in a hidden window of another process.
@MainActor
func fieldTests() async throws {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: ".build/Fixture")
    try child.run()
    defer { child.terminate() }
    try await Task.sleep(for: .milliseconds(650))
    let pid = child.processIdentifier
    let app = RemoteElement(AXUIElementCreateApplication(pid), pid: pid)
    func children(_ element: RemoteElement) -> [RemoteElement] {
        (element.get(kAXChildrenAttribute) as? [AXUIElement] ?? []).map { RemoteElement($0, pid: pid) }
    }
    guard let window = children(app).first(where: { $0.text(kAXRoleAttribute) == kAXWindowRole }) else {
        print("SKIPPED Accessibility cannot see windows while the Mac is locked"); return
    }
    let boxes = children(window)
    let field = try Field.open(boxes[0], pid: pid, surface: .ordinary)
    check(field.route == .direct, "Native text accepts direct edits")
    do { _ = try Field.open(boxes[1], pid: pid, surface: .ordinary); check(false, "Opened a secure field") }
    catch FieldFailure.protectedField { print("PASS Secure input excluded") }

    let before = try field.page()
    let start = before.string.range(of: "wnat ot").location
    let after = try await field.apply([Patch(start: start, old: "wnat", new: "want"), Patch(start: start + 5, old: "ot", new: "to")],
                                      on: before) { true }
    check(after.text == before.text.replacingOccurrences(of: "wnat ot", with: "want to"), "Two edits after an emoji")
    try check(field.page().caret == before.caret && field.page().text == after.text, "Cursor stays at the end")
    let away = try field.page()
    _ = field.element.select(3, 0)
    let first = try await field.apply([Patch(start: start, old: "want", new: "wanted")], on: field.page()) { true }
    try check(first.caret == 3 && field.page().caret == 3, "A cursor before the word stays in place")
    do {
        _ = try await field.apply([Patch(start: start, old: "missing", new: "x")], on: away) { true }
        check(false, "Edited different text")
    } catch { print("PASS Different text stops an edit") }

    let terminal = try Field.open(boxes[3], pid: pid, surface: .terminal)
    var input = InputRun()
    input.record("please fix teh speling ")
    let line = try terminal.page(input)
    let fixed = try await terminal.apply([Patch(start: 11, old: "teh", new: "the"), Patch(start: 15, old: "speling", new: "spelling")],
                                         on: line, input: input) { true }
    check(fixed.text == "please fix the spelling ", "Terminal line corrected with Backspace")
    input.record("x")
    do { _ = try terminal.page(input); check(false, "Accepted other terminal text") }
    catch FieldFailure.stale { print("PASS Terminal text must match the recent keys") }
}
