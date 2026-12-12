import CoreGraphics
import RealityKit
import simd
import SpikeArt
import SpikeCore

// Hard kills and bounces.

/// The floor cracks open where it lands, chunks fly, and a shock ring runs out.
final class CraterEffect: PooledEffect {
    private let hole: ModelEntity, lip: ModelEntity
    private let cracks: [ModelEntity], chunks: [ModelEntity], rings: [ModelEntity], shards: [ModelEntity]
    private var throwing: [(way: SIMD3<Float>, spin: SIMD3<Float>, size: Float)] = []

    init() {
        hole = EffectKit.flat(.slab(LowPolyMesh.burst(points: 11, inner: 0.74, outer: 0.98, seed: 3), depth: 0.02), FX.hole)
        lip = EffectKit.flat(.slab(LowPolyMesh.burst(points: 11, inner: 0.92, outer: 1.2, seed: 3), depth: 0.012), FX.ink)
        cracks = EffectKit.many(9, EffectKit.flat(.slab(LowPolyMesh.crack, depth: 0.014), FX.hole))
        chunks = EffectKit.many(11, EffectKit.toon(.box([0.42, 0.34, 0.16], center: [0, 0.08, 0]), FX.blue, outline: 0.02))
        rings = EffectKit.many(2, EffectKit.clear(.hoop(inner: 0.84, outer: 1), FX.white))
        let chip = LowPolyMesh.extruded([[-0.12, -0.05], [0.02, -0.08], [0.13, 0.10], [-0.08, 0.04]], depth: 0.09)
        shards = EffectKit.many(7, EffectKit.flat(chip, FX.pink, outline: 0.012))
            + EffectKit.many(7, EffectKit.flat(chip, FX.mint, outline: 0.012))
        super.init(.crater)
        for e in [lip, hole] + cracks + chunks + rings + shards { _ = add(e) }
        var s = Scatter(11)
        throwing = shards.map { _ in (s.up(1.1) * s.pick(1.6...3.4), [s.signed(), s.signed(), s.signed()], s.pick(0.6...1.2)) }
    }

    override func draw(_ u: Double) {
        let at = stage.spot, land = stage.landsAt
        let open = Curve.pop(u, land, land + 0.07), gone = Curve.gone(u)
        lip.put(at + [0, 0.006, 0], scale: [open * gone * 1.05, 1, open * gone * 1.05])
        hole.put(at + [0, 0.012, 0], scale: [open * gone, 1, open * gone])
        for (i, c) in cracks.enumerated() {
            let a = Float(i) / Float(cracks.count) * 2 * .pi + (i % 2 == 0 ? 0.2 : -0.1)
            let grow = Curve.out(u, land + 0.01, land + 0.16) * gone * (i % 2 == 0 ? 1.5 : 1.05)
            c.put(at + [cosf(a) * 0.7, 0.009, -sinf(a) * 0.7], scale: [grow, 1, min(grow, 1)], turn: .turn(a))
        }
        for (i, c) in chunks.enumerated() {
            let a = (Float(i) + 0.5) / Float(chunks.count) * 2 * .pi
            let rise = Curve.pop(u, land + 0.015, land + 0.12) * gone
            let out = SIMD3<Float>(sinf(a), 0, cosf(a))
            c.put(at + out * 0.98 - [0, 0.04, 0], scale: rise * (i % 3 == 0 ? 1.15 : 0.85),
                  turn: .turn(a) * .turn(0.55, [1, 0, 0]))
        }
        for (i, r) in rings.enumerated() {
            let t = Curve.out(u, land + 0.02 + 0.06 * Double(i), land + 0.36 + 0.06 * Double(i))
            r.fade((1 - t) * 0.95)
            let size = t > 0 && t < 1 ? 0.8 + t * 3.6 : 0
            r.put(at + [0, 0.02, 0], scale: [size, 1, size])
        }
        let t = Float(max(u - land, 0) * stage.seconds)
        for (e, s) in zip(shards, throwing) {
            guard t > 0 else { e.hide(); continue }
            var p = at + s.way * t * 1.15 + [0, -2.4 * t * t, 0]
            p.y = max(p.y, 0.06)
            // Never in front of the ball: it lies at the spot.
            let away = simd_normalize(SIMD3<Float>(s.way.x, 0, s.way.z))
            let q = p + away * 0.5
            e.put(q, scale: stage.covers(q, 0.14 * s.size) ? 0 : s.size * gone, turn: .turn(t * 5, simd_normalize(s.spin + [0.01, 0.02, 0])))
        }
    }
}

/// A fire trail, from a low camera swinging round the ball.
final class CometEffect: PooledEffect {
    private let flames: [ModelEntity], cores: [ModelEntity], embers: [ModelEntity], ring: ModelEntity, tongues: [ModelEntity]

    init() {
        flames = EffectKit.many(6, EffectKit.flat(.sphere(radii: [0.3, 0.3, 0.3], segments: 12, rings: 8), FX.magenta, outline: 0.02))
            + EffectKit.many(6, EffectKit.flat(.sphere(radii: [0.3, 0.3, 0.3], segments: 12, rings: 8), FX.pink, outline: 0.02))
        cores = EffectKit.many(8, EffectKit.flat(.sphere(radii: [0.2, 0.2, 0.2], segments: 10, rings: 7), FX.mint))
        embers = EffectKit.many(12, EffectKit.flat(.extruded(LowPolyMesh.star(points: 4, inner: 0.03, outer: 0.11), depth: 0.02), FX.mint))
        ring = EffectKit.clear(.hoop(inner: 0.8, outer: 1), FX.pink)
        tongues = EffectKit.many(9, EffectKit.flame(0.75, 0.95))
        super.init(.comet)
        for e in flames + cores + embers + [ring] + tongues { _ = add(e) }
    }

    private var tail: SIMD3<Float> = [0, 1, 0]

    override func draw(_ u: Double) {
        let land = stage.landsAt, gone = Curve.gone(u, from: 0.82)
        let t = Float(u * stage.seconds)
        let start = Curve.pop(u, 0, 0.1)
        // Behind the ball the way it came, and beyond its touch if that's close.
        let back = stage.ball - stage.trail(0.05)
        if simd_length(back) > 0.03 { tail = -simd_normalize(back) }
        let after = Curve.smooth(u, land, land + 0.3)
        for (i, e) in flames.enumerated() {
            let k = Float(i) + 1
            let d = 0.24 + k * 0.17 * (1 - 0.35 * after)
            let wag = sinf(t * 14 + k * 1.7) * 0.05 * k * 0.5
            let side = simd_normalize(simd_cross(tail, [0.1, 1, 0.2]) + [0.001, 0, 0])
            let size = (1.12 - k * 0.075) * start * gone * (1 - 0.6 * after) * (0.92 + 0.1 * sinf(t * 15 + k * 2.4))
            let p = stage.ball + tail * d + side * wag
            // None over the ball, whichever way it comes from.
            e.put(p, scale: stage.covers(p, 0.3 * size - 0.15) ? 0 : size)
        }
        for (i, e) in cores.enumerated() {
            let k = Float(i) + 1
            let size = (1.05 - k * 0.1) * start * gone * (1 - 0.6 * after)
            // Along the top edge toward the camera, so the mint shows on the pink.
            let near = simd_normalize(stage.shot.position - stage.ball)
            let p = stage.ball + tail * (0.26 + k * 0.19) + near * 0.17
            e.put(p, scale: stage.covers(p, 0.2 * size) ? 0 : size)
        }
        for (i, e) in embers.enumerated() {
            let a = Float(i) * 2.4, phase = (t * 0.9 + Float(i) * 0.37).truncatingRemainder(dividingBy: 1)
            let p = stage.ball + tail * (0.6 + phase * 1.8) + [cosf(a) * 0.4, sinf(a) * 0.3 + phase * 0.3, sinf(a * 2) * 0.3]
            e.put(p, scale: stage.covers(p, 0.1) ? 0 : (1 - phase) * start * gone * (1 - after), turn: stage.facing * .turn(t * 4 + a, [0, 0, 1]))
        }
        let hit = Curve.out(u, land, land + 0.2)
        ring.fade((1 - hit) * 0.9)
        let size = hit > 0 && hit < 1 ? 0.4 + hit * 2.2 : 0
        ring.put(stage.spot + [0, 0.02, 0], scale: [size, 1, size])
        // Where it lands, a ring of fire behind and beside it.
        for (i, e) in tongues.enumerated() {
            let a = (Float(i) - 4) / 4 * 1.75
            let up = Curve.pop(u, land + 0.01, land + 0.1) * gone
            let flick = 0.85 + 0.2 * sinf(t * 17 + Float(i) * 2.1)
            let right = stage.facingUpright.act([1, 0, 0])
            let p = stage.spot + right * sinf(a) * 1.0 + stage.away * cosf(a) * 0.7
            e.put(p, scale: stage.covers(p + [0, 0.4, 0], 0.5) ? .zero : [up, up * flick, up],
                  turn: stage.facingUpright * .turn(0.08 * sinf(t * 11 + Float(i)), [0, 0, 1]))
        }
    }

    private var from: Float = 1.25
    private var way: Float = 1

    /// Round the side where nobody's in the way.
    override func begin() {
        let people = stage.people()
        var best = Float.infinity
        for w in [Float(1), -1] {
            for f in [Float(0.8), 1.25, 1.7, 2.1] {
                (from, way) = (f, w)
                var cost = abs(f - 1.25) * 0.2
                for k in [0.0, 0.35, 0.7, 1] {
                    // The ball's on its way to the spot, which is where it's seen from.
                    let ball = simd_mix(stage.ball, stage.spot + [0, 0.14, 0], SIMD3(repeating: Float(min(k / max(stage.landsAt, 0.1), 1))))
                    let p = place(k, ball)
                    cost += BigPlayCamera.blocked(p, ball, people) * 2 + BigPlayCamera.crowded(p, simd_normalize(ball - p), people)
                    if abs(p.x) < 0.5, abs(p.z) < 5.5 { cost += 1 }
                }
                if cost < best { (best, found) = (cost, (f, w)) }
            }
        }
        (from, way) = found
    }

    private var found: (Float, Float) = (1.25, 1)

    private func place(_ u: Double, _ ball: SIMD3<Float>) -> SIMD3<Float> {
        let sweep = atan2f(-stage.heading.z, -stage.heading.x) + way * (from + 0.85 * Float(u))
        let r: Float = 3.4
        return [ball.x + cosf(sweep) * r, max(0.45, ball.y * 0.45 + 0.2 - 0.3 * Curve.smooth(u, stage.landsAt, 1)), ball.z + sinf(sweep) * r]
    }

    override func camera(_ u: Double) -> CameraShot? {
        // Low, and round the ball.
        return CameraShot(position: place(u, stage.anchor), target: stage.eye + [0, 0.12, 0], fov: 46)
    }
}

/// A comic panel: a burst behind the ball, halftone dots and speed lines.
final class ComicEffect: PooledEffect {
    private let bursts: [ModelEntity], dots: [ModelEntity], puffs: [ModelEntity]

    init() {
        bursts = [
            EffectKit.flat(.extruded(LowPolyMesh.burst(points: 15, inner: 0.72, outer: 1.12, seed: 8), depth: 0.02), FX.magenta, outline: 0.05),
            EffectKit.flat(.extruded(LowPolyMesh.burst(points: 15, inner: 0.6, outer: 0.92, seed: 8), depth: 0.02), FX.pink),
            EffectKit.flat(.extruded(LowPolyMesh.burst(points: 13, inner: 0.42, outer: 0.7, seed: 21), depth: 0.02), FX.mint),
        ]
        dots = EffectKit.many(40, EffectKit.flat(.extruded(LowPolyMesh.star(points: 8, inner: 0.05, outer: 0.052), depth: 0.01), FX.magenta))
        puffs = EffectKit.many(5, EffectKit.flat(.sphere(radii: [0.3, 0.24, 0.3], segments: 12, rings: 8), FX.white, outline: 0.025))
        super.init(.comic)
        for e in bursts + dots + puffs { _ = add(e) }
    }

    override func draw(_ u: Double) {
        let land = stage.landsAt, gone = Curve.gone(u)
        let t = u * stage.seconds
        let pop = Curve.pop(u, land, land + 0.08) * gone
        let beat = 1 + 0.03 * sinf(Float(t) * 12)
        // Behind the ball, seen from the camera, standing on the floor.
        let back = stage.away
        let middle = stage.spot + [0, 0.75, 0] + back * 0.9
        for (i, e) in bursts.enumerated() {
            e.put(middle - back * (0.06 * Float(i)), scale: pop * 1.45 * beat,
                  turn: stage.facingUpright * .turn(0.06 * sinf(Float(t) * 7 + Float(i)), [0, 0, 1]))
        }
        for (i, e) in dots.enumerated() {
            // In rows, bigger toward the middle: halftone.
            let row = Float(i / 8) - 2, col = Float(i % 8) - 3.5 + (i / 8 % 2 == 0 ? 0 : 0.5)
            let p = SIMD3<Float>(col * 0.17, row * 0.15, 0)
            let d = simd_length(p)
            guard d < 0.66 else { e.hide(); continue }
            let size = max(0, 1.25 - d * 1.5) * pop
            e.put(middle - back * 0.17 + stage.facingUpright.act(p * 1.15), scale: size, turn: stage.facingUpright)
        }
        for (i, e) in puffs.enumerated() {
            let a = (Float(i) - 2) * 0.55
            let side = stage.facingUpright.act([sinf(a), 0, 0])
            let out = Curve.out(u, land + 0.02, land + 0.2)
            e.put(stage.spot + back * 0.5 + side * (0.7 + 0.5 * out) * (i == 2 ? 0.1 : 1.2) + [0, 0.16, 0], scale: out * gone * (i == 2 ? 0 : 1))
        }
        // The lines stand still like a panel, and change twice a second.
        // With Reduce Motion there are none: they're motion.
        guard !stage.still, let c = ScreenProjector(shot: stage.shot, size: stage.screen.size).point(stage.anchor) else {
            if stage.screen.lines != nil { stage.screen.lines = nil }
            return
        }
        // And out of a slammed ball's way.
        let clear = 1 - Curve.smooth(stage.flung ?? 0, 0, 0.12)
        let strength = Double(Curve.smooth(u, 0.02, 0.1) * Curve.gone(u, from: 0.8) * clear)
        let hit = u > land ? 0.5 : 0.62
        stage.screen.lines = strength > 0.01 ? .init(center: c, inner: hit, strength: strength * 0.8, turn: (t * 2).rounded(.down) * 0.37) : nil
    }
}

/// On the floor, looking up as it drops past the lens.
final class FloorCamEffect: PooledEffect {
    private let puffs: [ModelEntity], ring: ModelEntity, streaks: [ModelEntity]

    init() {
        puffs = EffectKit.many(9, EffectKit.flat(.sphere(radii: [0.26, 0.2, 0.26], segments: 12, rings: 8), FX.dust, outline: 0.02))
        ring = EffectKit.clear(.hoop(inner: 0.8, outer: 1), FX.white)
        streaks = EffectKit.many(7, EffectKit.flat(.box([1, 0.035, 0.035]), FX.mint))
        super.init(.floorCam)
        for e in puffs + [ring] + streaks { _ = add(e) }
    }

    private var tail: SIMD3<Float> = [0, 1, 0]

    override func draw(_ u: Double) {
        let land = stage.landsAt, gone = Curve.gone(u)
        let back = stage.ball - stage.trail(0.04)
        if simd_length(back) > 0.02 { tail = -simd_normalize(back) }
        for (i, e) in streaks.enumerated() {
            // Speed streaks behind it.
            let a = Float(i) / Float(streaks.count) * 2 * .pi
            let x = simd_normalize(simd_cross(tail, [0.2, 0.3, 1])), y = simd_cross(tail, x)
            let off = (x * cosf(a) + y * sinf(a)) * (0.17 + 0.05 * Float(i % 2))
            let length = (0.5 + 0.35 * Float(i % 3)) * Curve.smooth(u, 0, 0.1) * (1 - Curve.smooth(u, land, land + 0.06))
            e.put(stage.ball + off + tail * (0.24 + length / 2), scale: [length, 1, 1], turn: .along(tail))
        }
        for (i, e) in puffs.enumerated() {
            let a = Float(i) / Float(puffs.count) * 2 * .pi + 0.3
            let out = Curve.out(u, land, land + 0.22)
            let size = Curve.pop(u, land, land + 0.1) * gone * (0.8 + 0.3 * Float(i % 3)) * (1 - 0.5 * Curve.smooth(u, 0.75, 0.95))
            let way = SIMD3<Float>(cosf(a), 0, sinf(a))
            // Not toward the lens.
            let toward = simd_dot(way, simd_normalize((stage.shot.position - stage.spot) * [1, 0, 1]))
            e.put(stage.spot + way * (0.35 + 0.75 * out) + [0, 0.12, 0], scale: toward > 0.1 ? 0 : size)
        }
        let hit = Curve.out(u, land, land + 0.2)
        ring.fade((1 - hit) * 0.9)
        let size = hit > 0 && hit < 1 ? 0.3 + hit * 2 : 0
        ring.put(stage.spot + [0, 0.02, 0], scale: [size, 1, size])
    }

    override func camera(_ u: Double) -> CameraShot? {
        // Past where it lands, a step to the side: the ball comes down the lens.
        let h = stage.heading
        let side = simd_cross(h, [0, 1, 0]) * (stage.spot.z > 0 ? (h.x > 0 ? -1 : 1) : (h.x > 0 ? 1 : -1))
        let p = stage.spot + h * 1.35 + side * 0.5 + [0, 0.13, 0]
        // With a ball that flies off at first, and then only part of the way: from the floor, the rest is dark roof.
        let share = 1 - 0.55 * Curve.smooth(stage.flung ?? 0, 0.1, 0.25)
        let after = simd_mix(stage.anchor, stage.eye, SIMD3(repeating: share))
        let look = simd_mix(after, stage.spot + [0, 0.25, 0], SIMD3(repeating: 0.15))
        return CameraShot(position: p, target: look + [0, 0.5, 0], fov: 62)
    }
}

/// Confetti cannons from both posts.
final class ConfettiEffect: PooledEffect {
    private let cannons: [ModelEntity], flashes: [ModelEntity]
    private var bits: [(e: ModelEntity, post: Int, way: SIMD3<Float>, spin: SIMD3<Float>, late: Float)] = []

    init() {
        let cannon = EffectKit.toon(.frustum(y0: -0.35, y1: 0.65, r0: 0.22, r1: 0.34, sides: 12), FX.purple, outline: 0.03)
        cannon.addChild(EffectKit.toon(.annulus(inner: 0.26, outer: 0.4, height: 0.12, sides: 12).translated([0, 0.58, 0]), FX.mint, outline: 0.025))
        cannons = EffectKit.many(2, cannon)
        flashes = EffectKit.many(2, EffectKit.flat(.extruded(LowPolyMesh.burst(points: 11, inner: 0.35, outer: 0.7, seed: 5), depth: 0.02), FX.mint, outline: 0.03))
        super.init(.confetti)
        for e in cannons + flashes { _ = add(e) }
        var s = Scatter(5)
        for (c, color) in FX.party.enumerated() {
            let shape: LowPolyMesh = c % 2 == 0 ? .box([0.15, 0.02, 0.1]) : .extruded(LowPolyMesh.star(points: 5, inner: 0.05, outer: 0.1), depth: 0.02)
            for (i, e) in EffectKit.many(16, EffectKit.flat(shape, color)).enumerated() {
                _ = add(e)
                bits.append((e, i % 2, [s.signed() * 6.5, s.pick(4.5...8.5), s.pick(2.0...12.0)],
                             simd_normalize([s.signed(), s.signed(), s.signed() + 0.01]), s.unit() * 0.18))
            }
        }
    }

    private func post(_ i: Int) -> SIMD3<Float> { [0, stage.netHeight + 0.15, i == 0 ? -5.5 : 5.5] }

    private var camShift: SIMD3<Float> = .zero

    override func begin() {
        let up = stage.up, near = min(stage.spot.x * up, 0)
        let base = SIMD3<Float>(up * (near - 8.2), 3.3, stage.spot.z * 0.3)
        let players = stage.people()
        let spot = stage.spot + [0, SceneMapping.ballRadius, 0]
        var best = Float.infinity
        for dy in [Float(0), 0.9, 1.8] {
            for dz in [Float(0), -1.8, 1.8, -3.2, 3.2] {
                let shift = SIMD3<Float>(0, dy, dz)
                let p = base + shift
                let cost = BigPlayCamera.blocked(p, spot, players) * 4 + BigPlayCamera.blocked(p, stage.ball, players) * 2
                    + dy * 0.15 + abs(dz) * 0.05
                if cost < best { (best, camShift) = (cost, shift) }
            }
        }
    }

    /// Wide, from your side, with both posts in it.
    override func camera(_ u: Double) -> CameraShot? {
        let up = stage.up, near = min(stage.spot.x * up, 0)
        let shot = CameraShot(position: [up * (near - 8.2), 3.3 - 0.4 * Float(u), stage.spot.z * 0.3] + camShift,
                              target: [up * 1.2, 1.5, stage.spot.z * 0.12], fov: 34)
        stage.keep(stage.anchor, stage.anchor + [0, 0.3, 0], post(0) + [0, 0.9, 0], post(1) + [0, 0.9, 0])
        return shot.fitting(stage.kept, aspect: stage.aspect, edge: 0.8, top: 0.75, bottom: 0.78, maxFov: 64)
    }

    override func draw(_ u: Double) {
        let land = stage.landsAt, gone = Curve.gone(u)
        for i in 0..<2 {
            let s: Float = i == 0 ? -1 : 1
            let kick = Curve.out(u, land, land + 0.05) * (1 - Curve.smooth(u, land + 0.05, land + 0.2))
            let up = Curve.pop(u, 0.02, 0.14) * gone
            let aim = simd_quatf.turn(-s * 0.5, [1, 0, 0])
            cannons[i].put(post(i) - aim.act([0, 0.25 * kick, 0]), scale: up, turn: aim)
            flashes[i].put(post(i) + aim.act([0, 0.8, 0]), scale: kick * 1.2, turn: stage.facing)
        }
        for b in bits {
            let t = Float(max(u - land, 0) * stage.seconds) - b.late
            guard t > 0 else { b.e.hide(); continue }
            let s: Float = b.post == 0 ? 1 : -1
            // Out of the cannon toward the landing, and then down slowly.
            let drag = (1 - expf(-2.2 * t)) / 2.2
            var p = post(b.post) + [b.way.x * drag, b.way.y * drag - 0.9 * t * t, b.way.z * s * drag]
            p.x += 0.12 * sinf(t * 6 + b.late * 30)
            // Round the ball, not over it.
            let off = p - stage.ball
            if stage.ballIsThere, simd_length(off) < 0.7 { p = stage.ball + simd_normalize(off + [0, 0.05, 0]) * 0.7 }
            p.y = max(p.y, 0.03)
            b.e.put(p, scale: stage.covers(p, 0.16) ? 0 : gone * 1.6, turn: .turn(t * 7 + b.late * 20, b.spin))
        }
    }
}
