import ActivityKit

/// Keep only the display maneuver here. Activity content can appear on a locked device.
struct NavigationActivityAttributes: ActivityAttributes {
    enum Maneuver: String, Codable, Hashable {
        case straight, left, right, arrive, complex
    }

    enum Mode: String, Codable, Hashable {
        case waiting, guiding, paused
    }

    struct ContentState: Codable, Hashable {
        var mode: Mode
        var maneuver: Maneuver? = nil
        var meters: Int? = nil

        static let waiting = Self(mode: .waiting)
        static let paused = Self(mode: .paused)
    }

    let simulated: Bool
}
