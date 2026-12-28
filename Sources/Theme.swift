import AppKit
import SwiftUI

enum Theme {
    static let cream = NSColor(srgbRed: 1, green: 243/255, blue: 230/255, alpha: 1)
    static let ink = NSColor(srgbRed: 29/255, green: 29/255, blue: 31/255, alpha: 1)
    static let paper = NSColor(srgbRed: 1, green: 251/255, blue: 246/255, alpha: 1)
    static let red = NSColor(srgbRed: 224/255, green: 64/255, blue: 47/255, alpha: 1)
    // Darken the underline color for text and controls with white labels.
    static let accent = Color(red: 0.70, green: 0.19, blue: 0.12)
    static let secondary = Color(red: 0.38, green: 0.35, blue: 0.33)

    @MainActor static func alert() -> NSAlert {
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.window.appearance = NSAppearance(named: .aqua)
        alert.window.backgroundColor = cream
        return alert
    }
}

extension View {
    func typoSurface() -> some View {
        foregroundStyle(Color(nsColor: Theme.ink))
            .tint(Theme.accent)
            .background(Color(nsColor: Theme.cream).ignoresSafeArea())
            .environment(\.colorScheme, .light)
    }
}
