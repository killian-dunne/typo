import AppKit
import Carbon.HIToolbox

// Types with real key events into a disposable window while the app runs.
// "native" tests a Mac text box, "chat" tests an Electron chat box, "touch"
// tests an iPad-style chat box like WhatsApp with keyboard-level presses. The
// test stops at once when another window comes to the front or the mouse moves.
@main
struct LiveTests {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let chat = CommandLine.arguments.contains("chat")
        // "chrome" opens a second Chrome with an empty profile of its own.
        let chrome = CommandLine.arguments.contains("chrome")
        let touch = CommandLine.arguments.contains("touch"), other = chat || touch || chrome
        let profile = NSTemporaryDirectory() + "typo-chrome-\(getpid())"
        let log = NSTemporaryDirectory() + "typo-touch.txt"
        let child = Process()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 190), styleMask: [.titled], backing: .buffered, defer: false)
        let box = NSTextView(frame: NSRect(x: 18, y: 18, width: 484, height: 154))
        if touch {
            FileManager.default.createFile(atPath: log, contents: Data())
            child.executableURL = URL(fileURLWithPath: ".build/Touch.app/Contents/MacOS/Touch")
            child.environment = ["TOUCH_LOG": log, "HOME": NSHomeDirectory()]
            child.standardError = FileHandle.nullDevice
            try! child.run()
        } else if chrome {
            let page = URL(fileURLWithPath: "Tests/chat/page.html").absoluteString
            child.executableURL = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
            child.arguments = ["--user-data-dir=\(profile)", "--no-first-run", "--no-default-browser-check", "--disable-sync",
                               "--use-mock-keychain", "--window-size=560,380", "--app=\(page)"]
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            try! child.run()
        } else if chat {
            child.executableURL = URL(fileURLWithPath: ".build/electron-test/node_modules/electron/dist/Electron.app/Contents/MacOS/Electron")
            child.arguments = ["Tests/chat/main.cjs", "--life", "70000"]
            child.environment = ProcessInfo.processInfo.environment.filter { $0.key != "ELECTRON_RUN_AS_NODE" }
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            try! child.run()
        } else {
            window.title = "Typing test. This window closes by itself."
            box.font = .systemFont(ofSize: 17)
            box.isAutomaticSpellingCorrectionEnabled = false
            box.isAutomaticTextReplacementEnabled = false
            box.isContinuousSpellCheckingEnabled = false
            box.isRichText = false
            window.contentView?.addSubview(box)
            window.center()
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(box)
            app.activate(ignoringOtherApps: true)
        }
        let target = other ? child.processIdentifier : getpid()
        func leave(_ code: Int32) -> Never {
            if other { child.terminate() }
            if chrome { child.waitUntilExit(); try? FileManager.default.removeItem(atPath: profile) }
            exit(code)
        }
        Task { @MainActor in
            func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
            func focused() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == target }
            func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
                var value: CFTypeRef?
                AXUIElementCopyAttributeValue(element, name as CFString, &value)
                return value
            }
            @MainActor func text() -> String {
                guard other else { return box.string }
                guard let editor = attribute(AXUIElementCreateApplication(target), kAXFocusedUIElementAttribute) else { return "?" }
                return attribute(editor as! AXUIElement, kAXValueAttribute) as? String ?? (touch ? "" : "?")
            }
            @MainActor func post(_ event: CGEvent) {
                guard focused() else { print("STOPPED Another window came to the front"); leave(2) }
                // A click in the test window moves the cursor and spoils the result.
                let used = [CGEventType.mouseMoved, .leftMouseDown, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min()!
                guard used > 1 else { print("STOPPED The Mac is in use"); leave(2) }
                event.post(tap: .cghidEventTap)
            }
            let map = KeyMap.current()
            @MainActor func key(_ code: Int, _ character: Character? = nil, _ flags: CGEventFlags = []) {
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)!
                    event.flags = flags
                    if let character { var unit = String(character).utf16.first!; event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit) }
                    post(event)
                }
            }
            @MainActor func type(_ text: String, gap: Int = 70) async {
                var seed = 11
                for c in text {
                    if c == "\n" { key(kVK_Return, nil, .maskShift) }
                    else if c == " " { key(kVK_Space) }
                    else { KeyMap.events(String(c).utf16.first!, on: map).forEach(post) }
                    seed = (seed * 1103515245 + 12345) & 0x7fffffff
                    await pause(gap / 2 + seed % gap)
                }
            }
            @MainActor func clear() async {
                if !other { box.selectAll(nil); await pause(80); key(kVK_Delete); await pause(250); return }
                if chrome {
                    // Sent keys do not reach Chrome's Select All.
                    for _ in 0..<text().count { key(kVK_Delete); await pause(6) }
                    await pause(300)
                    return
                }
                key(kVK_ANSI_A, "a", .maskCommand); await pause(80); key(kVK_Delete); await pause(250)
            }
            var failed = false
            @MainActor func expect(_ want: String, _ label: String) {
                // An empty chat box still holds one line break.
                // Rich text boxes end with a space that does not break.
                let got = text() == "\n" ? "" : text().replacingOccurrences(of: "\u{A0}", with: " ")
                if got != want { failed = true }
                print(got == want ? "PASS \(label)" : "FAILED \(label)\n   want \(want.debugDescription)\n   got  \(got.debugDescription)")
            }
            await pause(other ? 2200 : 700)
            // A new Chrome profile takes a while to open.
            for _ in 0..<40 where chrome && !focused() { NSRunningApplication(processIdentifier: target)?.activate(); await pause(250) }
            if chrome { await pause(1500) }
            if touch { NSRunningApplication(processIdentifier: target)?.activate(); await pause(400) }
            guard focused() else { print("STOPPED The test window did not come to the front"); leave(2) }

            if touch {
                // Presses overlap and releases come late, like real typing.
                @MainActor func guarded() {
                    let moved = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved)
                    guard focused(), moved > 1 else { print("STOPPED The Mac is in use"); leave(2) }
                }
                @MainActor func tap(_ code: Int, _ gap: Int) async {
                    guarded()
                    _ = hardware_key(Int32(code), true, false)
                    Task { @MainActor in await pause(min(75, gap + 20)); _ = hardware_key(Int32(code), false, false) }
                    await pause(gap)
                }
                @MainActor func hit(_ text: String, gap: Int = 95) async {
                    var last: Character = " "
                    for c in text {
                        // A key has to come up before the next press of the same key.
                        if c == last { await pause(60) }
                        await tap(c == " " ? kVK_Space : map[String(c).utf16.first!]!.code, gap)
                        last = c
                    }
                }
                @MainActor func sent() -> [String] {
                    ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
                }
                @MainActor func check(_ want: [String], _ box: String, _ label: String) {
                    let ok = sent() == want && text() == box
                    if !ok { failed = true }
                    print(ok ? "PASS \(label)" : "FAILED \(label)\n   sent \(sent())\n   box  \(text().debugDescription)")
                }
                await hit("teh dog is vrey cute and he wnats to play "); await pause(1500)
                check([], "the dog is very cute and he wants to play ", "Typos in an iPad-style box")
                await tap(kVK_Return, 250)
                var want = ["the dog is very cute and he wants to play "]
                check(want, "", "Return sends once")
                await hit("looks like the bus is runing late today "); await pause(1300)
                check(want, "looks like the bus is running late today ", "Letters after Return stay in one message")
                await tap(kVK_Return, 250)
                want.append("looks like the bus is running late today ")
                check(want, "", "Return sends again")
                // The keys here have no accents. The app types them.
                await hit("hola Marta, manana no peudo ir a la reunion "); await pause(1500)
                check(want, "hola Marta, mañana no puedo ir a la reunión ", "Spanish accents in an iPad-style box")
                await tap(kVK_Return, 250)
                want.append("hola Marta, mañana no puedo ir a la reunión ")
                for word in ["lol", "yes ok", "waht a day it is", "see you later"] {
                    await hit(word, gap: 60)
                    await tap(kVK_Return, 160)
                    want.append(word == "waht a day it is" ? "what a day it is" : word)
                }
                await pause(700)
                check(want, "", "Four quick messages, each with Return right after the last letter")
                var wrong: [String] = []
                for round in 0..<10 {
                    await hit("he wnats to play wiht the big dog", gap: 62 + round * 9)
                    await tap(kVK_Return, 450)
                    if sent().last != "he wants to play with the big dog" { wrong.append(sent().last ?? "nothing") }
                }
                if !wrong.isEmpty { failed = true }
                print(wrong.isEmpty ? "PASS Ten messages at ten typing speeds" : "FAILED Ten messages at ten typing speeds: \(wrong)")
                print(failed ? "FAILED" : "ALL PASSED")
                leave(failed ? 1 : 0)
            }
            await type("I wnat ot build a desktop app that fixes my tpyos while I keep going ")
            await pause(1700)
            expect("I want to build a desktop app that fixes my typos while I keep going ", "Typos at the start of a long sentence")
            await type("wiht more ")
            await pause(1500)
            expect("I want to build a desktop app that fixes my typos while I keep going with more ", "One more word")
            key(kVK_ANSI_Z, "z", .maskAlternate)
            await pause(700)
            expect("I want to build a desktop app that fixes my typos while I keep going wiht more ", "Option+Z")
            await clear()
            await type("teh first line has a typo\nand this secnod line has one too\nthen it is oging on")
            await pause(1700)
            expect("the first line has a typo\nand this second line has one too\nthen it is going on", "Three lines")
            await clear()
            await type("asdf qwer this si really fast tpying of a sentence taht has lots of misatkes in it ", gap: 34)
            await pause(1700)
            expect("asdf qwer this is really fast typing of a sentence that has lots of mistakes in it ", "Very fast typing")
            await clear()
            await type("hola, no peudo ir mañana a la oficina porque tengo una reunion con la señora del banco ")
            await pause(1700)
            expect("hola, no puedo ir mañana a la oficina porque tengo una reunión con la señora del banco ", "Spanish with accents")
            await clear()
            await type("no se que decir. el publico el articulo anoche y para mi esta muy bien ")
            await pause(1700)
            expect("no sé qué decir. él publicó el artículo anoche y para mí está muy bien ", "The sentence decides the accents")
            if chat {
                await clear()
                await type("send this quikcly")
                key(kVK_Return)
                await pause(900)
                expect("", "Return still sends")
            }
            await clear()
            if chrome {
                key(kVK_Tab)
                await pause(300)
                await type("I was talkinga bout teh new plan with him and it feelsl ike a good idea ")
                await pause(1700)
                expect("I was talking about the new plan with him and it feels like a good idea ", "A rich text box in Chrome")
            }
            if !other {
                // A letter once reached the app during an edit and ended up in
                // the wrong place, about once in 40 edits.
                var wrong: [String] = []
                for round in 0..<12 {
                    await clear()
                    await pause(900) // The app sees the empty box and starts over
                    await type("teh dog wnats to play wiht the big cat adn then he gose home agian to slepe ", gap: 38 + round * 8)
                    await pause(1300)
                    if text() != "the dog wants to play with the big cat and then he goes home again to sleep " { wrong.append(text()) }
                }
                if !wrong.isEmpty { failed = true }
                print(wrong.isEmpty ? "PASS Twelve sentences at twelve speeds" : "FAILED \(wrong.count) of twelve sentences: \(wrong)")
            }
            print(failed ? "FAILED" : "ALL PASSED")
            leave(failed ? 1 : 0)
        }
        app.run()
    }
}
