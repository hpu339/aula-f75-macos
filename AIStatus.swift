import Foundation

enum AIStatus: String, CaseIterable {
    case idle = "Idle"
    case working = "Working"
    case approval = "Approval"
    case completed = "Completed"
    case error = "Error"
    case interrupted = "Interrupted"

    var displayName: String { L10n.text(rawValue) }

    var colour: RGB {
        switch self {
        case .idle: return .black
        case .working: return RGB(r: 0, g: 0.18, b: 1)
        case .approval: return RGB(r: 1, g: 0.85, b: 0)
        case .completed: return RGB(r: 0, g: 1, b: 0)
        case .error: return RGB(r: 1, g: 0, b: 0)
        case .interrupted: return RGB(r: 1, g: 0.28, b: 0)
        }
    }
}
