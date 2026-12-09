import RealityKit
import simd
import SpikeArt
import SpikeCore

// Great digs.

private extension EffectStage {
    /// The way the digger went, on the floor: how they were moving, or back from the ball.
    var slide: SIMD3<Float> {
        if let v = state.motion[play.athlete]?.vel, v.length > 0.4 { return simd_normalize([v.x, 0, v.z]) }
        if let at = feet(play.athlete) {
            let d = (spot - at) * [1, 0, 1]
            if simd_length(d) > 0.2 { return simd_normalize(d) }
        }
        return [up, 0, 0]
    }

    /// Lays the digger out, hand on the floor, and lets them up again as it ends.
    func dive(_ u: Double) {
        let out = Curve.out(u, 0, 0.14) * (1 - Curve.smooth(u, 0.78, 1))
        scene?.held[play.athlete] = out > 0.25 ? .init(pose: .dive, phase: out) : nil
    }
}

/// A dust trail and skid marks behind the digger.
final class SkidEffect: PooledEffect {
    private let marks: [ModelEntity], puffs: [ModelEntity], lines: [ModelEntity]
    private var way: SIMD3<Float> = [1, 0, 0]

    init() {
        marks = EffectKit.many(2, EffectKit.flat(.slab([[0, -0.07], [0.3, -0.085], [0.7, -0.07], [1, 0], [0.7, 0.06], [0.35, 0.085], [0, 0.07]], depth: 0.014), FX.ink))
        puffs = EffectKit.many(13, EffectKit.flat(.sphere(radii: [0.3, 0.24, 0.3], segments: 12, rings: 8), FX.dust, outline: 0.024))
        lines = EffectKit.many(5, EffectKit.flat(.box([1, 0.04, 0.04]), FX.white, outline: 0.012))
        super.init(.skid)
        for e in marks + puffs + lines { _ = add(e) }
    }

    override func begin() { way = stage.slide }

    override func draw(_ u: Double) {
        let gone = Curve.gone(u, from: 0.8), t = Float(u * stage.seconds)
        stage.dive(u)
        let at = stage.feet(stage.play.athlete) ?? stage.spot
        let side = simd_cross(way, [0, 1, 0])
        let turn = simd_quatf.turn(atan2f(-way.z, way.x))
        let long = Curve.out(u, 0, 0.2) * 4.0
        for (i, e) in marks.enumerated() {
            let s: Float = i == 0 ? -0.17 : 0.17
            e.put(at - way * (long + 0.1) + side * s + [0, 0.008, 0], scale: [long * gone, 1, 1.15 * gone], turn: turn)
        }
        for (i, e) in puffs.enumerated() {
            let k = Float(i) / Float(puffs.count - 1)
            let grow = Curve.pop(u, 0.02 + 0.16 * Double(k), 0.18 + 0.16 * Double(k))
            let shrink = 1 - Curve.smooth(u, 0.55 + 0.25 * Double(1 - k), 0.8 + 0.18 * Double(1 - k))
            let wide: Float = (i % 2 == 0 ? 1 : -1) * (0.18 + 0.2 * k)
            let p = at - way * (0.35 + 2.4 * k) + side * wide + [0, 0.14 + 0.2 * k * Curve.out(u, 0, 1), 0]
            // Not over the ball.
            let off = p - stage.ball
            let seen = off - stage.shot.basis.forward * simd_dot(off, stage.shot.basis.forward)
            e.put(p, scale: simd_length(seen) < 0.5 && simd_dot(off, stage.shot.basis.forward) < 0 ? 0 : grow * shrink * (0.75 + 0.55 * k) * (1 + 0.04 * sinf(t * 8 + Float(i))))
        }
        for (i, e) in lines.enumerated() {
            let y = 0.35 + 0.26 * Float(i), length = (0.9 + 0.35 * Float(i % 2)) * Curve.out(u, 0.02, 0.14) * (1 - Curve.smooth(u, 0.3, 0.5))
            e.put(at - way * (0.95 + length / 2 + 0.12 * Float(i % 3)) + side * (Float(i % 3) - 1) * 0.35 + [0, y, 0], scale: [length, 1, 1], turn: turn)
        }
    }
}

/// After-images of the dive.
final class EchoEffect: PooledEffect {
    private static let colors: [SIMD3<Float>] = [FX.cyan, FX.blue, FX.purple]
    private var ghosts: [PlayerRig] = []
    private var way: SIMD3<Float> = [1, 0, 0]

    init() { super.init(.echo) }

    /// A ghost at a time.
    override func makeMore() -> Bool {
        guard ghosts.count < Self.colors.count else { return false }
        var style = ArtStyle.placeholder
        style.outlineWidth = 0
        let rig = PlayerRig(look: PlayerLook(skinTone: 0, number: 1, team: .home), heightM: PlayerRig.referenceHeight, style: style)
        var m = UnlitMaterial(color: Palette.color(Self.colors[ghosts.count]))
        m.blending = .transparent(opacity: .init(floatLiteral: 0.5))
        rig.flatten(to: m)
        rig.entity.name = "ghost"
        rig.entity.isEnabled = false
        root.addChild(rig.entity)
        ghosts.append(rig)
        return true
    }

    override func begin() { way = stage.slide }

    override func draw(_ u: Double) {
        stage.dive(u)
        guard let rig = stage.rig(stage.play.athlete) else { return }
        for (i, g) in ghosts.enumerated() {
            let k = Float(i + 1)
            // They fall back behind the dive, and catch it up.
            let out = Curve.out(u, 0.02 * Double(i), 0.3 + 0.05 * Double(i)) * (1 - Curve.smooth(u, 0.62, 0.95))
            guard out > 0.03 else { g.entity.isEnabled = false; continue }
            let lean = max(0.2, 1 - 0.28 * k)
            if g.currentPose != rig.currentPose || abs(g.currentPhase - rig.currentPhase * lean) > 0.02 {
                g.pose(rig.currentPose, phase: rig.currentPhase * lean)
            }
            g.entity.transform = Transform(scale: rig.entity.scale, rotation: rig.entity.orientation,
                                           translation: rig.entity.position - way * (0.62 * k * out) + [0, 0.12 * k * out, 0])
            g.entity.isEnabled = true
        }
    }

    override func end() {
        for g in ghosts { g.entity.isEnabled = false }
        super.end()
    }

    override func warm(at p: SIMD3<Float>) {
        super.warm(at: p)
        for g in ghosts {
            g.entity.transform = Transform(scale: SIMD3(repeating: 0.005), translation: p)
            g.entity.isEnabled = true
        }
    }

    override func cool() {
        for g in ghosts { g.entity.isEnabled = false }
        super.cool()
    }
}

/// The floor waves like water.
final class RippleEffect: PooledEffect {
    private let waves: [ModelEntity], crests: [ModelEntity], drops: [ModelEntity], spikes: [ModelEntity], pool: ModelEntity

    init() {
        waves = EffectKit.many(4, EffectKit.flat(.torus(radius: 1, tube: 0.1, sides: 44), FX.blue, outline: 0.02))
        crests = EffectKit.many(4, EffectKit.flat(.torus(radius: 0.99, tube: 0.045, sides: 44).translated([0, 0.075, 0]), FX.white))
        drops = EffectKit.many(18, EffectKit.flat(.drop(radius: 0.07, height: 0.24), FX.sky, outline: 0.016))
        spikes = EffectKit.many(10, EffectKit.flat(.cone(radius: 0.14, height: 0.6), FX.sky, outline: 0.018))
        pool = EffectKit.clear(.disc(radius: 1), FX.sky)
        super.init(.ripple)
        for e in [pool] + waves + crests + drops + spikes { _ = add(e) }
    }

    override func draw(_ u: Double) {
        let gone = Curve.gone(u, from: 0.75), t = Float(u * stage.seconds)
        stage.dive(u)
        let at = stage.spot
        pool.fade(0.8 * gone)
        let wide = 0.3 + 2.5 * Curve.out(u, 0, 0.6)
        pool.put(at + [0, 0.006, 0], scale: [wide, 1, wide])
        for i in 0..<waves.count {
            let k = Curve.out(u, 0.09 * Double(i), 0.62 + 0.09 * Double(i))
            let r = 0.15 + 2.5 * k
            let h = (1 - k) * gone * 1.3
            waves[i].put(at + [0, 0.02, 0], scale: k > 0 ? [r, max(h, 0.01) , r] : .zero)
            crests[i].put(at + [0, 0.02, 0], scale: k > 0 ? [r, max(h, 0.01), r] : .zero)
            if h < 0.06 { waves[i].hide(); crests[i].hide() }
        }
        // Flung up and out off the front of the wave, two rings of them, each drop pointing the way it flies.
        for (i, e) in drops.enumerated() {
            let second = i % 2 == 1
            let a = (Float(i) + 0.5) / Float(drops.count) * 2 * .pi
            let s = t - (second ? 0.2 : 0.04)
            guard s > 0 else { e.hide(); continue }
            let out = SIMD3<Float>(cosf(a), 0, sinf(a))
            let up: Float = second ? 2.0 : 2.7
            let v = out * 1.5 + [0, up - 6.5 * s, 0]
            let p = at + out * ((second ? 1.15 : 0.6) + 1.5 * s) + [0, 0.05 + up * s - 3.25 * s * s, 0]
            let turn = simd_quatf(from: [0, 1, 0], to: simd_normalize(-v))
            e.put(p, scale: p.y < 0.03 || stage.covers(p, 0.15) ? 0 : gone * 1.35, turn: turn)
        }
        // And the splash itself: a crown of water where the hand came down.
        let crown = Curve.pop(u, 0, 0.1) * (1 - Curve.smooth(u, 0.22, 0.45))
        for (i, e) in spikes.enumerated() {
            let a = Float(i) / Float(spikes.count) * 2 * .pi
            let out = SIMD3<Float>(cosf(a), 0, sinf(a)), p = at + out * 0.5
            e.put(p, scale: stage.covers(p + [0, 0.25, 0], 0.15) ? 0 : crown, turn: simd_quatf(from: [0, 1, 0], to: simd_normalize(out * 0.5 + [0, 1, 0])))
        }
    }
}

/// With the ball as it comes up.
final class BallCamEffect: PooledEffect {
    private let streaks: [ModelEntity], rings: [ModelEntity], stars: [ModelEntity]

    init() {
        streaks = EffectKit.many(10, EffectKit.flat(.box([1, 0.04, 0.04]), FX.white, outline: 0.01))
        rings = EffectKit.many(2, EffectKit.clear(.hoop(inner: 0.84, outer: 1), FX.yellow))
        stars = EffectKit.many(6, EffectKit.flat(.extruded(LowPolyMesh.star(points: 5, inner: 0.06, outer: 0.14), depth: 0.03), FX.yellow, outline: 0.016))
        super.init(.ballCam)
        for e in streaks + rings + stars { _ = add(e) }
    }

    override func draw(_ u: Double) {
        let gone = Curve.gone(u, from: 0.78), t = Float(u * stage.seconds)
        let flown = stage.ball - stage.touch
        let d = simd_length(flown) > 0.03 ? simd_normalize(flown) : SIMD3<Float>(0, 1, 0)
        let x = simd_normalize(simd_cross(d, [0.3, 0.1, 1])), y = simd_cross(d, x)
        for (i, e) in streaks.enumerated() {
            let a = Float(i) / Float(streaks.count) * 2 * .pi
            let length = (0.4 + 0.3 * Float(i % 3)) * Curve.smooth(u, 0.04, 0.16) * gone
            let p = stage.ball + (x * cosf(a) + y * sinf(a)) * (0.22 + 0.1 * Float(i % 2)) - d * (0.2 + length / 2)
            let hide = stage.covers(p, 0.25) || stage.covers(p + d * (length * 0.45), 0.15)
            e.put(p, scale: hide ? .zero : [length, 1, 1], turn: .along(d))
        }
        for (i, e) in rings.enumerated() {
            let k = Curve.out(u, 0.04 + 0.1 * Double(i), 0.5 + 0.1 * Double(i))
            e.fade((1 - k) * 0.95)
            e.put(stage.touch, scale: k > 0 && k < 1 ? 0.25 + 0.9 * k : 0, turn: simd_quatf(from: [0, 1, 0], to: d))
        }
        for (i, e) in stars.enumerated() {
            let a = Float(i) / 6 * 2 * .pi
            let k = Curve.out(u, 0, 0.7)
            let p = stage.touch + (x * cosf(a) + y * sinf(a)) * (0.25 + 0.8 * k)
            let s = stage.covers(p, 0.18) ? 0 : Curve.pop(u, 0, 0.1) * gone * (1 - 0.4 * k)
            e.put(p, scale: s, turn: stage.facing * .turn(t * 5 + a, [0, 0, 1]))
        }
    }

    private var place: SIMD3<Float> = [-2, 0.85, 0.9]

    /// Where nobody comes between, including near the ball right off the digger's platform.
    override func begin() {
        let people = stage.people()
        let goals: [SIMD3<Float>] = stage.state.motion.values.map { SIMD3($0.goal.x, 0, $0.goal.z) }
        // In slow time a dig big play covers the early part of the flight as well as mid-flight.
        let samples: [(u: Double, ball: SIMD3<Float>)] = [0.0, 0.06, 0.12, 0.22, 0.38, 0.6].map { ($0, stage.along($0)) }
        func sightline(_ from: SIMD3<Float>, _ to: SIMD3<Float>, _ pts: [SIMD3<Float>]) -> Float {
            let way = to - from
            let flat = way * [1, 0, 1]
            let flatLenSq = max(simd_length_squared(flat), 0.01)
            var worst: Float = 0
            for feet in pts {
                let t = simd_dot((feet - from) * [1, 0, 1], flat) / flatLenSq
                guard t > 0, t < 0.985 else { continue }
                let p = from + way * t
                let wide = hypot(p.x - feet.x, p.z - feet.z)
                if wide < 0.42 && p.y > feet.y + 0.05 && p.y < feet.y + 2.3 {
                    worst = max(worst, 1 - wide / 0.42)
                }
            }
            return worst
        }
        var best = Float.infinity
        for back in [Float(2.0), 1.4, 0.8, 2.6, 3.2] {
            for side in [Float(-0.9), 0.9, -1.7, 1.7, -2.5, 2.5, -3.3, 3.3] {
                for high in [Float(0.85), 1.5, 2.2, 2.9] {
                    let to = SIMD3<Float>(-stage.up * back, high, side), p = stage.ball + to
                    var cost = abs(back - 2) * 0.08 + (high - 0.85) * 0.12 + (abs(side) - 0.9) * 0.08 + (side * stage.ball.z > 0 ? 0.05 : 0)
                    for s in samples {
                        let q = s.ball + to * [1, 1, 1 - 0.5 * Float(s.u)]
                        cost += (BigPlayCamera.blocked(q, s.ball, people) + sightline(q, s.ball, people)) * 4
                        cost += (BigPlayCamera.blocked(q, s.ball, goals) + sightline(q, s.ball, goals)) * 2.5
                    }
                    cost += BigPlayCamera.crowded(p, simd_normalize(stage.ball - p), people) * 1.5
                    if cost < best { (best, place) = (cost, to) }
                }
            }
        }
    }

    override func camera(_ u: Double) -> CameraShot? {
        // Beside the ball and above it, the digger below, still looking over the net.
        let p = stage.ball + place * [1, 1, 1 - 0.5 * Float(u)]
        return CameraShot(position: p, target: stage.ball + [stage.up * 0.2, -0.1, 0], fov: 48)
    }
}

/// A pancake, stamped on the floor under the hand.
final class PancakeEffect: PooledEffect {
    private let cake: ModelEntity, top: ModelEntity, butter: ModelEntity, syrup: [ModelEntity], steam: [ModelEntity], puffs: [ModelEntity], plate: ModelEntity

    init() {
        plate = EffectKit.toon(.frustum(y0: 0, y1: 0.035, r0: 0.82, r1: 0.95, sides: 30), FX.white, outline: 0.03)
        cake = EffectKit.toon(.frustum(y0: 0, y1: 0.11, r0: 0.74, r1: 0.74, sides: 26), [0.82, 0.5, 0.2], outline: 0.03)
        top = EffectKit.flat(.frustum(y0: 0, y1: 0.012, r0: 0.66, r1: 0.66, sides: 26), [0.98, 0.76, 0.36])
        butter = EffectKit.toon(.box([0.24, 0.09, 0.24], center: [0, 0.045, 0]), FX.yellow, outline: 0.02)
        syrup = [EffectKit.flat(.slab(LowPolyMesh.burst(points: 9, inner: 0.4, outer: 0.48, seed: 13), depth: 0.014), [0.62, 0.3, 0.08])]
        // A wisp.
        var wisp: [SIMD2<Float>] = []
        for i in 0...10 { wisp.append([0.06 * sinf(Float(i) * 0.75) + 0.03, Float(i) * 0.06]) }
        for i in (0...10).reversed() { wisp.append([0.06 * sinf(Float(i) * 0.75) - 0.03, Float(i) * 0.06]) }
        steam = EffectKit.many(3, EffectKit.flat(.extruded(wisp, depth: 0.02), FX.white, outline: 0.012))
        puffs = EffectKit.many(8, EffectKit.flat(.sphere(radii: [0.2, 0.15, 0.2], segments: 12, rings: 8), FX.dust, outline: 0.02))
        super.init(.pancake)
        for e in [plate, cake, top] + syrup + [butter] + steam + puffs { _ = add(e) }
    }

    /// Under the hand, and a little toward the camera from the digger so that it's all in the picture.
    private var at: SIMD3<Float> {
        let hand = stage.hands(stage.play.athlete) ?? stage.spot
        return [hand.x, 0, hand.z]
    }

    override func draw(_ u: Double) {
        let gone = Curve.gone(u, from: 0.82), t = Float(u * stage.seconds)
        stage.dive(u)
        // Stamped flat, wobbling.
        let slam = Curve.pop(u, 0.02, 0.14) * gone
        let w = 0.1 * sinf(Float(u) * 60) * expf(-Float(u) * 9)
        let at = at
        plate.put(at, scale: [slam * (1 + w), slam, slam * (1 + w)])
        cake.put(at + [0, 0.035, 0], scale: [slam * (1 + w), max(slam * (1 - 2 * w), 0.01), slam * (1 + w)])
        top.put(at + [0, 0.147, 0], scale: [slam, 1, slam])
        let pour = Curve.pop(u, 0.16, 0.3) * gone
        syrup[0].put(at + [0, 0.156, 0], scale: [pour, 1, pour])
        let melt = Curve.smooth(u, 0.3, 0.8)
        let pat = Curve.pop(u, 0.2, 0.3) * gone
        butter.put(at + [0.02, 0.165 + 0.5 * (1 - Curve.line(u, 0.2, 0.28)), 0.02], scale: [pat * (1 + 0.25 * melt), pat * (1 - 0.35 * melt), pat * (1 + 0.25 * melt)], turn: .turn(0.5))
        for (i, e) in steam.enumerated() {
            let k = Float(i - 1)
            let rise = (t * 0.5 + Float(i) * 0.3).truncatingRemainder(dividingBy: 1)
            let p = at + stage.facingUpright.act([k * 0.36, 0.3 + 0.35 * rise, 0]) + stage.away * 0.25
            let off = p + [0, 0.3, 0] - stage.ball
            e.put(p, scale: simd_length(off) < 0.55 ? 0 : Curve.smooth(u, 0.25, 0.4) * gone * (1 - rise * 0.6), turn: stage.facingUpright)
        }
        for (i, e) in puffs.enumerated() {
            let a = Float(i) / Float(puffs.count) * 2 * .pi
            let out = Curve.out(u, 0.04, 0.3)
            e.put(at + [cosf(a) * (0.8 + 0.5 * out), 0.1, sinf(a) * (0.8 + 0.5 * out)], scale: Curve.pop(u, 0.04, 0.12) * (1 - Curve.smooth(u, 0.22, 0.42)))
        }
    }

    override func gather(_ out: inout [SIMD3<Float>]) { out.append(at) }
}
