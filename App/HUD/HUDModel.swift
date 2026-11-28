import CoreGraphics
import Foundation
import Observation
import SpikeCore

/// The prompts the playtests settled (spec §4.2), and the short ones for the other touches.
enum Prompt {
    static let serve = "TAP TO TOSS • DRAG TO AIM • LET GO ON THE RING"
    static let serveToss = "DRAG TO AIM • LET GO ON THE RING"
    static let serveFloat = "FLOAT! TAP THEIR COURT ON THE RING"
    static let attack = "TOUCH THEIR COURT WHERE YOU WANT IT"
    static let attackAim = "LET GO WHEN THE RING CLOSES • NEAR THE NET = TIP"
    static let pass = "TAP WHEN THE RING CLOSES"
    static let set = "SWIPE TO A HITTER"
    static let block = "TAP TO BLOCK"
    static let read = "TAP WHO GETS THEIR SET"
}

/// The score readout.
struct ScoreLine: Equatable {
    var home = 0
    var away = 0
    var serving: TeamSide = .home
    /// Jersey numbers shown a yellow card this set, by team (a warning, no penalty).
    var homeCards: [Int] = []
    var awayCards: [Int] = []

    func cards(_ side: TeamSide) -> [Int] { side == .home ? homeCards : awayCards }
}

/// Everything the HUD draws (spec §4.4), derived each frame from the match: the score, the
/// prompt, the timing ring, the aim reticle and its line, set labels with play names, the arrow
/// over the player you control, grade flashes, banners and the huddle on the court (your six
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
        /// Within the perfect window (±60 ms): the ring is green.
        var perfect: Bool
        /// 1 until the moment to act, then fading out over the LATE window.
        var opacity: Double = 1
    }

    struct Reticle: Equatable {
        var at: CGPoint
        /// The hitter (or server), where the aim line starts.
        var from: CGPoint?
        /// The finger is on their court.
        var onCourt: Bool
    }

    struct SetLabel: Equatable, Identifiable {
        var id: AthleteID
        var call: PlayCall
        var text: String
        var at: CGPoint
        /// Live off this pass; grey when not.
        var live: Bool
    }

    struct Banner: Equatable {
        var text: String
        var hot: Bool
        var serial: Int
        var until: Double
    }

    struct Flash: Equatable, Identifiable {
        var id: Int
        var text: String
        var perfect: Bool
        var at: CGPoint
        var until: Double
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

    var prompt: String?
    var ring: RingState?
    var reticle: Reticle?
    /// A faint marker where the ball you receive or dig comes down.
    var landing: CGPoint?
    var setLabels: [SetLabel] = []
    var arrowAthlete: AthleteID?
    var arrowAt: CGPoint?
    var huddle: HuddleModel?
    /// You follow the ball (a small ball sits by the score).
    var followsBall = false
    var score = ScoreLine()
    var banner: Banner?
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
    @ObservationIgnored private var serial = 0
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
        /// The state drawn (behind the live one during slow motion), between `drawnPrev` and
        /// `drawn` by `alpha`, and the events whose moment was just drawn.
        var drawnPrev: GameState
        var drawn: GameState
        var alpha: Double = 1
        var shownEvents: [GameEvent] = []
        /// The live match time: the clock touches are judged on.
        var time: Double
        var view: ScreenProjector?
        var aim: TouchTranslator.Aim?

        init(live: GameState, events: [GameEvent] = [], time: Double? = nil, view: ScreenProjector? = nil,
             aim: TouchTranslator.Aim? = nil) {
            self.live = live
            self.events = events
            drawnPrev = live
            drawn = live
            self.time = time ?? live.time
            self.view = view
            self.aim = aim
        }
    }

    func update(_ f: Frame) {
        live = f.live
        now = f.time
        let s = f.live
        let drawn = f.drawn
        let side = ownership.localSide

        let cards = { (side: TeamSide) in
            drawn.disputes.cards.filter { $0.team == side }.map { drawn.rosters[side.rawValue][$0].number }
        }
        set(\.score, ScoreLine(home: drawn.score.points(.home), away: drawn.score.points(.away), serving: drawn.score.serving,
                               homeCards: cards(.home), awayCards: cards(.away)))

        // Where each drawn player stands on screen, above their head.
        let a = Float(min(max(f.alpha, 0), 1))
        func head(_ id: AthleteID, lift: Float = 0.5) -> CGPoint? {
            guard let view = f.view, let m = drawn.motion[id] else { return nil }
            let before = f.drawnPrev.motion[id] ?? m
            let p = SceneMapping.lerp(before.pos, m.pos, a)
            let h = drawn.rosters[id.team.rawValue][id].heightM
            return view.point(p, height: h + lift)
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
        // In the huddle the ME badge marks them instead.
        set(\.arrowAt, huddling ? nil : controlled.flatMap { $0 == tossing ? nil : head($0, lift: 0.95) })

        // The window you act on next: its prompt and ring.
        var prompt: String?
        var ring: RingState?
        var landing: CGPoint?
        if let w = ownership.next, s.phase == .rally {
            let toss = w.kind == .serve ? s.serveToss?.toss : nil
            switch w.kind {
            case .serve:
                prompt = toss.map { $0.float ? Prompt.serveFloat : Prompt.serveToss } ?? Prompt.serve
            case .attack:
                prompt = f.aim?.contact == w.id ? Prompt.attackAim : Prompt.attack
            case .receive, .dig:
                prompt = Prompt.pass
            case .set:
                prompt = Prompt.set
            case .block:
                prompt = Prompt.block
            }
            if w.kind == .serve {
                // The serve's ring closes on the ball, at the contact point the toss rises to,
                // from the toss to the contact. The aim reticle is separate, on their court.
                if let toss, let center = ringCenter(w, s, f.view) {
                    ring = Self.ring(for: w, at: center, time: f.time, start: toss.start.time, contact: toss.contactTime)
                }
            } else {
                // While aiming an attack, the ring sits on the aim: that's where your eyes are.
                let aimed = f.aim.flatMap { $0.contact == w.id ? ($0.floor.flatMap { f.view?.point($0, height: 0) } ?? $0.point) : nil }
                if let center = aimed ?? ringCenter(w, s, f.view) {
                    ring = Self.ring(for: w, at: center, time: f.time)
                }
            }
            if w.kind == .receive || w.kind == .dig, let b = s.ball, let view = f.view {
                landing = view.point(b.position(at: b.endTime).xz, height: 0)
            }
        } else if let side, s.phase == .rally, let c = s.pending, c.team == side.other,
                  c.kind == .receive || c.kind == .dig || c.kind == .set {
            prompt = Prompt.read
        }
        set(\.prompt, prompt)
        set(\.ring, ring)
        set(\.landing, landing)

        // The reticle and the line from the hitter.
        var reticle: Reticle?
        if let aim = f.aim, let w = ownership.window(aim.contact) {
            let at = aim.floor.flatMap { f.view?.point($0, height: 0) } ?? aim.point
            reticle = Reticle(at: at, from: w.athlete.flatMap { head($0, lift: -0.2) }, onCourt: aim.floor != nil)
        }
        set(\.reticle, reticle)

        // Set labels over your hitters while your side's set is coming.
        var labels: [SetLabel] = []
        if let side, s.phase == .rally, let c = s.pending, c.kind == .set, c.team == side {
            for l in Self.setLabels(s, team: side) {
                guard let at = head(l.id, lift: 0.9) else { continue }
                labels.append(SetLabel(id: l.id, call: l.call, text: l.call.display, at: at, live: l.live))
            }
        }
        set(\.setLabels, labels)

        // Grades, as they're judged.
        var flashes = self.flashes.filter { $0.until > f.time }
        for e in f.events {
            guard case .judged(let id, let grade) = e, let w = ownership.window(id) else { continue }
            serial += 1
            let at = ringCenter(w, s, f.view) ?? w.athlete.flatMap(floor) ?? CGPoint(x: 0, y: 0)
            flashes.append(Flash(id: serial, text: Self.name(grade), perfect: grade == .perfect, at: at, until: f.time + 0.8))
        }
        set(\.flashes, flashes)

        // Banners, as the drawn match reaches them.
        var banner = self.banner.flatMap { $0.until > f.time ? $0 : nil }
        for e in f.shownEvents {
            if let (text, hot) = Self.banner(for: e) {
                serial += 1
                banner = Banner(text: text, hot: hot, serial: serial, until: f.time + 1.4)
            }
        }
        set(\.banner, banner)

        // Where your six stand on screen, for the huddle's tags and ring.
        var spots: [AthleteID: PlayerSpot] = [:]
        if huddling, let side, let view = f.view {
            for (_, id) in drawn.lineups[side.rawValue].onCourt(isServing: drawn.isServing(side)) {
                guard let top = head(id), let m = drawn.motion[id], let feet = view.point(m.pos, height: 0),
                      let mid = view.point(m.pos, height: 1.0) else { continue }
                spots[id] = PlayerSpot(head: top, body: mid, floor: feet)
            }
        }
        self.spots = spots
        viewSize = f.view?.size ?? viewSize
        projector = f.view
        updateHuddle(s)
        set(\.followsBall, human.flatMap { s.human($0) }.map { (pendingPick ?? $0.current) == .ball } ?? false)
    }

    /// Assigns only on change, so SwiftUI redraws only what moved.
    func set<T: Equatable>(_ path: ReferenceWritableKeyPath<HUDModel, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }

    // MARK: Pieces

    /// The ring for window `w` at match time `time`: it closes over the last `ringLead` seconds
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
        if let b = s.ball, w.contactTime <= b.endTime + 1e-6 || w.kind == .block {
            return view.point(b.position(at: min(w.contactTime, b.endTime)))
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
        if let dump = live.first(where: { $0.0 == setter }) { out.append((setter, dump.1, true)) }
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
