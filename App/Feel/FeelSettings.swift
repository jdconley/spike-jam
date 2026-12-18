import Foundation
import SpikeCore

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
    /// A big play's whoosh and thump, and its effect's own sounds.
    case bigPlays
    /// The story's music.
    case music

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
        case .bigPlays: "Big plays"
        case .music: "Music"
        }
    }
}

/// The player's sound, haptics and controls preferences: local to this phone, read live, so a change
/// takes effect at once, mid-match included.
enum FeelSettings {
    static let hapticsKey = "feel.haptics"
    /// The master volume, 0...1.
    static let volumeKey = "sound.volume"
    /// The left half of the screen is the power thumb.
    static let swapThumbsKey = "controls.swapThumbs"

    /// Which big plays slow the match (`BigPlayMode`), for this phone's solo matches and the ones it hosts.
    static let bigPlaysKey = "match.bigPlays"

    static func bigPlays(in defaults: UserDefaults = .standard) -> BigPlayMode {
        defaults.string(forKey: bigPlaysKey).flatMap(BigPlayMode.init(rawValue:)) ?? .all
    }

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

    /// How often this phone's player has made a touch well with the thumbs (its corner hints stop
    /// after a few).
    static func goodUses(_ kind: TouchKind, in defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: goodUsesKey(kind))
    }

    static func countGoodUse(_ kind: TouchKind, in defaults: UserDefaults = .standard) {
        defaults.set(goodUses(kind, in: defaults) + 1, forKey: goodUsesKey(kind))
    }

    static func resetHints(in defaults: UserDefaults = .standard) {
        for kind in [TouchKind.serve, .receive, .dig, .set, .attack, .block] {
            defaults.removeObject(forKey: goodUsesKey(kind))
        }
    }

    private static func goodUsesKey(_ kind: TouchKind) -> String { "hints.\(kind.rawValue)" }

    static func volume(in defaults: UserDefaults = .standard) -> Float {
        let v = defaults.object(forKey: volumeKey) as? Double ?? 1
        return v.isFinite ? Float(min(max(v, 0), 1)) : 1
    }

    /// The volume to play at: the saved one, but nothing in a test, a simulator or a demo or art
    /// launch (`-demo`, `-cam`) without `-sound`.
    static func effectiveVolume(saved: Float, arguments: [String], simulator: Bool, testing: Bool) -> Float {
        let quiet = simulator || testing || arguments.contains("-demo") || arguments.contains("-cam")
        return quiet && !arguments.contains("-sound") ? 0 : saved
    }

    /// The volume to play at in this run.
    static func effectiveVolume(in defaults: UserDefaults = .standard) -> Float {
        effectiveVolume(saved: volume(in: defaults), arguments: ProcessInfo.processInfo.arguments, simulator: isSimulator,
                        testing: isTesting)
    }

    private static var isSimulator: Bool {
        #if targetEnvironment(simulator)
            true
        #else
            false
        #endif
    }

    /// Hosting tests: XCTest is loaded into the app.
    private static let isTesting = NSClassFromString("XCTestCase") != nil
}
