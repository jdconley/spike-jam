import RealityKit
import simd
import SpikeArt
import SpikeCore

// Aces.

/// Lightning strikes the spot.
final class LightningEffect: PooledEffect {
    private let bolt: ModelEntity, core: ModelEntity, forks: [ModelEntity], scorch: ModelEntity, zaps: [ModelEntity], ring: ModelEntity
    private let cloud: [ModelEntity]

    init() {
        let thick = LowPolyMesh.bolt.map { $0 * SIMD2<Float>(2.4, 3.1) }
        bolt = EffectKit.flat(.extruded(thick, depth: 0.08), FX.yellow, outline: 0.05)
        core = EffectKit.flat(.extruded(thick.map { $0 * SIMD2<Float>(0.5, 1) + SIMD2<Float>(0.02, 0) }, depth: 0.1), FX.white)
        forks = EffectKit.many(2, EffectKit.flat(.extruded(LowPolyMesh.bolt.map { $0 * SIMD2<Float>(1.3, 1.5) }, depth: 0.06), FX.yellow, outline: 0.035))
        scorch = EffectKit.flat(.slab(LowPolyMesh.burst(points: 13, inner: 0.5, outer: 0.95, seed: 40), depth: 0.014), FX.ink)
        zaps = EffectKit.many(7, EffectKit.flat(.extruded(LowPolyMesh.bolt.map { $0 * SIMD2<Float>(1.1, 0.75) }, depth: 0.04), FX.yellow, outline: 0.02))
        ring = EffectKit.clear(.hoop(inner: 0.84, outer: 1), FX.yellow)
        cloud = EffectKit.many(5, EffectKit.toon(.sphere(radii: [0.62, 0.42, 0.5], segments: 12, rings: 8), [0.35, 0.38, 0.52], outline: 0.035))
        super.init(.lightning)
        for e in [bolt, core] + forks + [scorch] + zaps + [ring] + cloud { _ = add(e) }
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.spot + [0, 3.5, 0] + stage.away * 0.4)
    }

    override func draw(_ u: Double) {
        let land = stage.landsAt, gone = Curve.gone(u), t = Float(u * stage.seconds)
        // Right behind the ball as you look.
        let at = stage.spot + stage.away * 0.4
        let right = stage.facingUpright.act([1, 0, 0])
        let gather = Curve.pop(u, 0.02, 0.2) * gone
        for (i, e) in cloud.enumerated() {
            let x = (Float(i) - 2) * 0.62
            e.put(at + [0, 3.05 + 0.16 * sinf(t * 5 + Float(i)) * 0.4 - 0.12 * abs(Float(i) - 2), 0] + right * x, scale: gather * (i == 2 ? 1.25 : 1))
        }
        // It strikes, and once more.
        let since = Float(u - land) * Float(stage.seconds)
        let on = since >= 0 && (since < 0.3 || (since > 0.45 && since < 0.85))
        let size: Float = on ? (since < 0.3 ? Curve.pop(u, land, land + 0.04) : 0.95) * gone : 0
        let flip: Float = since > 0.4 ? .pi : 0
        bolt.put(at, scale: [size, size, size], turn: stage.facingUpright * .turn(flip))
        core.put(at - stage.away * 0.06, scale: size, turn: stage.facingUpright * .turn(flip))
        for (i, e) in forks.enumerated() {
            let s: Float = i == 0 ? -1 : 1
            e.put(at + right * s * 0.28 + [0, 1.5 - 0.4 * Float(i), 0], scale: size * 0.8, turn: stage.facingUpright * .turn(s * 2.2, [0, 0, 1]))
        }
        let burn = Curve.pop(u, land, land + 0.06) * gone
        scorch.put(stage.spot + [0, 0.008, 0], scale: [burn, 1, burn])
        for (i, e) in zaps.enumerated() {
            let a = (Float(i) - 3) / 3 * 1.35
            let live = on || Int(t * 2.4 + Float(i) * 0.5) % 2 == 0
            e.put(stage.spot + stage.away * 0.3 + right * sinf(a) * 0.55 + [0, 0.05, 0], scale: since > 0 && live ? gone * 0.9 : 0,
                  turn: stage.facingUpright * .turn(-a, [0, 0, 1]))
        }
        let hit = Curve.out(u, land, land + 0.22)
        ring.fade((1 - hit) * 0.9)
        let r = hit > 0 && hit < 1 ? 0.5 + hit * 2.6 : 0
        ring.put(stage.spot + [0, 0.02, 0], scale: [r, 1, r])
    }
}

/// Target rings light up on the floor, and it hits the middle.
final class BullseyeEffect: PooledEffect {
    private let rings: [ModelEntity], flashes: [ModelEntity], arrows: [ModelEntity], pow: ModelEntity
    private static let radii: [(Float, Float)] = [(1.2, 1.5), (0.9, 1.2), (0.6, 0.9), (0.3, 0.6)]

    init() {
        var pool: [ModelEntity] = []
        for (i, r) in Self.radii.enumerated() {
            pool.append(EffectKit.flat(.annulus(inner: r.0, outer: r.1, height: 0.014, sides: 40), i % 2 == 0 ? FX.red : FX.white))
        }
        pool.append(EffectKit.flat(.frustum(y0: 0, y1: 0.014, r0: 0.3, r1: 0.3, sides: 28), FX.red))
        rings = pool
        flashes = EffectKit.many(3, EffectKit.clear(.hoop(inner: 0.9, outer: 1), FX.yellow))
        // Arrowheads pointing in.
        arrows = EffectKit.many(4, EffectKit.flat(.slab([[-0.5, 0.11], [-0.18, 0.11], [-0.18, 0.28], [0.22, 0], [-0.18, -0.28], [-0.18, -0.11], [-0.5, -0.11]],
                                                         depth: 0.03), FX.yellow, outline: 0.025))
        pow = EffectKit.flat(.extruded(LowPolyMesh.burst(points: 11, inner: 0.5, outer: 0.9, seed: 3), depth: 0.02), FX.yellow, outline: 0.03)
        super.init(.bullseye)
        for e in rings + flashes + arrows + [pow] { _ = add(e) }
    }

    override func draw(_ u: Double) {
        let land = stage.landsAt, gone = Curve.gone(u), t = Float(u * stage.seconds)
        for (i, e) in rings.enumerated() {
            // From the outside in, and a bounce as it hits.
            let when = land * 0.75 * Double(i) / Double(rings.count)
            let jump = 1 + 0.16 * sinf(Float(u - land) * 45) * (u > land ? expf(-Float(u - land) * 13) : 0)
            let s = Curve.pop(u, when, when + 0.09) * gone * jump
            e.put(stage.spot + [0, 0.007 + 0.001 * Float(i), 0], scale: [s, 1, s])
        }
        for (i, e) in flashes.enumerated() {
            let k = Curve.out(u, land + 0.05 * Double(i), land + 0.3 + 0.05 * Double(i))
            e.fade((1 - k) * 0.95)
            let s = k > 0 && k < 1 ? 0.6 + 2.2 * k : 0
            e.put(stage.spot + [0, 0.03, 0], scale: [s, 1, s])
        }
        for (i, e) in arrows.enumerated() {
            let a = Float(i) / 4 * 2 * .pi + .pi / 4
            let in_ = 2.05 - 0.14 * abs(sinf(t * 7)) - 0.15 * Curve.out(u, land, land + 0.1)
            let way = SIMD3<Float>(cosf(a), 0, -sinf(a))
            e.put(stage.spot + way * in_ + [0, 0.02, 0], scale: Curve.pop(u, 0.05, 0.16) * gone, turn: .turn(a + .pi))
        }
        pow.put(stage.spot + stage.away * 0.5 + [0, 0.45, 0], scale: Curve.pop(u, land, land + 0.07) * (1 - Curve.smooth(u, land + 0.2, land + 0.32)),
                turn: stage.facingUpright)
    }
}

/// Stars circle the passers' heads.
final class DizzyEffect: PooledEffect {
    private static let each = 5
    private let stars: [ModelEntity], birds: [ModelEntity], hoops: [ModelEntity]
    private var who: [AthleteID] = []

    init() {
        stars = EffectKit.many(3 * Self.each, EffectKit.flat(.extruded(LowPolyMesh.star(points: 5, inner: 0.085, outer: 0.19), depth: 0.05), FX.yellow, outline: 0.022))
        hoops = EffectKit.many(3, EffectKit.flat(.torus(radius: 0.48, tube: 0.018), FX.white))
        // A spiral over each head.
        var spiral: [SIMD2<Float>] = []
        for i in 0...26 { let a = Float(i) * 0.5; spiral.append(SIMD2(cosf(a), sinf(a)) * (0.03 + 0.0125 * Float(i) + 0.022)) }
        for i in (0...26).reversed() { let a = Float(i) * 0.5; spiral.append(SIMD2(cosf(a), sinf(a)) * (0.03 + 0.0125 * Float(i) - 0.022)) }
        birds = EffectKit.many(3, EffectKit.flat(.extruded(spiral, depth: 0.02), FX.purple, outline: 0.012))
        super.init(.dizzy)
        for e in stars + hoops + birds { _ = add(e) }
    }

    override func begin() {
        who = Array(stage.nearest(stage.play.athlete.team.other, to: stage.spot).prefix(2))
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        for id in who {
            guard let at = stage.feet(id) else { continue }
            out.append(at)
            out.append(at + [0, 2.4, 0])
        }
    }

    override func draw(_ u: Double) {
        let t = Float(u * stage.seconds)
        for (i, id) in who.enumerated() {
            guard let rig = stage.rig(id) else { continue }
            // Once they know it's past them.
            let on = Curve.pop(u, 0.04 + 0.06 * Double(i), 0.2 + 0.06 * Double(i)) * Curve.gone(u)
            let head = rig.headTop + [0, 0.14, 0]
            let hs = stage.covers(head, 0.55) ? 0 : on
            hoops[i].put(head, scale: [hs, hs, hs], turn: .turn(0.16 * sinf(t * 3), [1, 0, 0]))
            for k in 0..<Self.each {
                let a = t * 5.5 + Float(k) / Float(Self.each) * 2 * .pi + Float(i)
                let sp = head + [cosf(a) * 0.5, 0.05 * sinf(a * 2), sinf(a) * 0.5]
                stars[i * Self.each + k].put(sp, scale: stage.covers(sp, 0.24) ? 0 : on,
                                             turn: stage.facingUpright * .turn(t * 2 + Float(k), [0, 0, 1]))
            }
            let bp = head + [0, 0.42 + 0.04 * sinf(t * 4), 0]
            birds[i].put(bp, scale: stage.covers(bp, 0.42) ? 0 : on, turn: stage.facing * .turn(-t * 6, [0, 0, 1]))
        }
    }
}

/// A little campfire where it lands.
final class CampfireEffect: PooledEffect {
    private let logs: [ModelEntity], stones: [ModelEntity], flames: [ModelEntity], sparks: [ModelEntity], glow: ModelEntity
    private let sticks: [ModelEntity]

    init() {
        logs = EffectKit.many(5, EffectKit.toon(.frustum(y0: -0.42, y1: 0.42, r0: 0.085, r1: 0.075, sides: 8), FX.brown, outline: 0.022))
        stones = EffectKit.many(9, EffectKit.toon(.sphere(radii: [0.14, 0.1, 0.13], segments: 7, rings: 5), FX.steel, outline: 0.018))
        flames = [EffectKit.flame(1.15, 1.4), EffectKit.flame(0.75, 0.9), EffectKit.flame(0.75, 0.85), EffectKit.flame(0.55, 0.6)]
        sparks = EffectKit.many(8, EffectKit.flat(.box([0.06, 0.06, 0.06]), FX.yellow))
        glow = EffectKit.clear(.disc(radius: 1.35), FX.orange)
        let stick = EffectKit.toon(.box([1, 0.04, 0.04], center: [0.5, 0, 0]), FX.brown, outline: 0.014)
        stick.addChild(EffectKit.toon(.box([0.15, 0.17, 0.15], center: [0.02, 0, 0]), FX.white, outline: 0.02))
        sticks = EffectKit.many(2, stick)
        super.init(.campfire)
        for e in [glow] + logs + stones + flames + sparks + sticks { _ = add(e) }
    }

    override func draw(_ u: Double) {
        let land = stage.landsAt, gone = Curve.gone(u), t = Float(u * stage.seconds)
        // Right behind the ball as you look, so the ball lies by the fire.
        let at = stage.spot + stage.away * 0.85
        let right = stage.facingUpright.act([1, 0, 0])
        let up = Curve.pop(u, land - 0.02, land + 0.1) * gone
        glow.fade((0.32 + 0.06 * sinf(t * 13)) * up)
        glow.put(at + [0, 0.006, 0], scale: [max(up, 0.01), 1, max(up, 0.01)])
        for (i, e) in logs.enumerated() {
            let a = Float(i) / Float(logs.count) * 2 * .pi
            e.put(at + [cosf(a) * 0.2, 0.17, sinf(a) * 0.2], scale: up, turn: .turn(-a) * .turn(1.05, [0, 0, 1]))
        }
        for (i, e) in stones.enumerated() {
            let a = Float(i) / Float(stones.count) * 2 * .pi
            e.put(at + [cosf(a) * 0.66, 0.05, sinf(a) * 0.66], scale: up * (0.85 + 0.2 * Float(i % 3)), turn: .turn(a * 2))
        }
        for (i, e) in flames.enumerated() {
            let f = 1 + 0.14 * sinf(t * (11 + Float(i) * 2) + Float(i) * 2)
            let x: Float = i == 1 ? -0.24 : i == 2 ? 0.24 : 0
            let near: Float = i == 0 ? 0 : i == 3 ? 0.28 : 0.12
            let lit = Curve.pop(u, land + 0.02, land + 0.14) * gone
            e.put(at + right * x - stage.away * near + [0, 0.14, 0], scale: [lit * (2 - f), lit * f, lit],
                  turn: stage.facingUpright * .turn(0.07 * sinf(t * 9 + Float(i)), [0, 0, 1]))
        }
        for (i, e) in sparks.enumerated() {
            let k = (t * 0.9 + Float(i) * 0.37).truncatingRemainder(dividingBy: 1)
            let a = Float(i) * 2.4
            e.put(at + [cosf(a) * 0.25 + 0.1 * sinf(t * 5 + a), 0.8 + 1.3 * k, sinf(a) * 0.25], scale: up * (1 - k), turn: .turn(t * 4, [1, 1, 0.3]))
        }
        for (i, e) in sticks.enumerated() {
            // Marshmallows, from either side.
            let s: Float = i == 0 ? -1 : 1
            let x = right * s
            let p = at + x * 0.42 + [0, 0.72 + 0.04 * sinf(t * 4 + Float(i)), 0]
            e.put(p, scale: Curve.pop(u, land + 0.1, land + 0.2) * gone, turn: .along(x * 0.95 + [0, -0.25, 0]))
        }
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.spot + stage.away * 0.85 + [0, 1.4, 0])
    }
}
