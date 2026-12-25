import OSLog
import QuartzCore
import RealityKit
import SpikeCore
import SwiftUI

/// What kind of match is on.
enum MatchMode: Equatable {
    /// You against the AI, from the start screen. You're the home side.
    case solo(MatchSettings)
    /// One tap per contact, first to five, automatic aim and formations.
    case arcade(MatchSettings)
    /// Bots against bots, one match after another: `-demo autoplay`.
    case autoplay
    /// A solo match whose touches robot thumbs play through the real touch path:
    /// `-demo assist`, for screenshots and checks without a person.
    case assist(MatchSettings)
    /// A match on the same Wi-Fi, hosted here or joined (plan 6).
    case network(NetMatch)
    /// A focused Skills Camp practice drill (Basic / Club / Pro).
    case drill(DrillID, GameType)

    /// The local human's team, if anyone is playing.
    var localSide: TeamSide? {
        switch self {
        case .solo, .arcade, .assist, .drill: .home
        case .autoplay: nil
        case .network(let n): n.side
        }
    }

    var settings: MatchSettings {
        switch self {
        case .solo(let s), .arcade(let s), .assist(let s): s
        case .autoplay: Self.autoplaySettings
        case .network(let n): n.settings
        case .drill(let id, let gameType):
            DrillSession(id: id, gameType: gameType).state.settings
        }
    }

    /// Nobody plays, so nothing in the middle of a rally stops it.
    private static var autoplaySettings: MatchSettings {
        var s = MatchSettings()
        s.bigPlays = .pointsOnly
        return s
    }

    var network: NetMatch? {
        if case .network(let n) = self { return n }
        return nil
    }

    var isArcade: Bool {
        if case .arcade = self { return true }
        return false
    }

    var isDrill: Bool {
        if case .drill = self { return true }
        return false
    }

    /// The robot thumbs play the local human's touches.
    var robotPlays: Bool {
        switch self {
        case .assist: true
        case .network(let n): n.robot
        case .solo, .arcade, .drill: ProcessInfo.processInfo.arguments.contains("-robot")
        case .autoplay: false
        }
    }
}

/// A match on screen: the court, the HUD and the huddle on the court over it, and the result
/// when a solo match ends.
struct MatchView: View {
    let exit: () -> Void
    var onNextDrill: ((DrillID, GameType) -> Void)?
    @State private var host: MatchHost
    @Environment(\.scenePhase) private var scenePhase

    /// With `hero` you're on the court as yourself; with `mission` it's a chapter of the story, which ends
    /// in `finished` instead of the result card. `won` hears of a win in free play.
    init(mode: MatchMode, hero: Hero? = nil, mission: MissionTracker? = nil, finished: @escaping (Outcome) -> Void = { _ in },
         won: @escaping () -> Void = {}, exit: @escaping () -> Void, onNextDrill: ((DrillID, GameType) -> Void)? = nil) {
        let host = MatchHost(mode: mode, hero: hero, mission: mission)
        host.onMissionOver = finished
        host.onWin = won
        self.init(host: host, exit: exit, onNextDrill: onNextDrill)
    }

    init(host: MatchHost, exit: @escaping () -> Void, onNextDrill: ((DrillID, GameType) -> Void)? = nil) {
        self.exit = exit
        self.onNextDrill = onNextDrill
        _host = State(initialValue: host)
    }

    var body: some View {
        GeometryReader { geo in
            content
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .onChange(of: geo.size, initial: true) { _, size in host.viewSize = size }
        }
        .ignoresSafeArea()
        .background(Color.black)
        .animation(.easeOut(duration: 0.2), value: host.hud.huddle == nil)
        .onDisappear { host.stop() }
        // A solo match pauses in the background, and waits for you with the time-out card up.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { host.cameBack() } else { host.wentAway() }
        }
    }

    /// The court with everything over it, in the full screen's coordinates (the HUD keeps to the
    /// safe area itself, through `HUDLayout`).
    private var content: some View {
        let hud = host.hud
        let layout = hud.layout
        return ZStack(alignment: .topLeading) {
            MatchARView(host: host)
            BigPlayOverlay(screen: host.bigPlays.screen)
                .allowsHitTesting(false)
            SlowTimeVignette(model: hud)
                .allowsHitTesting(false)
            ThumbOverlay(model: hud, layout: layout)
                .allowsHitTesting(false)
            if !host.mode.isArcade, let huddle = hud.huddle {
                HuddleOverlay(model: hud, huddle: huddle, layout: layout)
                    .transition(.opacity)
            }
            if let camp = host.camp {
                CampOverlay(camp: camp, layout: layout)
            }
            HUDView(model: hud, layout: layout, autoplay: host.mode == .autoplay, isDrill: host.mode.isDrill,
                    pauses: host.pauses, menu: { if host.leavesFromCorner() { leave() } })
            if let mission = host.mission, !host.mode.isDrill {
                ObjectiveOverlay(tracker: mission, layout: layout,
                                 quiet: hud.bigWord != nil || (!host.mode.isArcade && hud.huddle != nil))
            }
            ArgumentOverlay(model: host.argument, size: layout.size)
            cards
            if let banner = host.net.state.banner {
                NetBanner(text: banner)
                    .scaleEffect(layout.scale)
                    // Under the control hints while you play, and over the card at the end.
                    .position(x: layout.size.width / 2, y: host.net.state.over || host.result.winner != nil
                        ? layout.topBand + 34 * layout.scale : layout.tipRect.maxY + 24 * layout.scale)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(.named(MatchView.space))
    }

    /// What comes up over the match, in the middle of it.
    private var cards: some View {
        let hud = host.hud
        return ZStack {
            if host.mission == nil, let camp = host.camp, camp.status.isComplete {
                CampMasteryCard(
                    status: camp.status,
                    unlockedTier: camp.unlockedTier,
                    nextDrill: {
                        let next = CampProgress.shared.nextDrill(after: camp.status.spec.id)
                        let gameType = host.mode.settings.gameType
                        host.stop()
                        if let onNextDrill {
                            onNextDrill(next, gameType)
                        } else {
                            exit()
                        }
                    },
                    practiceMore: { host.continueDrill() },
                    campMenu: leave
                )
                .modifier(Entrance())
            }
            if host.net.state.over {
                HostLeftCard(menu: leave)
                    .modifier(Entrance())
            } else if host.mission == nil, let winner = host.result.winner {
                MatchOverCard(won: winner == host.mode.localSide, score: hud.score,
                              combo: host.mode.isArcade ? hud.combo : nil, best: host.result.best,
                              again: host.canPlayAgain ? { host.playAgain() } : nil,
                              waiting: host.mode.network.map { !$0.isHost } ?? false, menu: leave)
                    .modifier(Entrance())
            } else if let phase = host.timeOut.phase {
                TimeOutOverlay(phase: phase, note: host.timeOutNote, playOn: { host.playOn() }, leave: leave)
                    .transition(.opacity)
            }
        }
        .placed(in: CGRect(origin: .zero, size: hud.layout.size), scale: hud.layout.scale)
        .animation(.easeOut(duration: 0.15), value: host.timeOut.phase == nil)
        .animation(.spring(response: 0.32, dampingFraction: 0.75), value: host.result.winner)
        .animation(.spring(response: 0.32, dampingFraction: 0.75), value: host.camp?.status.isComplete)
    }

    nonisolated static let space = "match"


    private func leave() {
        host.stop()
        exit()
    }
}

/// Slow time (`SlowLook`): the edges of the court darken, faintly; the middle never does.
private struct SlowTimeVignette: View {
    /// Read here, so that its change every frame redraws only this.
    let model: HUDModel

    var body: some View {
        EllipticalGradient(stops: [.init(color: .clear, location: 0.55), .init(color: Color(red: 0.02, green: 0.05, blue: 0.2), location: 1)],
                           center: .center, startRadiusFraction: 0, endRadiusFraction: 0.72)
            .opacity(model.slow * SlowLook.opacity)
            .accessibilityHidden(true)
    }
}

/// A card that comes up at the end: it pops in, and its buttons wait a moment, as the last tap at the ball
/// may still be on its way down.
private struct Entrance: ViewModifier {
    @State private var isReady = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(isReady)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
            .task {
                try? await Task.sleep(for: .seconds(0.6))
                isReady = true
            }
    }
}

/// The match stands still, or on the same Wi-Fi goes on behind it: play on, or leave. Then the count back in.
private struct TimeOutOverlay: View {
    let phase: TimeOut.Phase
    let note: String?
    let playOn: () -> Void
    let leave: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // It takes the taps the card doesn't.
            HUDStyle.navy.opacity(phase == .card ? 0.5 : 0.001)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
            switch phase {
            case .card: card
            case .count(let n):
                Text("\(n)")
                    .font(.system(size: 110, weight: .black).width(.condensed).italic()).monospacedDigit()
                    .foregroundStyle(.white)
                    .shadow(color: HUDStyle.navy, radius: 0, x: 4, y: 5)
                    .shadow(color: HUDStyle.pink, radius: 0, x: 2, y: 3)
                    .id(n)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 1.6).combined(with: .opacity), removal: .opacity))
                    .accessibilityIdentifier("timeOutCount")
            }
        }
        .animation(.snappy(duration: 0.18), value: phase)
    }

    private var card: some View {
        VStack(spacing: 14) {
            Text("TIME OUT")
                .font(.system(size: 40, weight: .black).width(.condensed).italic())
                .foregroundStyle(.white)
            if let note {
                Text(note)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            HStack(spacing: 12) {
                Button(action: playOn) {
                    Label("PLAY ON", systemImage: "play.fill")
                        .font(.system(size: 18, weight: .black))
                        .foregroundStyle(HUDStyle.navy)
                        .padding(.horizontal, 22).frame(minHeight: 50)
                        .background(HUDStyle.mint, in: SlashPanel())
                }
                .accessibilityIdentifier("playOn")
                Button(action: leave) {
                    Text("LEAVE")
                        .font(.system(size: 18, weight: .black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22).frame(minHeight: 50)
                        .background(.white.opacity(0.15), in: SlashPanel())
                }
                .accessibilityIdentifier("leaveMatch")
            }
            .buttonStyle(Press())
        }
        .padding(28)
        .background(HUDStyle.navy.opacity(0.96), in: RoundedRectangle(cornerRadius: 5))
        .overlay(alignment: .top) { Rectangle().fill(HUDStyle.pink).frame(height: 4) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

private struct MatchOverCard: View {
    let won: Bool
    let score: ScoreLine
    let combo: ArcadeCombo?
    /// The combo to beat, from the matches before this one.
    let best: Int?
    /// Nil on a guest's phone: the host plays again.
    let again: (() -> Void)?
    var waiting = false
    let menu: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(won ? "YOU WIN" : "THEY WIN")
                .font(.system(size: 40, weight: .black).width(.condensed).italic())
                .foregroundStyle(.white)
            Text("\(score.home) – \(score.away)")
                .font(.system(size: 22, weight: .black)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
            if let combo {
                HStack(spacing: 22) {
                    Label("×\(combo.best) COMBO", systemImage: "bolt.fill")
                    Label("\(combo.perfects) PERFECT", systemImage: "star.fill")
                }
                .font(.system(size: 15, weight: .black).width(.condensed).italic())
                .foregroundStyle(HUDStyle.mint)
                if let best {
                    if combo.best > best {
                        Label("NEW BEST! IT WAS ×\(best)", systemImage: "flame.fill")
                            .font(.system(size: 16, weight: .black).width(.condensed).italic())
                            .foregroundStyle(HUDStyle.navy)
                            .padding(.horizontal, 14).frame(height: 28)
                            .background { SlashPanel().fill(.white).shadow(color: HUDStyle.fire, radius: 0, y: 4) }
                    } else {
                        Text("BEAT YOUR BEST: ×\(best)")
                            .font(.system(size: 15, weight: .black).width(.condensed).italic())
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            if waiting {
                Text("Waiting for the host to play again…")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            HStack(spacing: 12) {
                if let again {
                    Button(action: again) {
                        Text("PLAY AGAIN")
                            .font(.system(size: 18, weight: .black))
                            .foregroundStyle(HUDStyle.navy)
                            .padding(.horizontal, 22).frame(minHeight: 50)
                            .background(HUDStyle.mint, in: SlashPanel())
                    }
                }
                Button(action: menu) {
                    Text("MENU")
                        .font(.system(size: 18, weight: .black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22).frame(minHeight: 50)
                        .background(.white.opacity(0.15), in: SlashPanel())
                }
            }
            .buttonStyle(Press())
        }
        .padding(28)
        .background(HUDStyle.navy.opacity(0.96), in: RoundedRectangle(cornerRadius: 5))
        .overlay(alignment: .top) { Rectangle().fill(HUDStyle.pink).frame(height: 4) }
    }
}

/// A line over the court for a match on the same Wi-Fi: "Host paused", a guest dropped.
private struct NetBanner: View {
    let text: String

    var body: some View {
        Text(text)
            .font(HUDStyle.font(15)).italic()
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(HUDStyle.ink, in: SlashPanel())
            .accessibilityIdentifier("netBanner")
    }
}

/// The host ended the match (or went away for good): back to the menu.
private struct HostLeftCard: View {
    let menu: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("THE HOST LEFT")
                .font(.system(size: 34, weight: .black).width(.condensed).italic())
                .foregroundStyle(.white)
            Button(action: menu) {
                Text("MENU")
                    .font(.system(size: 18, weight: .black))
                    .foregroundStyle(HUDStyle.navy)
                    .padding(.horizontal, 22).frame(minHeight: 50)
                    .background(HUDStyle.mint, in: SlashPanel())
            }
            .buttonStyle(Press())
        }
        .padding(28)
        .background(HUDStyle.navy.opacity(0.96), in: RoundedRectangle(cornerRadius: 5))
        .overlay(alignment: .top) { Rectangle().fill(HUDStyle.pink).frame(height: 4) }
    }
}

/// How the match came out.
@MainActor
@Observable
final class MatchResult {
    var winner: TeamSide?
    /// The best combo before this match, in free play's Arcade; nil if there wasn't one.
    var best: Int?
}

/// The player's own pause.
@MainActor
@Observable
final class TimeOut {
    enum Phase: Equatable {
        /// PLAY ON or LEAVE.
        case card
        /// Three, two, one, back into the rally.
        case count(Int)
    }
    fileprivate(set) var phase: Phase?

    /// Between two numbers of the count.
    static let beat = 0.5
}

/// Owns a match: its client loop, scene, camera, ownership, touches, HUD, haptics and sound.
/// Each frame it draws the client loop's states and the big play on now, moves the camera, and derives
/// the HUD.
///
/// Plan 6 hands it a networked `ClientLoop` through `makeClient`; nothing else here changes.
@MainActor
final class MatchHost {
    /// Makes the client loop for a match: its settings and the humans in it.
    typealias ClientFactory = @MainActor (MatchSettings, [HumanSlot]) -> any ClientLoop

    /// The solo human (spec §4.6): one person, on home.
    static let soloHuman = HumanID(raw: 1)

    let mode: MatchMode
    /// The local human: `soloHuman` in a solo match, nobody in autoplay.
    let human: HumanID?
    let ownership: HumanOwnership
    let director: CameraDirector
    let hud: HUDModel
    /// Two thumbs to SpikeCore actions, and the fingers that are the thumbs; nil when nobody plays.
    let pad: ActionPad?
    let sticks: ThumbSticks?
    let presentation = Presentation()
    /// The big plays' effects and cameras.
    let bigPlays = BigPlayDirector()
    private(set) var scene: CourtScene?
    /// The referees and line judges (presentation only), and the sneakers on the floor.
    let officials = OfficialsView()
    /// The glow that shows what you're about to do: this phone's own windows only.
    let glowView = AimGlowView()
    private var glow = AimGlow()
    private var squeaks = Squeaks()
    /// A player arguing a call with the referee: the scene, and its bubbles.
    let argument = ArgumentHUD()
    private var arguing = ArgumentPlayer()
    /// This phone tapped to skip the argument on now (its start tick).
    private var skipped: Int?
    private(set) var loop: GameLoop?
    private(set) var controller: ControllerInput?
    private(set) var demo: DemoThumbs?
    /// Who won, once the match is over. (State, not a closure of the view's: that would hold the view, and so
    /// this, for good.)
    let result = MatchResult()
    /// The network banner, for a match on the same Wi-Fi.
    let net = NetStatus()
    /// The time-out on now.
    let timeOut = TimeOut()
    private var counting: Task<Void, Never>?
    /// Live Skills Camp drill state, when in `.drill` mode.
    let camp: CampHUD?

    /// Mutable box for `DrillSession` captured by the `LocalClientLoop` stepper.
    @MainActor
    private final class DrillBox {
        var session: DrillSession
        init(_ session: DrillSession) { self.session = session }
    }
    private let drill: DrillBox?
    /// You, as you dressed in the locker room.
    private let hero: Hero?
    /// The chapter of the story this match is, if it's one.
    let mission: MissionTracker?
    /// The chapter's match is over, with how it came out.
    var onMissionOver: (Outcome) -> Void = { _ in }
    /// This phone's player won a match that isn't the story's.
    var onWin: () -> Void = {}
    private var missionOver: Task<Void, Never>?
    private var lastDrillReps = 0
    private var reportedDrillMastery = false

    /// The view's size, from SwiftUI.
    var viewSize: CGSize = .zero { didSet { relayout() } }

    private let makeClient: ClientFactory
    /// `-cam`: a fixed camera for art screenshots.
    private static let pinnedCamera = launch.camera
    private static let launch = LaunchOptions(arguments: ProcessInfo.processInfo.arguments)
    private weak var arView: ARView?
    private var haptics: Haptics?
    let sounds = Sounds()
    private var settings: MatchSettings
    private var overSince: Double?
    private var reportedOver = false
    private var guestMatch = 0
    private var hapticOnce = PlayLatch()
    /// The newest big play known to be for good.
    private var confirmedPlay: BigPlay?

    init(mode: MatchMode, hero: Hero? = nil, mission: MissionTracker? = nil, makeClient: ClientFactory? = nil) {
        self.mode = mode
        // In a match on the same Wi-Fi the host deals the rosters.
        self.hero = mode.network == nil ? hero : nil
        self.mission = mission
        if case .drill(let drillID, let gameType) = mode {
            let box = DrillBox(DrillSession(id: drillID, gameType: gameType, human: Self.soloHuman,
                                            seed: UInt64.random(in: 1...UInt64.max)))
            self.drill = box
            self.camp = CampHUD(status: box.session.status)
            self.makeClient = { _, _ in
                LocalClientLoop(state: box.session.state) { state, inputs in
                    let events = box.session.step(inputs: inputs)
                    state = box.session.state
                    return events
                }
            }
            human = Self.soloHuman
        } else if let n = mode.network {
            self.drill = nil
            self.camp = nil
            // The session made the loop (and makes the next one, on Play again).
            self.makeClient = { _, _ in n.client }
            human = n.human
        } else {
            self.drill = nil
            self.camp = nil
            let rival = mission?.mission.rival == true
            if let makeClient {
                self.makeClient = makeClient
            } else if let hero {
                self.makeClient = { Self.localClient($0, $1, hero: hero, rival: rival) }
            } else {
                self.makeClient = { Self.localClient($0, $1) }
            }
            human = mode.localSide == nil ? nil : Self.soloHuman
        }
        settings = mode.settings
        if mode == .autoplay || (mode.isArcade && mode.robotPlays), let seed = Self.launch.seed { settings.seed = seed }
        ownership = HumanOwnership(human: human, side: mode.localSide)
        director = CameraDirector(ownership: ownership)
        director.reduceMotion = { UIAccessibility.isReduceMotionEnabled }
        bigPlays.reduceMotion = { UIAccessibility.isReduceMotionEnabled }
        hud = HUDModel(human: human, ownership: ownership)
        hud.arcade = mode.isArcade
        if let human {
            let pad = ActionPad(human: human, ownership: ownership) { _, _ in }
            pad.arcade = mode.isArcade
            self.pad = pad
            sticks = ThumbSticks(pad: pad)
        } else {
            pad = nil
            sticks = nil
        }
        pad?.send = { [weak self] action, time in
            self?.demo?.sent(action)
            self?.glow.sent(action)
            self?.noteForMission(action)
            self?.send(action, at: time)
        }
        pad?.onDirection = { [weak self] in self?.haptics?.play([Haptics.tick]) }
        pad?.onAnswer = { [weak self] in self?.answer($0) }
        hud.send = { [weak self] action in self?.send(action, at: CACurrentMediaTime()) }
        // A robot's thumbs learn nothing for this phone's player.
        if human != nil, !mode.robotPlays, !mode.isArcade { hud.defaults = .standard }
        if let n = mode.network { hud.nickname = { [n] in n.nickname(for: $0) } }
    }

    /// `-bigplay`'s match, to play again and again with `-loop`.
    private var staged: BigPlayStaging?
    private var playAgainAt: Int?

    /// The first match's client: `-bigplay`'s, if that's asked for.
    private func firstClient() -> any ClientLoop {
        if case .assist = mode, let kind = Self.launch.bigPlay {
            bigPlays.forced = Self.launch.effect
            if let staged = BigPlayStaging.find(kind, settings: settings) {
                self.staged = staged
                return staged.client(for: Self.launch.effect)
            }
        }
        return makeClient(settings, humans)
    }

    /// The solo client: SpikeCore stepped right here.
    static func localClient(_ settings: MatchSettings, _ humans: [HumanSlot]) -> any ClientLoop {
        LocalClientLoop(state: GameState(settings: settings, humans: humans))
    }

    /// The same, with you on your team. A rotation picked in the huddle deals the rosters again, so it
    /// looks after every step.
    static func localClient(_ settings: MatchSettings, _ humans: [HumanSlot], hero: Hero, rival: Bool) -> any ClientLoop {
        var hero = hero
        hero.gameType = settings.gameType
        let you = hero
        let state = you.dressed(GameState(settings: settings, humans: humans), rival: rival)
        let rosters = state.rosters
        return LocalClientLoop(state: state) { s, inputs in
            let events = SpikeCore.step(&s, inputs: inputs)
            if case .huddle = s.phase, s.rosters != rosters { s = you.dressed(s, rival: rival) }
            return events
        }
    }

    /// Everyone a drill has you play, one at a time: hitting swaps you from pin to pin. Played ahead on a
    /// copy, for three reps.
    static func played(in session: DrillSession) -> Set<AthleteID> {
        var ahead = session
        var out: Set<AthleteID> = []
        for _ in 0..<3600 where ahead.status.repNumber <= 3 {
            _ = ahead.step(inputs: [])
            if let id = SpikeCore.controlled(by: soloHuman, ahead.state) { out.insert(id) }
        }
        return out
    }

    private func noteForMission(_ action: InputAction) {
        guard let mission else { return }
        var serving = false
        if case .release(let id, _, _) = action { serving = ownership.window(id)?.kind == .serve }
        mission.sent(action, serving: serving)
    }

    /// The humans a match starts with: the solo human on home, following the ball.
    var humans: [HumanSlot] {
        guard let human, let side = mode.localSide else { return [] }
        return [HumanSlot(id: human, team: side, pick: .ball)]
    }

    /// An action from the local human, at touch time `time`.
    func send(_ action: InputAction, at time: Double) {
        guard let human, let client = loop?.client else { return }
        client.send(PlayerInput(human: human, tick: 0, action: action), at: time)
    }

    func attach(to arView: CourtARView) {
        guard scene == nil else { return }
        self.arView = arView
        let scene = CourtScene(arView: arView)
        officials.root.isEnabled = !mode.isDrill
        if var you = hero {
            you.gameType = settings.gameType
            if let drill {
                for id in Self.played(in: drill.session) { scene.looks[id] = you.look }
            } else {
                scene.looks = you.looks(rival: mission?.mission.rival == true)
            }
        }
        if let mission { scene.light(mission.mission.lighting, in: arView) }
        scene.root.addChild(officials.root)
        scene.root.addChild(glowView.root)
        bigPlays.attach(to: scene.root)
        scene.reactions = bigPlays.reactions
        let client = firstClient()
        let loop = GameLoop(client: client)
        loop.onFrame = { [weak self] client, events in self?.frame(client, events) }
        loop.touches = sticks
        arView.onTouch = { [weak loop, weak self] phase, p, t, key in
            // During an argument with the referee, a tap anywhere skips it, and a thumb still down
            // from the rally lets go.
            let skips = self?.skipArgument(phase) == true
            loop?.touch(skips ? .cancelled : phase, p, t: t, key: key)
        }
        self.scene = scene
        self.loop = loop
        director.reset(to: client.current)
        scene.apply(director.current)
        if let pad, let sticks {
            haptics = Haptics()
            let controller = ControllerInput(pad: pad, hud: hud)
            controller.isPaused = { [weak loop] in loop?.isPaused == true }
            controller.skipArgument = { [weak self] in self?.skipArgument(.began) == true }
            controller.timeOut = { [weak self] in self?.menuPressed() == true }
            controller.playOn = { [weak self] in self?.playOn() == true }
            controller.start()
            self.controller = controller
            if mode.robotPlays { demo = DemoThumbs(sticks: sticks, ownership: ownership) }
        }
        sounds.start()
        if client.current.settings.bigPlays != .off || mode.network != nil { sounds.prepareBigPlays() }
        loop.start()
        // A gamepad's player never touches the screen.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func stop() {
        // Leaving and disappearing both stop it; only a match that ran gives the timer back.
        if loop?.isRunning == true { UIApplication.shared.isIdleTimerDisabled = false }
        missionOver?.cancel()
        counting?.cancel()
        loop?.stop()
        controller?.stop()
        sounds.stop()
        bigPlays.detach()
    }

    /// A tap that doesn't touch the ball answers too: the toss, and a light tick when there's nothing to hit.
    private func answer(_ a: ActionPad.Answer) {
        switch a {
        case .toss:
            haptics?.play([Haptics.toss])
            sounds.play([.set])
        case .early:
            haptics?.play([Haptics.tick])
        }
    }

    // MARK: Time-outs

    /// Someone's playing here, who may want a break.
    var hasTimeOuts: Bool { human != nil && !mode.robotPlays }

    /// There's a match on to stop, or to lose by leaving.
    var canCallTimeOut: Bool {
        hasTimeOuts && loop?.isRunning == true && missionOver == nil && result.winner == nil && !net.state.over
            && camp?.status.isComplete != true
    }

    /// The button in the corner is a pause button, until the match is over.
    var pauses: Bool {
        hasTimeOuts && mode.network == nil && result.winner == nil && camp?.status.isComplete != true
    }

    /// The last point's down, but the replay or big play it earned is still on, so nobody's been told.
    var isSettling: Bool { loop?.client.current.phase == .matchOver && result.winner == nil && !net.state.over && camp == nil }

    /// The button in the corner was tapped: true to leave. With a match on it calls a time-out instead, and in
    /// the moment between a chapter's last point and the story it does nothing, or the chapter wouldn't count.
    func leavesFromCorner() -> Bool {
        guard missionOver == nil, !isSettling else { return false }
        guard canCallTimeOut else { return true }
        callTimeOut()
        return false
    }

    /// What leaving means.
    var timeOutNote: String? {
        if let n = mode.network {
            return n.isHost ? "The match is still going. If you leave, it ends for everyone." : "The match is still going."
        }
        if mode.isDrill { return nil }
        // A chapter's goals count the moment they're stamped.
        return mission == nil ? "Leave now and this one doesn't count." : "Leave now and the match starts over. Your goals are safe."
    }

    /// Stops the match and puts the card up. On the same Wi-Fi the others play on, so only the card.
    func callTimeOut() {
        guard canCallTimeOut else { return }
        counting?.cancel()
        timeOut.phase = .card
        if mode.network == nil { pause() }
    }

    /// Back to the match: at once, or with the ball in the air after a count of three.
    @discardableResult
    func playOn() -> Bool {
        guard timeOut.phase == .card else { return false }
        guard mode.network == nil else {
            timeOut.phase = nil
            return true
        }
        guard isBallUp else {
            timeOut.phase = nil
            resume()
            return true
        }
        sounds.start()
        count(3)
        counting = Task { [weak self] in
            for n in [2, 1, 0] {
                try? await Task.sleep(for: .seconds(TimeOut.beat))
                // Cancelled after it woke counts too.
                guard !Task.isCancelled else { return }
                self?.count(n)
            }
        }
        return true
    }

    private func count(_ n: Int) {
        guard n > 0 else {
            timeOut.phase = nil
            resume()
            return
        }
        timeOut.phase = .count(n)
        haptics?.play([Haptics.tick])
        sounds.play([.set])
    }

    /// There's a ball to get to: the rally is on, past the wait to serve.
    private var isBallUp: Bool {
        guard let s = loop?.client.current, s.phase == .rally else { return false }
        return !CourtScene.isServeWaiting(s) || s.serveToss != nil
    }

    /// A gamepad's Menu button. In the huddle it's READY.
    private func menuPressed() -> Bool {
        if timeOut.phase == .card { return playOn() }
        guard canCallTimeOut, timeOut.phase != nil || !isSettling, timeOut.phase != nil || mode.isArcade || hud.huddle == nil else { return false }
        callTimeOut()
        return true
    }

    /// The match is over, or another's on: nothing to come back to.
    private func endTimeOut() {
        counting?.cancel()
        if timeOut.phase != nil { timeOut.phase = nil }
    }

    /// The app left the screen.
    func wentAway() {
        counting?.cancel()
        pause()
        if mode.network == nil { callTimeOut() }
    }

    /// The app is back. A match someone was playing waits for them; what nobody was plays on.
    func cameBack() {
        guard timeOut.phase == nil || mode.network != nil else { return }
        guard camp?.status.isComplete != true else {
            // The drill's card is up, and the drill waits behind it.
            if loop?.isRunning == true { sounds.start() }
            return
        }
        resume()
    }

    /// The match freezes (solo), silently, and the thumbs let go.
    func pause() {
        loop?.pause()
        sounds.stop()
        // A phone left on the bench can go to sleep.
        if loop?.isRunning == true { UIApplication.shared.isIdleTimerDisabled = false }
        freeze()
    }

    func resume() {
        if loop?.isRunning == true {
            sounds.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        // What the controller did meanwhile, before its presses count again.
        controller?.sync()
        loop?.resume()
        freeze()
        // A thumb can come down before the next frame: the paused time isn't match time.
        if let client = loop?.client { pad?.update(client.current, time: client.realTime, now: CACurrentMediaTime()) }
    }

    /// While the match stands still, here or because the host paused it, the thumbs let go and don't
    /// come down.
    func freeze() {
        let frozen = loop?.isPaused == true || mode.network?.hostPaused == true
        guard let pad, frozen != pad.isFrozen else { return }
        pad.isFrozen = frozen
        guard frozen else { return }
        sticks?.cancelAll()
        controller?.letGo()
    }

    /// Whether this phone can start the next match: not a guest's (the host does).
    var canPlayAgain: Bool { mode.network.map(\.isHost) ?? true }

    /// Dismisses the Skills Camp mastery modal and resumes endless practice.
    func continueDrill() {
        guard let drill, let camp else { return }
        drill.session.continuePracticing()
        camp.status = drill.session.status
        loop?.resume()
        if loop?.isRunning == true { UIApplication.shared.isIdleTimerDisabled = true }
        freeze()
    }

    /// A fresh match with the same settings and a new seed. On the same Wi-Fi, the host's
    /// session starts it for every phone.
    func playAgain() {
        if let n = mode.network {
            guard n.rematch() else { return }
        } else {
            settings.seed &+= 1
        }
        replace()
    }

    /// The guest's loop moved on to a new match by itself.
    private func startedOver(_ client: any ClientLoop) {
        // The host played again, on a guest's phone: that clears the result too.
        startOver(client)
    }

    private func replace() {
        let client = makeClient(settings, humans)
        startOver(client)
        loop?.replace(client: client)
        if let sticks, mode.robotPlays { demo = DemoThumbs(sticks: sticks, ownership: ownership) }
    }

    /// Starts the drawing over for `client`'s new match.
    private func startOver(_ client: any ClientLoop) {
        overSince = nil
        reportedOver = false
        result.winner = nil
        endTimeOut()
        presentation.reset()
        bigPlays.startOver()
        hapticOnce = PlayLatch()
        confirmedPlay = nil
        officials.reset()
        squeaks.reset()
        ownership.reset()
        pad?.reset()
        glow.reset()
        glowView.reset()
        hud.startOver()
        director.reset(to: client.current)
    }

    private func relayout() {
        guard viewSize.width > 0 else { return }
        // The window's: the court view itself runs under the Dynamic Island and the home indicator.
        let insets = arView?.window?.safeAreaInsets ?? arView?.safeAreaInsets ?? .zero
        let layout = HUDLayout(size: viewSize, insets: EdgeInsets(top: insets.top, leading: insets.left,
                                                                    bottom: insets.bottom, trailing: insets.right))
        if hud.layout != layout { hud.layout = layout }
        director.aimBands = layout.aimBands
        sticks?.size = viewSize
        excludeRects()
    }

    /// The menu button and READY are never thumbs. (The huddle's overlay takes its own
    /// taps, above the court.)
    private func excludeRects() {
        let layout = hud.layout
        let ready = hud.huddle == nil || mode.isArcade ? nil : layout.readyRect
        let rects = [layout.menuRect, ready].compactMap { $0 }.map { $0.insetBy(dx: -4, dy: -4) }
        sticks?.excludedRects = rects
    }

    /// Skips the argument on now, if there is one: true when the touch went to that.
    private func skipArgument(_ phase: CourtARView.TouchPhase) -> Bool {
        guard human != nil, case .dispute = loop?.client.current.phase,
              let start = loop?.client.current.disputes.current?.startTick else { return false }
        if phase == .began, skipped != start {
            skipped = start
            send(.ready, at: CACurrentMediaTime())
        }
        return true
    }

    /// The match is over, and the play that won it too: the result can come up.
    static func isOver(_ s: GameState) -> Bool { s.phase == .matchOver && s.bigPlay == nil }

    private func frame(_ client: any ClientLoop, _ events: [GameEvent]) {
        guard let scene else { return }
        if let n = mode.network {
            net.set(n.status(now: CACurrentMediaTime()))
            if net.state.over { endTimeOut() }
            freeze()
            // The host played again: a guest's loop has the new match.
            if let g = client as? GuestClientLoop, g.matchNumber != guestMatch {
                let first = guestMatch == 0
                guestMatch = g.matchNumber
                if !first { startedOver(client) }
            }
        }
        let live = client.current
        let clock = CACurrentMediaTime()
        if let drill {
            let cast = drill.session.status.cast
            scene.drillCast = cast
            director.visibleAthletes = cast.visibleAthletes
            pad?.allowedHitters = cast.activeHitters
            pad?.allowedReads = cast.activeReads
            hud.allowedHitters = cast.activeHitters
            glow.allowedHitters = cast.activeHitters
            glow.allowedReads = cast.activeReads
        }
        if mode.isArcade, case .huddle = live.phase, !hud.readyTapped {
            hud.readyTapped = true
            send(.ready, at: clock)
        }
        ownership.observe(events, in: live)
        pad?.update(live, time: client.realTime, now: clock)

        let realTime = client.realTime
        let rate = live.slow.rate(atStep: realTime / Tuning.dt)
        let f = presentation.frame(prev: client.previous, cur: live, alpha: client.alpha, realTime: realTime, events: events)
        let confirmed = live.bigPlay.map { client.isConfirmed($0) } ?? false
        if confirmed { confirmedPlay = live.bigPlay }
        // The host's word that it's a point can come after the play.
        for case .point in events where live.bigPlays.newest?.kind.endsPoint == true { confirmedPlay = live.bigPlays.newest }
        let (scenePlay, argumentCues) = arguing.frame(live, at: f.time)
        scene.overrides = scenePlay?.players ?? [:]
        bigPlays.react(live, realTime: realTime, confirmed: confirmedPlay)
        scene.update(prev: client.previous, cur: live, alpha: client.alpha, realTime: realTime)
        if let v = arView, v.bounds.height > 0 {
            director.aspect = Float(v.bounds.width / v.bounds.height)
            if v.bounds.size != viewSize || hud.layout.insets == EdgeInsets() && v.window != nil { viewSize = v.bounds.size }
        }
        var shot = director.frame(for: live, events: events, dt: f.dt) { base in
            bigPlays.frame(live, realTime: realTime, scene: scene, base: base, localSide: ownership.localSide, size: viewSize)
        }
        // Start over the server's shoulder, then pull back before the first green cue.
        if mode.isArcade, !UIAccessibility.isReduceMotionEnabled, live.score.serving == .home,
           CourtScene.isServeWaiting(live), let m = live.motion[live.lineups[0].server()] {
            let elapsed = live.serveToss.map { realTime - $0.toss.start.time } ?? 0
            let u = Float(min(1, max(0, elapsed / 0.64)))
            let close = CameraShot(position: [m.pos.x - 5.2, 2.15, m.pos.z - 2.5],
                                   target: [m.pos.x + 3.4, 1.45, m.pos.z - 0.7], fov: 40)
            shot = close.mixed(shot, u * u * (3 - 2 * u))
        }
        if Self.launch.loop, let staged {
            if let p = live.bigPlay, p.kind == staged.kind { playAgainAt = p.endStep + 80 }
            if let at = playAgainAt, live.step > at {
                playAgainAt = nil
                let client = staged.client(for: Self.launch.effect)
                startOver(client)
                loop?.replace(client: client)
            }
        }
        if let hold = Self.launch.hold, bigPlays.play?.kind == Self.launch.bigPlay, bigPlays.u >= hold, loop?.isPaused == false {
            loop?.pause()
            Self.log.notice("held at \(self.bigPlays.u, privacy: .public)")
        }
        if let pinned = Self.pinnedCamera { shot = pinned }
        scene.apply(shot)
        let view = ScreenProjector(shot: shot, size: viewSize)

        // Touches are stamped and judged in real time.
        controller?.frame()
        demo?.frame(live, time: realTime, clock: clock)
        logDemo(events)

        var frame = HUDModel.Frame(live: live, events: events, time: realTime, view: view, choice: pad?.choice)
        frame.previous = client.previous
        frame.alpha = client.alpha
        frame.rate = rate
        frame.confirmed = confirmed
        frame.ball = scene.isFlung ? scene.slam?.ball.spot : scene.ballPosition
        frame.offsets = scene.offsets
        frame.wordBelow = bigPlays.effect?.wordBelow ?? false
        frame.framing = bigPlays.own.map { ScreenProjector(shot: $0, size: viewSize) }
        frame.sticks = sticks?.sticks ?? [:]
        let previousCombo = hud.combo.current, wasHot = hud.isHot
        hud.update(frame)
        mission?.observe(events, in: live, kind: { ownership.window($0)?.kind }, owns: { ownership.owns($0, in: live) })
        // Nothing to aim at until a big play is over.
        var litGlow = (live.bigPlay != nil ? nil : pad.map { pad in
            let drawn = SceneMapping.interpolated(prev: client.previous, cur: live, alpha: client.alpha)
            return glow.frame(live: live, drawn: drawn, drawnTick: f.time / Tuning.dt, ownership: ownership, choice: pad.choice,
                              time: realTime)
        }) ?? GlowState()
        if let drill, let camp {
            let latest = drill.session.status
            if latest != camp.status {
                let addedReps = max(0, latest.repsCompleted - lastDrillReps)
                if addedReps > 0 {
                    lastDrillReps = latest.repsCompleted
                    if let unlocked = CampProgress.shared.record(status: latest, addedReps: addedReps) {
                        camp.unlockedTier = unlocked
                    }
                    haptics?.play([Haptics.Pulse(style: .rigid, intensity: 0.75)])
                }
                camp.status = latest
                if latest.isComplete && !reportedDrillMastery {
                    reportedDrillMastery = true
                    if camp.unlockedTier == nil {
                        camp.unlockedTier = CampProgress.shared.record(status: latest)
                    }
                    haptics?.play([Haptics.Pulse(style: .heavy, intensity: 1.0)])
                    sounds.play([.perfect, .crowd(level: 0.9), .whistle(.matchEnd)], rate: 1)
                    if let mission {
                        CampProgress.shared.masterBelow(latest.spec.id)
                        endMission(mission.finishDrill(latest), after: 1.3)
                    }
                    loop?.pause()
                    freeze()
                }
            }
            if let tz = latest.targetZone, let ts = latest.targetSpot {
                litGlow.target = AimGlow.area(.serve, shot: .power, tz, PadAim(spot: ts, shot: .power), side: .home)
                litGlow.targetPulse = Float(0.5 + 0.5 * sin(realTime * 5.2))
            }
        }
        glowView.update(litGlow, view: view)
        let canSkip = human != nil && scenePlay.map { skipped != $0.dispute.startTick } == true
        argument.update(scenePlay, drawn: live, view: view, canSkip: canSkip)
        excludeRects()

        // A correction shows a play again: it's felt once.
        let felt = f.events.filter { if case .bigPlay(let p) = $0.event { hapticOnce.starts(p, live.bigPlays.contact) } else { true } }
        let pulses = bigPlays.feel(felt, ownership: ownership, in: live)
        haptics?.play(pulses)
        var cues = Sounds.cues(for: f.events, ownership: ownership) + bigPlays.takeCues()
        if mode.isArcade, hud.combo.current > previousCombo {
            cues.removeAll { $0 == .perfect }
            cues.append(.combo(hud.combo.current))
        }
        if hud.isHot, !wasHot {
            cues += [.ignite, .crowd(level: 0.8)]
            haptics?.play([Haptics.ignite])
        }
        if !mode.isDrill {
            let arguer = scenePlay.flatMap { p in live.motion[p.dispute.arguer].map { SIMD3<Float>($0.pos.x, 1.6, $0.pos.z) } }
            if officials.update(live, events: f.events, time: f.time, ball: scene.ballPosition,
                                overrides: scenePlay?.officials ?? [:], focus: arguer) {
                cues.append(.whistle(.serve))
            }
        }
        cues += argumentCues
        for s in squeaks.detect(prev: client.previous, cur: live, events: f.events, local: ownership.controlled(in: live)) {
            cues.append(.squeak(volume: Squeaks.volume(strength: s.strength, distance: simd_distance(s.position, shot.position))))
        }
        sounds.play(cues, rate: rate)

        let s = live
        guard Self.isOver(s) else {
            overSince = nil
            return
        }
        switch mode {
        case .solo, .arcade, .network:
            if !reportedOver, let w = s.score.winner {
                reportedOver = true
                if mode.isArcade, mission == nil { result.best = ArcadeBest.record(hud.combo.best) }
                result.winner = w
                endTimeOut()
                if let mission {
                    endMission(mission.finish(won: w == .home), after: 0.9)
                } else if w == mode.localSide, !mode.robotPlays {
                    onWin()
                }
            }
        case .drill:
            break
        case .autoplay, .assist:
            // Three seconds after match point, the next match.
            let since = overSince ?? s.time
            overSince = since
            if s.time - since > 3 {
                settings.seed &+= 1
                replace()
            }
        }
    }
}

extension MatchHost {
    /// A breath after the last point, then on with the story.
    func endMission(_ o: Outcome, after seconds: Double) {
        missionOver = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.onMissionOver(o)
        }
    }

    private static let log = Logger(subsystem: "com.conleychaos.spikejam", category: "assist")

    /// After each rally, what the robot thumbs have done so far.
    private func logDemo(_ events: [GameEvent]) {
        guard let demo, case .point(let winner, let reason)? = events.first(where: { if case .point = $0 { true } else { false } })
        else { return }
        let done = demo.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        Self.log.notice("\(winner == .home ? "home" : "away", privacy: .public) \(reason.rawValue, privacy: .public): \(done, privacy: .public)")
    }
}

/// The court's `ARView` (non-AR, as the spike proved), passing its touches on with their own
/// timestamps.
final class CourtARView: ARView {
    var onTouch: ((TouchPhase, CGPoint, Double, Int) -> Void)?

    enum TouchPhase { case began, moved, ended, cancelled }

    /// A finger's news.
    struct Finger: Equatable {
        var at: CGPoint
        var t: Double
        var key: Int
    }

    /// Always claim hit-testing directly on `CourtARView` so RealityKit's internal subviews
    /// (which default to `isMultipleTouchEnabled == false`) never swallow a second simultaneous
    /// thumb when both thumbs are on the screen.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, self.point(inside: point, with: event) else {
            return nil
        }
        return self
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        subview.isUserInteractionEnabled = false
        subview.isMultipleTouchEnabled = true
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        // Disable any built-in ARView gestures so simultaneous thumb holds never get cancelled.
        for g in gestureRecognizers ?? [] { g.isEnabled = false }
        for sub in subviews {
            sub.isUserInteractionEnabled = false
            sub.isMultipleTouchEnabled = true
        }
    }

    /// The order two thumbs' touches count in: as they happened, and at the very same time left
    /// before right. (They come as a set, in no order.)
    static func ordered(_ fingers: [Finger]) -> [Finger] {
        fingers.sorted { ($0.t, $0.at.x, $0.at.y, $0.key) < ($1.t, $1.at.x, $1.at.y, $1.key) }
    }

    private func forward(_ touches: Set<UITouch>, _ phase: TouchPhase) {
        let fingers = touches.map {
            Finger(at: $0.location(in: self), t: $0.timestamp,
                   key: Int(bitPattern: Unmanaged.passUnretained($0).toOpaque()))
        }
        for f in Self.ordered(fingers) { onTouch?(phase, f.at, f.t, f.key) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, .began) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, .moved) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, .ended) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { forward(touches, .cancelled) }
}

struct MatchARView: UIViewRepresentable {
    let host: MatchHost

    func makeUIView(context: Context) -> CourtARView {
        let view = CourtARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.isMultipleTouchEnabled = true
        view.isExclusiveTouch = false
        host.attach(to: view)
        return view
    }

    func updateUIView(_ view: CourtARView, context: Context) {}
}
