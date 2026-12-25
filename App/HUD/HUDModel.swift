import CoreGraphics
import Foundation
import Observation
import SpikeCore

/// The prompts, one word each (thumb controls spec §1): the floor and the corner hints show how.
enum Prompt {
    static let serve = "SERVE!"
    static let aim = "AIM!"
    static let pass = "PASS!"
    static let set = "SET!"
    static let block = "BLOCK!"
}

/// The new-player tips, shown cleanly under the top bar (never under thumbs) until learned.
enum Hint {
    /// Display name for a serve or attack shot in the top shot badge.
    static func shotName(_ kind: TouchKind, _ shot: Shot, dump: Bool = false) -> String? {
        if dump { return "DUMP" }
        switch kind {
        case .serve:
            return switch shot {
            case .power: "TOPSPIN"
            case .curveLeft: "CURVE ←"
            case .curveRight: "CURVE →"
            case .float, .tip: "FLOAT"
            default: nil
            }
        case .attack:
            return switch shot {
            case .power: "SPIKE"
            case .powerTip: "POWER TIP"
            case .tip: "TIP"
            case .downBall: "DOWN BALL"
            case .roll: "ROLL"
            case .tool: "TOOL"
            default: nil
            }
        default:
            return nil
        }
    }

    /// After this many GOOD-or-better uses of a touch, its top tip strip stops.
    static let enough = 5
}

/// How slow time looks: the court's edges go dark and cool, faintly, as if you were concentrating.
/// Nothing is ever hidden.
enum SlowLook {
    /// The corners' opacity at most.
    static let opacity = 0.3
    /// Time this slow is the most it shows.
    static let fullRate = 0.45
    /// The share of it while the decision is another phone's.
    static let theirs = 0.5
    /// How fast it comes and goes, in real seconds.
    static let easeSeconds = 0.12

    /// How much of it time running at `rate` calls for.
    static func wanted(rate: Double, yours: Bool) -> Double {
        min(max((1 - rate) / (1 - fullRate), 0), 1) * (yours ? 1 : theirs)
    }
}

/// A run of clean touches can span points. Only the local player's grades count.
struct ArcadeCombo: Equatable {
    private(set) var current = 0
    private(set) var best = 0
    private(set) var perfects = 0

    mutating func record(_ grade: Grade) {
        if grade == .perfect { perfects += 1 }
        current = grade == .perfect || grade == .good ? current + 1 : 0
        best = max(best, current)
    }
}

/// The longest combo in free play's Arcade: the one to beat.
enum ArcadeBest {
    static let key = "arcade.bestCombo"

    /// Keeps `combo` if it's the longest yet, and returns the best before it, if there was one.
    static func record(_ combo: Int, in defaults: UserDefaults = .standard) -> Int? {
        let before = defaults.integer(forKey: key)
        if combo > before { defaults.set(combo, forKey: key) }
        return before > 0 ? before : nil
    }
}

/// The score readout.
struct ScoreLine: Equatable {
    var home = 0
    var away = 0
    var serving: TeamSide = .home
    /// Jersey numbers shown a yellow card this set, by team (a warning, no penalty).
    var homeCards: [Int] = []
    var awayCards: [Int] = []
    var pointsToWin = 5

    func cards(_ side: TeamSide) -> [Int] { side == .home ? homeCards : awayCards }
}

/// Everything the HUD draws (spec §4.4), derived each frame from the match: the score, the
/// prompt, the timing ring, set labels with play names, the arrow over the player you control, the
/// thumbs' rings and corner hints, grade flashes, banners and the huddle on the court (your six
/// tagged, the ring around the one you tap). It never changes the match itself: its taps go out
/// through `send`, and only as `pick`, `call` and `ready`.
@MainActor
@Observable
final class HUDModel {
    struct RingState: Equatable {
        var center: CGPoint
        /// 1 as the window opens, 0 at the moment to act; below 0 once it's passed, as the ring
        /// shrinks through the target.
        var progress: Double
        /// Within the perfect window: the ring is green.
        var perfect: Bool
        /// 1 until the moment to act, then fading out over the LATE window.
        var opacity: Double = 1

        /// Decelerating ("hang-time") ring diameter: closes briskly from wide out, then slows as
        /// it approaches the target circle so timing the green sweet spot feels readable.
        static func easedDiameter(progress: Double, inner: CGFloat = 26, span: CGFloat = 88) -> CGFloat {
            if progress >= 0 {
                let eased = 0.55 * progress + 0.45 * progress * progress
                return inner + span * CGFloat(eased)
            }
            return max(inner + span * 0.55 * CGFloat(progress), 2)
        }
    }

    /// Gentle pulsing ready target shown over the server before you toss, so the serve timing
    /// location and how to start the toss are unmistakable.
    struct ServeReady: Equatable {
        var at: CGPoint
        var pulse: Double
        var label: String
    }

    /// A faint ring where a thumb came down.
    struct ThumbRing: Equatable, Identifiable {
        var thumb: PadThumb
        var center: CGPoint
        var direction: PadDirection?
        /// 1 while it's down, then fading out.
        var opacity: Double
        /// When it lifted.
        var liftedAt: Double?
        var id: PadThumb { thumb }
    }

    /// The active shot badge shown right beside the top prompt (never under thumbs).
    struct ShotBadge: Equatable {
        var text: String
        var shot: Shot
        var dump: Bool
        /// Highlighted brighter when the action thumb is actively held.
        var active: Bool
    }

    /// One compact item inside the top new-player tip strip.
    struct TipItem: Equatable, Identifiable {
        var id: String
        var text: String
        var active: Bool = false
    }

    /// New-player control tips strip tucked below the top bar, never in thumb zones.
    struct ControlTip: Equatable {
        var aimLabel: String?
        var items: [TipItem]
    }

    /// Projected trajectory preview of the active serve or attack shot on the court.
    struct ShotArc: Equatable {
        var points: [CGPoint]
        var shot: Shot
        var dump: Bool
        var active: Bool
    }

    struct SetLabel: Equatable, Identifiable {
        var id: AthleteID
        var call: PlayCall
        var text: String
        var at: CGPoint
        /// Live off this pass; grey when not.
        var live: Bool
        /// The set is going to them.
        var lit: Lit = .no
    }

    struct Banner: Equatable {
        var text: String
        var hot: Bool
        var serial: Int
        var until: Double
    }

    /// The referee's call, small under the point's word.
    struct PointCall: Equatable {
        var text: String
        var serial: Int
        var until: Double
        /// The big play's word it's under. It stays there once the word has gone.
        var word: BigWord?
    }

    /// Where the call goes in a view of `size`: under the word that's up, or where a banner's would be.
    static func callY(under word: BigWord?, _ size: CGSize) -> CGFloat {
        word.map { wordRect($0, size).maxY + 22 } ?? size.height * 0.42 + 52
    }

    /// A big play's word, as big as it gets.
    struct BigWord: Equatable {
        var text: String
        var pool: BigPlay.Kind.Pool
        /// In degrees.
        var tilt: Double
        /// Over the ball or under it, so never on it.
        var high: Bool
        var serial: Int
    }

    struct Flash: Equatable, Identifiable {
        var id: Int
        var text: String
        var perfect: Bool
        /// A perfect pass.
        var dime = false
        /// The touch that set your team on fire.
        var hot = false
        var at: CGPoint
        var until: Double
        /// Fading as its time runs out.
        var opacity: Double = 1
    }

    /// What a slice of the huddle's ring does.
    enum SliceKind: Hashable {
        /// Play as this player.
        case me
        /// Follow the ball: play whoever touches it next.
        case ball
        /// This player runs that play.
        case play(PlayCall)
    }

    /// A round button in the ring around a player.
    struct Slice: Equatable, Identifiable {
        var kind: SliceKind
        var label: String
        /// The current pick or play.
        var checked: Bool
        /// ME on a player a teammate plays.
        var locked: Bool
        /// The controller's stick is on it.
        var selected = false
        /// From the ring's center, on screen.
        var offset: CGPoint = .zero
        var id: SliceKind { kind }
    }

    /// The ring of buttons open around one of your players.
    struct RadialRing: Equatable {
        var athlete: AthleteID
        var center: CGPoint
        var slices: [Slice]
    }

    /// A play drawn on the court: the approach from where it starts to the set's spot.
    struct PlayPreview: Equatable {
        var call: PlayCall
        var from: CGPoint
        var to: CGPoint
        /// Where the set is hit, in the air.
        var set: CGPoint
    }

    /// The huddle on the court (radial huddle design): your six where the rotation puts them,
    /// tagged "#7 · 4", and the ring around the one you tapped. The countdown and READY sit in
    /// the top bar.
    struct HuddleModel: Equatable {
        struct Player: Equatable, Identifiable {
            var id: AthleteID
            var number: Int
            /// "#7 · 4" for an attacker, "#7" for someone with no plays.
            var tag: String
            var head: CGPoint
            var body: CGPoint
            var floor: CGPoint
            /// Where the tag goes: over their head, nudged up clear of the tags in front.
            var tagAt: CGPoint
            var call: PlayCall?
            /// You play as them.
            var me: Bool
            /// A teammate on another phone plays them: their nickname.
            var takenBy: String?
        }

        var players: [Player]
        var ring: RadialRing?
        var preview: PlayPreview?
        /// The controller's highlight.
        var highlight: AthleteID?
        var ballPicked: Bool
        /// 1 as it opens, 0 as the serve comes.
        var fraction: Double
        var ready: Bool
        var serving: Bool
        /// A play's one-line meaning, after a long press.
        var meaning: String?
    }

    /// Where one of your players stands on screen.
    struct PlayerSpot: Equatable {
        var head: CGPoint
        var body: CGPoint
        var floor: CGPoint
    }

    // MARK: What's drawn

    var arcade = false
    var combo = ArcadeCombo()
    /// Clean touches in a row that set your team on fire, in one-tap play, and whether they're on fire now.
    var fireAt: Int?
    var isHot = false
    var tapNow = false
    var spikeRush: Double = 0
    var prompt: String?
    var shotBadge: ShotBadge?
    var tip: ControlTip?
    var shotArc: ShotArc?
    var serveReady: ServeReady?
    var ring: RingState?
    /// A faint marker where the ball you receive or dig comes down.
    var landing: CGPoint?
    var setLabels: [SetLabel] = []
    var thumbs: [ThumbRing] = []
    var arrowAthlete: AthleteID?
    var arrowAt: CGPoint?
    var huddle: HuddleModel?
    /// You follow the ball (a small ball sits by the score).
    var followsBall = false
    var score = ScoreLine()
    var banner: Banner?
    /// Why the last point was one, when the ball's landing alone doesn't say (`Officiating.words`).
    var call: PointCall?
    var bigWord: BigWord?
    /// The first frames of a match.
    private(set) var warmsWords = true
    /// How much of slow time's look (`SlowLook`) is on, 0...1.
    var slow: Double = 0
    var flashes: [Flash] = []
    /// Where the fixed pieces sit for the view's size.
    var layout = HUDLayout(size: .zero)

    // MARK: Wiring

    let human: HumanID?
    @ObservationIgnored let ownership: HumanOwnership
    /// Sends an action the huddle made (the client loop's send, at now). Only `pick`, `call` and
    /// `ready`: nothing in the HUD switches players mid-rally.
    @ObservationIgnored var send: ((InputAction) -> Void)?
    /// A teammate's nickname, for the badge over the player they took (two phones on a team).
    @ObservationIgnored var nickname: @MainActor (HumanID) -> String? = { _ in nil }
    /// Which side of the screen the thumbs are on.
    @ObservationIgnored var swapped: () -> Bool = { FeelSettings.swapThumbs() }
    /// Optional Skills Camp filter: only draw set labels over active drill hitters.
    @ObservationIgnored var allowedHitters: Set<AthleteID>?
    /// Where the good uses of each touch are kept, so its hints stay gone; nil keeps them for this
    /// match only.
    @ObservationIgnored var defaults: UserDefaults? {
        didSet { goodUses = [:] }
    }
    @ObservationIgnored private var goodUses: [TouchKind: Int] = [:]
    @ObservationIgnored private var serial = 0
    /// The play whose word is up (or was), and the real step it goes.
    @ObservationIgnored private var wordPlay: (play: BigPlay, until: Int)?
    @ObservationIgnored private var frames = 0
    /// A banner waiting for the word to go.
    @ObservationIgnored private var heldBanner: (text: String, hot: Bool)?
    /// The newest flight and the rally's last error, for the call.
    @ObservationIgnored private var lastFlight: Flight?
    @ObservationIgnored private var lastError: (kind: TouchKind, team: TeamSide, error: TouchError)?
    /// Calls and picks tapped but not yet in the state, so the ring shows them at once.
    @ObservationIgnored var pendingCalls: [AthleteID: PlayCall] = [:]
    @ObservationIgnored var pendingPick: Pick?
    @ObservationIgnored var readyTapped = false
    @ObservationIgnored var meaningFor: (text: String, until: Double)?
    /// The player whose ring is open, the slice being pressed (or the stick is on), the play
    /// shown on the court after a pick, and the controller's highlight.
    @ObservationIgnored var openAthlete: AthleteID?
    @ObservationIgnored var pressed: SliceKind?
    @ObservationIgnored var shown: (call: PlayCall, athlete: AthleteID, until: Double)?
    @ObservationIgnored var highlight: AthleteID?
    @ObservationIgnored var stickArmed = true
    /// Your six on screen this frame, and the camera they were drawn with.
    @ObservationIgnored var spots: [AthleteID: PlayerSpot] = [:]
    @ObservationIgnored var projector: ScreenProjector?
    @ObservationIgnored var viewSize: CGSize = .zero
    @ObservationIgnored private(set) var live: GameState?
    /// The real match time: what's timed here runs on it, not on play time.
    @ObservationIgnored var now: Double = 0

    init(human: HumanID?, ownership: HumanOwnership) {
        self.human = human
        self.ownership = ownership
    }

    /// One frame of the match.
    struct Frame {
        /// The client loop's newest state, and the events of the steps it just took.
        var live: GameState
        var events: [GameEvent] = []
        /// The state a play tick before it: what's drawn is `alpha` of the way from there.
        var previous: GameState
        var alpha: Double = 1
        /// The big play on now is for good (`ClientLoop.isConfirmed`).
        var confirmed = true
        /// Where the ball is drawn.
        var ball: SIMD3<Float>?
        /// How far off their place players are drawn, to reach a ball.
        var offsets: [AthleteID: SIMD3<Float>] = [:]
        /// The big play's own view, which the camera is in or going in to: where its word is placed by.
        var framing: ScreenProjector?
        /// The big play's effect wants its word under the ball.
        var wordBelow = false
        /// The live match's real time: the clock touches are judged on.
        var time: Double
        var view: ScreenProjector?
        /// How fast play time runs now: 1 is full speed.
        var rate: Double = 1
        /// What the thumbs are choosing.
        var choice: ActionPad.Choice?
        /// The thumbs on the glass.
        var sticks: [PadThumb: ThumbSticks.Stick] = [:]

        init(live: GameState, events: [GameEvent] = [], time: Double? = nil, view: ScreenProjector? = nil,
             choice: ActionPad.Choice? = nil) {
            self.live = live
            self.events = events
            previous = live
            self.time = time ?? live.realTime
            self.view = view
            self.choice = choice
        }
    }

    func update(_ f: Frame) {
        live = f.live
        frames += 1
        if warmsWords, frames > 20 { warmsWords = false }
        let elapsed = min(max(f.time - now, 0), 0.1)
        now = f.time
        let s = f.live
        // No aiming, and nothing but the play to look at, until it's over and the camera is back.
        let playing = s.bigPlay != nil
        let side = ownership.localSide

        let cards = { (side: TeamSide) in
            s.disputes.cards.filter { $0.team == side }.map { s.rosters[side.rawValue][$0].number }
        }
        set(\.score, ScoreLine(home: s.score.points(.home), away: s.score.points(.away), serving: s.score.serving,
                               homeCards: cards(.home), awayCards: cards(.away), pointsToWin: s.settings.pointsToWin))

        // Where each drawn player stands on screen, above their head.
        let a = Float(max(f.alpha, 0))
        func head(_ id: AthleteID, lift: Float = 0.5) -> CGPoint? {
            guard let view = f.view, let m = s.motion[id] else { return nil }
            let before = f.previous.motion[id] ?? m
            let p = SceneMapping.lerp(before.pos, m.pos, a)
            let h = s.rosters[id.team.rawValue][id].heightM
            let off = f.offsets[id] ?? .zero
            return view.point(Vec2(x: p.x + off.x, z: p.z + off.z), height: h + lift)
        }
        func floor(_ id: AthleteID) -> CGPoint? {
            guard let view = f.view, let m = s.motion[id] else { return nil }
            return view.point(m.pos, height: 0)
        }

        // Your toss in the air: its ring and ball get the space over the server's head.
        let tossing = ownership.next?.kind == .serve ? s.serveToss?.server : nil
        var huddling = false
        if case .huddle = s.phase { huddling = true }

        let controlled = ownership.controlled(in: s)
        set(\.arrowAthlete, controlled)

        // The window you act on next: its prompt and ring.
        var prompt: String?
        var ring: RingState?
        var serveReady: ServeReady?
        var landing: CGPoint?
        if playing {
            // The next touch's comes up after it.
        } else if let w = ownership.next, s.phase == .rally {
            let toss = w.kind == .serve ? s.serveToss?.toss : nil
            switch w.kind {
            case .serve:
                prompt = toss == nil ? Prompt.serve : Prompt.aim
            case .attack:
                prompt = Prompt.aim
            case .receive, .dig:
                prompt = Prompt.pass
            case .set:
                prompt = Prompt.set
            case .block:
                prompt = Prompt.block
            }
            if w.kind == .serve {
                // The serve's ring closes on the ball, at the contact point the toss rises to,
                // from the toss to the contact. Before you toss, show a pulsing ready target there.
                if let center = ringCenter(w, s, f.view) {
                    if let toss {
                        ring = Self.ring(for: w, at: center, time: f.time, start: toss.start.time, contact: toss.contactTime)
                    } else {
                        let pulse = 0.5 + 0.5 * sin(f.time * 5.0)
                        serveReady = ServeReady(at: center, pulse: pulse,
                                                label: swapped() ? "HOLD L TO TOSS" : "HOLD R TO TOSS")
                    }
                }
            } else {
                if let center = ringCenter(w, s, f.view) {
                    ring = Self.ring(for: w, at: center, time: f.time)
                }
            }
            if w.kind == .receive || w.kind == .dig, let b = s.ball, let view = f.view {
                landing = view.point(b.position(at: b.endTime).xz, height: 0)
            }
        } else if let side, s.phase == .rally, let c = s.pending, c.team == side.other,
                  c.kind == .receive || c.kind == .dig || c.kind == .set {
            // Your read moves the block.
            prompt = Prompt.block
        }
        if arcade {
            prompt = nil
            var ready = false
            if let w = ownership.next, !playing, s.phase == .rally {
                if w.kind == .serve && s.serveToss == nil {
                    prompt = "TAP ANYWHERE TO TOSS"
                } else {
                    let action: String = switch w.kind {
                    case .serve: "SERVE"
                    case .receive, .dig: "SAVE"
                    case .set: "SET UP"
                    case .attack: "SPIKE"
                    case .block: "BLOCK"
                    }
                    let act = w.kind == .serve ? s.serveToss?.toss.contactTime ?? w.actTime : w.actTime
                    let tapped = f.choice?.contact == w.id && f.choice?.actionDown == true
                    if tapped || f.time > act + Tuning.goodWindow {
                        ring = nil
                    } else {
                        ready = act - f.time <= ActionPad.earlyLine
                        prompt = ready ? "TAP TO " + action : action + "  ·  TAP ON GREEN"
                        ring?.perfect = ready
                    }
                }
            }
            set(\.tapNow, ready)
        }
        set(\.prompt, prompt)
        set(\.serveReady, serveReady)
        set(\.ring, ring)

        // In the huddle the ME badge marks them instead. It's never over the ball, or where the ball
        // is met.
        let drawnTime = SceneMapping.renderTime(prev: f.previous, cur: s, alpha: f.alpha)
        // Animate on play time, synchronized with the ball, even through hit-stop.
        var rush = 0.0
        if !playing, let flight = s.ball, let swing = s.notes.swing,
           swing.shot == .power, swing.hitter == s.lastTouch {
            let age = drawnTime - flight.startTime
            if age >= 0 { rush = max(0, 1 - age / 0.24) }
        }
        set(\.spikeRush, rush)
        let ball = s.ball.flatMap { b in f.view?.point(b.position(at: min(max(drawnTime, b.startTime), b.endTime))) }
        func isClear(_ p: CGPoint) -> Bool {
            [ball, ring?.center].compactMap { $0 }.allSatisfy { hypot($0.x - p.x, $0.y - (p.y - 7)) > Self.arrowClear }
        }
        let arrow = huddling || playing || (arcade && serveReady != nil) ? nil : controlled.flatMap { $0 == tossing ? nil : head($0, lift: 0.95) }
        set(\.arrowAt, arrow.flatMap { isClear($0) ? $0 : nil })
        set(\.landing, landing)

        // Set labels over your hitters while your side's set is coming.
        var labels: [SetLabel] = []
        if !arcade, let side, !playing, s.phase == .rally, let c = s.pending, c.kind == .set, c.team == side {
            for l in Self.setLabels(s, team: side) {
                if let allowedHitters, !allowedHitters.contains(l.id) { continue }
                guard let at = head(l.id, lift: 0.9) else { continue }
                var label = SetLabel(id: l.id, call: l.call, text: l.call.display, at: at, live: l.live)
                if let choice = f.choice, choice.contact == c.id, choice.hitter == l.id { label.lit = choice.pushed ? .pushed : .auto }
                labels.append(label)
            }
        }
        set(\.setLabels, labels)

        let yours = ownership.open.values.contains { $0.kind != .serve }
        let want = s.phase == .rally && !playing ? SlowLook.wanted(rate: f.rate, yours: yours) : 0
        let eased = slow + (want - slow) * (1 - exp(-elapsed / SlowLook.easeSeconds))
        set(\.slow, want == 0 && eased < 0.01 ? 0 : eased)

        set(\.thumbs, thumbRings(f))
        set(\.shotBadge, playing || arcade ? nil : shotBadge(s, f.choice))
        set(\.tip, playing || arcade ? nil : controlTip(s, f.choice))
        set(\.shotArc, playing || (arcade && serveReady != nil) ? nil : shotArc(s, f.choice, view: f.view))

        // Your team catches fire on the touch itself: it says so in place of the grade.
        let lit = !isHot && OnFire.comboIsHot(s)
        set(\.fireAt, s.settings.comboFire)
        set(\.isHot, OnFire.comboIsHot(s))

        // Grades, as they're judged.
        var flashes = self.flashes.filter { $0.until > f.time }
        for e in f.events {
            guard case .judged(let id, let grade) = e, let w = ownership.window(id) else { continue }
            serial += 1
            let at = ringCenter(w, s, f.view) ?? w.athlete.flatMap(floor) ?? CGPoint(x: 0, y: 0)
            flashes.append(Flash(id: serial, text: lit ? Self.fireWord : Self.name(grade), perfect: grade == .perfect, hot: lit,
                                 at: Self.beside(at, in: f.view?.size ?? viewSize),
                                 until: f.time + (lit ? Self.dimeSeconds : Self.flashSeconds)))
            if arcade {
                combo.record(grade)
            } else if grade == .perfect || grade == .good {
                countGoodUse(w.kind)
            }
        }
        // A perfect pass, over the passer.
        for case .dime(let id) in f.events {
            guard let at = head(id, lift: 0.7) else { continue }
            serial += 1
            flashes.append(Flash(id: serial, text: BigPlayWords.dime, perfect: false, dime: true,
                                 at: CGPoint(x: at.x, y: max(at.y, layout.topBand + 18 * layout.scale)), until: f.time + Self.dimeSeconds))
        }
        for i in flashes.indices { flashes[i].opacity = min(1, (flashes[i].until - f.time) / (Self.flashSeconds / 2)) }
        set(\.flashes, flashes)

        let placed = f.ball.flatMap { (f.framing ?? f.view)?.point($0) } ?? ball
        bigWord(f, placed)
        if playing || bigWord != nil { clearFlashes(of: placed) }

        // Banners: a big play's point has its word instead, and the rest wait for that to go.
        var banner = self.banner.flatMap { $0.until > f.time ? $0 : nil }
        for e in f.events {
            if case .point = e, s.bigPlays.newest?.kind.endsPoint == true { continue }
            if case .fire(let id, on: true) = e, arcade {
                // Yours went up with the touch. Theirs needs telling apart from it.
                if id.team != side { heldBanner = (Self.theirFireWord, false) }
            } else if let (text, hot) = Self.banner(for: e) {
                heldBanner = (text, hot)
            }
        }
        if let held = heldBanner, bigWord == nil, !playing {
            heldBanner = nil
            serial += 1
            banner = Banner(text: held.text, hot: held.hot, serial: serial, until: f.time + 1.4)
        }
        set(\.banner, banner)
        var said = pointCall(f) ?? call.flatMap { $0.until > f.time ? $0 : nil }
        if let bigWord { said?.word = bigWord }
        // The huddle and an argument have the screen to themselves.
        switch s.phase {
        case .huddle, .dispute, .preServe: said = nil
        default: break
        }
        set(\.call, said)

        // Where your six stand on screen, for the huddle's tags and ring.
        var spots: [AthleteID: PlayerSpot] = [:]
        if huddling, let side, let view = f.view {
            for (_, id) in s.lineups[side.rawValue].onCourt(isServing: s.isServing(side)) {
                guard let top = head(id), let m = s.motion[id], let feet = view.point(m.pos, height: 0),
                      let mid = view.point(m.pos, height: 1.0) else { continue }
                spots[id] = PlayerSpot(head: top, body: mid, floor: feet)
            }
        }
        self.spots = spots
        viewSize = f.view?.size ?? viewSize
        projector = f.view
        if arcade {
            if !huddling { readyTapped = false }
        } else {
            updateHuddle(s)
        }
        set(\.followsBall, human.flatMap { s.human($0) }.map { (pendingPick ?? $0.current) == .ball } ?? false)
    }

    /// A new match: its clock starts over, so what was timed on the last one's would stay up.
    func startOver() {
        combo = ArcadeCombo()
        isHot = false
        tapNow = false
        readyTapped = false
        set(\.banner, nil)
        set(\.call, nil)
        lastFlight = nil
        lastError = nil
        set(\.bigWord, nil)
        wordPlay = nil
        heldBanner = nil
        set(\.flashes, [])
        set(\.thumbs, [])
        set(\.slow, 0)
        shown = nil
        meaningFor = nil
        now = 0
    }

    /// Assigns only on change, so SwiftUI redraws only what moved.
    func set<T: Equatable>(_ path: ReferenceWritableKeyPath<HUDModel, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    // MARK: The big plays' words

    /// How long a point's word stays up after its play, in real steps: into the dead ball.
    static let wordLinger = 30
    /// How long before control is back the word of a play in a rally goes, in real steps: it takes
    /// `wordOutSeconds` to fade.
    static let wordOut = 14
    static let wordOutSeconds = 0.15
    /// How long DIME! is up.
    static let dimeSeconds = 1.1

    /// The word for the big play on now, or the one that just won the point: as it's touched, or as it
    /// lands; once it's for good; and gone before you have control.
    private func bigWord(_ f: Frame, _ ball: CGPoint?) {
        let s = f.live
        if let w = wordPlay, s.step >= w.until || !Self.same(s.bigPlays.newest, w.play) || s.step < w.play.startStep {
            set(\.bigWord, nil)
            if !Self.same(s.bigPlays.newest, w.play) { wordPlay = nil }
        }
        if let p = s.bigPlay, f.confirmed, !Self.same(wordPlay?.play, p), !p.kind.endsPoint || s.phase != .rally {
            // It's on its way out `wordOut` before control is back. Confirmed later than that, it isn't shown.
            let until = p.endStep + (p.kind.endsPoint ? Self.wordLinger : -Self.wordOut)
            if s.step < until { show(p, until: until, ball, f) }
        }
        // The host said it's a point after the play was over: that's for good.
        for case .point in f.events {
            guard let p = s.bigPlays.newest, p.kind.endsPoint, s.step >= p.endStep, !Self.same(wordPlay?.play, p) else { continue }
            show(p, until: s.step + 2 * Self.wordLinger, ball, f)
        }
        // Once the play is over it stays put, wherever the camera has gone.
        if let w = bigWord, let ball, s.bigPlay != nil, f.view?.size.height ?? 0 > 0 {
            let box = Self.wordRect(w, layout.size)
            if box.insetBy(dx: -6, dy: -6).contains(ball) {
                var moved = w
                moved.high.toggle()
                if !Self.wordRect(moved, layout.size).insetBy(dx: -6, dy: -6).contains(ball) { set(\.bigWord, moved) }
            }
        }
    }

    private func show(_ p: BigPlay, until: Int, _ ball: CGPoint?, _ f: Frame) {
        serial += 1
        wordPlay = (p, until)
        let height = f.view?.size.height ?? layout.size.height
        // Over the ball, with room for it.
        let high = f.wordBelow ? false : ball.map { $0.y > height * 0.4 } ?? true
        let tilt = Double((p.wordRoll / 16) % 15) - 7
        set(\.bigWord, BigWord(text: BigPlayWords.word(p), pool: p.kind.pool, tilt: abs(tilt) < 2 ? tilt + 4 : tilt, high: high, serial: serial))
    }

    /// The same play, if a correction moved it a little.
    private static func same(_ a: BigPlay?, _ b: BigPlay) -> Bool {
        a?.isSame(as: b) ?? false
    }

    /// Where a grade stays on screen while a big play is on: where it came up, but off the word and the
    /// ball, wherever the camera has gone.
    private func clearFlashes(of ball: CGPoint?) {
        let size = layout.size, k = layout.scale, half = Self.flashHalf * k
        guard size.height > 0 else { return }
        var moved = flashes
        for i in moved.indices {
            var at = moved[i].at
            at.x = min(max(at.x, half), size.width - half)
            at.y = min(max(at.y, layout.topBand + 16 * k), size.height * Self.flashBottom)
            if let w = bigWord {
                let box = Self.wordRect(w, size).insetBy(dx: -half, dy: -14 * k)
                if box.contains(at) { at.y = w.high ? box.maxY : box.minY }
            }
            if let ball, hypot(at.x - ball.x, at.y - ball.y) < 60 * k {
                at.x = ball.x + (ball.x < size.width / 2 ? 1 : -1) * Self.flashOffset * 1.3 * k
            }
            at.x = min(max(at.x, half), size.width - half)
            at.y = max(at.y, layout.topBand + 16 * k)
            moved[i].at = at
        }
        set(\.flashes, moved)
    }

    static let wordSize: CGFloat = 86

    /// Where a word goes in a view of `size`, about: kept clear of the lower thumb zones.
    static func wordRect(_ w: BigWord, _ size: CGSize) -> CGRect {
        let width = min(CGFloat(w.text.count) * wordSize * 0.66, size.width * 0.9), height = wordSize * 1.05
        let y = size.height * (w.high ? 0.205 : 0.62)
        return CGRect(x: size.width / 2 - width / 2, y: y - height / 2, width: width, height: height)
    }

    // MARK: Pieces

    /// How near the ball, or where it's met, the arrow may be.
    static let arrowClear: CGFloat = 34

    /// How far from the ball a grade is, off to the side: the ball goes up, down or over the net from
    /// where it's met, hardly ever flat across the screen.
    static let flashOffset: CGFloat = 72
    /// And how far down, off their floor over the net.
    static let flashDrop: CGFloat = 34
    /// The lowest one, as a share of the screen: strictly above the lower thumb zones.
    static let flashBottom: CGFloat = 0.62
    static let flashSeconds = 0.8
    static let fireWord = "ON FIRE!"
    static let theirFireWord = "THEY'RE ON FIRE"
    /// Half a grade's width.
    static let flashHalf: CGFloat = 52

    /// Where a grade for a touch at `p` goes: beside it, away from the middle, or on the inside when
    /// there's no room; a little lower, and below the top band.
    static func beside(_ p: CGPoint, in size: CGSize) -> CGPoint {
        let layout = HUDLayout(size: size), k = layout.scale
        let flashHalf = flashHalf * k, flashOffset = flashOffset * k
        let out: CGFloat = p.x < size.width / 2 ? -1 : 1
        var x = p.x + out * flashOffset
        if x < flashHalf || x > size.width - flashHalf { x = p.x - out * flashOffset }
        return CGPoint(x: x, y: min(max(p.y + flashDrop * k, layout.topBand + 16 * k), size.height * flashBottom))
    }

    /// The active shot pill beside the top prompt, while a serve, attack, or setter dump is live.
    private func shotBadge(_ s: GameState, _ choice: ActionPad.Choice?) -> ShotBadge? {
        guard let w = ownership.next, s.phase == .rally else { return nil }
        let c = choice.flatMap { $0.contact == w.id && $0.kind == w.kind ? $0 : nil }
        let shot = c?.shot ?? .power
        let dump = c?.dump ?? false
        guard let text = Hint.shotName(w.kind, shot, dump: dump) else { return nil }
        return ShotBadge(text: text, shot: shot, dump: dump, active: c?.actionDown == true)
    }

    /// The compact new-player control tip strip tucked under the top bar (never under thumbs),
    /// auto-hiding once the player has `Hint.enough` good uses of this touch kind.
    private func controlTip(_ s: GameState, _ choice: ActionPad.Choice?) -> ControlTip? {
        guard s.phase == .rally else { return nil }
        let swap = swapped()
        let aimSide = swap ? "R" : "L"
        let actSide = swap ? "L" : "R"
        if let w = ownership.next {
            guard uses(w.kind) < Hint.enough else { return nil }
            let c = choice.flatMap { $0.contact == w.id && $0.kind == w.kind ? $0 : nil }
            let down = c?.actionDown == true
            switch w.kind {
            case .serve:
                let tossed = s.serveToss != nil
                return ControlTip(
                    aimLabel: "\(aimSide) AIM",
                    items: [
                        TipItem(id: "topspin", text: tossed ? "\(actSide) RELEASE GREEN" : "\(actSide) HOLD TOSS", active: down && c?.shot == .power),
                        TipItem(id: "curveL", text: "← CURVE", active: down && c?.shot == .curveLeft),
                        TipItem(id: "curveR", text: "CURVE →", active: down && c?.shot == .curveRight),
                        TipItem(id: "float", text: "↓ FLOAT", active: down && c?.shot == .float),
                    ])
            case .attack:
                return ControlTip(
                    aimLabel: "\(aimSide) AIM",
                    items: [
                        TipItem(id: "spike", text: "TAP / \(actSide) HOLD SPIKE", active: down && c?.shot == .power),
                        TipItem(id: "powerTip", text: "↑ PWR TIP", active: down && c?.shot == .powerTip),
                        TipItem(id: "downBall", text: "↔ DOWN", active: down && c?.shot == .downBall),
                        TipItem(id: "tip", text: "↓ TIP", active: down && c?.shot == .tip),
                    ])
            case .set:
                var items = [TipItem(id: "set", text: "TAP ANYWHERE TO SET", active: down && c?.dump != true)]
                if AimPad.canDump(s, contact: w.id) {
                    items.append(TipItem(id: "dump", text: "\(actSide) ↓ DUMP", active: down && c?.dump == true))
                }
                return ControlTip(aimLabel: "\(aimSide) HITTER", items: items)
            case .receive, .dig:
                return ControlTip(aimLabel: nil, items: [TipItem(id: "pass", text: "TAP ANYWHERE ON GREEN", active: down)])
            case .block:
                return ControlTip(aimLabel: "\(aimSide) READ", items: [TipItem(id: "block", text: "\(actSide) TAP JUMP", active: down)])
            }
        }
        if let side = ownership.localSide, let c = s.pending, c.team == side.other,
           c.kind == .receive || c.kind == .dig || c.kind == .set, uses(.block) < Hint.enough {
            return ControlTip(aimLabel: "\(aimSide) READ HITTER", items: [TipItem(id: "jump", text: "\(actSide) TAP TO BLOCK", active: false)])
        }
        return nil
    }

    /// Projected trajectory curve on the court so the player sees spin, curve, float, tip, power
    /// tip, or down ball immediately without reading or looking at their thumbs.
    private func shotArc(_ s: GameState, _ choice: ActionPad.Choice?, view: ScreenProjector?) -> ShotArc? {
        guard let view, let w = ownership.next, s.phase == .rally,
              let side = ownership.localSide, let c = choice,
              c.contact == w.id, c.kind == w.kind, let aim = c.aim else { return nil }
        guard w.kind == .serve || w.kind == .attack || (w.kind == .set && c.dump) else { return nil }
        let from: Vec3
        if w.kind == .serve {
            guard let server = w.athlete, let m = s.motion[server] else { return nil }
            let c = SceneMapping.tossContact(m.pos, team: side, game: s.settings.gameType)
            from = Vec3(x: c.x, y: c.y, z: c.z)
        } else if let b = s.ball {
            let contact = Double(s.slow.tick(atStep: w.contactStep)) * Tuning.dt
            from = b.position(at: min(contact, b.endTime))
        } else if let hitter = w.athlete, let m = s.motion[hitter] {
            from = m.pos.atHeight(s.settings.gameType.netHeight + 0.5)
        } else {
            return nil
        }
        let shot = aim.shot
        let clearance = s.settings.gameType.netHeight + Tuning.netClearanceMargin
        let (duration, curve, wobble): (Double, Vec3, Float) = switch w.kind {
        case .serve:
            switch shot {
            case .power: (0.85, Vec3(x: 0, y: Tuning.topspinServeCurve, z: 0), 0)
            case .curveLeft: (0.95, Vec3(x: 0, y: 0, z: side.dir * Tuning.serveCurveMeters), 0)
            case .curveRight: (0.95, Vec3(x: 0, y: 0, z: -side.dir * Tuning.serveCurveMeters), 0)
            case .float, .tip: (1.05, Vec3(x: 0, y: 0, z: 0), side.dir * Tuning.floatServeWobble)
            default: (0.9, Vec3(x: 0, y: 0, z: 0), 0)
            }
        case .attack, .set:
            switch shot {
            case .tip: (Tuning.tipDuration, Vec3(x: 0, y: 0, z: 0), 0)
            case .powerTip: (Tuning.powerTipDuration(s.settings.gameType), Vec3(x: 0, y: 0, z: 0), 0)
            case .downBall: (Tuning.downBallDuration, Vec3(x: 0, y: Tuning.downBallTopspin, z: 0), 0)
            default: (Tuning.attackDuration, Vec3(x: 0, y: 0, z: 0), 0)
            }
        default:
            (0.6, Vec3(x: 0, y: 0, z: 0), 0)
        }
        let flight = Flight.makeClearing(from: from, to: aim.spot.atHeight(0.05), duration: duration, startTime: 0,
                                         netClearance: clearance, curve: curve, wobble: wobble)
        let steps = 16
        var pts: [CGPoint] = []
        pts.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = flight.duration * Double(i) / Double(steps)
            if let p = view.point(flight.position(at: t)) { pts.append(p) }
        }
        guard pts.count >= 2 else { return nil }
        return ShotArc(points: pts, shot: shot, dump: c.dump, active: c.actionDown || c.pushed)
    }

    /// The GOOD-or-better uses of a touch so far.
    private func uses(_ kind: TouchKind) -> Int {
        if let n = goodUses[kind] { return n }
        let n = defaults.map { FeelSettings.goodUses(kind, in: $0) } ?? 0
        goodUses[kind] = n
        return n
    }

    private func countGoodUse(_ kind: TouchKind) {
        guard uses(kind) < Hint.enough else { return }
        goodUses[kind] = uses(kind) + 1
        if let defaults { FeelSettings.countGoodUse(kind, in: defaults) }
    }

    /// How long a lifted thumb's ring takes to go.
    static let thumbFade = 0.25

    /// The rings under the thumbs on the glass, and of those just lifted.
    private func thumbRings(_ f: Frame) -> [ThumbRing] {
        [PadThumb.aim, .action].compactMap { thumb in
            if let stick = f.sticks[thumb] {
                return ThumbRing(thumb: thumb, center: stick.center, direction: stick.push.direction, opacity: 1)
            }
            guard var old = thumbs.first(where: { $0.thumb == thumb }) else { return nil }
            let lifted = old.liftedAt ?? f.time
            // A new match starts its clock over; a guest's can slip back a little.
            guard f.time > lifted - 1 else { return nil }
            old.liftedAt = lifted
            old.opacity = min(1, 1 - (f.time - lifted) / Self.thumbFade)
            return old.opacity > 0 ? old : nil
        }
    }

    /// The ring for window `w` at real time `time`: it closes over the last `ringLead` seconds
    /// to the moment to act (a serve's, from `start`, the toss, to `contact`, when the toss
    /// reaches the contact point), and is green within the perfect window either side of it.
    /// Past the moment it shrinks through the target and fades over the LATE window.
    static func ring(for w: OwnedWindow, at center: CGPoint, time: Double, start: Double? = nil,
                     contact: Double? = nil) -> RingState {
        let act = contact ?? w.actTime
        let lead = max(min(act - (start ?? w.openedTime), ringLead), 0.25)
        let progress = min(max((act - time) / lead, -0.25), 1)
        let off = abs(time - act)
        // Whole microseconds decide, as the judge rounds.
        let perfect = (off * 1_000_000).rounded() <= Tuning.perfectWindow * 1_000_000
        let opacity = time <= act ? 1 : max(0, 1 - (time - act) / Tuning.earlyLateWindow)
        return RingState(center: center, progress: progress, perfect: perfect, opacity: opacity)
    }

    static let ringLead = 1.1

    /// Where the ring sits: where the ball meets the player.
    private func ringCenter(_ w: OwnedWindow, _ s: GameState, _ view: ScreenProjector?) -> CGPoint? {
        guard let view else { return nil }
        if w.kind == .serve {
            guard let server = w.athlete, let m = s.motion[server] else { return nil }
            let c = SceneMapping.tossContact(m.pos, team: server.team, game: s.settings.gameType)
            return view.point(c)
        }
        // The ball flies in play time. A contact's tick is the first one at or past the flight's end.
        let contact = Double(s.slow.tick(atStep: w.contactStep)) * Tuning.dt
        if let b = s.ball, contact <= b.endTime + Tuning.dt || w.kind == .block {
            return view.point(b.position(at: min(contact, b.endTime)))
        }
        guard let id = w.athlete, let m = s.motion[id] else { return nil }
        return view.point(m.pos, height: 1.2)
    }

    /// The labels over `team`'s hitters for its set: each attacker's call, or what it falls back
    /// to off this pass, grey when the call isn't live.
    static func setLabels(_ s: GameState, team: TeamSide) -> [(id: AthleteID, call: PlayCall, live: Bool)] {
        let lineup = s.lineups[team.rawValue], roster = s.rosters[team.rawValue]
        let serving = s.isServing(team)
        let live = liveCalls(s, team: team, passQuality: s.notes.passQuality)
        var out: [(AthleteID, PlayCall, Bool)] = []
        let setter = lineup.settingSetter(isServing: serving)
        for z in [Zone.z4, .z3, .z2, .z5, .z6, .z1] {
            let id = lineup.occupant(z, isServing: serving)
            guard id != setter, id != lineup.libero,
                  let called = s.calls[team.rawValue].call(for: id, lineup: lineup, roster: roster, game: s.settings.gameType,
                                                           isServing: serving) else { continue }
            if let l = live.first(where: { $0.0 == id }) {
                out.append((id, l.1, true))
            } else {
                out.append((id, called, false))
            }
        }
        return out
    }

    static func name(_ g: Grade) -> String {
        switch g {
        case .perfect: "PERFECT"
        case .good: "GOOD"
        case .early: "EARLY"
        case .late: "LATE"
        case .wayEarly: "WAY EARLY"
        case .wayLate: "WAY LATE"
        case .miss: "MISS"
        }
    }

    /// The call for a point of this frame.
    private func pointCall(_ f: Frame) -> PointCall? {
        var out: PointCall?
        for e in f.events {
            switch e {
            case .served, .touched: lastError = nil
            case .erred(let kind, let id, let error): lastError = (kind, id.team, error)
            case .point(let winner, let reason):
                let landing = (f.previous.ball ?? lastFlight).map { $0.position(at: $0.endTime) }
                if let text = Officiating.words(winner: winner, reason: reason, error: lastError, landing: landing) {
                    serial += 1
                    out = PointCall(text: text, serial: serial, until: f.time + Self.callSeconds)
                }
                lastError = nil
            default: break
            }
        }
        if let b = f.live.ball { lastFlight = b }
        return out
    }

    /// How long the call stays up.
    static let callSeconds = 1.4

    /// KILL, ROOF, ACE and ON FIRE.
    static func banner(for e: GameEvent) -> (String, Bool)? {
        switch e {
        case .point(_, .kill): ("KILL", false)
        case .point(_, .block): ("ROOF", false)
        case .point(_, .ace): ("ACE", false)
        case .fire(_, on: true): ("ON FIRE", true)
        default: nil
        }
    }

}
