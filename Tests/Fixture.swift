import AppKit

// Isolated window for the cross-process Accessibility checks. Never becomes key.
final class TerminalView: NSTextView {
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 { deleteBackward(nil) }
        else if let s = event.characters { insertText(s, replacementRange: selectedRange()) }
    }
}

final class FixtureApp: NSApplication {
    var terminal: NSTextView?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let terminal {
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) == 0x5459504F464958 else { return }
            terminal.keyDown(with: event)
        } else { super.sendEvent(event) }
    }
}

let app = FixtureApp.shared as! FixtureApp
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 430, height: 320),
                      styleMask: [.borderless], backing: .buffered, defer: false)
window.alphaValue = 0
let text = NSTextView(frame: NSRect(x: 0, y: 170, width: 400, height: 100))
text.string = "Today 😊 I wnat ot build a desktop app "
text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
text.isAutomaticSpellingCorrectionEnabled = false
window.contentView?.addSubview(text)
let password = NSSecureTextField(frame: NSRect(x: 0, y: 100, width: 400, height: 25))
window.contentView?.addSubview(password)
let terminal = TerminalView(frame: NSRect(x: 0, y: 10, width: 400, height: 60))
terminal.isAutomaticSpellingCorrectionEnabled = false
terminal.isAutomaticTextReplacementEnabled = false
terminal.string = "please fix teh speling "
terminal.setSelectedRange(NSRange(location: terminal.string.utf16.count, length: 0))
let short = NSTextView(frame: NSRect(x: 0, y: 80, width: 400, height: 18))
short.string = "it shoudl"
short.setSelectedRange(NSRange(location: short.string.utf16.count, length: 0))
window.contentView?.addSubview(short)
app.terminal = terminal
window.contentView?.addSubview(terminal)
let chat = NSTextView(frame: NSRect(x: 0, y: 275, width: 420, height: 45))
chat.string = "who's comin to the lake wit me on sunday\n\ntest test"
chat.setSelectedRange(NSRange(location: chat.string.utf16.count, length: 0))
chat.isAutomaticSpellingCorrectionEnabled = false
window.contentView?.addSubview(chat)
window.orderBack(nil)
window.makeFirstResponder(text)
Timer.scheduledTimer(withTimeInterval: 90, repeats: false) { _ in app.terminate(nil) }
app.run()
