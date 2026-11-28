import Foundation
import simd
import SpikeCore

/// Sneaker squeaks on the hardwood, as the player hears their own feet: only the athlete this
/// phone's human plays as squeaks (each phone hears its own), and only at the moments that matter:
/// the plant into a jump, a dive, a hard cut, a hard landing. At most two a possession (the ball on
/// one side of the net), most possessions none or one, with a cooldown between. Pure: it reads the
/// drawn states and events and keeps its own counts.
struct Squeaks {
    struct Squeak: Equatable, Sendable {
        var athlete: AthleteID
        /// On the floor, in world coordinates.
        var position: SIMD3<Float>
        /// 0...1: how hard the shoe bit.
        var strength: Float
    }

    /// At most this many a possession.
    static let perPossession = 2
    /// And at least this long between two.
    static let cooldown = 0.8
    /// A cut or stop squeaks from this hard a change of velocity (m/s²; steering caps it at 16)…
    static let hardChange: Float = 15
    /// …and only from a real run.
    static let fromSpeed: Float = 4
    /// A landing squeaks only from a jump this high (an attack, a block), in metres.
    static let hardLanding: Float = 0.6
    /// The player you were just playing as still squeaks this long after the arrow moves on (the
    /// landing after your attack).
    static let heardFor = 1.5

    private var lastTick: Int?
    private var last = -Double.infinity
    private var side: TeamSide?
    private var count = 0
    private var heard: (athlete: AthleteID, time: Double)?

    /// The squeak from `prev` to `cur`, two drawn states, if the local player's feet make one.
    /// `local` is who this phone's human controls in `cur` (nil for nobody: no squeaks at all).
    mutating func detect(prev: GameState, cur: GameState, events: [FeltEvent], local: AthleteID?) -> [Squeak] {
        if let last = lastTick {
            // Half a second back in time is a new match; otherwise this moment is done.
            if cur.tick < last - 30 { reset() } else if cur.tick <= last { return [] }
        }
        lastTick = cur.tick
        let now = cur.time
        for e in events {
            switch e.event {
            case .served, .point: newPossession(nil)
            default: break
            }
        }
        // A possession is the ball on one side of the net.
        if let f = cur.ball {
            let x = f.position(at: cur.time).x
            let on: TeamSide = x < 0 ? .home : .away
            if on != side { newPossession(on) }
        }
        if let local { heard = (local, now) }
        guard let me = heard, now - me.time <= Self.heardFor else { return [] }
        guard count < Self.perPossession, now - last >= Self.cooldown else { return [] }
        let ticks = cur.tick - prev.tick
        guard ticks > 0, ticks <= 12, let m = cur.motion[me.athlete], let p = prev.motion[me.athlete] else { return [] }
        guard let strength = Self.footwork(p, m, from: prev.tick, to: cur.tick, inRally: cur.phase == .rally) else { return [] }
        count += 1
        last = now
        return [Squeak(athlete: me.athlete, position: [m.pos.x, 0, m.pos.z], strength: strength)]
    }

    /// How hard one player's shoes bite from motion `p` (on `from`) to `m` (on `to`), or nil when
    /// they don't: the plant into a jump, a dive, a hard landing, and (in a rally) a hard cut or stop.
    static func footwork(_ p: Motion, _ m: Motion, from: Int, to: Int, inRally: Bool) -> Float? {
        func crossed(_ t: Int?) -> Bool { t.map { $0 > from && $0 <= to } ?? false }
        if crossed(m.jump?.startTick) { return 1 }
        if m.gait == .dive && p.gait != .dive { return 0.9 }
        for j in [p.jump, m.jump].compactMap({ $0 }) where crossed(j.endTick) && j.height >= hardLanding { return 0.6 }
        guard inRally else { return nil }
        let dt = Float(to - from) * Float(Tuning.dt)
        let v0 = SIMD2(p.vel.x, p.vel.z), v1 = SIMD2(m.vel.x, m.vel.z)
        let s0 = simd_length(v0)
        let dv = v1 - v0
        guard s0 >= fromSpeed, simd_length(dv) / dt >= hardChange else { return nil }
        // Braking or turning, not speeding up along the run.
        let along = simd_dot(dv, v0 / s0)
        let lateral = simd_length(dv - along * v0 / s0)
        return along < -0.5 * simd_length(dv) || lateral > 0.5 * simd_length(dv) ? 0.7 : nil
    }

    private mutating func newPossession(_ on: TeamSide?) {
        side = on
        count = 0
    }

    mutating func reset() {
        self = Squeaks()
    }

    /// How loud a squeak of `strength` is from `distance` metres away: full close up, fading across
    /// the court.
    static func volume(strength: Float, distance: Float) -> Float {
        let near = min(max(1.15 - distance / 20, 0.1), 1)
        return min(max(strength, 0), 1) * near
    }
}
