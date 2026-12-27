import AppKit

@main
struct TerminalTests {
    @MainActor static func main() async {
        let _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
            var v: CFTypeRef?
            _ = AXUIElementCopyAttributeValue(e,name as CFString,&v)
            return v
        }
        let terminal = NSRunningApplication.runningApplications(withBundleIdentifier: "com.googlecode.iterm2")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-g","-a","iTerm","Tests/Terminal.command"]
        do {
            try p.run()
            try await Task.sleep(nanoseconds: 850_000_000)
            let existing = terminal.flatMap { app in
                attr(AXUIElementCreateApplication(app.processIdentifier),"AXWindows") as? [AXUIElement] ?? []
            }
            let dialogs = existing.filter { window in
                let texts = (attr(window, "AXChildren") as? [AXUIElement] ?? []).compactMap {attr($0, "AXValue") as? String}
                return texts.contains("OK to run “" + URL(fileURLWithPath: "Tests/Terminal.command").path + "”?")
            }
            guard dialogs.count == 1 else { throw FieldFailure.unavailable }
            let buttons = (attr(dialogs[0], "AXChildren") as? [AXUIElement] ?? []).filter {
                attr($0,"AXTitle") as? String == "OK"
            }
            guard let button = buttons.first, AXUIElementPerformAction(button, "AXPress" as CFString) == .success else {
                throw FieldFailure.unavailable
            }
            try await Task.sleep(nanoseconds: 2_800_000_000)
            for program in terminal {
                let pid = program.processIdentifier
                let app = AXUIElementCreateApplication(pid)
                guard let editor = attr(app,"AXFocusedUIElement"), let window = attr(app,"AXFocusedWindow") else { continue }
                let element = editor as! AXUIElement
                print("Focus type:",attr(element,"AXRole") as? String ?? "-")
                let field = try Field.open(RemoteElement(element, pid: pid), pid: pid, surface: .terminal)
                var input = InputRun()
                input.record("please fix teh speling ")
                let page = try field.page(input)
                func matches() -> Bool {
                    guard let current = attr(app, "AXFocusedUIElement"),
                          let front = attr(app, "AXFocusedWindow") else { return false }
                    return CFEqual(front,window) && CFEqual(current,element)
                }
                let result = try await field.apply([Patch(start: 11, old: "teh", new: "the"),
                    Patch(start: 15, old: "speling", new: "spelling")], on: page, input: input, proceed: matches)
                guard result.text == "please fix the spelling " else { throw FieldFailure.unconfirmed }
                print("PASS iTerm2 correction")
                return
            }
            print("No active test window")
        } catch { print("Test failed:",error) }
        exit(1)
    }
}
