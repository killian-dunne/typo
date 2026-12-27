import Foundation

/// The name and the bundle ID come from Info.plist and nowhere else.
enum Product {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Typo"
    static let id = Bundle.main.bundleIdentifier ?? "typing.tests"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let page = (Bundle.main.object(forInfoDictionaryKey: "ProductPage") as? String).flatMap(URL.init)
    /// Holds the language model.
    static let folder = URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
}
