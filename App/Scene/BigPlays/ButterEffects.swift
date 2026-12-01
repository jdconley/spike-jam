import RealityKit
import simd
import SpikeArt
import SpikeCore

// Butter sets.

/// Melted butter runs and drips behind the ball, a pat of it on top.
final class GoldenDripEffect: PooledEffect {
    private let icing: ModelEntity, shine: ModelEntity, blobs: [ModelEntity], drops: [ModelEntity], pat: ModelEntity, puddle: ModelEntity
    /// Where the runs hang down from the edge, and how far.
    private static let runs: [(x: Float, long: Float)] = [(-0.8, 0.42), (-0.48, 0.8), (-0.14, 0.5), (0.2, 1), (0.52, 0.6), (0.84, 0.36)]

    init() {
        // A wide edge of it, dripping.
        var outline: [SIMD2<Float>] = [[1, 0], [0.96, 0.16], [0.8, 0.22], [-0.8, 0.22], [-0.96, 0.16], [-1, 0]]
        for r in Self.runs {
            let w: Float = 0.125
            outline.append([r.x - w - 0.02, -0.12])
            outline.append([r.x - w, -r.long + w])
            for k in 1..<6 {
                let a = Float.pi + Float(k) / 6 * .pi
                outline.append([r.x + cosf(a) * w, -r.long + w + sinf(a) * w])
            }
            outline.append([r.x + w, -r.long + w])
            outline.append([r.x + w + 0.02, -0.12])
        }
        icing = EffectKit.flat(.extruded(outline, depth: 0.1), FX.gold, outline: 0.03)
        shine = EffectKit.flat(.box([1.1, 0.045, 0.12], center: [0, 0.1, 0]), FX.cream)
        blobs = EffectKit.many(4, EffectKit.flat(.sphere(radii: [0.13, 0.12, 0.13], segments: 12, rings: 8), FX.gold, outline: 0.022))
        drops = EffectKit.many(6, EffectKit.flat(.drop(radius: 0.1, height: 0.4), FX.gold, outline: 0.022))
        pat = EffectKit.toon(.box([0.62, 0.26, 0.4]), FX.yellow, outline: 0.03)
        puddle = EffectKit.flat(.slab(LowPolyMesh.burst(points: 9, inner: 0.75, outer: 0.9, seed: 61), depth: 0.014), FX.gold)
        super.init(.goldenDrip)
        for e in blobs + drops + [icing, shine, pat, puddle] { _ = add(e) }
    }

    override func draw(_ u: Double) {
        let gone = Curve.gone(u, from: 0.78), t = Float(u * stage.seconds)
        let from = stage.touch
        // Behind the ball as you look, wider than it.
        let at = stage.nearSide(from + stage.away * 0.45 + [0, 0.18, 0])
        let on = Curve.pop(u, 0.02, 0.16) * gone
        // It runs further down all the time.
        let run = (0.35 + 0.75 * Curve.smooth(u, 0.05, 0.9)) * on
        icing.put(at, scale: [on, run, on], turn: stage.facingUpright)
        shine.put(at + [0, 0.06, 0], scale: [on, on, on], turn: stage.facingUpright)
        let melt = Curve.smooth(u, 0.15, 0.85)
        pat.put(at + [0, 0.22 * run + 0.1 - 0.05 * melt, 0], scale: [on * (1 + 0.28 * melt), on * (1 - 0.4 * melt), on * (1 + 0.28 * melt)],
                turn: stage.facingUpright * .turn(0.5 + 0.1 * sinf(t * 4)))
        for (i, e) in drops.enumerated() {
            let r = Self.runs[i]
            let when = 0.2 + 0.09 * Double((i * 5) % 6)
            let fall = Float(max(u - when, 0) * stage.seconds)
            let p = at + stage.facingUpright.act([r.x * on, -r.long * run - 0.3 - 2.2 * fall * fall, 0])
            e.put(p, scale: p.y < 0.05 ? 0 : Curve.pop(u, when - 0.05, when + 0.04) * gone)
        }
        // And off the ball.
        let flown = stage.ball - from
        for (i, e) in blobs.enumerated() {
            let k = Float(i + 1) / 5
            e.put(from + flown * k + [0, -0.22 - 0.1 * Float(i % 2), 0] + stage.away * 0.2, scale: Curve.pop(u, 0.04 * Double(i), 0.16 + 0.04 * Double(i)) * gone * (0.6 + 0.5 * k))
        }
        let foot = SIMD3<Float>(from.x, 0, from.z) + stage.away * 0.2
        let spread = Curve.pop(u, 0.35, 0.6) * gone
        puddle.put(foot + [0, 0.008, 0], scale: [spread, 1, spread * 0.8])
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.touch + [0, 0.7, 0])
        out.append(stage.touch - [0, 0.9, 0])
    }
}

/// Light round the setter's hands.
final class HaloEffect: PooledEffect {
    private let halo: ModelEntity, halo2: ModelEntity, rays: [ModelEntity], stars: [ModelEntity]

    init() {
        halo = EffectKit.flat(.torus(radius: 0.52, tube: 0.075, sides: 32), FX.gold, outline: 0.026)
        halo2 = EffectKit.flat(.torus(radius: 0.52, tube: 0.034, sides: 32).translated([0, 0.06, 0]), FX.cream)
        rays = EffectKit.many(14, EffectKit.flat(.extruded([[-0.03, 0], [0.03, 0], [0.12, 0.7], [-0.12, 0.7]], depth: 0.015), FX.yellow, outline: 0.018))
        stars = EffectKit.many(6, EffectKit.flat(.extruded(LowPolyMesh.star(points: 4, inner: 0.045, outer: 0.17), depth: 0.02), FX.white, outline: 0.014))
        super.init(.halo)
        for e in [halo, halo2] + rays + stars { _ = add(e) }
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.touch + [0, 1.0, 0])
        out.append(stage.touch - [0, 0.9, 0])
    }

    override func draw(_ u: Double) {
        let gone = Curve.gone(u, from: 0.78), t = Float(u * stage.seconds)
        let hands = stage.hands(stage.play.athlete) ?? stage.touch
        let on = Curve.pop(u, 0.02, 0.16) * gone
        // Behind the hands, the rays turning.
        let back = stage.nearSide(hands + stage.away * 0.75)
        for (i, e) in rays.enumerated() {
            let a = Float(i) / Float(rays.count) * 2 * .pi + t * 0.9
            let long: Float = i % 2 == 0 ? 1.25 : 0.85
            e.put(back + stage.facing.act([sinf(a) * 0.62, cosf(a) * 0.62, 0]), scale: [on, on * long, on], turn: stage.facing * .turn(-a, [0, 0, 1]))
        }
        // The halo round the wrists, rocking.
        let rock = simd_quatf.turn(0.3 * sinf(t * 5), [1, 0, 0]) * .turn(0.25 * cosf(t * 5), [0, 0, 1])
        let at = hands - [0, 0.22, 0]
        halo.put(at, scale: on, turn: rock)
        halo2.put(at, scale: on, turn: rock)
        for (i, e) in stars.enumerated() {
            let a = Float(i) * 1.047 + 0.4
            e.put(back + stage.facing.act([cosf(a) * 1.05, sinf(a) * 0.95, 0.1]), scale: max(0, sinf(t * 8 + Float(i) * 1.7)) * on, turn: stage.facing)
        }
    }
}

/// The ball glints and spins, close up, in a crystal.
final class GemEffect: PooledEffect {
    private let gem: ModelEntity, edges: ModelEntity, glints: [ModelEntity], smalls: [ModelEntity]

    init() {
        let shape = LowPolyMesh.gem(radius: 0.4, height: 0.5, sides: 8)
        gem = EffectKit.clear(shape, FX.cyan)
        // Its girdle, where you'd see the cut.
        edges = EffectKit.flat(.torus(radius: 0.4, tube: 0.018, sides: 8, tubeSides: 5).translated([0, 0.125, 0]), FX.white)
        edges.addChild(EffectKit.flat(.torus(radius: 0.2, tube: 0.014, sides: 8, tubeSides: 5).translated([0, 0.48, 0]), FX.white))
        glints = EffectKit.many(5, EffectKit.flat(.extruded(LowPolyMesh.star(points: 4, inner: 0.035, outer: 0.26), depth: 0.02), FX.white, outline: 0.012))
        smalls = EffectKit.many(8, EffectKit.toon(.gem(radius: 0.1, height: 0.13, sides: 6), FX.pink, outline: 0.014))
        super.init(.gem)
        for e in [gem, edges] + glints + smalls { _ = add(e) }
    }

    override func draw(_ u: Double) {
        let gone = Curve.gone(u, from: 0.78), t = Float(u * stage.seconds)
        let on = Curve.pop(u, 0.02, 0.16) * gone
        let spin = simd_quatf.turn(0.14, [0, 0, 1]) * .turn(t * 4.2)
        gem.fade(0.4)
        gem.put(stage.ball, scale: on, turn: spin)
        // Once the camera's in: going in it looks past them at the ball.
        edges.put(stage.ball, scale: Curve.pop(u, 0.16, 0.26) * gone, turn: spin)
        let b = stage.shot.basis
        for (i, e) in glints.enumerated() {
            let a = Float(i) * 1.256 + 0.5
            let twinkle = max(0, sinf(t * 7 + Float(i) * 2.1))
            e.put(stage.ball + (b.right * cosf(a) + b.up * sinf(a)) * 0.44 - b.forward * 0.1, scale: twinkle * on * (i % 2 == 0 ? 1.1 : 0.7),
                  turn: stage.facing * .turn(t, [0, 0, 1]))
        }
        for (i, e) in smalls.enumerated() {
            let a = Float(i) / Float(smalls.count) * 2 * .pi + t * 1.5
            let p = stage.ball + (b.right * cosf(a) * 0.95 + b.up * sinf(a) * 0.62) + b.forward * 0.25
            e.put(p, scale: on * (i % 2 == 0 ? 1 : 0.7), turn: .turn(t * 3 + Float(i)))
        }
    }

    override func camera(_ u: Double) -> CameraShot? {
        // Close, on the ball, from behind your team.
        let s: Float = stage.ball.z > 0 ? -1 : 1
        let p = stage.ball + [-stage.up * 2.5, 0.25, s * (1.0 - 0.6 * Float(u))]
        return CameraShot(position: p, target: stage.ball, fov: 38)
    }
}

/// A sparkle ribbon from the hands to the hitter.
final class RibbonEffect: PooledEffect {
    private static let count = 26
    private let bars: [ModelEntity], stars: [ModelEntity], ring: ModelEntity
    private var hitter: AthleteID?

    init() {
        bars = EffectKit.many(Self.count, EffectKit.flat(.box([1, 0.035, 0.24]), FX.pink, outline: 0.018))
        stars = EffectKit.many(12, EffectKit.flat(.extruded(LowPolyMesh.star(points: 4, inner: 0.05, outer: 0.2), depth: 0.02), FX.yellow, outline: 0.014))
        ring = EffectKit.clear(.hoop(inner: 0.8, outer: 1), FX.pink)
        super.init(.ribbon)
        for e in bars + stars + [ring] { _ = add(e) }
    }

    override func begin() { hitter = stage.state.pending.flatMap { $0.kind == .attack ? $0.athlete : nil } }

    /// Along the set's flight, under it, and waving.
    private func point(_ k: Float, _ t: Float) -> SIMD3<Float> {
        let p = stage.along(Double(k))
        let wave = sinf(k * 13 - t * 6)
        return p + [0.1 * wave, -0.34 + 0.11 * sinf(k * 9 - t * 5), 0.05 * wave] + stage.away * 0.25
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.along(1))
        out.append(stage.touch)
    }

    override func draw(_ u: Double) {
        let gone = Curve.gone(u, from: 0.78), t = Float(u * stage.seconds)
        let reach = Curve.out(u, 0, 0.5)
        for (i, e) in bars.enumerated() {
            let a = Float(i) / Float(Self.count), b = Float(i + 1) / Float(Self.count)
            guard reach > a else { e.hide(); continue }
            let p = point(a, t), q = point(min(b, reach), t), d = q - p
            let length = simd_length(d)
            guard length > 0.01 else { e.hide(); continue }
            let x = d / length
            let side = simd_normalize(simd_cross(x, [0, 1, 0]) + [0.0001, 0, 0.0001])
            let twist = simd_quatf(angle: 0.6 * sinf(a * 11 - t * 5), axis: x)
            let y = simd_cross(side, x)
            let turn = twist * simd_quatf(simd_float3x3(x, -y, -side))
            e.put((p + q) / 2, scale: [length * 1.15, gone, gone], turn: turn)
        }
        for (i, e) in stars.enumerated() {
            let k = (Float(i) + 0.5) / Float(stars.count)
            let off: Float = i % 2 == 0 ? 0.24 : -0.2
            let twinkle = 0.55 + 0.45 * sinf(t * 10 + Float(i) * 1.9)
            e.put(point(k, t) + [0, off, 0], scale: reach > k ? twinkle * gone : 0, turn: stage.facing * .turn(t * 2 + Float(i), [0, 0, 1]))
        }
        // Round the hitter's feet.
        let grown = Curve.pop(u, 0.4, 0.55) * gone
        ring.fade(0.85 * grown)
        if let at = hitter.flatMap({ stage.feet($0) }) {
            ring.put([at.x, 0.02, at.z], scale: [grown * 0.75, 1, grown * 0.75])
        }
    }
}
