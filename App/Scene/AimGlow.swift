import Foundation
import SpikeCore

/// What the floor glow shows this frame (`AimGlow` decides it, `AimGlowView` draws it).
struct GlowState: Equatable {
    /// Their court, lit while you aim a serve or an attack.
    struct Court: Equatable {
        /// The court that glows: the other team's.
        var side: TeamSide
        /// `.serve` or `.attack`.
        var kind: TouchKind
        /// 1, or `AimGlow.offCourtDim` while the finger is off their court (no aim: the AI picks).
        var level: Float
        /// The aim under the finger, on their court.
        var spot: Vec2?

        /// The tip strip along the net shows for an attack.
        var tip: Bool { kind == .attack }
    }

    /// A set lane: from the setter's feet to a live hitter's, with a disc under the hitter.
    struct Lane: Equatable {
        var hitter: AthleteID
        var from: Vec2
        var to: Vec2
        /// 1 at rest, `AimGlow.lit` where the compass points; after the set the chosen lane
        /// flashes and the rest fade to 0.
        var level: Float
        var lit: Bool
    }

    var court: Court?
    var lanes: [Lane] = []

    var isEmpty: Bool { court == nil && lanes.isEmpty }
}

/// The floor shows how to aim, every time (JD: "can you make the court glow or something like
/// that? faint highlight for the zones? so it's obvious every time"):
/// - your attack or serve (a float included): their court glows, a slow faint pulse; an attack
///   adds the tip strip along the net; a soft spot follows the finger, and the glow dims while
///   the finger is off their court;
/// - your set: lanes from the setter to each live hitter, the one the compass points at lit, and
///   after the set the chosen lane flashes as the rest fade.
///
/// Only this phone's own windows (`HumanOwnership`), only in a rally: local and visual, nothing
/// sent. Faint by design: never brighter than the ball or the timing ring.
@MainActor
struct AimGlow {
    // MARK: Looks

    /// The court glow's opacity, pulsing `pulse` either side.
    static let courtOpacity: Float = 0.2
    static let pulse: Float = 0.04
    static let pulsePeriod = 1.8
    /// The tip strip's tint, over the court glow.
    static let tipOpacity: Float = 0.14
    /// The soft spot under the finger, at its center.
    static let spotOpacity: Float = 0.16
    /// The glow while the finger is off their court.
    static let offCourtDim: Float = 0.35
    /// A lane and its hitter's disc at rest; `lit` times that where the compass points.
    static let laneOpacity: Float = 0.09
    static let discOpacity: Float = 0.11
    static let lit: Float = 2.2
    /// After the set: the chosen lane's flash, and how fast the others go.
    static let flashSeconds = 0.7
    static let flashBoost: Float = 1.25
    static let fadeSeconds = 0.25

    /// The tip strip's depth from the net: an attack aimed closer than this is a tip
    /// (`HumanTouch`: `LocalFrame.toLocal(aim, team: defending).d < Tuning.tipZone`).
    static let tipDepth = Tuning.tipZone

    /// Whether an attack aimed at `v` on `side`'s court is a tip, as SpikeCore decides it.
    static func isTip(_ v: Vec2, defending side: TeamSide) -> Bool {
        LocalFrame.toLocal(v, team: side).d < tipDepth
    }

    /// The court glow's opacity at match time `time`.
    static func courtAlpha(level: Float, time: Double) -> Float {
        let wave = Float(sin(time * 2 * .pi / pulsePeriod))
        return (courtOpacity + pulse * wave) * level
    }

    // MARK: State

    /// The open set's lanes, kept for the flash once it's played.
    private var setLanes: (contact: ContactID, lanes: [GlowState.Lane])?
    private var flash: (lanes: [GlowState.Lane], chosen: AthleteID?, start: Double)?

    mutating func reset() {
        setLanes = nil
        flash = nil
    }

    /// The glow for this frame. `live` (the touch clock's state) decides the windows; the lanes
    /// sit under the players as `drawn`. `aim` and `setAim` are the translator's; `time` is the
    /// live match time.
    mutating func frame(live s: GameState, drawn: GameState? = nil, ownership: HumanOwnership,
                        aim: TouchTranslator.Aim?, setAim: TouchTranslator.SetAim?, time: Double) -> GlowState {
        guard let side = ownership.localSide, s.phase == .rally else {
            reset()
            return GlowState()
        }
        if let f = flash, time < f.start - 1 { flash = nil }
        let windows = ownership.open.values.sorted { $0.id < $1.id }
        var out = GlowState()

        if let w = windows.first(where: { $0.kind == .serve || $0.kind == .attack }) {
            let mine = aim?.contact == w.id ? aim : nil
            let level = mine != nil && mine?.floor == nil ? Self.offCourtDim : 1
            out.court = GlowState.Court(side: side.other, kind: w.kind, level: level, spot: mine?.floor)
        }

        if let w = windows.first(where: { $0.kind == .set }) {
            let at = drawn ?? s
            func floor(_ id: AthleteID) -> Vec2? { at.motion[id]?.pos ?? s.motion[id]?.pos }
            let pointed = setAim?.contact == w.id ? setAim?.hitter : nil
            var lanes: [GlowState.Lane] = []
            if let setter = w.athlete, let from = floor(setter) {
                for (id, _) in liveCalls(s, team: side, passQuality: s.notes.passQuality) {
                    guard let to = floor(id) else { continue }
                    let on = id == pointed
                    lanes.append(GlowState.Lane(hitter: id, from: from, to: to, level: on ? Self.lit : 1, lit: on))
                }
            }
            setLanes = (w.id, lanes)
            flash = nil
            out.lanes = lanes
        } else if let played = setLanes {
            // The set is away: who it went to is the attack coming next on your side.
            setLanes = nil
            let chosen = s.pending.flatMap { $0.kind == .attack && $0.team == side ? $0.athlete : nil }
            flash = (played.lanes, chosen, time)
        }

        if let f = flash {
            let t = time - f.start
            if t > Self.flashSeconds {
                flash = nil
            } else {
                out.lanes = f.lanes.compactMap { l in
                    var l = l
                    if l.hitter == f.chosen {
                        l.level = Self.lit * Self.flashBoost * Float(1 - t / Self.flashSeconds)
                        l.lit = true
                    } else {
                        l.level = Float(max(0, 1 - t / Self.fadeSeconds)) * (l.lit ? Self.lit : 1)
                        l.lit = false
                        if l.level <= 0 { return nil }
                    }
                    return l
                }
            }
        }
        return out
    }
}
