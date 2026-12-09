import Foundation
import SpikeCore

/// How a choice is lit: not, the AI's (no push yet), or your push's.
enum Lit: Equatable { case no, auto, pushed }

/// How one piece is lit.
struct Light: Equatable {
    var lit: Lit
    /// Its fill's opacity.
    var alpha: Float
    /// Its crisp edge's opacity; 0 for none.
    var edge: Float
    /// 1 as it's picked, gone in `AimGlow.popSeconds`: it's bigger and bolder for a moment.
    var pop: Float = 0
}

/// What the glow shows this frame (`AimGlow` decides it, `AimGlowView` draws it).
struct GlowState: Equatable {
    /// A patch of their floor a push aims at.
    struct Zone: Equatable {
        var direction: PadDirection
        /// Where a release would aim: inside the patch.
        var aim: PadAim
        var area: AimGlow.Area
        var light: Light
        var lit: Lit { light.lit }
    }

    /// A blocker's hands, for a tool.
    struct Blocker: Equatable {
        var athlete: AthleteID
        var hands: Vec3
        var light: Light
        var lit: Lit { light.lit }
    }

    /// A set lane: from the setter's feet to a live hitter's, with a disc under the hitter; for a
    /// read, the disc alone under one of theirs (`from` is `to`).
    struct Lane: Equatable {
        var hitter: AthleteID
        var from: Vec2
        var to: Vec2
        var light: Light
        var lit: Lit { light.lit }
    }

    /// The court the zones are on: the other team's.
    var side: TeamSide?
    var zones: [Zone] = []
    var blockers: [Blocker] = []
    var lanes: [Lane] = []
    /// Optional Skills Camp target box on the opponent's floor (Pro Serving Target Sniper).
    var target: AimGlow.Area?
    var targetPulse: Float = 0

    var isEmpty: Bool { zones.isEmpty && blockers.isEmpty && lanes.isEmpty && target == nil }
}

/// The floor shows what you're about to do (thumb controls spec §1, "What you see"; JD: "faint
/// highlight for the zones? so it's obvious every time"):
/// - your serve, attack or dump: the zones the thumb that's down can push to (the power thumb's
///   with none down), the one you're choosing lit; a tool lights the blockers' hands instead;
/// - your set: lanes from the setter to each live hitter, the one it's going to lit;
/// - their pass and set: discs under their hitters, the one you read lit.
///
/// What you push is unmistakable, with a crisp bright edge, a full fill and a quick pop as it's
/// picked. Without a push the AI's choice is lit, dimmer and slowly breathing: pushing does
/// something. After the strike, what was sent flashes as the rest fade.
///
/// Only this phone's own windows (`HumanOwnership`), only in a rally: local and visual, nothing
/// sent. Only the ball is brighter.
@MainActor
struct AimGlow {
    /// A patch of floor, along the court's axes.
    struct Area: Equatable {
        var center: Vec2
        var depth: Float
        var across: Float
    }

    // MARK: Looks

    /// A zone's opacity when it's not the choice, and a lane's and its disc's, which are smaller.
    nonisolated static let faint: Float = 0.06
    nonisolated static let laneFaint: Float = 0.08
    /// The AI's choice, breathing `breath` either side, and yours, steady: fill and edge.
    nonisolated static let autoAlpha: Float = 0.2
    nonisolated static let breath: Float = 0.04
    nonisolated static let breathPeriod = 1.6
    nonisolated static let autoEdge: Float = 0.3
    nonisolated static let pushedAlpha: Float = 0.4
    nonisolated static let pushedEdge: Float = 0.75
    /// How long a new choice pops.
    nonisolated static let popSeconds = 0.2
    /// After the strike: what was sent flashes, and how fast the others go.
    nonisolated static let flashSeconds = 0.7
    nonisolated static let fadeSeconds = 0.25

    /// How a piece is lit at real time `time`.
    nonisolated static func light(_ lit: Lit, time: Double, faint: Float = AimGlow.faint, pop: Float = 0) -> Light {
        switch lit {
        case .no: Light(lit: .no, alpha: faint, edge: 0)
        case .auto: Light(lit: .auto, alpha: autoAlpha + breath * Float(sin(time * 2 * .pi / breathPeriod)), edge: autoEdge)
        case .pushed: Light(lit: .pushed, alpha: pushedAlpha, edge: pushedEdge, pop: pop)
        }
    }

    /// The pop `t` seconds after a piece was picked.
    nonisolated static func pop(after t: Double) -> Float {
        let left = Float(max(0, 1 - max(t, 0) / popSeconds))
        return left * left
    }

    // MARK: Zones

    /// The patch of `side`'s opponents' floor that stands for zone `d` of `shot`:
    /// power, down ball and serve zones tile the court in three columns (deep and
    /// short); power tips sit mid-court behind the front row; tips sit short behind
    /// the block.
    nonisolated static func area(_ kind: TouchKind, shot: Shot, _ d: PadDirection, _ aim: PadAim, side: TeamSide) -> Area {
        let x: Float = switch d {
        case .upLeft, .left, .downLeft: -1
        case .up, .down: 0
        case .upRight, .right, .downRight: 1
        }
        /// From `d0` to `d1` deep, `l0` to `l1` out on this column's side.
        func column(_ d0: Float, _ d1: Float, _ l0: Float, _ l1: Float) -> Area {
            let l = x * (l0 + l1) / 2, depth = (d0 + d1) / 2
            return Area(center: LocalFrame.toWorld(LocalSpot(d: -depth, l: l), team: side), depth: d1 - d0,
                        across: x == 0 ? 2 * l1 : l1 - l0)
        }
        let edge: Float = 1.5, gap: Float = 0.06
        let deep = { x == 0 ? column(6.1, 9, 0, edge - gap) : column(6.1, 9, edge + gap, Court.halfWidth) }
        /// The AI's own spot, kept on the court.
        func spot() -> Area {
            let p = LocalFrame.toLocal(aim.spot, team: side.other)
            let depth = min(1.4, 2 * p.d, 2 * (Court.halfLength - p.d)), across = min(1.8, 2 * (Court.halfWidth - abs(p.l)))
            return Area(center: aim.spot, depth: max(depth, 1.2), across: max(across, 1.2))
        }
        switch (kind, shot, d) {
        case (.serve, _, .upLeft), (.serve, _, .up), (.serve, _, .upRight):
            return deep()
        case (.serve, _, .down):
            return column(3.3, 6, 0, edge - gap)
        case (.serve, _, _):
            return column(2, 6, edge + gap, Court.halfWidth)
        case (.attack, .power, .upLeft), (.attack, .power, .upRight),
             (.attack, .downBall, .upLeft), (.attack, .downBall, .upRight):
            return column(5.7, 9, edge + gap, Court.halfWidth)
        case (.attack, .power, .up), (.attack, .downBall, .up):
            return deep()
        case (.attack, .power, .down), (.attack, .downBall, .down):
            return column(3.3, 6, 0, edge - gap)
        case (.attack, .power, _), (.attack, .downBall, _):
            return column(0.8, 5.6, edge + gap, Court.halfWidth)
        case (.attack, .powerTip, .upLeft), (.attack, .powerTip, .upRight):
            return column(4.3, 5.8, edge + gap, 4.0)
        case (.attack, .powerTip, .up):
            return column(4.3, 5.8, 0, edge - gap)
        case (.attack, .powerTip, .down):
            return column(2.9, 4.4, 0, edge - gap)
        case (.attack, .powerTip, _):
            return column(2.9, 4.4, edge + gap, 4.0)
        case (.attack, .tip, .upLeft), (.attack, .tip, .upRight):
            return column(1.9, 3.2, 1.4, 3.6)
        case (.attack, .tip, .up):
            return column(1.9, 3.2, 0, 1.3)
        case (.attack, .tip, .down):
            return column(1.2, 2.6, 0, 1.3)
        case (.attack, .tip, _):
            return column(1.2, 2.6, 1.4, 3.6)
        case (.attack, .roll, .upLeft), (.attack, .roll, .upRight):
            return column(3.3, 6.1, 0.4, 4)
        case (.set, _, .upLeft), (.set, _, .upRight):
            return deep()
        case (.set, _, .left), (.set, _, .right), (.set, _, .downLeft), (.set, _, .downRight):
            return column(0.5, 3.1, edge + gap, Court.halfWidth)
        case (.set, _, .up):
            return column(0.5, 3.1, 0, edge - gap)
        default:
            return spot()
        }
    }

    // MARK: State

    /// What's shown for a window, kept for the flash once it's played.
    private struct Shown {
        var contact: ContactID
        var kind: TouchKind
        /// Your side.
        var side: TeamSide
        var glow: GlowState
    }

    /// What a push picked.
    private struct Pick: Equatable {
        var contact: ContactID
        var kind: TouchKind
        var aim: PadAim?
        var hitter: AthleteID?
    }

    private struct Flash {
        var glow: GlowState
        var chosen: AthleteID?
        var start: Double
    }

    /// Optional Skills Camp filter: only show set lanes for active drill hitters.
    var allowedHitters: Set<AthleteID>?
    /// Optional Skills Camp filter: only show read discs for active opponent drill hitters.
    var allowedReads: Set<AthleteID>?

    /// The last strike the pad sent.
    private var strike: (contact: ContactID, aim: PadAim?)?
    private var shown: Shown?
    private var flash: Flash?
    private var pick: (pick: Pick, since: Double)?

    mutating func reset() {
        pick = nil
        strike = nil
        shown = nil
        flash = nil
    }

    /// The pad sent `a`: what flashes once the touch is made.
    mutating func sent(_ a: InputAction) {
        switch a {
        case .release(let c, let aim, let shot): strike = (c, aim.map { PadAim(spot: $0, shot: shot) })
        case .dump(let c, let aim): strike = (c, aim.map { PadAim(spot: $0, shot: .tip) })
        default: break
        }
    }

    /// The glow for this frame. `live` (the touch clock's state) decides the windows; the lanes and
    /// the hands follow the players as `drawn`, at play time `drawnTick` in ticks. `choice` is the pad's; `time` is the real match time.
    mutating func frame(live s: GameState, drawn: GameState? = nil, drawnTick: Double? = nil,
                        ownership: HumanOwnership, choice: ActionPad.Choice?, time: Double) -> GlowState {
        guard let side = ownership.localSide, s.phase == .rally else {
            reset()
            return GlowState()
        }
        let at = drawn ?? s
        let tick = drawnTick ?? Double(at.tick)
        if let f = flash, time < f.start - 1 { flash = nil }
        let window = ownership.open.values.sorted { $0.id < $1.id }.first { [.serve, .attack, .set].contains($0.kind) }
        let pop = popped(choice, time)
        let mine = choice.flatMap { c in c.contact == window?.id && c.kind == window?.kind ? c : nil }
        let now = window.map { Self.show($0, s, at, tick, mine, side, time, pop, allowedHitters: allowedHitters) }
        if let shown, shown.contact != now?.contact || shown.kind != now?.kind {
            // Played (or the rally ended): a set's flash is who it went to, the attack coming next
            // on your side.
            let chosen = s.pending.flatMap { $0.kind == .attack && $0.team == side ? $0.athlete : nil }
            let aim = strike?.contact == shown.contact ? strike?.aim : nil
            flash = Flash(glow: Self.struck(shown, aim), chosen: chosen, start: time)
        }
        shown = now

        var out = now?.glow ?? GlowState()
        if let f = flash {
            if let faded = Self.fade(f, time - f.start, at, tick) {
                if out.zones.isEmpty {
                    out.side = out.side ?? faded.side
                    out.zones = faded.zones
                }
                if out.blockers.isEmpty { out.blockers = faded.blockers }
                if out.lanes.isEmpty { out.lanes = faded.lanes }
            } else {
                flash = nil
            }
        }
        if window == nil, out.lanes.isEmpty { out.lanes = Self.reads(s, at, ownership, choice, time, pop, allowedReads: allowedReads) }
        return out
    }

    /// How much the choice still pops.
    private mutating func popped(_ choice: ActionPad.Choice?, _ time: Double) -> Float {
        guard let c = choice, c.pushed else {
            pick = nil
            return 0
        }
        let new = Pick(contact: c.contact, kind: c.kind, aim: c.aim, hitter: c.hitter)
        if pick?.pick != new { pick = (new, time) }
        return pick.map { Self.pop(after: time - $0.since) } ?? 0
    }

    /// The window's zones, hands or lanes, what `c` chooses lit.
    private static func show(_ w: OwnedWindow, _ s: GameState, _ at: GameState, _ tick: Double, _ c: ActionPad.Choice?,
                             _ side: TeamSide, _ time: Double, _ pop: Float,
                             allowedHitters: Set<AthleteID>? = nil) -> Shown {
        let on: Lit = c?.pushed == true ? .pushed : .auto
        var out = Shown(contact: w.id, kind: w.kind, side: side, glow: GlowState())
        if w.kind == .set, c?.dump != true {
            guard let setter = w.athlete, let from = floor(setter, at, s) else { return out }
            for id in hitters(AimPad.hitters(s, team: side)) {
                if let allowedHitters, !allowedHitters.contains(id) { continue }
                guard let to = floor(id, at, s) else { continue }
                let lit = id == c?.hitter ? on : .no
                out.glow.lanes.append(GlowState.Lane(hitter: id, from: from, to: to,
                                                     light: light(lit, time: time, faint: laneFaint, pop: pop)))
            }
            return out
        }
        out.glow.side = side.other
        let shot: Shot = w.kind == .set ? .tip : (c?.shot ?? .power)
        for (d, aim) in AimPad.zones(w.kind, shot: shot, side: side, s) {
            if aim.shot == .tool {
                let lit = c?.aim?.shot == .tool ? on : .no
                out.glow.blockers = blockers(against: side, s, at).map {
                    GlowState.Blocker(athlete: $0, hands: hands($0, at, tick), light: light(lit, time: time, pop: pop))
                }
            } else {
                let lit = aim == c?.aim ? on : .no
                out.glow.zones.append(GlowState.Zone(direction: d, aim: aim, area: area(w.kind, shot: shot, d, aim, side: side),
                                                     light: light(lit, time: time, pop: pop)))
            }
        }
        return out
    }

    /// `shown` with what was sent (`aim`; nil for nothing) lit and nothing else.
    private static func struck(_ shown: Shown, _ aim: PadAim?) -> GlowState {
        var g = shown.glow
        for i in g.zones.indices { g.zones[i].light.lit = g.zones[i].aim == aim ? .pushed : .no }
        for i in g.blockers.indices { g.blockers[i].light.lit = aim?.shot == .tool ? .pushed : .no }
        // A shot struck whose zones weren't drawn yet: light the spot itself.
        if let aim, aim.shot != .tool, !g.zones.contains(where: { $0.aim == aim }) {
            let spot = area(shown.kind, shot: aim.shot, .up, aim, side: shown.side)
            g.side = shown.side.other
            g.zones = [GlowState.Zone(direction: .up, aim: aim, area: spot, light: light(.pushed, time: 0))]
        }
        return g
    }

    /// The flash `t` seconds in; nil when it's over.
    private static func fade(_ f: Flash, _ t: Double, _ at: GameState, _ tick: Double) -> GlowState? {
        guard t <= flashSeconds else { return nil }
        // A guest's clock can slip back.
        let t = max(t, 0)
        let flashing = Float(1 - t / flashSeconds), fading = Float(max(0, 1 - t / fadeSeconds))
        /// What was sent pops and goes; the rest are gone sooner.
        func faded(_ lit: Lit, _ faint: Float) -> Light {
            lit == .pushed ? Light(lit: .pushed, alpha: pushedAlpha * flashing, edge: pushedEdge * flashing, pop: pop(after: t))
                : Light(lit: .no, alpha: faint * fading, edge: 0)
        }
        var g = f.glow
        for i in g.zones.indices { g.zones[i].light = faded(g.zones[i].lit, faint) }
        for i in g.blockers.indices {
            g.blockers[i].light = faded(g.blockers[i].lit, faint)
            g.blockers[i].hands = hands(g.blockers[i].athlete, at, tick)
        }
        for i in g.lanes.indices {
            g.lanes[i].light = g.lanes[i].hitter == f.chosen ? faded(.pushed, 0) : faded(.no, g.lanes[i].light.alpha)
        }
        g.zones.removeAll { $0.light.alpha <= 0 }
        g.blockers.removeAll { $0.light.alpha <= 0 }
        g.lanes.removeAll { $0.light.alpha <= 0 }
        return g
    }

    /// Discs under their hitters while a read can still change, or is being played.
    private static func reads(_ s: GameState, _ at: GameState, _ ownership: HumanOwnership, _ choice: ActionPad.Choice?,
                              _ time: Double, _ pop: Float,
                              allowedReads: Set<AthleteID>? = nil) -> [GlowState.Lane] {
        guard let side = ownership.localSide, let c = s.pending, c.team == side.other, let kind = c.kind else { return [] }
        let blocking = ownership.open.values.contains { $0.kind == .block }
        guard [.receive, .dig, .set].contains(kind) || kind == .attack && blocking else { return [] }
        let pointed = choice?.kind == .block ? choice : nil
        return hitters(AimPad.reads(s, against: c.team)).compactMap { id in
            if let allowedReads, !allowedReads.contains(id) { return nil }
            guard let p = floor(id, at, s) else { return nil }
            let lit: Lit = id == pointed?.hitter ? .pushed : .no
            return GlowState.Lane(hitter: id, from: p, to: p, light: light(lit, time: time, faint: laneFaint, pop: pop))
        }
    }

    // MARK: Players

    /// In a fixed order, so each keeps its drawing.
    private static func hitters(_ map: [PadDirection: AthleteID]) -> [AthleteID] {
        PadDirection.allCases.compactMap { map[$0] }
    }

    private static func floor(_ id: AthleteID, _ at: GameState, _ s: GameState) -> Vec2? {
        at.motion[id]?.pos ?? s.motion[id]?.pos
    }

    /// Their front-row players a tool from `side` goes off: all who are lined up with where the ball
    /// will be met or on their way there, or the nearest one when nobody is.
    private static func blockers(against side: TeamSide, _ s: GameState, _ at: GameState) -> [AthleteID] {
        let team = side.other, lineup = at.lineups[team.rawValue]
        let l = s.ball.map { LocalFrame.toLocal($0.position(at: $0.endTime).xz, team: team).l } ?? 0
        let front = [Zone.z4, .z3, .z2].map { lineup.occupant($0, isServing: at.isServing(team)) }
            .compactMap { id in at.motion[id].map { (id: id, m: $0) } }
        func off(_ p: Vec2) -> Float { abs(LocalFrame.toLocal(p, team: team).l - l) }
        func isLinedUp(_ p: Vec2) -> Bool {
            LocalFrame.toLocal(p, team: team).d <= blockDepth && off(p) <= Tuning.blockLinedUp + 0.05
        }
        let up = front.filter { isLinedUp($0.m.pos) || isLinedUp($0.m.goal) }
        return up.isEmpty ? front.min { off($0.m.pos) < off($1.m.pos) }.map { [$0.id] } ?? [] : up.map(\.id)
    }

    /// How far off the net SpikeCore still counts a blocker.
    private static let blockDepth: Float = 1.2

    /// Where a blocker's hands are when they're up, right over their head, at play time `tick`.
    private static func hands(_ id: AthleteID, _ at: GameState, _ tick: Double) -> Vec3 {
        guard let m = at.motion[id] else { return Vec3(x: 0, y: 0, z: 0) }
        let head = at.rosters[id.team.rawValue][id].heightM + SceneMapping.height(m, drawnTick: tick)
        return Vec3(x: m.pos.x, y: head + 0.2, z: m.pos.z)
    }
}
