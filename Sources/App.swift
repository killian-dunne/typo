import AppKit
import ApplicationServices
import SwiftUI

@main
@MainActor
final class App: NSObject, NSApplicationDelegate {
    private let state = Status()
    private let analytics = Analytics()
    private let feedback = Feedback()
    private let popover = NSPopover()
    private lazy var menuMark: NSImage = {
        let image = NSImage(contentsOf: Bundle.main.url(forResource: "Menu", withExtension: "svg")!)!
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()
    private var item: NSStatusItem!
    private var shortcuts: Shortcuts?
    private var timer: Timer?
    private var modelProblem: String?
    private var isLoaded = false
    private var welcome: NSWindow?
    private lazy var download = Download { [weak self] in self?.load() }
    private lazy var engine = Engine { [weak self] message in
        self?.state.detail = message
        self?.state.lastCheck = Date()
    }

    static func main() {
        let app = NSApplication.shared
        if Background.isMisplaced {
            app.setActivationPolicy(.regular)
            let alert = Theme.alert()
            alert.messageText = "Move \(Product.name) to Applications first"
            alert.informativeText = "Drag \(Product.name) into the Applications folder, then open it from there."
            app.activate(ignoringOtherApps: true)
            alert.runModal()
            exit(0)
        }
        guard Background.begin() else { exit(0) }
        if Background.isStuck {
            app.setActivationPolicy(.regular)
            let alert = Theme.alert()
            alert.messageText = "\(Product.name) keeps closing"
            alert.informativeText = "The app stopped four times in two minutes. Please report the problem with your Mac’s model and macOS version."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Try again")
            if Product.page != nil { alert.addButton(withTitle: "Report the problem") }
            app.activate(ignoringOtherApps: true)
            let answer = alert.runModal()
            if answer == .alertThirdButtonReturn, let page = Product.page { NSWorkspace.shared.open(page.appending(path: "issues")) }
            if answer != .alertSecondButtonReturn { Background.ended(); exit(0) }
        }
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["enabled": true, "ocrEnabled": false])
        state.enabled = UserDefaults.standard.bool(forKey: "enabled")
        state.ocrEnabled = UserDefaults.standard.bool(forKey: "ocrEnabled")
        if let value = UserDefaults.standard.string(forKey: "timing"), let timing = CorrectionTiming(rawValue: value) {
            state.timing = timing
        }
        engine.timing = state.timing
        engine.pageStatus = { [weak self] status in self?.state.pageStatus = status }
        state.launchAtLogin = Background.openAtLogin
        state.loginProblem = Background.problem
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(menu)
        popover.appearance = NSAppearance(named: .aqua)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: Panel(state: state,
            toggle: { [weak self] in self?.toggle() },
            grant: { [weak self] in self?.openSettings() },
            setTiming: { [weak self] in self?.setTiming($0) },
            setOCR: { [weak self] in self?.setOCR($0) },
            screenSettings: { [weak self] in self?.openScreenSettings() },
            login: { [weak self] value in self?.setLogin(value) },
            setUp: { [weak self] in self?.showWelcome() },
            uninstall: { [weak self] in self?.popover.performClose(nil); self?.engine.stop(); Uninstall.ask(); self?.refresh() },
            quit: { NSApp.terminate(nil) }))
        shortcuts = Shortcuts { [weak self] id in
            guard let self else { return }
            switch id {
            case Shortcuts.toggle: toggle()
            case Shortcuts.undo: undo()
            case Shortcuts.sentence:
                guard state.running else { feedback.show(state.title, icon: "pause.circle"); return }
                feedback.show("Checking your text", icon: "text.magnifyingglass")
                engine.checkSentence { [weak self] message in
                    self?.feedback.show(message, icon: "textformat.abc")
                }
            default: break
            }
        }
        state.shortcutProblem = shortcuts?.register()
        if download.state == .done { load() }
        refresh()
        requestScreenAccessIfNeeded()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if download.state != .done || !state.authorized { showWelcome() }
        // Puts the app in the Accessibility list, so the switch is there.
        if download.state == .done, !state.authorized { askForAccess() }
    }

    private func load() {
        state.loading = true
        Task {
            do {
                try await Gemma.shared.load()
                isLoaded = true
                modelProblem = nil
            } catch {
                modelProblem = "\(Product.name) couldn’t start the language model. Quit and open the app again."
            }
            state.loading = false
            refresh()
        }
        refresh()
    }

    /// The app has no Dock icon in daily use. During setup the icon makes the
    /// window easy to find again.
    private func showWelcome() {
        popover.performClose(nil)
        if welcome == nil {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = Product.name
            window.appearance = NSAppearance(named: .aqua)
            window.backgroundColor = Theme.cream
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: Welcome(state: state, download: download,
                grant: { [weak self] in self?.askForAccess() }, close: { [weak self] in self?.welcome?.close() }))
            window.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.welcome = nil
                    self?.state.setupCounts = UserDefaults.standard.bool(forKey: "shareCounts")
                    NSApp.setActivationPolicy(.accessory)
                    if self?.state.running == true { self?.feedback.show("\(Product.name) is up here", icon: "arrow.up", top: true) }
                }
            }
            welcome = window
        }
        if NSApp.mainMenu == nil { NSApp.mainMenu = Self.menu() }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        welcome?.makeKeyAndOrderFront(nil)
        welcome?.orderFrontRegardless()
    }

    /// Copy, paste, close and quit for the setup window.
    private static func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        add(Product.name, [("Close", #selector(NSWindow.performClose), "w"), ("Quit \(Product.name)", #selector(NSApplication.terminate), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut), "x"),
                     ("Copy", #selector(NSText.copy), "c"), ("Paste", #selector(NSText.paste), "v"), ("Select All", #selector(NSText.selectAll), "a")])
        return bar
    }

    /// The first request puts the app in the Accessibility list and shows
    /// macOS's own message. Later requests open the list.
    private var asked = false
    private func askForAccess() {
        guard asked else {
            asked = true
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
            return
        }
        openSettings()
    }

    private func refresh() {
        let granted = AXIsProcessTrusted()
        if granted != state.authorized {
            state.authorized = granted
            // The person is in System Settings. The next step is here.
            if granted, welcome != nil { showWelcome() }
        }
        let screenAccess = state.ocrEnabled && CGPreflightScreenCaptureAccess()
        if screenAccess != state.screenAccess {
            state.screenAccess = screenAccess
            state.pageStatus = nil
        }
        engine.useOCR = screenAccess
        if UserDefaults.standard.object(forKey: "ocrReady") as? Bool != screenAccess {
            UserDefaults.standard.set(screenAccess, forKey: "ocrReady")
        }
        let hasModel = isLoaded || download.state == .done
        if hasModel != state.hasModel { state.hasModel = hasModel }
        let issue = state.enabled ? modelProblem : nil
        if issue != state.modelProblem { state.modelProblem = issue }
        let ready = state.enabled && state.authorized && isLoaded
        if ready && !engine.listening {
            engine.start()
        } else if !ready && engine.listening { engine.stop() }
        if state.running != engine.listening { state.running = engine.listening }
        analytics.reportIfDue(running: state.running)
        let label = Product.name + " · " + state.title
        if item.button?.toolTip != label {
            let symbol = state.enabled ? "exclamationmark.triangle" : "pause.circle"
            item.button?.image = state.running ? menuMark : NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.button?.toolTip = label
            item.button?.setAccessibilityLabel(label)
            UserDefaults.standard.set(state.title, forKey: "lastStatus")
            UserDefaults.standard.set(state.shortcutProblem == nil, forKey: "shortcutsReady")
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if welcome != nil || !state.hasModel || !state.authorized { showWelcome() } else if !popover.isShown { menu() }
        return true
    }

    @objc private func menu() {
        if popover.isShown { popover.performClose(nil); return }
        guard let button = item.button else { return }
        refresh()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private func toggle() {
        state.enabled.toggle()
        UserDefaults.standard.set(state.enabled, forKey: "enabled")
        state.lastCheck = nil
        state.detail = "Ready for your next sentence."
        refresh()
        requestScreenAccessIfNeeded()
        if !popover.isShown {
            feedback.show(state.running ? "\(Product.name) on" : state.enabled ? state.title : "\(Product.name) off",
                icon: state.running ? "checkmark.circle.fill" : state.enabled ? "exclamationmark.triangle" : "pause.circle")
        }
    }

    private func undo() {
        guard state.running else { feedback.show(state.title, icon: "pause.circle"); return }
        engine.undoLast { [weak self] changed in
            self?.feedback.show(changed ? "Undid the last fix" : "No recent fix here", icon: "arrow.uturn.backward")
        }
    }

    private func setTiming(_ value: CorrectionTiming) {
        engine.timing = value
        state.timing = value
        UserDefaults.standard.set(value.rawValue, forKey: "timing")
    }

    private func setOCR(_ enabled: Bool) {
        state.ocrEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "ocrEnabled")
        refresh()
        requestScreenAccessIfNeeded()
    }

    private func requestScreenAccessIfNeeded() {
        guard state.enabled, state.authorized, state.ocrEnabled, !state.screenAccess,
              !UserDefaults.standard.bool(forKey: "requestedScreenAccess") else { return }
        UserDefaults.standard.set(true, forKey: "requestedScreenAccess")
        _ = CGRequestScreenCaptureAccess()
        refresh()
    }

    private func openScreenSettings() {
        popover.performClose(nil)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func setLogin(_ enabled: Bool) {
        Background.setOpenAtLogin(enabled)
        state.loginProblem = Background.problem
        state.launchAtLogin = Background.openAtLogin
    }

    private func openSettings() {
        popover.performClose(nil)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        download.stop()
        Background.ended()
        engine.stop()
        timer?.invalidate()
        shortcuts = nil
    }
}
