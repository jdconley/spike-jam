import Foundation
import SpikeCore

/// How a choice is lit: not, the AI's (no push yet), or your push's.
enum Lit: Equatable { case no, auto, pushed }

/// What the glow shows this frame (`AimGlow` decides it, `AimGlowView` draws it).
struct GlowState: Equatable {
    /// A patch of their floor a push aims at.
    struct Zone: Equatable {
        var direction: PadDirection
        /// Where a release would aim: inside the patch.
        var aim: PadAim
        var area: AimGlow.Area
        var lit: Lit
        var alpha: Float
    }

    /// A blocker's hands, for a tool.
    struct Blocker: Equatable {
        var athlete: AthleteID
        var hands: Vec3
        var lit: Lit
        var alpha: Float
    }

    /// A set lane: from the setter's feet to a live hitter's, with a disc under the hitter; for a
    /// read, the disc alone under one of theirs (`from` is `to`).
    struct Lane: Equatable {
        var hitter: AthleteID
        var from: Vec2
        var to: Vec2
        /// 1 at rest, more when lit; after the set the chosen lane flashes and the rest fade to 0.
        var level: Float
        var lit: Lit
    }

    /// The court the zones are on: the other team's.
    var side: TeamSide?
    var zones: [Zone] = []
    var blockers: [Blocker] = []
    var lanes: [Lane] = []

    var isEmpty: Bool { zones.isEmpty && blockers.isEmpty && lanes.isEmpty }
}

/// The floor shows what you're about to do (thumb controls spec §1, "What you see"; JD: "faint
/// highlight for the zones? so it's obvious every time"):
/// - your serve, attack or dump: the zones the thumb that's down can push to (the power thumb's
///   with none down), the one you're choosing lit; a tool lights the blockers' hands instead;
/// - your set: lanes from the setter to each live hitter, the one it's going to lit;
/// - their pass and set: discs under their hitters, the one you read lit.
///
/// Without a push the AI's choice is lit, dimmer and slowly breathing: pushing does something.
/// After the strike, what was sent flashes as the rest fade.
///
/// Only this phone's own windows (`HumanOwnership`), only in a rally: local and visual, nothing
/// sent. Never brighter than the ball or the timing ring.
@MainActor
struct AimGlow {
    /// A patch of floor, along the court's axes.
    struct Area: Equatable {
        var center: Vec2
        var depth: Float
        var across: Float
    }

    // MARK: Looks

    /// A zone's opacity when it's not the choice (its thin edge is a little brighter than that).
    nonisolated static let faint: Float = 0.09
    /// The AI's choice, breathing `breath` either side, and yours, steady.
    nonisolated static let autoAlpha: Float = 0.21
    nonisolated static let breath: Float = 0.04
    nonisolated static let breathPeriod = 1.6
    nonisolated static let pushedAlpha: Float = 0.34
    /// A lane and its hitter's disc at rest; `level` times that when lit.
    nonisolated static let laneOpacity: Float = 0.1
    nonisolated static let discOpacity: Float = 0.1
    /// After the strike: what was sent flashes, and how fast the others go.
    nonisolated static let flashSeconds = 0.7
    nonisolated static let flashBoost: Float = 1.2
    nonisolated static let flashAlpha: Float = 0.35
    nonisolated static let fadeSeconds = 0.25

    /// A zone's opacity at match time `time`.
    nonisolated static func alpha(_ lit: Lit, time: Double) -> Float {
        switch lit {
        case .no: faint
        case .auto: autoAlpha + breath * Float(sin(time * 2 * .pi / breathPeriod))
        case .pushed: pushedAlpha
        }
    }

    /// How much brighter a lane is.
    nonisolated static func level(_ lit: Lit) -> Float {
        switch lit {
        case .no: 1
        case .auto: 1.9
        case .pushed: 2.8
        }
    }

    // MARK: Zones

    /// The patch of `side`'s opponents' floor that stands for zone `d`: the power zones tile the
    /// court in three columns, deep and short; the soft ones are patches round their spots.
    nonisolated static func area(_ kind: TouchKind, _ thumb: PadThumb, _ d: PadDirection, _ aim: PadAim, side: TeamSide) -> Area {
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
        switch (kind, thumb, d) {
        case (.serve, _, .upLeft), (.serve, _, .up), (.serve, _, .upRight), (.attack, .power, .upLeft), (.attack, .power, .up),
             (.attack, .power, .upRight), (.set, _, .upLeft), (.set, _, .upRight):
            return deep()
        case (.serve, _, .down), (.attack, .power, .down):
            return column(3.3, 6, 0, edge - gap)
        case (.serve, _, _), (.attack, .power, _):
            return column(2, 6, edge + gap, Court.halfWidth)
        case (.attack, _, .upLeft), (.attack, _, .upRight):
            return column(3.3, 6.1, 0.4, 4)
        case (.attack, _, .left), (.attack, _, .right):
            return column(0.6, 3.2, 1.3, 4.3)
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
        /// Your side.
        var side: TeamSide
        var glow: GlowState
    }

    private struct Flash {
        var glow: GlowState
        var chosen: AthleteID?
        var start: Double
    }

    /// The last strike the pad sent.
    private var strike: (contact: ContactID, aim: PadAim?)?
    private var shown: Shown?
    private var flash: Flash?

    mutating func reset() {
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
    /// the hands follow the players as `drawn`. `choice` is the pad's; `time` is the live match time.
    mutating func frame(live s: GameState, drawn: GameState? = nil, ownership: HumanOwnership,
                        choice: ActionPad.Choice?, time: Double) -> GlowState {
        guard let side = ownership.localSide, s.phase == .rally else {
            reset()
            return GlowState()
        }
        let at = drawn ?? s
        if let f = flash, time < f.start - 1 { flash = nil }
        let window = ownership.open.values.sorted { $0.id < $1.id }.first { [.serve, .attack, .set].contains($0.kind) }
        let now = window.map { Self.show($0, s, at, choice.flatMap { c in c.contact == window?.id ? c : nil }, side, time) }
        if let shown, shown.contact != now?.contact {
            // Played (or the rally ended): a set's flash is who it went to, the attack coming next
            // on your side.
            let chosen = s.pending.flatMap { $0.kind == .attack && $0.team == side ? $0.athlete : nil }
            let aim = strike?.contact == shown.contact ? strike?.aim : nil
            flash = Flash(glow: Self.struck(shown, aim), chosen: chosen, start: time)
        }
        shown = now

        var out = now?.glow ?? GlowState()
        if let f = flash {
            if let faded = Self.fade(f, time - f.start, at) {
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
        if window == nil, out.lanes.isEmpty { out.lanes = Self.reads(s, at, ownership, choice) }
        return out
    }

    /// The window's zones, hands or lanes, what `c` chooses lit.
    private static func show(_ w: OwnedWindow, _ s: GameState, _ at: GameState, _ c: ActionPad.Choice?, _ side: TeamSide,
                             _ time: Double) -> Shown {
        let thumb = c?.thumb ?? .power
        let on: Lit = c?.pushed == true ? .pushed : .auto
        var out = Shown(contact: w.id, side: side, glow: GlowState())
        if w.kind == .set, c?.dump != true {
            guard let setter = w.athlete, let from = floor(setter, at, s) else { return out }
            for id in hitters(AimPad.hitters(s, team: side)) {
                guard let to = floor(id, at, s) else { continue }
                let lit = id == c?.hitter ? on : .no
                out.glow.lanes.append(GlowState.Lane(hitter: id, from: from, to: to, level: level(lit), lit: lit))
            }
            return out
        }
        out.glow.side = side.other
        let zoneThumb: PadThumb = w.kind == .set ? .soft : thumb
        for (d, aim) in AimPad.zones(w.kind, zoneThumb, side: side, s) {
            if aim.shot == .tool {
                let lit = c?.aim?.shot == .tool ? on : .no
                out.glow.blockers = blockers(against: side, s, at).map {
                    GlowState.Blocker(athlete: $0, hands: hands($0, at), lit: lit, alpha: alpha(lit, time: time))
                }
            } else {
                let lit = aim == c?.aim ? on : .no
                out.glow.zones.append(GlowState.Zone(direction: d, aim: aim, area: area(w.kind, zoneThumb, d, aim, side: side), lit: lit,
                                                     alpha: alpha(lit, time: time)))
            }
        }
        return out
    }

    /// `shown` with what was sent (`aim`; nil for nothing) lit and nothing else.
    private static func struck(_ shown: Shown, _ aim: PadAim?) -> GlowState {
        var g = shown.glow
        for i in g.zones.indices { g.zones[i].lit = g.zones[i].aim == aim ? .pushed : .no }
        for i in g.blockers.indices { g.blockers[i].lit = aim?.shot == .tool ? .pushed : .no }
        // The other thumb struck before its zones were ever drawn: the spot itself.
        if let aim, aim.shot != .tool, !g.zones.contains(where: { $0.aim == aim }) {
            let spot = area(.attack, .soft, .up, aim, side: shown.side)
            g.side = shown.side.other
            g.zones = [GlowState.Zone(direction: .up, aim: aim, area: spot, lit: .pushed, alpha: pushedAlpha)]
        }
        return g
    }

    /// The flash `t` seconds in; nil when it's over.
    private static func fade(_ f: Flash, _ t: Double, _ at: GameState) -> GlowState? {
        guard t <= flashSeconds else { return nil }
        let flashing = Float(1 - t / flashSeconds), fading = Float(max(0, 1 - t / fadeSeconds))
        var g = f.glow
        g.zones = g.zones.compactMap { z in
            var z = z
            z.alpha = z.lit == .no ? faint * fading : flashAlpha * flashing
            return z.alpha > 0 ? z : nil
        }
        g.blockers = g.blockers.compactMap { b in
            var b = b
            b.alpha = b.lit == .no ? faint * fading : flashAlpha * flashing
            b.hands = hands(b.athlete, at)
            return b.alpha > 0 ? b : nil
        }
        g.lanes = g.lanes.compactMap { l in
            var l = l
            if l.hitter == f.chosen {
                l.lit = .pushed
                l.level = level(.pushed) * flashBoost * flashing
            } else {
                l.level = level(l.lit) * fading
                l.lit = .no
            }
            return l.level > 0 ? l : nil
        }
        return g
    }

    /// Discs under their hitters while a read can still change, or is being played.
    private static func reads(_ s: GameState, _ at: GameState, _ ownership: HumanOwnership, _ choice: ActionPad.Choice?) -> [GlowState.Lane] {
        guard let side = ownership.localSide, let c = s.pending, c.team == side.other, let kind = c.kind else { return [] }
        let blocking = ownership.open.values.contains { $0.kind == .block }
        guard [.receive, .dig, .set].contains(kind) || kind == .attack && blocking else { return [] }
        let pointed = choice?.kind == .block ? choice : nil
        return hitters(AimPad.reads(s, against: c.team)).compactMap { id in
            guard let p = floor(id, at, s) else { return nil }
            let lit: Lit = id == pointed?.hitter ? .pushed : .no
            return GlowState.Lane(hitter: id, from: p, to: p, level: level(lit), lit: lit)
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

    /// How far along the net from the ball a blocker's hands are still worth a glow.
    private static let blockerReach: Float = 2

    /// Their front-row players a tool from `side` goes off: the two nearest along the net to where
    /// the ball will be met, within reach, or the nearest one.
    private static func blockers(against side: TeamSide, _ s: GameState, _ at: GameState) -> [AthleteID] {
        let team = side.other, lineup = at.lineups[team.rawValue]
        let l = s.ball.map { LocalFrame.toLocal($0.position(at: $0.endTime).xz, team: team).l } ?? 0
        let front = [Zone.z4, .z3, .z2].map { lineup.occupant($0, isServing: at.isServing(team)) }
            .compactMap { id in at.motion[id].map { (id: id, off: abs(LocalFrame.toLocal($0.pos, team: team).l - l)) } }
            .sorted { $0.off < $1.off }
        let near = front.prefix(2).filter { $0.off <= blockerReach }
        return (near.isEmpty ? Array(front.prefix(1)) : near).map(\.id)
    }

    /// Where a blocker's hands are when they're up, right over their head.
    private static func hands(_ id: AthleteID, _ at: GameState) -> Vec3 {
        guard let m = at.motion[id] else { return Vec3(x: 0, y: 0, z: 0) }
        let head = at.rosters[id.team.rawValue][id].heightM + m.height(atTick: at.tick)
        return Vec3(x: m.pos.x, y: head + 0.2, z: m.pos.z)
    }
}
