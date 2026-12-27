import Foundation

enum CorrectionTiming: String, CaseIterable {
    case smart, standard, longer, manual

    var title: String {
        switch self {
        case .smart: return "While I type"
        case .standard: return "After 1.5 seconds"
        case .longer: return "After 3 seconds"
        case .manual: return "Only with ⌥S"
        }
    }

    /// The wait before the last words settle. nil turns automatic checks off.
    var pause: Double? {
        switch self {
        case .smart: return 1
        case .standard: return 1.5
        case .longer: return 3
        case .manual: return nil
        }
    }
}
