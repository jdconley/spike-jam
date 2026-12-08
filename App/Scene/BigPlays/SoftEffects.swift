import CoreGraphics
import RealityKit
import simd
import SpikeArt
import SpikeCore

// Tips, roll shots and dumps.

/// Feathers drift down round it.
final class FeatherEffect: PooledEffect {
    private var feathers: [(e: ModelEntity, at: SIMD3<Float>, phase: Float, size: Float)] = []
    private let puff: [ModelEntity]

    init() {
        func feather(_ c: SIMD3<Float>) -> ModelEntity {
            let e = EffectKit.flat(.extruded(LowPolyMesh.feather, depth: 0.02), c, outline: 0.022)
            // Its shaft.
            e.addChild(EffectKit.flat(.box([0.016, 0.82, 0.03], center: [0.005, -0.04, 0]), FX.ink))
            return e
        }
        let pool = EffectKit.many(9, feather(FX.white)) + EffectKit.many(5, feather(FX.sky)) + EffectKit.many(4, feather(FX.pink))
        puff = EffectKit.many(5, EffectKit.flat(.sphere(radii: [0.22, 0.17, 0.22], segments: 12, rings: 8), FX.white, outline: 0.02))
        super.init(.feather)
        var s = Scatter(21)
        for (i, e) in pool.enumerated() {
            _ = add(e)
            let a = (Float(i) + 0.3 * s.signed()) / Float(pool.count) * 2 * .pi
            let r = s.pick(0.55...1.7)
            feathers.append((e, [cosf(a) * r, s.pick(0.9...2.6), sinf(a) * r], s.unit() * 6, s.pick(0.42...0.75)))
        }
        _ = add(puff)
    }

    override func draw(_ u: Double) {
        let t = Float(u * stage.seconds), land = stage.landsAt, gone = Curve.gone(u)
        for (i, f) in feathers.enumerated() {
            let sway = sinf(t * 2.6 + f.phase)
            var p = stage.spot + f.at + [sway * 0.3, -t * 0.75, cosf(t * 2.2 + f.phase) * 0.18]
            p.y = max(p.y, 0.05 + 0.02 * Float(i % 3))
            // Never between the ball and the camera.
            let near = simd_dot(p - stage.ball, stage.away)
            let flat = p - stage.ball - stage.away * near
            if near < 0, simd_length(flat) < 0.7 { p -= stage.away * near * 2 }
            let lie = p.y < 0.12 ? Float(0.3) : 1
            let size = stage.covers(p, 0.45 * f.size) ? 0 : f.size * Curve.pop(u, 0.01 * Double(i % 8), 0.12 + 0.01 * Double(i % 8)) * gone
            e(f.e, p, size, sway, lie)
        }
        for (i, e) in puff.enumerated() {
            let a = Float(i) / 5 * 2 * .pi
            let out = Curve.out(u, land, land + 0.2)
            let p = stage.spot + [cosf(a) * (0.3 + 0.4 * out), 0.1, sinf(a) * (0.3 + 0.4 * out)]
            e.put(p,
                  scale: stage.covers(p, 0.25) ? 0 : Curve.pop(u, land, land + 0.08) * (1 - Curve.smooth(u, land + 0.15, land + 0.35)))
        }
    }

    private func e(_ e: ModelEntity, _ p: SIMD3<Float>, _ size: Float, _ sway: Float, _ lie: Float) {
        e.put(p, scale: size, turn: stage.facing * .turn(sway * 0.8 + 0.5, [0, 0, 1]) * .turn(sway * 0.6 * lie, [0, 1, 0]))
    }
}

/// A paper plane flies a loop-the-loop, dots behind it, and lands by the ball.
final class PaperPlaneEffect: PooledEffect {
    private let dots: [ModelEntity], plane: ModelEntity

    init() {
        dots = EffectKit.many(34, EffectKit.flat(.sphere(radii: [0.055, 0.055, 0.055], segments: 8, rings: 6), FX.white, outline: 0.014))
        // A dart, its nose along +x, its wings out along z.
        let wing: [SIMD2<Float>] = [[0.5, 0], [-0.4, 0.36], [-0.3, 0.06]]
        var mesh = LowPolyMesh.slab(wing, depth: 0.02)
        mesh.append(.slab(wing.map { [$0.x, -$0.y] }, depth: 0.02))
        let keel: [SIMD2<Float>] = [[0.5, 0], [-0.3, 0.02], [-0.36, -0.2]]
        plane = EffectKit.flat(mesh, FX.white, outline: 0.022)
        plane.addChild(EffectKit.flat(.extruded(keel, depth: 0.03), FX.sky, outline: 0.02))
        super.init(.paperPlane)
        _ = add(dots)
        _ = add(plane)
    }

    /// Where the plane is, `k` 0...1 along its way: from up in the air, round a loop and down beside the ball.
    private func path(_ k: Float) -> SIMD3<Float> {
        // In the picture's plane: across it, up it and into it.
        let across = stage.facingUpright.act([1, 0, 0]), back = stage.away
        let dir: Float = simd_dot(across, stage.heading) >= 0 ? 1 : -1
        let x = -2.3 + 3.1 * k
        let loop = Curve.smooth(Double(k), 0.28, 0.72) * 2 * .pi
        let r: Float = 0.5
        let y = 1.5 - 1.25 * Curve.smooth(Double(k), 0.45, 1) + r * (1 - cosf(loop)) * 0.9
        return stage.spot + across * dir * (x + r * sinf(loop) - 0.1) + [0, y, 0] + back * (0.75 - 0.15 * k)
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.spot + [0, 2.5, 0] + stage.away * 0.7)
    }

    override func draw(_ u: Double) {
        let k = Curve.line(u, 0, max(stage.landsAt + 0.18, 0.4)), gone = Curve.gone(u)
        for (i, e) in dots.enumerated() {
            let at = Float(i) / Float(dots.count)
            let on = k > at + 0.04 ? Curve.pop(Double(k), Double(at) + 0.04, Double(at) + 0.1) : 0
            let p = path(at)
            e.put(p, scale: stage.covers(p, 0.07) ? 0 : on * gone)
        }
        let p = path(k), ahead = path(min(k + 0.02, 1)) - path(max(k - 0.02, 0))
        let nose = simd_length(ahead) > 0.005 ? simd_normalize(ahead) : stage.away
        // Banked to show its top.
        let toCamera = simd_normalize(stage.shot.position - p)
        let z = simd_normalize(simd_cross(nose, toCamera + [0, 0.8, 0]))
        let y = simd_cross(z, nose)
        plane.put(p, scale: stage.covers(p, 0.4) ? 0 : Curve.pop(u, 0, 0.08) * gone * 1.15, turn: simd_quatf(simd_float3x3(nose, y, z)))
    }
}

/// The lights go down to one spot on the ball, and it tiptoes in.
final class SneakyEffect: PooledEffect {
    private let disc: ModelEntity, steps: [ModelEntity]

    init() {
        disc = EffectKit.clear(.disc(radius: 1), FX.yellow)
        // Footprints tiptoeing up to where it lands.
        var foot = LowPolyMesh.slab(LowPolyMesh.star(points: 10, inner: 0.09, outer: 0.1), depth: 0.012)
        foot.append(LowPolyMesh.slab(LowPolyMesh.star(points: 8, inner: 0.05, outer: 0.055), depth: 0.012).translated([-0.17, 0, 0]))
        for i in 0..<4 {
            foot.append(LowPolyMesh.slab(LowPolyMesh.star(points: 6, inner: 0.028, outer: 0.03), depth: 0.012)
                .translated([0.12 - 0.015 * abs(Float(i) - 1.2), 0, -0.07 + 0.048 * Float(i)]))
        }
        steps = EffectKit.many(8, EffectKit.flat(foot, FX.ink))
        super.init(.sneaky)
        _ = add(disc)
        _ = add(steps)
    }

    override func draw(_ u: Double) {
        let on = Curve.smooth(u, 0.02, 0.14) * Curve.gone(u, from: 0.84)
        let land = stage.landsAt
        let hit = 1 + 0.12 * sinf(Float(u - land) * 40) * (u > land ? expf(-Float(u - land) * 14) : 0)
        disc.fade(0.75 * on)
        disc.put([stage.ball.x, 0.012, stage.ball.z], scale: [0.8 * hit, 1, 0.8 * hit])
        let h = stage.heading
        let turn = simd_quatf.turn(atan2f(-h.z, h.x))
        for (i, e) in steps.enumerated() {
            let back = Float(steps.count - i) * 0.34 + 0.1
            let side = simd_cross(h, [0, 1, 0]) * (i % 2 == 0 ? 0.14 : -0.14)
            let when = land * 0.2 + (land * 0.8 + 0.02) * Double(i) / Double(steps.count)
            e.put(stage.spot - h * back + side + [0, 0.014, 0], scale: Curve.pop(u, when, when + 0.05) * Curve.gone(u, from: 0.84) * 1.25, turn: turn)
        }
        let view = ScreenProjector(shot: stage.shot, size: stage.screen.size)
        guard on > 0.01, let c = view.point(stage.ball) else {
            stage.screen.spotlight = nil
            return
        }
        // As big as a metre and a bit round the ball.
        let edge = view.point(stage.ball + stage.shot.basis.right * 1.25) ?? c
        stage.screen.spotlight = .init(center: c, radius: max(abs(edge.x - c.x), 44) * CGFloat(hit), dark: 0.8 * Double(on))
    }
}

/// It floats down in a bubble, which pops into more.
final class BubbleEffect: PooledEffect {
    private let big: ModelEntity, bigShine: ModelEntity, bigRim: ModelEntity, ring: ModelEntity
    private var bubbles: [(e: ModelEntity, shine: ModelEntity, rim: ModelEntity, way: SIMD3<Float>, size: Float, pops: Float)] = []
    private let drops: [ModelEntity]

    init() {
        let shineMesh = LowPolyMesh.extruded(LowPolyMesh.star(points: 10, inner: 0.1, outer: 0.105), depth: 0.02)
        big = EffectKit.clear(.sphere(radii: [0.46, 0.46, 0.46], segments: 18, rings: 12), FX.sky)
        bigShine = EffectKit.flat(shineMesh, FX.white)
        ring = EffectKit.clear(.hoop(inner: 0.82, outer: 1), FX.white)
        drops = EffectKit.many(10, EffectKit.flat(.drop(radius: 0.06, height: 0.22), FX.sky, outline: 0.014))
        // Round it, facing the camera.
        let rimMesh = LowPolyMesh.hoop(inner: 0.92, outer: 1.03).transformed(simd_float4x4(simd_quatf(angle: .pi / 2, axis: [1, 0, 0])))
        bigRim = EffectKit.flat(rimMesh, FX.white)
        bigRim.model?.materials = [Self.bothSides(FX.white)]
        let rim = EffectKit.flat(rimMesh, FX.white)
        rim.model?.materials = [Self.bothSides(FX.white)]
        let rims = EffectKit.many(16, rim)
        let balls = EffectKit.many(9, EffectKit.clear(.sphere(radii: [0.2, 0.2, 0.2], segments: 16, rings: 10), FX.sky))
            + EffectKit.many(7, EffectKit.clear(.sphere(radii: [0.2, 0.2, 0.2], segments: 16, rings: 10), FX.pink))
        let shines = EffectKit.many(16, EffectKit.flat(shineMesh, FX.white))
        super.init(.bubble)
        for e in [big, bigShine, bigRim, ring] + drops { _ = add(e) }
        var s = Scatter(33)
        for (i, e) in balls.enumerated() {
            _ = add(e)
            _ = add(shines[i])
            _ = add(rims[i])
            let a = (Float(i) * 0.618).truncatingRemainder(dividingBy: 1) * 2 * .pi
            bubbles.append((e, shines[i], rims[i], [cosf(a) * s.pick(0.5...1.3), s.pick(0.7...2.0), sinf(a) * s.pick(0.5...1.3)], s.pick(0.5...1.35),
                            s.pick(0.65...1)))
        }
    }

    private static func bothSides(_ c: SIMD3<Float>) -> UnlitMaterial {
        var m = ToonMaterial.flat(c)
        m.faceCulling = .none
        return m
    }

    override func draw(_ u: Double) {
        let land = stage.landsAt, t = Float(u * stage.seconds)
        let up = stage.shot.basis.up, right = stage.shot.basis.right, near = -stage.shot.basis.forward
        // The ball in its bubble, wobbling.
        let whole = Curve.pop(u, 0, 0.1) * (u < land + 0.015 ? 1 : 0)
        let w = 0.06 * sinf(t * 9)
        big.fade(0.42)
        big.put(stage.ball, scale: [whole * (1 + w), whole * (1 - w), whole * (1 + w)])
        bigRim.put(stage.ball, scale: [0.46 * whole * (1 + w), 0.46 * whole * (1 - w), 1], turn: stage.facing)
        bigShine.put(stage.ball + up * 0.24 - right * 0.24 + near * 0.4, scale: whole, turn: stage.facing)
        let hit = Curve.out(u, land, land + 0.18)
        ring.fade((1 - hit) * 0.9)
        let size = hit > 0 && hit < 1 ? 0.4 + hit * 1.3 : 0
        ring.put(stage.spot + [0, 0.02, 0], scale: [size, 1, size])
        for (i, e) in drops.enumerated() {
            let a = Float(i) / Float(drops.count) * 2 * .pi
            let d = Curve.out(u, land, land + 0.16)
            e.put(stage.spot + [0, 0.35, 0] + (right * cosf(a) + up * sinf(a)) * (0.4 + 0.5 * d), scale: d > 0 && d < 1 ? 1.2 - d * 0.6 : 0, turn: stage.facing * .turn(a - .pi / 2, [0, 0, 1]))
        }
        let after = Float(max(u - land, 0) / max(1 - land, 0.01))
        for (i, b) in bubbles.enumerated() {
            let k = after / b.pops
            let rise = 1 - powf(1 - min(k, 1), 2)
            var p = stage.spot + b.way * rise + [0.08 * sinf(t * 4 + Float(i)), 0.25, 0]
            // Not over the ball.
            let off = p - stage.ball
            if simd_length(off) < 0.55 { p = stage.ball + simd_normalize(off + [0, 0.02, 0]) * 0.55 }
            let grown = u > land ? Curve.pop(u, land, land + 0.1) : 0
            // A last swell as it pops.
            let size = (k < 1 && !stage.covers(p, 0.28 * b.size)) ? b.size * grown * (k > 0.93 ? 1.25 : 1) : 0
            b.e.fade(k > 0.93 ? 0.3 : 0.6)
            b.e.put(p, scale: size)
            b.rim.put(p, scale: [0.2 * size, 0.2 * size, 1], turn: stage.facing)
            b.shine.put(p + (up - right) * 0.09 * b.size + near * 0.2 * b.size, scale: size * 0.42, turn: stage.facing)
        }
    }
}
