import UIKit

// A chat box made with Apple's iPad toolkit, like WhatsApp for Mac. Return
// sends. The app writes every sent message to the file in TOUCH_LOG.
final class Box: UITextView {
    override var keyCommands: [UIKeyCommand]? {
        let send = UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(sendMessage))
        send.wantsPriorityOverSystemBehavior = true
        return [send]
    }
    @objc func sendMessage() {
        guard !text.isEmpty else { return }
        let line = Data((text + "\n").utf8)
        if let path = ProcessInfo.processInfo.environment["TOUCH_LOG"], let file = FileHandle(forWritingAtPath: path) {
            file.seekToEndOfFile()
            file.write(line)
            try? file.close()
        }
        text = ""
    }
}

final class Scene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        scene.title = "Typing test. This window closes by itself."
        scene.sizeRestrictions?.minimumSize = CGSize(width: 520, height: 220)
        scene.sizeRestrictions?.maximumSize = CGSize(width: 520, height: 220)
        let window = UIWindow(windowScene: scene), page = UIViewController(), box = Box()
        box.font = .systemFont(ofSize: 17)
        box.autocorrectionType = .no
        box.spellCheckingType = .no
        box.smartQuotesType = .no
        page.view = box
        window.rootViewController = page
        window.makeKeyAndVisible()
        self.window = window
        DispatchQueue.main.async { box.becomeFirstResponder() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { exit(0) }
    }
}

final class Delegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = Scene.self
        return configuration
    }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(Delegate.self))
