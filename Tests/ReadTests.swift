import AppKit

/// Shows how the app reads the focused text box of each running app. Prints
/// lengths and never any text.
@main
struct ReadTests {
    @MainActor static func main() {
        let _ = NSApplication.shared
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            let name = app.localizedName ?? "?", pid = app.processIdentifier
            let root = RemoteElement(AXUIElementCreateApplication(pid), pid: pid)
            guard let value = root.get(kAXFocusedUIElementAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else {
                print(name, "· no focused element"); continue
            }
            let element = RemoteElement(value as! AXUIElement, pid: pid)
            let clock = ContinuousClock.now
            do {
                let field = try Field.open(element, pid: pid, surface: Field.surface(for: app.bundleIdentifier ?? ""))
                guard field.surface != .terminal else { print(name, "· terminal"); continue }
                let page = try field.page()
                print(name, "·", field.route, "· markers", field.marked, "· letters", page.length, "· cursor", page.caret,
                      "· lines", page.text.split(separator: "\n").count, "·", clock.duration(to: .now))
            } catch { print(name, "·", element.text(kAXRoleAttribute) ?? "?", "·", error) }
        }
    }
}
