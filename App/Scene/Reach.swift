import Foundation
import simd
import SpikeArt
import SpikeCore

/// How a player's hands meet the ball. The match decides who plays a ball, where and when, with the player up to
/// an arm's length or a lunge away; the poses are the same whoever and wherever that is. So for the touch the
/// player is drawn turning to the ball, taking the last step to it and putting their palms on it on the very
/// tick it's played, then easing back into the pose. It's only a drawing: nobody moves in the match.
struct Reach: Equatable {
    enum Kind: Equatable {
        case pass, set, attack, serve, block

        init?(_ k: TouchKind) {
            switch k {
            case .receive, .dig: self = .pass
            case .set: self = .set
            case .attack: self = .attack
            case .block: self = .block
            default: return nil
            }
        }

        /// The pose as it's played.
        var pose: (pose: Pose, phase: Float) {
            switch self {
            case .pass: (.passPlatform, 1)
            case .set: (.setHands, 1)
            case .attack: (.spikeSwing, 0.5)
            case .serve: (.serve, 0.5)
            case .block: (.block, 1)
            }
        }
        /// The hands that play it: 0 the left, 1 the right.
        var hands: [Int] { self == .attack || self == .serve ? [1] : [0, 1] }
        /// How long the arms take to the ball, and to let go of it, in play seconds.
        var arms: (to: Double, from: Double) {
            switch self {
            case .pass: (0.26, 0.22)
            case .set: (0.26, 0.22)
            case .attack: (0.12, 0.1)
            case .serve: (0.12, 0.12)
            case .block: (Tuning.dt, 0.18)
            }
        }
        /// The same for the step to it and back.
        var step: (to: Double, from: Double) {
            switch self {
            case .pass: (0.45, 0.5)
            case .set: (0.36, 0.35)
            case .attack: (0.25, 0.3)
            case .serve: (0.3, 0.3)
            case .block: (0.2, 0.3)
            }
        }
    }

    var kind: Kind
    /// The ball's middle as it's played, and when, in play time.
    var ball: SIMD3<Float>
    var time: Double
    /// How long the ball waits on their hands: a human's touch may come late, and the ball's drawn where it
    /// should have been played until it does.
    var wait: Double = 0
    /// The way the ball comes in, on the floor.
    var incoming = SIMD2<Float>.zero
    /// When the touch was first known about: a player sets off for it no sooner.
    var known = -Double.infinity
    /// Whether they'll touch it. The match decides a block only as the ball gets to the net: until then a
    /// blocker lines up with it, and keeps their hands to themselves.
    var isSure = true

    /// How far off the ball's middle a palm is when it's on it.
    static let touching = SceneMapping.ballRadius + 0.028
    /// The longest step drawn, in metres.
    static let longest: Float = 2.2
    /// The fastest anyone's drawn off their place in the match, in metres a play second.
    static let fastest: Float = 14

    /// When the ball leaves their hands.
    var end: Double { time + wait }

    /// 0 before and after, 1 on the touch.
    func weight(at t: Double, _ over: (to: Double, from: Double)) -> Float {
        t < time ? Float(Curve.smooth(t, max(time - over.to, known), time)) : Float(1 - Curve.smooth(t, end, end + over.from))
    }

    /// It's played at `t`, sooner or later than it was to be.
    mutating func played(at t: Double) {
        time = min(time, t)
        wait = t - time
        isSure = true
    }

    /// Over, back in the pose.
    func isOver(at t: Double) -> Bool { t - end > max(kind.arms.from, kind.step.from) }

    /// Where hand `side`'s palm goes for a player facing along `forward`.
    func palm(_ side: Int, forward f: SIMD3<Float>) -> SIMD3<Float> {
        let left = SIMD3<Float>(f.z, 0, -f.x) * (side == 0 ? 1 : -1)
        let off: SIMD3<Float> = switch kind {
        case .pass: left * 0.25 - [0, 1, 0] + f * 0.15      // on the forearms, from below
        case .set: left * 0.75 - [0, 0.6, 0] - f * 0.35     // a window behind and under it
        case .attack: [0, 0.75, 0] - f * 0.8                // over the top
        case .serve: [0, 0.35, 0] - f
        case .block: left * 0.7 + [0, 0.25, 0] - f * 0.8
        }
        return ball + simd_normalize(off) * Self.touching
    }

    /// The way to face for it: the net, but a pass or a dig is played facing where the ball comes from, from
    /// behind it, so it never goes by the player first.
    func facing(_ team: TeamSide) -> Vec2 {
        kind == .pass && simd_length(incoming) > 0.5 ? Vec2(x: -incoming.x, z: -incoming.y) : Vec2(x: team.dir, z: 0)
    }

    /// The step that takes hands now at `hands` to where they're wanted, `lift` off the floor: the arms do the
    /// last few centimetres. A pass or a dig keeps its feet on the floor, and nobody goes through the net.
    func step(from hands: SIMD3<Float>, to palms: SIMD3<Float>, at: SIMD3<Float>, lift: Float, side: TeamSide) -> SIMD3<Float> {
        var d = palms - hands
        let length = simd_length(d)
        // One straight arm lands on it as posed. Two bend a little to close on it, and a block's more: it may
        // not be touched, and there may be two of them, one each side.
        let left: Float = switch kind {
        case .attack, .serve: 0
        case .pass, .set: 0.05
        case .block: 0.3
        }
        d *= max(0, length - left) / max(length, 1e-4)
        let across = simd_length(SIMD2(d.x, d.z))
        let longest = kind == .block ? 0.6 : Self.longest
        if across > longest { d *= [longest / across, 1, longest / across] }
        d.y = kind == .pass ? 0 : min(max(d.y, -lift), 0.6)
        let net: Float = kind == .pass || kind == .set ? 0.3 : 0.18
        let x = (at.x + d.x) * -side.dir
        if x < net { d.x += (net - x) * -side.dir }
        return d
    }

    /// The contact coming in `s`, if its ball is on the way.
    static func coming(in s: GameState) -> Reach? {
        guard let p = s.pending, let k = p.kind, let kind = Kind(k), let f = s.ball else { return nil }
        // Played on a tick, by when a fast ball is a few centimetres on.
        let time = Double(p.tick) * Tuning.dt
        let at = f.position(at: time), v = f.velocity(at: time)
        let wait = s.tick < p.tick ? 0 : Double(s.tick + 1 - p.tick) * Tuning.dt
        return Reach(kind: kind, ball: [at.x, at.y, at.z], time: time, wait: wait, incoming: [v.x, v.z], isSure: k != .block)
    }
}
