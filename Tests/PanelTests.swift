import SwiftUI
import AppKit

/// Draws the menu bar panel and the setup window to PNG files under .build.
@main
struct PanelTests {
    @MainActor static func main() {
        let _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.applicationIconImage = NSImage(contentsOfFile: ".build/AppIcon.iconset/icon_256x256.png")!
        func panel(_ state: Status) -> some View {
            Panel(state: state, toggle: {}, grant: {}, setTiming: {_ in}, setOCR: {_ in}, screenSettings: {}, login: {_ in},
                  setUp: {}, uninstall: {}, quit: {})
        }
        let state = Status()
        state.running = true
        state.authorized = true
        state.lastCheck = Date()
        state.detail = "Fixed 1 word. ⌥Z undoes."
        draw(panel(state), "Panel-ready")
        state.running = false
        state.authorized = false
        draw(panel(state), "Panel-access")
        state.hasModel = false
        draw(panel(state), "Panel-setup")

        let folder = FileManager.default.temporaryDirectory.appending(path: "panel-tests-\(getpid())")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = ModelFile(source: URL(string: "http://localhost/model.gguf")!, size: 3_349_516_256, digest: "", folder: folder)
        func welcome(_ download: Download) -> some View { Welcome(state: state, download: download, grant: {}, close: {}) }
        draw(welcome(Download(file)), "Setup-start")
        let halted = Download(file)
        halted.start()
        draw(welcome(halted), "Setup-offline", wait: 1)
        halted.stop()
        // An empty file with the right length takes no disk space.
        FileManager.default.createFile(atPath: file.place.path, contents: nil)
        truncate(file.place.path, off_t(file.size))
        state.authorized = true
        state.running = true
        state.setupCounts = true
        draw(welcome(Download(file)), "Setup-ready")
    }

    @MainActor static func draw(_ view: some View, _ name: String, wait: Double = 0.1) {
        let hosted = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosted.fittingSize),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.contentView = hosted
        window.orderBack(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: wait))
        window.setContentSize(hosted.fittingSize)
        hosted.layoutSubtreeIfNeeded()
        let bitmap = hosted.bitmapImageRepForCachingDisplay(in: hosted.bounds)!
        hosted.cacheDisplay(in: hosted.bounds, to: bitmap)
        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/\(name).png"))
    }
}
