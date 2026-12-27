import AppKit
import ServiceManagement

/// Keeps the app running. An app opened from a terminal or a coding agent
/// inherits that program's session and can be closed along with it. The app
/// asks macOS to start it instead, and macOS restarts it after a crash.
@MainActor
enum Background {
    /// SMAppService ties a copy without a developer certificate to one build
    /// and refuses to start the next one. build.sh keeps the agent out of the
    /// usual folder then, and the app writes a plain launch agent instead.
    private static let localTemplate = Bundle.main.url(forResource: "agent", withExtension: "plist")
    private static let label = Product.id + (localTemplate == nil ? ".agent" : ".local")
    private static let service = SMAppService.agent(plistName: label + ".plist")
    private static let localAgent = URL.libraryDirectory.appending(path: "LaunchAgents/\(Product.id).local.plist")
    private static let settings = UserDefaults.standard
    private static var signals: DispatchSourceSignal?

    static var openAtLogin: Bool { settings.object(forKey: "openAtLogin") as? Bool ?? true }
    static var problem: String? {
        localTemplate == nil && service.status == .requiresApproval ? "Allow \(Product.name) in Login Items in System Settings, so macOS can keep it running." : nil
    }

    /// Whether this process should go on. It ends when macOS starts another
    /// copy, or when macOS opens the app at login against the setting.
    static func begin() -> Bool {
        if ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label {
            let wanted = openAtLogin || settings.bool(forKey: "startRequested") || settings.bool(forKey: "running")
            settings.removeObject(forKey: "startRequested")
            guard wanted else { return false }
        } else if Bundle.main.bundlePath.contains("/Applications/") {
            settings.set(true, forKey: "startRequested")
            if handOver() { return false }
            settings.removeObject(forKey: "startRequested")
        }
        countRestart()
        settings.set(true, forKey: "running")
        // A polite request to stop is a normal quit. Anything harsher is not.
        signal(SIGTERM, SIG_IGN)
        signals = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        signals?.setEventHandler { NSApp.terminate(nil) }
        signals?.resume()
        return true
    }

    /// Whether the app sits in the disk image or in a folder where macOS runs
    /// a temporary copy. Permissions given there get lost.
    static var isMisplaced: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    /// macOS restarts the app after every crash. A Mac that cannot run the
    /// model would loop forever, so the fourth crash in two minutes asks first.
    private(set) static var isStuck = false
    private static func countRestart() {
        let now = Date().timeIntervalSince1970
        var recent = (settings.array(forKey: "restarts") as? [Double] ?? []).filter { now - $0 < 120 }
        if settings.bool(forKey: "running") { recent.append(now) }
        isStuck = recent.count > 3
        settings.set(isStuck ? [] : recent, forKey: "restarts")
    }

    /// macOS asks a running copy to quit, then forgets the registration a
    /// moment later. A new registration has to wait.
    static func remove() {
        try? FileManager.default.removeItem(at: localAgent)
        guard localTemplate == nil, (try? service.unregister()) != nil else { return }
        usleep(1_500_000)
    }

    static func ended() { settings.set(false, forKey: "running") }

    static func setOpenAtLogin(_ enabled: Bool) {
        settings.set(enabled, forKey: "openAtLogin")
        if enabled, localTemplate == nil, service.status != .enabled { try? service.register() }
    }

    private static func handOver() -> Bool {
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
        launchctl("bootout", "gui/\(getuid())/\(Product.id).local")
        if let localTemplate { return registerLocal(localTemplate) && start() }
        try? FileManager.default.removeItem(at: localAgent)
        guard register() else { return false }
        if start() { return true }
        remove()
        return register() && start()
    }

    private static func registerLocal(_ template: URL) -> Bool {
        guard let agent = NSMutableDictionary(contentsOf: template), let program = Bundle.main.executablePath else { return false }
        agent["BundleProgram"] = nil
        agent["ProgramArguments"] = [program]
        agent["Label"] = label
        try? FileManager.default.createDirectory(at: localAgent.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? agent.write(to: localAgent)) != nil else { return false }
        for _ in 0..<15 {
            if launchctl("bootstrap", "gui/\(getuid())", localAgent.path) { return true }
            usleep(200_000)
        }
        return false
    }

    /// macOS needs a moment after an old registration goes away.
    private static func register() -> Bool {
        for _ in 0..<15 {
            if service.status != .enabled { try? service.register() }
            if service.status == .enabled { return true }
            if service.status == .requiresApproval { return false }
            usleep(200_000)
        }
        return false
    }

    private static func start() -> Bool {
        guard launchctl("kickstart", "gui/\(getuid())/\(label)") else { return false }
        // The new copy clears the request when it runs.
        for _ in 0..<25 {
            CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
            if CFPreferencesCopyAppValue("startRequested" as CFString, kCFPreferencesCurrentApplication) == nil { return true }
            usleep(200_000)
        }
        return false
    }

    @discardableResult
    private static func launchctl(_ arguments: String...) -> Bool {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        tool.arguments = arguments
        tool.standardOutput = FileHandle.nullDevice
        tool.standardError = FileHandle.nullDevice
        guard (try? tool.run()) != nil else { return false }
        tool.waitUntilExit()
        return tool.terminationStatus == 0
    }
}
