import AppKit
import Carbon.HIToolbox

// Presses unused function keys and checks that held keys arrive once, in
// order, after the hold ends, and that every press gets its release. Safe to run while other apps are open.
enum Field { static let marker: Int64 = 0x5459504F464958 }

@main
struct HoldTests {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        var seen: [Int] = [], order: [String] = []
        let names = [kVK_F17: "17", kVK_F18: "18", kVK_F19: "19"]
        NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
            guard let name = names[Int(event.keyCode)] else { return }
            order.append((event.type == .keyDown ? "down " : "up ") + name)
            if event.type == .keyDown { seen.append(Int(event.keyCode)) }
        }
        let hold = KeyHold()
        func send(_ code: Int, _ down: Bool, again: Bool = false) {
            guard hardware_key(Int32(code), down, again) else { print("FAILED No access to the keyboard system"); exit(2) }
        }
        func press(_ codes: Int...) { for code in codes { send(code, true); send(code, false) } }
        var failed = false
        func check(_ ok: Bool, _ label: String) {
            print(ok ? "PASS" : "FAILED", label, ok ? "" : "\(order)")
            if !ok { failed = true }
            seen = []; order = []
        }
        Task { @MainActor in
            func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
            check(hold.start(), "macOS allows the key hold")
            await pause(200)
            press(kVK_F19); await pause(120)
            check(seen == [kVK_F19], "Keys pass while nothing is edited")
            hold.begin()
            press(kVK_F18, kVK_F19, kVK_F17); await pause(120)
            check(seen.isEmpty, "Keys wait during an edit")
            hold.end(); await pause(150)
            check(order == ["down 18", "up 18", "down 19", "up 19", "down 17", "up 17"], "Waiting keys arrive once and in order")
            hold.begin()
            send(kVK_F18, true); await pause(40)
            hold.end(); await pause(60)
            send(kVK_F18, false); await pause(120)
            check(order == ["down 18", "up 18"], "A key pressed during an edit and released after it")
            send(kVK_F18, true); await pause(30)
            hold.begin(); await pause(20)
            send(kVK_F18, false); await pause(60)
            check(order == ["down 18", "up 18"], "A key pressed before an edit and released during it")
            hold.end(); await pause(120)
            check(order.isEmpty && hold.isClear, "No second release after the edit")
            send(kVK_F18, true); await pause(30)
            hold.begin(); await pause(10)
            check(!hold.isClear, "The hold knows a key is down")
            send(kVK_F19, true); await pause(20); send(kVK_F18, false); await pause(30)
            check(hold.isClear, "The hold knows when the key is up")
            hold.end(); await pause(40); check(!hold.isClear, "A passed-on key counts as down")
            hold.begin(); await pause(10); send(kVK_F19, false); await pause(40)
            check(hold.isClear && order == ["up 19"], "A passed-on key releases during the next edit")
            hold.end(); await pause(60); check(order.isEmpty, "Nothing left over")
            send(kVK_F18, true); await pause(20)
            hold.begin(); send(kVK_F19, true); send(kVK_F18, false); await pause(30)
            hold.end(); await pause(30); send(kVK_F19, false); await pause(120)
            check(order.sorted() == ["down 18", "down 19", "up 18", "up 19"] && order.last == "up 19", "Fast typing with overlapping keys")
            hold.begin(); send(kVK_F18, true); await pause(30)
            hold.end(); await pause(40)
            send(kVK_F18, true, again: true); await pause(20); send(kVK_F18, true, again: true); await pause(20)
            send(kVK_F18, false); await pause(120)
            check(order == ["down 18", "down 18", "down 18", "up 18"], "A key that stays down and repeats")
            for _ in 0..<40 {
                hold.begin(); send(kVK_F18, true); hold.end(); send(kVK_F18, false)
                await pause(6)
                hold.begin(); send(kVK_F19, true); await pause(3); hold.end(); send(kVK_F19, false)
                await pause(6)
            }
            await pause(300)
            check(order.filter { $0.hasPrefix("down") }.count == 80 && order.filter { $0.hasPrefix("up") }.count == 80
                && zip(order, order.dropFirst()).enumerated().allSatisfy { $0.offset % 2 == 1 || $0.element.0.dropFirst(5) == $0.element.1.dropFirst(3) },
                "80 presses at the edge of an edit each get a release")
            hold.begin(); send(kVK_F18, true); await pause(20); hold.end(); await pause(40)
            hold.stop(); await pause(60)
            check(order == ["down 18", "up 18"], "Quitting releases a key that is still down")
            send(kVK_F18, false); await pause(40)
            check(hold.start(), "The hold starts again"); await pause(200)
            hold.begin(limit: 0.3)
            press(kVK_F18); await pause(450)
            check(!hold.isHolding && order == ["down 18", "up 18"], "A stuck edit releases the keys")
            hold.stop()
            exit(failed ? 1 : 0)
        }
        app.run()
    }
}
