import Foundation
import simd
import SpikeCore

/// A hard swing straight to the floor (`BigPlay.slams`), from the landing on: the ball squashes flat and is
/// held there, as slow as time gets, and then it rockets up off the floor, the way it would, and out of the
/// arena. It's only a drawing: the rally is over. All of it comes from the landing flight and the play, in
/// play time, so two phones draw the same one.
struct BallSlam: Equatable {
    /// A ball as drawn.
    struct Drawn: Equatable {
        var position: SIMD3<Float>
        /// Across, up (its own) and across.
        var scale: SIMD3<Float> = .one
        /// Takes its own up along its way.
        var turn = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    }

    /// Where it landed, on the floor.
    let spot: SIMD3<Float>
    /// The play time it's drawn landing at.
    let landTime: Double
    /// How it leaves the floor.
    let launch: SIMD3<Float>
    /// How long it's in the air before it's out of the arena, in play seconds.
    let airTime: Double

    /// How long it's squashed, in play seconds.
    static let hold = Double(Tuning.slamHoldTicks) * Tuning.dt
    /// As flat as it gets, and as wide.
    static let flat: Float = 0.32
    static let wide: Float = 1.5
    /// Past the end line and the sideline, into the stands.
    static let out: SIMD2<Float> = [16.5, 12.5]
    private static let gravity: Float = 9.8

    /// `incoming` is the ball's velocity as it landed; a BOUNCE! goes `high`.
    init(spot: SIMD3<Float>, incoming: SIMD3<Float>, landTime: Double, high: Bool) {
        self.spot = spot
        self.landTime = landTime
        // Off the floor as it came, a little slower, and never so slow that it dribbles off.
        var across = SIMD3<Float>(incoming.x, 0, incoming.z)
        let speed = simd_length(across)
        across = speed > 0.5 ? across / speed : [incoming.x >= 0 ? 1 : -1, 0, 0]
        let fast = min(max(speed * 0.95, 10), 20)
        func reach(_ p: Float, _ d: Float, _ edge: Float) -> Float { abs(d) < 1e-3 ? .infinity : ((d > 0 ? edge : -edge) - p) / d }
        let far = max(min(reach(spot.x, across.x, Self.out.x), reach(spot.z, across.z, Self.out.y)), 1)
        let time = far / fast
        // High enough to be in the air all the way out.
        let up = max(-incoming.y * 0.85, high ? 11 : 7, Self.gravity / 2 * time + 1)
        launch = across * fast + [0, up, 0]
        airTime = Double(time)
    }

    /// It's down by play time `t`.
    func hasLanded(at t: Double) -> Bool { t >= landTime - 1e-6 }

    /// It has left the floor by play time `t`.
    func isFlying(at t: Double) -> Bool { t >= landTime + Self.hold }

    /// It at play time `t`, from its landing on; nil once it's out of the arena.
    func drawn(at t: Double) -> Drawn? {
        let s = t - landTime
        let r = SceneMapping.ballRadius
        guard s >= Self.hold else {
            // Flat at once, held, and up again just before it goes.
            let k = min(max(s / Self.hold, 0), 1)
            let squash = Curve.out(k, 0, 0.14) * (1 - Curve.smooth(k, 0.86, 1))
            let tall = 1 - (1 - Self.flat) * squash, across = 1 + (Self.wide - 1) * squash
            return Drawn(position: spot + [0, r * tall, 0], scale: [across, tall, across])
        }
        let air = s - Self.hold
        guard air < airTime else { return nil }
        let a = Float(air)
        let v = launch - [0, Self.gravity * a, 0]
        let p = spot + [0, r, 0] + launch * a - [0, Self.gravity / 2 * a * a, 0]
        // Stretched out along its way, and round again as it goes.
        let stretch = (1 - expf(-a / 0.02)) * expf(-a / 0.16)
        return Drawn(position: p, scale: [1 - 0.24 * stretch, 1 + 0.6 * stretch, 1 - 0.24 * stretch],
                     turn: simd_quatf(from: [0, 1, 0], to: simd_normalize(v)))
    }
}

/// How a ball that's about to land is drawn coming down, and where it's left. What's drawn is a play tick behind the match, and as
/// slow as time is then that's several frames, and it's a little bigger than the real ball. So it's drawn a
/// shade ahead of its flight, and higher, by the landing: it touches the floor on the very step the match says
/// it has, whatever part of a tick the flight ends on, and not before, and it never slides along the floor. So
/// where it's seen to come down is where it was called in or out.
struct BallFall: Equatable {
    let flight: Flight
    /// The play time it's drawn landing at.
    let landTime: Double
    /// The play time drawn as the play began, from which it gets ahead.
    let from: Double

    /// How long before the landing one that doesn't slam gets ahead, in play seconds: short, so that in slow
    /// time an effect has the ball where its flight is until the last of it.
    static let lead = 2 * Tuning.dt

    /// The play time drawn as tick `tick` is taken, or the first at or after `f`'s end.
    static func landTime(tick: Int?, _ f: Flight) -> Double {
        Double((tick ?? Int((f.endTime / Tuning.dt - 1e-6).rounded(.up))) - 1) * Tuning.dt
    }

    /// Its middle at play time `t`.
    func position(at t: Double) -> SIMD3<Float> {
        let k = Curve.smooth(t, max(from, flight.startTime), landTime)
        let at = min(max(t + (flight.endTime - landTime) * Double(k), flight.startTime), flight.endTime)
        let p = flight.position(at: at), floor = flight.position(at: flight.endTime).y
        // One stopped by the net drops from there.
        let dropped = max(0, Float(t - landTime))
        let y = p.y + max(SceneMapping.ballRadius - floor, 0) * k + Tuning.gravity / 2 * dropped * dropped
        return [p.x, max(y, SceneMapping.ballRadius), p.z]
    }
}
