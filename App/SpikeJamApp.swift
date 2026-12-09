import SpikeCore
import SwiftUI

/// Spike Jam: an arcade volleyball game on SpikeCore (the rules) and SpikeArt (the look).
@main
struct SpikeJamApp: App {
    let options = LaunchOptions(arguments: ProcessInfo.processInfo.arguments)

    var body: some SwiftUI.Scene {
        WindowGroup {
            RootView(launch: options)
                .statusBarHidden()
        }
    }
}

/// What the launch arguments ask for. `-demo autoplay` opens straight into an all-bot match,
/// `-demo solo` straight into a solo match with the default picks, skipping the start screen, and
/// `-demo assist` into a solo match robot thumbs play through the touch path.
///
/// For two-phone checks on simulators: `-together host` or `-together join` opens "Play together"
/// on that tab; with `-auto` the host opens the room and starts a few seconds after a guest is in,
/// and the guest joins the first host it finds; `-robot` lets robot thumbs play this phone's
/// touches in the match. `-port <n>` makes the host listen on port n, and a guest that found a
/// host with Bonjour connect to 127.0.0.1 on port n instead: two simulators on one Mac whose
/// firewall turns away UDP to the Mac's own network address.
///
/// For art screenshots, `-cam px,py,pz,tx,ty,tz,fov` pins the match camera at (px, py, pz) looking at
/// (tx, ty, tz) with a vertical field of view of `fov` degrees, and `-seed <n>` starts `-demo autoplay`
/// from match seed n.
///
/// `-bigplay <kind> [effect]`, with `-demo assist`, plays a big play of that kind (`BigPlay.Kind`) with that
/// effect (`EffectID`); `-hold <0...1>` stops the match that far through the effect, for a screenshot, and
/// `-loop` plays it again and again, for a recording.
///
/// A simulator, a test run and a `-demo` or `-cam` launch are silent unless `-sound` is given
/// (`FeelSettings.effectiveVolume`).
struct LaunchOptions: Equatable {
    enum Demo: String { case autoplay, solo, assist }

    var demo: Demo?
    var together: PlayTogetherScreen.Tab?
    var auto = false
    var robot = false
    var port: UInt16?
    var camera: CameraShot?
    /// `-settings`: the start screen opens with the settings sheet up.
    var settings = false
    /// `-seed <n>`: the first autoplay match's seed.
    var seed: UInt64?
    /// `-level <easy|medium|hard>` and `-tempo <fast|faster|stupidFast>`: a `-demo` match's settings.
    var level: Difficulty?
    var tempo: Tempo?
    /// `-bigplay <kind> [effect]` and `-hold <0...1>`.
    var bigPlay: BigPlay.Kind?
    var effect: EffectID?
    var hold: Double?
    var loop = false

    /// A `-demo solo` or `-demo assist` match's settings.
    var demoSettings: MatchSettings {
        var c = StartChoices()
        c.difficulty = level ?? c.difficulty
        c.tempo = tempo ?? c.tempo
        return c.matchSettings(seed: 1)
    }

    init(arguments: [String]) {
        if let i = arguments.firstIndex(of: "-port"), i + 1 < arguments.count { port = UInt16(arguments[i + 1]) }
        if let i = arguments.firstIndex(of: "-demo"), i + 1 < arguments.count {
            demo = Demo(rawValue: arguments[i + 1])
        }
        if let i = arguments.firstIndex(of: "-together"), i + 1 < arguments.count {
            together = arguments[i + 1] == "host" ? .host : .join
        }
        if let i = arguments.firstIndex(of: "-cam"), i + 1 < arguments.count {
            let v = arguments[i + 1].split(separator: ",").compactMap { Float($0) }
            if v.count == 7 { camera = CameraShot(position: [v[0], v[1], v[2]], target: [v[3], v[4], v[5]], fov: v[6]) }
        }
        if let i = arguments.firstIndex(of: "-level"), i + 1 < arguments.count { level = Difficulty(rawValue: arguments[i + 1]) }
        if let i = arguments.firstIndex(of: "-tempo"), i + 1 < arguments.count { tempo = Tempo(rawValue: arguments[i + 1]) }
        if let i = arguments.firstIndex(of: "-bigplay"), i + 1 < arguments.count {
            bigPlay = BigPlay.Kind(rawValue: arguments[i + 1])
            if i + 2 < arguments.count { effect = EffectID(rawValue: arguments[i + 2]) }
        }
        if let i = arguments.firstIndex(of: "-hold"), i + 1 < arguments.count { hold = Double(arguments[i + 1]) }
        loop = arguments.contains("-loop")
        settings = arguments.contains("-settings")
        if let i = arguments.firstIndex(of: "-seed"), i + 1 < arguments.count { seed = UInt64(arguments[i + 1]) }
        auto = arguments.contains("-auto")
        robot = arguments.contains("-robot")
    }
}

/// The start screen, or a match.
struct RootView: View {
    private struct Match: Equatable {
        var mode: MatchMode
        /// A new id makes a new match view, and so a new match.
        var id = UUID()
    }

    @State private var match: Match?
    @State private var together: Bool
    @State private var camp = false
    private let launch: LaunchOptions

    init(launch: LaunchOptions) {
        self.launch = launch
        _together = State(initialValue: launch.together != nil)
        let mode: MatchMode? = switch launch.demo {
        case .autoplay: .autoplay
        case .solo: .solo(launch.demoSettings)
        case .assist: .assist(launch.demoSettings)
        case nil: nil
        }
        _match = State(initialValue: mode.map { Match(mode: $0) })
    }

    var body: some View {
        screen
            // Thumbs push up from the bottom corners: a swipe from an edge is the game's first.
            .defersSystemGestures(on: .all)
            // Not hidden in a match: an auto-hidden home indicator wins over the deferral.
            .persistentSystemOverlays(match == nil ? .hidden : .automatic)
    }

    @ViewBuilder private var screen: some View {
        if let match {
            MatchView(
                mode: match.mode,
                exit: {
                    // Back to the menu (or Skills Camp if we came from a drill).
                    match.mode.network?.end()
                    self.match = nil
                },
                onNextDrill: { nextID, gameType in
                    self.match = Match(mode: .drill(nextID, gameType))
                }
            )
            .id(match.id)
        } else if camp {
            SkillsCampScreen(
                back: { camp = false },
                startDrill: { id, gameType in
                    match = Match(mode: .drill(id, gameType))
                }
            )
        } else if together {
            PlayTogetherScreen(back: { together = false },
                               hosted: { match = Match(mode: .network(NetMatch(host: $0, robot: launch.robot))) },
                               joined: { match = Match(mode: .network(NetMatch(guest: $0, robot: launch.robot))) },
                               startTab: launch.together, auto: launch.auto, loopbackPort: launch.port)
        } else {
            StartScreen(play: { match = Match(mode: .solo($0)) }, watch: { match = Match(mode: .autoplay) },
                        together: { together = true }, camp: { camp = true }, startInSettings: launch.settings)
        }
    }
}
