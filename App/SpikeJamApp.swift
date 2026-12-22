import SpikeCore
import SwiftUI

/// Spike Jam: an arcade volleyball game on SpikeCore (the rules) and SpikeArt (the look).
@main
struct SpikeJamApp: App {
    private let options: LaunchOptions
    /// Made once: SwiftUI makes `RootView` again whenever it likes, and the story mustn't start over for it.
    @State private var journey: Journey

    init() {
        let options = LaunchOptions(arguments: ProcessInfo.processInfo.arguments)
        self.options = options
        if options.fresh { SeasonProgress.shared.restart() }
        _journey = State(initialValue: options.journey(.shared))
    }

    var body: some SwiftUI.Scene {
        WindowGroup {
            RootView(launch: options, journey: journey)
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
/// `-fresh`, `-story <where>` and `-freeplay` open the app somewhere in the story, or out of it.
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
    /// `-fresh`: the story from the top, as on a new phone. `-story <where>` opens it somewhere: `prologue`,
    /// `locker`, `clubhouse`, or a chapter's `walkOn`, `walkOn.intro`, `walkOn.outro`, `walkOn.win` or
    /// `walkOn.loss`, with everything before it done. Neither is for a phone you play on: they write over
    /// its story.
    var fresh = false
    var story: String?
    /// `-freeplay`: opens on free play.
    var freePlay = false

    /// Where the story opens.
    @MainActor func journey(_ progress: SeasonProgress) -> Journey {
        guard let story else { return Journey(progress: progress) }
        let parts = story.split(separator: ".").map(String.init)
        if progress.hero == nil { progress.hero = Hero() }
        switch parts.first {
        case "prologue": return Journey(progress: progress, step: .scene(.prologue))
        case "locker": return Journey(progress: progress, step: .locker)
        default: break
        }
        guard let id = parts.first.flatMap(Mission.ID.init) else { return Journey(progress: progress, step: .clubhouse()) }
        progress.complete(before: id)
        func outcome(_ won: Bool) -> Journey.Step {
            let mission = Mission(id)
            var o = Outcome(mission: id, won: won, home: won ? 5 : 3, away: won ? 3 : 5, touches: 20, clean: won ? 15 : 8, perfects: 6, bestCombo: 5)
            for g in mission.goals where won || !g.required {
                if progress.check(id, g.id) { o.fresh.insert(g.id) }
            }
            return .debrief(o, first: progress.finish(o))
        }
        let step: Journey.Step = switch parts.dropFirst().first {
        case "intro": .scene(.intro(id))
        case "outro": .scene(.outro(id))
        case "win": outcome(true)
        case "loss": outcome(false)
        case "home": .clubhouse(arriving: id.previous)
        default: .match(id)
        }
        return Journey(progress: progress, step: step)
    }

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
        fresh = arguments.contains("-fresh")
        freePlay = arguments.contains("-freeplay")
        if let i = arguments.firstIndex(of: "-story"), i + 1 < arguments.count { story = arguments[i + 1] }
    }
}

/// The story, free play, or a match.
struct RootView: View {
    private struct Match: Equatable {
        var mode: MatchMode
        /// A new id makes a new match view, and so a new match.
        var id = UUID()
    }

    private enum Place { case story, freePlay, camp, together }

    @State private var match: Match?
    @State private var place: Place
    private let journey: Journey
    @State private var curtain = Curtain()
    private let launch: LaunchOptions
    private var progress: SeasonProgress { journey.progress }

    init(launch: LaunchOptions, journey: Journey) {
        self.launch = launch
        self.journey = journey
        _place = State(initialValue: launch.together != nil ? .together : launch.freePlay ? .freePlay : .story)
        let mode: MatchMode? = switch launch.demo {
        case .autoplay: .autoplay
        case .solo: .solo(launch.demoSettings)
        case .assist: .assist(launch.demoSettings)
        case nil: nil
        }
        _match = State(initialValue: mode.map { Match(mode: $0) })
    }

    var body: some View {
        ZStack {
            screen
            CurtainView(curtain: curtain)
        }
        // Thumbs push up from the bottom corners: a swipe from an edge is the game's first.
        .defersSystemGestures(on: .all)
        // Not hidden in a match: an auto-hidden home indicator wins over the deferral.
        .persistentSystemOverlays(inMatch ? .automatic : .hidden)
        // "Start the story over", from the settings.
        .onChange(of: progress.restarts) {
            journey.begin()
            place = .story
        }
    }

    private var inMatch: Bool { match != nil || (place == .story && journey.step.isMatch) }

    private func start(_ mode: MatchMode) { curtain.pass { match = Match(mode: mode) } }

    @ViewBuilder private var screen: some View {
        if let match {
            MatchView(
                mode: match.mode,
                // Demos play with the rosters as dealt, for screenshots that stay the same.
                hero: launch.demo == nil ? progress.hero : nil,
                won: { progress.wonFreePlay() },
                exit: {
                    // Back to the menu (or Skills Camp if we came from a drill).
                    match.mode.network?.end()
                    curtain.pass { self.match = nil }
                },
                onNextDrill: { nextID, gameType in
                    self.match = Match(mode: .drill(nextID, gameType))
                }
            )
            .id(match.id)
        } else {
            switch place {
            case .story: story
            case .camp:
                SkillsCampScreen(
                    back: { curtain.pass { place = .story } },
                    startDrill: { id, gameType in start(.drill(id, gameType)) }
                )
                .buttonStyle(Press())
                .phoneSized()
            case .together:
                PlayTogetherScreen(back: { curtain.pass { place = .story } },
                                   hosted: { match = Match(mode: .network(NetMatch(host: $0, robot: launch.robot))) },
                                   joined: { match = Match(mode: .network(NetMatch(guest: $0, robot: launch.robot))) },
                                   startTab: launch.together, auto: launch.auto, loopbackPort: launch.port)
                    .buttonStyle(Press())
                    .phoneSized()
            case .freePlay:
                StartScreen(play: { start($0) }, watch: { start(.autoplay) }, together: { curtain.pass { place = .together } },
                            camp: { curtain.pass { place = .camp } }, classicUnlocked: progress.classicUnlocked,
                            back: { curtain.pass { place = .story } })
                    .phoneSized()
            }
        }
    }

    @ViewBuilder private var story: some View {
        if case .match(let id) = journey.step {
            StoryMatch(journey: journey, id: id, curtain: curtain)
                .id(journey.attempt)
        } else {
            StoryScreen(journey: journey, curtain: curtain, freePlay: { curtain.pass { place = .freePlay } },
                        camp: { curtain.pass { place = .camp } }, together: { curtain.pass { place = .together } },
                        startInSettings: launch.settings)
        }
    }
}

/// A chapter's match.
private struct StoryMatch: View {
    let journey: Journey
    let curtain: Curtain
    private let mode: MatchMode
    @State private var tracker: MissionTracker

    init(journey: Journey, id: Mission.ID, curtain: Curtain) {
        self.journey = journey
        self.curtain = curtain
        let mission = Mission(id)
        mode = mission.mode(hero: journey.hero, losses: journey.progress.losses(id), bigPlays: FeelSettings.bigPlays(),
                            seed: UInt64.random(in: 1...UInt64.max))
        _tracker = State(initialValue: MissionTracker(mission: mission, progress: journey.progress))
    }

    var body: some View {
        MatchView(mode: mode, hero: journey.hero, mission: tracker,
                  finished: { outcome in curtain.pass { journey.finished(outcome) } },
                  exit: { curtain.pass { journey.goHome() } })
    }
}
