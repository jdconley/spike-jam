import RealityKit
import simd
import SpikeArt
import SpikeCore

// Block touches: the ball slows off the hands and plays on.

/// Sparks off the fingertips.
final class SparksEffect: PooledEffect {
    private var sparks: [(e: ModelEntity, way: SIMD3<Float>, size: Float)] = []
    private let flash: ModelEntity, flash2: ModelEntity, stars: [ModelEntity]

    init() {
        let streak: [SIMD2<Float>] = [[0, 0], [0.3, 0.055], [0.62, 0], [0.3, -0.055]]
        let pool = [FX.yellow, FX.orange, FX.white].flatMap { EffectKit.many(8, EffectKit.flat(.extruded(streak, depth: 0.05), $0, outline: 0.014)) }
        flash = EffectKit.flat(.extruded(LowPolyMesh.burst(points: 12, inner: 0.35, outer: 0.72, seed: 17), depth: 0.02), FX.orange, outline: 0.03)
        flash2 = EffectKit.flat(.extruded(LowPolyMesh.burst(points: 12, inner: 0.2, outer: 0.48, seed: 17), depth: 0.03), FX.yellow)
        stars = EffectKit.many(6, EffectKit.flat(.extruded(LowPolyMesh.star(points: 4, inner: 0.05, outer: 0.2), depth: 0.02), FX.white, outline: 0.014))
        super.init(.sparks)
        for e in [flash, flash2] + stars { _ = add(e) }
        var s = Scatter(7)
        for e in pool {
            _ = add(e)
            sparks.append((e, simd_normalize([s.signed(), s.signed() + 0.35, s.signed()]), s.pick(0.7...1.35)))
        }
    }

    override func frame(_ u: Double) {
        let t = Float(u * stage.seconds), gone = Curve.gone(u, from: 0.8)
        let at = stage.touch
        let behind = stage.away * 0.45
        let pop = Curve.pop(u, 0, 0.1) * (1 - Curve.smooth(u, 0.35, 0.7))
        flash.put(at + behind, scale: pop * (1 + 0.08 * sinf(t * 30)), turn: stage.facing)
        flash2.put(at + behind * 0.9, scale: pop * (1 + 0.08 * sinf(t * 30 + 1)), turn: stage.facing)
        for s in sparks {
            let d = Curve.out(u, 0, 0.75)
            // In the picture's plane and back, so none comes over the ball.
            var way = s.way
            let near = simd_dot(way, stage.away)
            if near < 0 { way -= stage.away * near * 1.6 }
            way = simd_normalize(way)
            let p = at + way * (0.28 + 1.35 * d * s.size) + [0, -0.35 * t * t, 0]
            // Never in the way of the ball.
            let off = p - stage.ball, across = off - stage.shot.basis.forward * simd_dot(off, stage.shot.basis.forward)
            s.e.put(p, scale: simd_length(across) < 0.34 && simd_dot(off, stage.shot.basis.forward) < 0 ? 0 : s.size * gone * (1 - 0.45 * d), turn: .along(way))
        }
        for (i, e) in stars.enumerated() {
            let a = Float(i) / 6 * 2 * .pi + 0.4
            let b = stage.shot.basis
            let r = 0.6 + 0.7 * Curve.out(u, 0.05, 0.6)
            let twinkle = max(0, sinf(t * 9 + Float(i) * 1.8))
            e.put(at + behind + (b.right * cosf(a) + b.up * sinf(a)) * r, scale: twinkle * gone * 1.3, turn: stage.facing)
        }
    }
}

/// A ripple through the air, as if it were glass.
final class GlassEffect: PooledEffect {
    private let rings: [ModelEntity], cracks: [ModelEntity], shards: [ModelEntity], glint: [ModelEntity]
    private var ways: [SIMD3<Float>] = []

    init() {
        rings = EffectKit.many(4, EffectKit.clear(.hoop(inner: 0.86, outer: 1), FX.sky))
        cracks = EffectKit.many(8, EffectKit.flat(.slab(LowPolyMesh.crack, depth: 0.02), FX.white))
        shards = EffectKit.many(14, EffectKit.flat(.extruded([[-0.1, -0.12], [0.13, -0.04], [-0.02, 0.16]], depth: 0.02), FX.sky, outline: 0.014))
        glint = EffectKit.many(4, EffectKit.flat(.extruded(LowPolyMesh.star(points: 4, inner: 0.05, outer: 0.24), depth: 0.02), FX.white))
        super.init(.glass)
        for e in rings + cracks + shards + glint { _ = add(e) }
        var s = Scatter(19)
        ways = shards.map { _ in [s.signed(), s.signed() + 0.2, s.pick(0.1...0.8)] }
    }

    override func frame(_ u: Double) {
        let t = Float(u * stage.seconds), gone = Curve.gone(u, from: 0.78)
        // A pane facing the camera, a little behind the ball.
        let pane = stage.facing * simd_quatf.turn(.pi / 2, [1, 0, 0])
        let at = stage.touch + stage.away * 0.35
        for (i, e) in rings.enumerated() {
            let k = Curve.out(u, 0.1 * Double(i), 0.5 + 0.13 * Double(i))
            e.fade((1 - k) * 0.95)
            e.put(at, scale: k > 0 && k < 1 ? 0.25 + 1.7 * k : 0, turn: pane)
        }
        for (i, e) in cracks.enumerated() {
            let a = Float(i) / Float(cracks.count) * 2 * .pi + 0.25
            let grow = Curve.out(u, 0, 0.16) * (1 - Curve.smooth(u, 0.4, 0.62)) * (i % 2 == 0 ? 1.0 : 0.65)
            e.put(at + stage.facing.act([cosf(a) * 0.2, sinf(a) * 0.2, 0]), scale: [grow, 1, max(grow, 0.01)],
                  turn: stage.facing * .turn(a, [0, 0, 1]) * .turn(.pi / 2, [1, 0, 0]))
        }
        for (e, w) in zip(shards, ways) {
            let d = Curve.out(u, 0.22, 0.95)
            let out = simd_length(SIMD2<Float>(w.x, w.y))
            let way = SIMD3<Float>(w.x, w.y, 0) / max(out, 0.1)
            let p = at + stage.facing.act(way * (0.45 + 1.0 * d)) + stage.away * w.z * d + [0, -0.5 * powf(max(t - 0.2, 0), 2), 0]
            e.put(p, scale: Curve.pop(u, 0.18, 0.26) * gone * (0.8 + 0.5 * w.z), turn: stage.facing * .turn(t * 4 * w.x, [0.3, 0.4, 1]))
        }
        for (i, e) in glint.enumerated() {
            let a = Float(i) * 1.7 + 0.6
            e.put(at + stage.facing.act([cosf(a) * 0.75, sinf(a) * 0.65, 0.05]), scale: max(0, sinf(t * 8 + Float(i) * 1.6)) * gone, turn: stage.facing)
        }
    }
}
