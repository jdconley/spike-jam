import RealityKit
import simd
import SpikeArt
import SpikeCore

// Butter sets.

/// A trail of butter melts and drips behind the ball.
final class GoldenDripEffect: PooledEffect {
    private let blobs: [ModelEntity], drops: [ModelEntity], pat: ModelEntity, puddle: ModelEntity, dish: ModelEntity

    init() {
        blobs = EffectKit.many(9, EffectKit.flat(.sphere(radii: [0.17, 0.15, 0.17], segments: 12, rings: 8), FX.gold, outline: 0.024))
        drops = EffectKit.many(9, EffectKit.flat(.drop(radius: 0.09, height: 0.42), FX.gold, outline: 0.02))
        pat = EffectKit.toon(.box([0.5, 0.22, 0.34]), FX.yellow, outline: 0.03)
        dish = EffectKit.toon(.box([0.72, 0.06, 0.5]), FX.white, outline: 0.025)
        puddle = EffectKit.flat(.slab(LowPolyMesh.burst(points: 9, inner: 0.6, outer: 0.9, seed: 61), depth: 0.014), FX.gold)
        super.init(.goldenDrip)
        for e in blobs + drops + [pat, dish, puddle] { _ = add(e) }
    }

    override func frame(_ u: Double) {
        let gone = Curve.gone(u, from: 0.78), t = Float(u * stage.seconds)
        let from = stage.touch
        let flown = stage.ball - from, length = simd_length(flown)
        let d = length > 0.02 ? flown / length : SIMD3<Float>(0, 1, 0)
        // From the hands to behind the ball.
        for (i, e) in blobs.enumerated() {
            let k = Float(i) / Float(blobs.count - 1)
            let p = from + d * max(length - 0.3, 0) * k + [0, -0.05 - 0.1 * (1 - k) * Curve.smooth(u, 0.2, 0.9), 0]
            let size = Curve.pop(u, 0.02 * Double(i), 0.14 + 0.02 * Double(i)) * gone * (0.7 + 0.5 * k) * (1 + 0.06 * sinf(t * 9 + Float(i)))
            e.put(p + stage.away * 0.12, scale: length * k > length - 0.28 && length > 0.3 ? 0 : size)
            // Each drips.
            let when = 0.14 + 0.06 * Double((i * 4) % 9)
            let fall = Float(max(u - when, 0) * stage.seconds)
            let hang = Curve.pop(u, when - 0.06, when + 0.04)
            let q = p + [0, -0.4 - 2.1 * fall * fall, 0] + stage.away * 0.14
            drops[i].put(q, scale: q.y < 0.05 ? 0 : hang * gone * (0.8 + 0.25 * Float(i % 3)))
        }
        let foot = SIMD3<Float>(from.x, 0, from.z) + stage.away * 0.2
        let spread = Curve.pop(u, 0.35, 0.6) * gone
        puddle.put(foot + [0, 0.008, 0], scale: [spread, 1, spread * 0.8])
        // The butter itself, over the setter's hands, going soft.
        let at = from + stage.away * 0.5 + [0, 0.62, 0]
        let melt = Curve.smooth(u, 0.15, 0.8)
        let pop = Curve.pop(u, 0.03, 0.16) * gone
        pat.put(at + [0, 0.02 - 0.05 * melt, 0], scale: [pop * (1 + 0.28 * melt), pop * (1 - 0.4 * melt), pop * (1 + 0.28 * melt)], turn: .turn(0.5 + 0.1 * sinf(t * 4)))
        dish.put(at - [0, 0.14, 0], scale: pop, turn: .turn(0.5 + 0.1 * sinf(t * 4)))
    }

    override var subjects: [SIMD3<Float>] { [stage.touch + [0, 0.9, 0]] }
}

/// Light round the setter's hands.
final class HaloEffect: PooledEffect {
    private let halo: ModelEntity, halo2: ModelEntity, rays: [ModelEntity], glow: ModelEntity, stars: [ModelEntity]

    init() {
        halo = EffectKit.flat(.torus(radius: 0.52, tube: 0.075, sides: 32), FX.gold, outline: 0.026)
        halo2 = EffectKit.flat(.torus(radius: 0.52, tube: 0.034, sides: 32).translated([0, 0.06, 0]), FX.cream)
        rays = EffectKit.many(14, EffectKit.flat(.extruded([[-0.03, 0], [0.03, 0], [0.11, 0.62], [-0.11, 0.62]], depth: 0.015), FX.yellow, outline: 0.016))
        glow = EffectKit.clear(LowPolyMesh.disc(radius: 1).transformed(simd_float4x4(simd_quatf(angle: .pi / 2, axis: [1, 0, 0]))), FX.cream)
        stars = EffectKit.many(6, EffectKit.flat(.extruded(LowPolyMesh.star(points: 4, inner: 0.045, outer: 0.17), depth: 0.02), FX.white, outline: 0.014))
        super.init(.halo)
        for e in [glow, halo, halo2] + rays + stars { _ = add(e) }
    }

    override var subjects: [SIMD3<Float>] { [stage.touch + [0, 1.0, 0]] }

    override func frame(_ u: Double) {
        let gone = Curve.gone(u, from: 0.78), t = Float(u * stage.seconds)
        let hands = stage.hands(stage.play.athlete) ?? stage.touch
        let on = Curve.pop(u, 0.02, 0.16) * gone
        // Behind the hands, the rays turning.
        let back = hands + stage.away * 0.75
        for (i, e) in rays.enumerated() {
            let a = Float(i) / Float(rays.count) * 2 * .pi + t * 0.9
            let long: Float = i % 2 == 0 ? 1.25 : 0.85
            e.put(back + stage.facing.act([sinf(a) * 0.62, cosf(a) * 0.62, 0]), scale: [on, on * long, on], turn: stage.facing * .turn(-a, [0, 0, 1]))
        }
        glow.fade(0.5 * on)
        glow.put(back + stage.away * 0.1, scale: on * 0.62, turn: stage.facing)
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

    override func frame(_ u: Double) {
        let gone = Curve.gone(u, from: 0.78), t = Float(u * stage.seconds)
        let on = Curve.pop(u, 0.02, 0.16) * gone
        let spin = simd_quatf.turn(0.14, [0, 0, 1]) * .turn(t * 4.2)
        gem.fade(0.4)
        gem.put(stage.ball, scale: on, turn: spin)
        edges.put(stage.ball, scale: on, turn: spin)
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

    override func shot(_ u: Double) -> CameraShot? {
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

    override var subjects: [SIMD3<Float>] { [stage.along(1), stage.touch] }

    override func frame(_ u: Double) {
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
