import Foundation
import simd
import SpikeCore

/// Where the camera goes for a big play: in fast, and back behind your team before control returns. In the
/// middle of a rally it stays on your side, looking the way you always look; a play that ends the point may
/// go anywhere. (An effect that is a camera's has its own shot.)
@MainActor
struct BigPlayCamera {
    /// Real steps to get in.
    static let inSteps = 9.0
    /// The share of the return steps it's back in: the rest is spare.
    static let backShare = 0.8
    /// For a play that ends the point, the steps at its end it goes back in.
    static let leaveSteps = 22.0
    /// Past this turn, in degrees, it cuts.
    static let easedTurn: Float = 65

    /// How far it is from the play's own shot (1) to the usual one (0), `age` real steps into `p`.
    static func weight(_ p: BigPlay, age: Double) -> Float {
        guard age >= 0 else { return 0 }
        let enter = Curve.out(age, 0, inSteps)
        if p.returnSteps > 0 {
            return enter * (1 - Curve.smooth(age, Double(p.steps), Double(p.steps) + Double(p.returnSteps) * backShare))
        }
        return enter * (1 - Curve.smooth(age, Double(p.steps) - leaveSteps, Double(p.steps)))
    }

    /// The shot drawn: `shot`, `w` of the way from `base`, eased or cut.
    static func drawn(_ shot: CameraShot, over base: CameraShot, weight w: Float, cut: Bool) -> CameraShot {
        guard w > 0 else { return base }
        return cut ? shot : base.mixed(shot, w)
    }

    static func turn(_ a: CameraShot, _ b: CameraShot) -> Float {
        acosf(min(max(simd_dot(a.basis.forward, b.basis.forward), -1), 1)) * 180 / .pi
    }

    // MARK: The plays' own shots

    /// Where it stands, off what it looks at: picked as the play starts, so that it doesn't jump.
    private(set) var offset: SIMD3<Float> = [-4, 2, 1]

    /// Picks a place for `stage`'s play.
    init(_ stage: EffectStage, subjects: [SIMD3<Float>], aspect: Float) {
        let p = stage.play
        let players = stage.people(but: [p.athlete])
        if p.kind.endsPoint {
            offset = Self.landing(stage, subjects, players, aspect)
        } else {
            offset = Self.rally(stage, players, aspect)
        }
    }

    private static func focus(_ stage: EffectStage) -> SIMD3<Float> {
        switch stage.play.kind {
        case .dig, .pancake: stage.spot + [0, 0.55, 0]
        case .stuff: [stage.spot.x * 0.6, 1.5, stage.spot.z]
        case .blockTouch, .butter: stage.touch
        default: stage.spot + [0, 0.35, 0]
        }
    }

    /// In the middle of a rally: behind it, on your side of the net.
    private static func rally(_ stage: EffectStage, _ players: [SIMD3<Float>], _ aspect: Float) -> SIMD3<Float> {
        let f = focus(stage)
        let (back, high): (Float, Float) = switch stage.play.kind {
        case .butter: (5.6, 0.2)
        case .blockTouch: (4.8, 0.3)
        default: (4.0, 1.6)
        }
        var best: (SIMD3<Float>, Float)?
        for side in [Float(-2.4), -1.2, 0, 1.2, 2.4] {
            var at = f + [-stage.up * back, high, side]
            // Over the net from your side, for a dig of theirs.
            let depth = -at.x * stage.up
            if depth < 1.2 {
                at.x = -stage.up * 1.2
                at.y = max(at.y, stage.netHeight + 1.0)
            }
            let cost = blocked(at, f, players) * 4 + crowded(at, simd_normalize(f - at), players) + abs(side) * 0.05 + (side * f.z > 0 ? 0.1 : 0)
            if best == nil || cost < best!.1 { best = (at - f, cost) }
        }
        return best!.0
    }

    /// Where a point ends: the picture that shows the ball come down, where nobody's in the way, turned as
    /// little from the usual one as that allows.
    private static func landing(_ stage: EffectStage, _ subjects: [SIMD3<Float>], _ players: [SIMD3<Float>], _ aspect: Float) -> SIMD3<Float> {
        let f = focus(stage)
        if stage.play.kind == .stuff { return roof(stage, subjects, players, aspect) }
        let (r, high): (Float, Float) = switch stage.play.kind {
        case .toolKill: (5.0, 2.0)
        case .tipKill, .rollKill, .dumpKill: (4.5, 1.7)
        default: (5.0, 2.0)
        }
        let forward = stage.up
        let ways = (0...4).map { stage.along(0.5 + Double($0) / 8) } + subjects
        let spot = stage.spot + [0, SceneMapping.ballRadius, 0]
        let allNow = stage.people()
        let allGoals: [SIMD3<Float>] = stage.state.motion.values.map { SIMD3($0.goal.x, 0, $0.goal.z) }
        var best: (SIMD3<Float>, Float)?
        for dh in [Float(0), 0.7] {
            for degrees in stride(from: Float(-110), through: 110, by: 10) {
                let a = degrees * .pi / 180
                let off = SIMD3<Float>(-forward * cosf(a) * r, high + dh, sinf(a) * r)
                let at = f + off
                let shot = CameraShot(position: at, target: f, fov: 34)
                let b = shot.basis
                var cost = abs(degrees) / 90 * 0.5 + dh * 0.35
                for w in ways {
                    let d = w - at, z = simd_dot(d, b.forward)
                    // Behind the camera, or so close that it's all you'd see.
                    if z < 1.2 { cost += 3; continue }
                    cost += max(0, max(abs(simd_dot(d, b.right)) / (z * aspect), abs(simd_dot(d, b.up)) / z) - 0.45) * 2
                }
                cost += blocked(at, f, players) * 3 + blocked(at, spot, allNow) * 3 + blocked(at, spot, allGoals) * 2
                    + blocked(at, ways[0], players) + crowded(at, b.forward, players) * 1.5
                // In the net, or looking through it at the landing.
                if abs(at.x) < 0.5, abs(at.z) < 6 { cost += 2 }
                if at.x * f.x < 0, at.y < stage.netHeight + 1.2 { cost += 1.2 }
                // In the stands, or up the first referee's stand.
                if abs(at.z) > 10 || abs(at.x) > 14 { cost += 3 }
                if hypot(at.x, at.z + 6) < 2 || hypot(at.x, at.z - 6) < 1.5 { cost += 2 }
                if best == nil || cost < best!.1 { best = (off, cost) }
            }
        }
        return best!.0
    }

    /// A stuff: from the hitter's side, over their heads, looking at the roof with the ball coming down
    /// off it.
    private static func roof(_ stage: EffectStage, _ subjects: [SIMD3<Float>], _ players: [SIMD3<Float>], _ aspect: Float) -> SIMD3<Float> {
        let f = focus(stage), side: Float = stage.play.athlete.team == .home ? 1 : -1
        let z = stage.feet(stage.play.athlete)?.z ?? f.z
        var best: (SIMD3<Float>, Float)?
        for x in [Float(3.6), 4.4, 5.4, 6.4] {
            for across in [Float(-3.6), -2.4, -1.2, 1.2, 2.4, 3.6] {
                for y in [Float(2.5), 3.3, 4.1] {
                    let at = SIMD3<Float>(side * (x + abs(f.x) * 0.5), y, z + across)
                    let look = SIMD3<Float>(0, stage.netHeight - 0.4, z)
                    let forward = simd_normalize(look - at)
                    var cost = blocked(at, f, players) * 3 + blocked(at, look, players) * 1.5 + crowded(at, forward, players) * 1.5
                    cost += (x - 3.6) * 0.15
                    cost += (y - 2.5) * 0.2 + abs(across) * 0.04
                    if abs(at.z) > 4.6 { cost += 1.5 }
                    if best == nil || cost < best!.1 { best = (at - f, cost) }
                }
            }
        }
        return best!.0
    }

    /// How much players are in the way of `to`, seen from `from`: the widest anyone is of the line, 0 for
    /// nobody near it.
    static func blocked(_ from: SIMD3<Float>, _ to: SIMD3<Float>, _ players: [SIMD3<Float>]) -> Float {
        var worst: Float = 0
        for p in players {
            let body = p + [0, 0.95, 0]
            let d = to - from, t = min(max(simd_dot(body - from, d) / max(simd_length_squared(d), 0.01), 0), 1)
            // Behind it they don't matter.
            guard t < 0.93 else { continue }
            let off = body - (from + d * t)
            let wide = hypot(off.x, off.z), tall = abs(off.y)
            if tall < 1.15 { worst = max(worst, max(0, 1 - wide / 0.75)) }
        }
        return worst
    }

    /// How much of the picture players right in front of the camera take up.
    static func crowded(_ from: SIMD3<Float>, _ forward: SIMD3<Float>, _ players: [SIMD3<Float>]) -> Float {
        players.reduce(0) { sum, p in
            let d = p + [0, 1, 0] - from, z = simd_dot(d, forward)
            return z > -0.4 && z < 2.6 && simd_length(d - forward * z) < 1.9 ? sum + (2.6 - max(z, 0)) / 2.6 : sum
        }
    }

    /// The play's shot now. `subjects` gets the ball's points too.
    func shot(_ stage: EffectStage, subjects: inout [SIMD3<Float>], u: Double, aspect: Float) -> CameraShot {
        let f = Self.focus(stage)
        // A slow push in.
        let push = 1 - 0.1 * Curve.smooth(u, 0, 1)
        let ball = stage.anchor
        let lean: Float = stage.play.kind.endsPoint ? 0.3 : 0.45
        var target = simd_mix(f, ball, SIMD3(repeating: lean))
        // No lower than it stands, and not far from where it's going.
        target.y = max(target.y, 0.3)
        // After a slammed ball, for a moment.
        target += (stage.eye - stage.anchor) * 0.75
        let shot = CameraShot(position: f + offset * push, target: target, fov: stage.play.kind.endsPoint ? 33 : 34)
        subjects.append(ball)
        subjects.append(ball + [0, 0.35, 0])
        subjects.append(f)
        return shot.fitting(subjects, aspect: aspect, edge: 0.72, top: 0.72, bottom: 0.74, maxFov: 64)
    }
}
