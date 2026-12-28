import AppKit

/// Removes everything the app put on this Mac.
@MainActor
enum Uninstall {
    static func ask() {
        let alert = Theme.alert()
        alert.messageText = "Uninstall \(Product.name)?"
        alert.informativeText = "This deletes the language model and your settings, removes the app from Accessibility and Login Items, and moves \(Product.name) to the Trash."
        alert.addButton(withTitle: "Uninstall").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        run()
    }

    static func run() -> Never {
        let files = FileManager.default, library = URL.libraryDirectory
        Background.remove()
        try? files.removeItem(at: Product.folder)
        for path in ["Caches/\(Product.id)", "HTTPStorages/\(Product.id)",
                     "Saved Application State/\(Product.id).savedState"] {
            try? files.removeItem(at: library.appending(path: path))
        }
        // Accessibility and Screen Recording. macOS allows an app's owner to
        // reset both.
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = ["reset", "All", Product.id]
        reset.standardOutput = FileHandle.nullDevice
        reset.standardError = FileHandle.nullDevice
        if (try? reset.run()) != nil { reset.waitUntilExit() }
        do { try files.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil) } catch {
            let alert = Theme.alert()
            alert.messageText = "One step is left"
            alert.informativeText = "macOS didn’t let \(Product.name) move itself to the Trash. Drag the app from Applications to the Trash."
            alert.runModal()
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
        // The settings go last, because the running app keeps saving them. A
        // normal quit would save them again too.
        UserDefaults.standard.removePersistentDomain(forName: Product.id)
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        try? files.removeItem(at: library.appending(path: "Preferences/\(Product.id).plist"))
        exit(0)
    }
}
