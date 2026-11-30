import Foundation

/// The sounds, grouped as the settings sheet turns them on and off.
enum SoundGroup: String, CaseIterable, Sendable {
    /// Hits, sets and the perfect ding.
    case ball
    /// The referee's whistle.
    case whistle
    /// Sneaker squeaks.
    case squeaks
    /// The crowd's swells and its hum between rallies.
    case crowd
    /// The ball into the net and off the floor.
    case netFloor
    /// The players' and referees' babble when a call is argued.
    case argument

    /// Where it's stored (`@AppStorage`), on by default.
    var key: String { "sound.\(rawValue)" }

    var title: String {
        switch self {
        case .ball: "Ball hits"
        case .whistle: "Referee whistle"
        case .squeaks: "Sneaker squeaks"
        case .crowd: "Crowd"
        case .netFloor: "Net and floor"
        case .argument: "Ref argument voices"
        }
    }
}

/// The player's sound and haptics preferences: local to this phone, read live, so a change takes
/// effect at once, mid-match included.
enum FeelSettings {
    static let hapticsKey = "feel.haptics"
    /// The master volume, 0...1.
    static let volumeKey = "sound.volume"
    /// The left half of the screen is the power thumb.
    static let swapThumbsKey = "controls.swapThumbs"

    static func isOn(_ group: SoundGroup, in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: group.key) as? Bool ?? true
    }

    static func enabled(in defaults: UserDefaults = .standard) -> Set<SoundGroup> {
        Set(SoundGroup.allCases.filter { isOn($0, in: defaults) })
    }

    static func hapticsOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: hapticsKey) as? Bool ?? true
    }

    static func swapThumbs(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: swapThumbsKey)
    }

    static func volume(in defaults: UserDefaults = .standard) -> Float {
        let v = defaults.object(forKey: volumeKey) as? Double ?? 1
        return v.isFinite ? Float(min(max(v, 0), 1)) : 1
    }
}
