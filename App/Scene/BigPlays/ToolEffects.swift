import RealityKit
import simd
import SpikeArt
import SpikeCore

// Kills off the block.

/// Pinball bumpers pop up off the hands and light up one after another.
final class PinballEffect: PooledEffect {
    private var bumpers: [(base: ModelEntity, cap: ModelEntity, lit: ModelEntity, burst: ModelEntity)] = []
    private let path: [ModelEntity]
    private var spots: [SIMD3<Float>] = []

    override func begin() { spots = [] }

    init() {
        let colors = [FX.red, FX.blue, FX.green, FX.purple, FX.pink]
        path = EffectKit.many(24, EffectKit.flat(.sphere(radii: [0.06, 0.06, 0.06], segments: 8, rings: 6), FX.yellow, outline: 0.014))
        super.init(.pinball)
        for c in colors {
            let base = EffectKit.toon(.frustum(y0: 0, y1: 0.3, r0: 0.3, r1: 0.26, sides: 14), FX.white, outline: 0.03)
            let cap = EffectKit.toon(.frustum(y0: 0.3, y1: 0.48, r0: 0.46, r1: 0.36, sides: 16), c, outline: 0.035)
            let lit = EffectKit.flat(.frustum(y0: 0.29, y1: 0.5, r0: 0.5, r1: 0.4, sides: 16), FX.yellow, outline: 0.04)
            let star = EffectKit.flat(.slab(LowPolyMesh.star(points: 5, inner: 0.1, outer: 0.24), depth: 0.02).translated([0, 0.485, 0]), FX.white)
            cap.addChild(star)
            let star2 = EffectKit.flat(.slab(LowPolyMesh.star(points: 5, inner: 0.12, outer: 0.28), depth: 0.02).translated([0, 0.505, 0]), FX.red)
            lit.addChild(star2)
            let burst = EffectKit.flat(.extruded(LowPolyMesh.burst(points: 11, inner: 0.5, outer: 0.95, seed: 2), depth: 0.02), FX.yellow, outline: 0.03)
            for e in [base, cap, lit, burst] { _ = add(e) }
            bumpers.append((base, cap, lit, burst))
        }
        _ = add(path)
    }

    private func place() {
        // Round where it lands, behind it as you look.
        let back = stage.away, side = simd_cross(back, [0, 1, 0])
        spots = [stage.spot + back * 0.9 - side * 1.25, stage.spot + back * 1.3 + side * 0.05, stage.spot + back * 0.8 + side * 1.3,
                 stage.spot + back * 2.2 - side * 0.8, stage.spot + back * 2.2 + side * 0.95]
    }

    override func draw(_ u: Double) {
        if spots.isEmpty { place() }
        let gone = Curve.gone(u)
        for (i, b) in bumpers.enumerated() {
            let up = Curve.pop(u, 0.03 * Double(i), 0.1 + 0.03 * Double(i)) * gone
            // Lit in turn, under three a second.
            let beat = u * stage.seconds * 2.4
            let on = Int(beat) % bumpers.count == (i * 2) % bumpers.count
            let since = Float(beat - beat.rounded(.down))
            let kick = on ? 1 + 0.2 * (1 - since) : 1
            b.base.put(spots[i], scale: up)
            if on {
                b.cap.hide()
                b.lit.put(spots[i], scale: [up * kick, up, up * kick])
                b.burst.put(spots[i] + stage.away * 0.6 + [0, 0.45, 0], scale: up * (0.65 + 0.3 * since), turn: stage.facingUpright)
            } else {
                b.lit.hide()
                b.burst.hide()
                b.cap.put(spots[i], scale: up)
            }
        }
        // Its way off the hands, in dots.
        let flown = stage.share
        for (i, e) in path.enumerated() {
            let k = Double(i) / Double(path.count)
            let p = stage.along(k)
            let shown = k < flown - 0.03 && simd_distance(p, stage.ball) > 0.35
            e.put(p, scale: shown ? gone * (0.6 + 0.4 * Float(k)) : 0)
        }
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.spot + stage.away * 1.2)
    }
}

/// The blockers' arms go to jelly.
final class WobbleEffect: PooledEffect {
    private let waves: [ModelEntity], swirls: [ModelEntity]
    private var who: [AthleteID] = []
    private var hands: [SIMD3<Float>] = []

    init() {
        // A wavy line either side of each pair of arms.
        var line: [SIMD2<Float>] = []
        for i in 0...14 { line.append([0.07 * sinf(Float(i) * 0.9) + 0.028, Float(i) * 0.06]) }
        for i in (0...14).reversed() { line.append([0.07 * sinf(Float(i) * 0.9) - 0.028, Float(i) * 0.06]) }
        waves = EffectKit.many(12, EffectKit.flat(.extruded(line, depth: 0.03), FX.pink, outline: 0.018))
        swirls = EffectKit.many(3, EffectKit.flat(.extruded(LowPolyMesh.burst(points: 12, inner: 0.5, outer: 0.82, seed: 6), depth: 0.02), FX.purple, outline: 0.03))
        super.init(.wobble)
        _ = add(waves)
        _ = add(swirls)
    }

    override func begin() {
        who = stage.blockers(stage.play.athlete.team.other)
        // With nobody up any more, the nearest to it.
        if who.isEmpty { who = Array(stage.nearest(stage.play.athlete.team.other, to: stage.touch).prefix(1)) }
        // Still up where the ball came off them, arms and all.
        for id in who { stage.scene?.held[id] = .init(pose: .block, phase: 1) }
        guard let at = who.first.flatMap({ stage.feet($0) }) else { return }
        // Where nobody's between it and the ball, the jelly included.
        let players = stage.people()
        let off = (at - stage.spot) * [1, 0, 1]
        let out = simd_length(off) > 0.3 ? simd_normalize(off) : [-stage.up, 0, 0]
        var best = Float.infinity
        for back in [Float(3.0), 4.0] {
            for side in [Float(-3.4), -2.4, -1.5, 1.5, 2.4, 3.4] {
                for high in [Float(2.5), 3.4] {
                    let to = out * back + simd_cross(out, [0, 1, 0]) * side + [0, high, 0], p = at + to
                    var cost = BigPlayCamera.blocked(p, stage.spot, players) * 4 + BigPlayCamera.blocked(p, stage.ball, players) * 2
                    cost += BigPlayCamera.crowded(p, simd_normalize(at + [0, 2, 0] - p), players.filter { simd_distance($0, at) > 1.2 }) * 2
                    cost += abs(side) * 0.1 + (back + high - 5.5) * 0.15
                    // Not among the officials.
                    if abs(p.z) > 4.6 { cost += 2 }
                    if cost < best { (best, place) = (cost, to) }
                }
            }
        }
    }

    private var place: SIMD3<Float> = [-3, 2.5, 2]

    /// From behind the jelly, past it to where the ball comes down.
    override func camera(_ u: Double) -> CameraShot? {
        guard let id = who.first, let at = stage.feet(id) else { return nil }
        let arms = at + [0, 2.2, 0]
        let p = at + place
        let shot = CameraShot(position: p, target: simd_mix(arms - [0, 0.3, 0], stage.ball, SIMD3(repeating: 0.5)), fov: 38)
        stage.keep(stage.ball, stage.ball + [0, 0.3, 0], stage.spot + [0, 0.3, 0], arms + [0, 0.5, 0])
        return shot.fitting(stage.kept, aspect: stage.aspect, edge: 0.72, top: 0.76, bottom: 0.76, maxFov: 78)
    }

    override func draw(_ u: Double) {
        let t = Float(u * stage.seconds), amount = Curve.smooth(u, 0, 0.08) * Curve.gone(u, from: 0.8)
        for (i, id) in who.enumerated() {
            guard let rig = stage.rig(id) else { continue }
            rig.armWobble = 0.55 * amount * sinf(t * 17 + Float(i) * 1.3)
            let at = rig.entity.position
            let top = at + [0, rig.heightM * 1.02, 0]
            let right = stage.facingUpright.act([1, 0, 0])
            for k in 0..<4 {
                let s: Float = k % 2 == 0 ? -1 : 1
                let baseOut: Float = 0.62 + 0.2 * Float(k / 2)
                let baseAt = top + right * s * baseOut - [0, 0.05 + 0.1 * Float(k / 2), 0]
                let out: Float = baseOut + 0.05 * sinf(t * 17 + Float(k))
                let at = top + right * s * out - [0, 0.05 + 0.1 * Float(k / 2), 0]
                waves[i * 4 + k].put(at, scale: stage.covers(baseAt + [0, 0.42, 0], 0.58) ? 0 : (k < 2 ? 1 : 0.7) * amount,
                                     turn: stage.facingUpright * .turn(0.12 * sinf(t * 17 + Float(k)), [0, 0, 1]))
            }
            // Behind them, and not over the ball.
            let burst = top + [0, 0.25, 0] + stage.away * 0.6
            swirls[i].put(burst, scale: (stage.covers(burst, 0.75) ? 0 : 1) * amount * (0.8 + 0.05 * sinf(t * 17)), turn: stage.facingUpright * .turn(t * 0.8, [0, 0, 1]))
        }
    }

    override func end() {
        if stage != nil {
            for id in who { stage.scene?.rigs[id]?.armWobble = 0 }
        }
        who = []
        super.end()
    }
}

/// A zig-zag of light off the hands to the floor.
final class RicochetEffect: PooledEffect {
    private static let count = 9
    private let bars: [ModelEntity], cores: [ModelEntity], knots: [ModelEntity], star: ModelEntity, star2: ModelEntity

    init() {
        bars = EffectKit.many(Self.count, EffectKit.flat(.box([1, 0.2, 0.2]), FX.cyan, outline: 0.035))
        cores = EffectKit.many(Self.count, EffectKit.flat(.box([1, 0.1, 0.22]), FX.white))
        knots = EffectKit.many(Self.count, EffectKit.flat(.extruded(LowPolyMesh.star(points: 6, inner: 0.17, outer: 0.4), depth: 0.03), FX.yellow, outline: 0.02))
        star = EffectKit.flat(.extruded(LowPolyMesh.burst(points: 10, inner: 0.5, outer: 1, seed: 14), depth: 0.02), FX.cyan, outline: 0.03)
        star2 = EffectKit.flat(.extruded(LowPolyMesh.burst(points: 10, inner: 0.3, outer: 0.65, seed: 14), depth: 0.03), FX.white)
        super.init(.ricochet)
        for e in bars + cores + knots + [star, star2] { _ = add(e) }
    }

    /// The zig-zag's corners, off the ball's flight to one side and the other.
    private func corner(_ i: Int) -> SIMD3<Float> {
        let k = Float(i) / Float(Self.count)
        let p = stage.along(Double(k))
        let right = stage.shot.basis.right
        let off: Float = i == 0 || i == Self.count ? 0 : (i % 2 == 0 ? 0.62 : -0.62) * (1 - 0.45 * k)
        // Behind the ball as you look.
        return p + right * off + stage.away * 0.3 * (i == 0 ? 0 : 1)
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.touch)
    }

    override func draw(_ u: Double) {
        let land = stage.landsAt, gone = Curve.gone(u), t = Float(u * stage.seconds)
        let flown = Float(stage.share) * Float(Self.count)
        for i in 0..<Self.count {
            let a = corner(i), b = corner(i + 1)
            // Up to the ball.
            let part = min(max(flown - Float(i), 0), 1)
            let end = simd_mix(a, b, SIMD3(repeating: part)), d = end - a
            let length = simd_length(d)
            let flicker = 1 + 0.18 * sinf(t * 15 + Float(i) * 1.9)
            let mid = (a + end) / 2
            let clearBar = !stage.covers(mid, 0.25) && !stage.covers(a, 0.2) && !stage.covers(end, 0.2)
            let barLen = clearBar && gone > 0.02 ? length : 0
            bars[i].put(mid, scale: [barLen, gone * flicker, gone * flicker], turn: length > 0.01 ? .along(d) : .turn(0))
            cores[i].put(mid, scale: [barLen, gone * flicker, gone * flicker], turn: length > 0.01 ? .along(d) : .turn(0))
            let knotScale = flown > Float(i) && !stage.covers(a, 0.42) ? gone * (0.9 + 0.25 * sinf(t * 14 + Float(i) * 2)) : 0
            knots[i].put(a, scale: knotScale, turn: stage.facing * .turn(t * 3, [0, 0, 1]))
        }
        let pop = Curve.pop(u, land, land + 0.08) * gone
        star.put(stage.spot + [0, 0.35, 0] + stage.away * 0.55, scale: pop * (1 + 0.06 * sinf(t * 13)), turn: stage.facingUpright)
        star2.put(stage.spot + [0, 0.35, 0] + stage.away * 0.5, scale: pop * (1 + 0.06 * sinf(t * 13 + 1)), turn: stage.facingUpright)
    }
}
