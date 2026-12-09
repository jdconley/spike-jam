import RealityKit
import simd
import SpikeArt
import SpikeCore

// Stuff blocks. The ball comes down on the hitter's side, and so does the camera.

/// What a stuff is drawn from: the blocker, and the hitter's side of the net.
private extension EffectStage {
    /// +1 or −1: the x the blocked ball comes down on.
    var hitters: Float { play.athlete.team == .home ? 1 : -1 }

    /// Over the net where it was blocked.
    var roof: SIMD3<Float> {
        let z = feet(play.athlete)?.z ?? touch.z
        return [0, netHeight, z]
    }
}

/// Bricks stack up behind the hands, and the ball comes off the wall.
final class BrickWallEffect: PooledEffect {
    private static let rows = 6, columns = 5
    private let bricks: [ModelEntity], mortar: ModelEntity, pow: ModelEntity

    init() {
        var pool: [ModelEntity] = []
        let shades: [SIMD3<Float>] = [FX.brick, [0.86, 0.36, 0.22], [0.7, 0.22, 0.16]]
        let each = (Self.rows * Self.columns + 2) / 3
        for s in shades { pool += EffectKit.many(each, EffectKit.toon(.box([0.26, 0.25, 0.54]), s, outline: 0.022)) }
        bricks = Array(pool.prefix(Self.rows * Self.columns))
        mortar = EffectKit.flat(.box([0.12, Float(Self.rows) * 0.27, Float(Self.columns) * 0.56]), FX.cream, outline: 0.02)
        pow = EffectKit.flat(.extruded(LowPolyMesh.burst(points: 12, inner: 0.4, outer: 0.8, seed: 31), depth: 0.02), FX.yellow, outline: 0.03)
        super.init(.brickWall)
        for e in [mortar, pow] + bricks { _ = add(e) }
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.roof + [0, 0.9, 0])
        out.append(stage.roof - [0, 0.6, 0])
    }

    override func draw(_ u: Double) {
        let land = max(stage.landsAt, 0.3), gone = Curve.gone(u)
        // On the blocker's side, right behind the net.
        let wall = stage.roof + [-stage.hitters * 0.24, -0.62, 0]
        let w = Curve.smooth(u, land * 0.3, land * 0.6) * gone
        // Seen from behind it, with Reduce Motion, it's loose bricks with the ball in the gap.
        let behind = stage.still && (stage.shot.position.x - wall.x) * stage.hitters < 0
        mortar.put(wall + [-stage.hitters * 0.04, Float(Self.rows) * 0.27 / 2, 0], scale: behind ? .zero : [1, w, w])
        for (i, e) in bricks.enumerated() {
            let row = i / Self.columns, col = i % Self.columns
            let when = land * 0.6 * (Double(row) * 0.14 + Double((col * 2) % 5) * 0.025)
            let drop = Curve.pop(u, when, when + 0.07)
            let z = (Float(col) - Float(Self.columns - 1) / 2) * 0.565 + (row % 2 == 0 ? 0.14 : -0.14)
            let y = 0.135 + Float(row) * 0.272
            let shake: Float = u > land * 0.6 ? 0.03 * sinf(Float(u * 90)) * expf(-Float(u - land * 0.6) * 18) : 0
            let p = wall + [shake, y + (1 - drop) * 1.6, z]
            e.put(p, scale: drop > 0 && !(behind && stage.covers(p, 0.4)) ? gone * min(drop, 1.05) : 0)
        }
        let hit = Curve.pop(u, 0.02, 0.1) * (1 - Curve.smooth(u, land * 0.8, land + 0.1))
        // Where it smacks off, against the wall.
        let smack = wall + [stage.hitters * 0.18, 1.0, 0]
        pow.put(smack, scale: stage.covers(smack, 0.6) ? 0 : hit, turn: .turn(stage.hitters * .pi / 2))
    }
}

/// The blocker's hands swell up.
final class GiantHandsEffect: PooledEffect {
    private var gloves: [[ModelEntity]] = []
    private var skin = 0
    private let lines: [ModelEntity]

    init() {
        lines = EffectKit.many(8, EffectKit.flat(.box([0.07, 0.34, 0.03]), FX.yellow, outline: 0.018))
        super.init(.giantHands)
        _ = add(lines)
    }

    private static let hand: LowPolyMesh = {
        // A mitt of a hand, its palm facing +z, its fingers up.
        var hand = LowPolyMesh.box([0.42, 0.4, 0.16], center: [0, 0.2, 0])
        for i in 0..<4 {
            let x = (Float(i) - 1.5) * 0.112
            let h: Float = [0.3, 0.37, 0.35, 0.26][i]
            hand.append(.box([0.1, h, 0.14], center: [x, 0.4 + h / 2 - 0.02, 0]))
        }
        hand.append(LowPolyMesh.box([0.11, 0.3, 0.14]).transformed(simd_float4x4(simd_quatf(angle: -0.8, axis: [0, 0, 1])))
            .translated([0.3, 0.26, 0]))
        return hand
    }()

    /// A pair of hands at a time, one for each skin tone.
    override func makeMore() -> Bool {
        guard gloves.count < Palette.skin.count else { return false }
        let c = Palette.skin[gloves.count]
        gloves.append(add([EffectKit.toon(Self.hand, c, outline: 0.03), EffectKit.toon(Self.hand.mirrored(), c, outline: 0.03)]))
        return true
    }

    override func begin() {
        skin = min(max(stage.rig(stage.play.athlete)?.look.skinTone ?? 0, 0), gloves.count - 1)
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.roof + [0, 1.5, 0])
        out.append(stage.roof - [0, 0.4, 0])
    }

    override func draw(_ u: Double) {
        let t = Float(u * stage.seconds), gone = Curve.gone(u)
        let grow = Curve.pop(u, 0.02, 0.24) * gone
        guard let rig = stage.rig(stage.play.athlete) else { return }
        let turn = simd_quatf.turn(stage.hitters * .pi / 2) * .turn(0.18 * Curve.smooth(u, 0.2, 0.4), [1, 0, 0])
        var middle = SIMD3<Float>.zero
        for side in 0..<2 {
            let hand = rig.handPosition(side)
            middle += hand / 2
            // Apart, thumbs in, right out of the wrists.
            let z = (hand.z - (rig.handPosition(0).z + rig.handPosition(1).z) / 2)
            let out: Float = (z >= 0 ? 1 : -1) * 0.36 * grow
            let mirrored = (z >= 0 ? 1 : -1) * stage.hitters < 0
            let p = SIMD3<Float>(-stage.hitters * 0.1, hand.y - 0.16 * grow + 0.03 * sinf(t * 10 + Float(side)), hand.z + out)
            // Seen from behind them, with Reduce Motion, not over the ball.
            let over = stage.covers(p + [0, 0.35 * grow * 1.75, 0], 0.55 * grow)
            gloves[skin][mirrored ? 1 : 0].put(p, scale: over ? 0 : grow * 1.75, turn: turn)
        }
        for (i, e) in lines.enumerated() {
            let a = (Float(i) - 3.5) / 3.5 * 1.35
            let r = 1.35 + 0.12 * sinf(t * 12 + Float(i % 2) * .pi)
            let p = middle + [-stage.hitters * 0.25, 0.3 + cosf(a) * r, sinf(a) * r * stage.hitters]
            e.put(p, scale: Curve.pop(u, 0.2, 0.3) * gone, turn: .turn(stage.hitters * .pi / 2) * .turn(-a, [0, 0, 1]))
        }
    }
}

/// A shutter slams down along the net.
final class GateEffect: PooledEffect {
    private static let slats = 8
    private let bars: [ModelEntity], foot: ModelEntity, stripes: [ModelEntity], posts: [ModelEntity], dust: [ModelEntity]
    private static let width: Float = 3.6

    init() {
        bars = EffectKit.many(Self.slats, EffectKit.toon(.box([0.12, 0.25, Self.width]), FX.steel, outline: 0.022))
        foot = EffectKit.toon(.box([0.2, 0.22, Self.width + 0.1]), FX.yellow, outline: 0.028)
        stripes = EffectKit.many(6, EffectKit.flat(.extruded([[-0.16, -0.112], [0.04, -0.112], [0.18, 0.112], [-0.02, 0.112]], depth: 0.215), FX.ink))
        posts = EffectKit.many(2, EffectKit.toon(.box([0.26, 3.2, 0.22], center: [0, 1.6, 0]), FX.red, outline: 0.03))
        dust = EffectKit.many(8, EffectKit.flat(.sphere(radii: [0.25, 0.19, 0.25], segments: 12, rings: 8), FX.dust, outline: 0.02))
        super.init(.gate)
        for e in bars + [foot] + stripes + posts + dust { _ = add(e) }
    }

    override func gather(_ out: inout [SIMD3<Float>]) {
        out.append(stage.roof + [0, 1.0, 0])
        out.append(stage.roof - [0, 1.6, 0])
    }

    override func draw(_ u: Double) {
        let gone = Curve.gone(u, from: 0.84)
        let z = min(max(stage.roof.z, -2.7), 2.7)
        let x = stage.hitters * 0.1
        // Down with a bang, a bounce, and up again at the end.
        let t = Curve.line(u, 0.03, 0.17)
        let bounce = u > 0.17 ? 0.14 * abs(sinf(Float(u - 0.17) * 34)) * expf(-Float(u - 0.17) * 20) : 0
        let lift = (1 - t * t) * 2.6 + bounce + (1 - gone) * 2.8
        let bottom: Float = 0.75
        let on: Float = gone > 0.03 ? Curve.smooth(u, 0, 0.04) : 0
        for (i, e) in bars.enumerated() {
            e.put([x, bottom + 0.24 + Float(i) * 0.262 + lift, z], scale: on)
        }
        foot.put([x, bottom + lift, z], scale: on)
        for (i, e) in stripes.enumerated() {
            e.put([x, bottom + lift, z + (Float(i) - 2.5) * 0.6], scale: on, turn: .turn(.pi / 2))
        }
        for (i, e) in posts.enumerated() {
            e.put([x, 0, z + (i == 0 ? -1 : 1) * (Self.width / 2 + 0.12)], scale: [on * gone, on * gone, on * gone])
        }
        for (i, e) in dust.enumerated() {
            let k = (Float(i) - 3.5) / 3.5
            let out = Curve.out(u, 0.16, 0.36)
            e.put([x + stage.hitters * (0.2 + 0.4 * out * Float(i % 2)), bottom - 0.2 - 0.2 * Float(i % 2), z + k * (1.6 + 0.5 * out)],
                  scale: Curve.pop(u, 0.16, 0.22) * (1 - Curve.smooth(u, 0.3, 0.5)))
        }
    }
}

/// From the floor under the net, looking up at the roof over the hands.
final class UnderNetCamEffect: PooledEffect {
    private let tiles: [ModelEntity], chimney: ModelEntity, beams: [ModelEntity], puffs: [ModelEntity], streaks: [ModelEntity]

    init() {
        // A gable roof, its ridge along x.
        let slope: [SIMD2<Float>] = [[-1.35, 0], [0, 0.95], [1.35, 0], [1.1, -0.04], [0, 0.72], [-1.1, -0.04]]
        tiles = [EffectKit.toon(.extruded(slope, depth: 0.95), FX.red, outline: 0.035)]
        let gable: [SIMD2<Float>] = [[-1.0, 0], [0, 0.7], [1.0, 0]]
        tiles[0].addChild(EffectKit.toon(.extruded(gable, depth: 0.7), FX.cream, outline: 0.02))
        chimney = EffectKit.toon(.box([0.24, 0.5, 0.24]), FX.brick, outline: 0.025)
        beams = EffectKit.many(7, EffectKit.flat(.box([0.07, 0.42, 0.04]), FX.yellow, outline: 0.018))
        puffs = EffectKit.many(7, EffectKit.flat(.sphere(radii: [0.2, 0.15, 0.2], segments: 12, rings: 8), FX.dust, outline: 0.02))
        streaks = EffectKit.many(5, EffectKit.flat(.box([0.6, 0.04, 0.04]), FX.white))
        super.init(.underNetCam)
        for e in tiles + [chimney] + beams + puffs + streaks { _ = add(e) }
    }

    override func draw(_ u: Double) {
        let t = Float(u * stage.seconds), gone = Curve.gone(u), land = stage.landsAt
        let up = Curve.pop(u, 0.06, 0.2) * gone
        let turn = simd_quatf.turn(stage.hitters * .pi / 2)
        // Over the hands, on the blocker's side.
        let hands = stage.hands(stage.play.athlete) ?? stage.roof + [0, 0.5, 0]
        let at = SIMD3<Float>(-stage.hitters * 0.45, hands.y + 0.28 + 0.03 * sinf(t * 6), stage.roof.z)
        tiles[0].put(at, scale: up, turn: turn)
        chimney.put(at + turn.act([0.55, 0.72, 0] * up), scale: up, turn: turn)
        for (i, e) in beams.enumerated() {
            let a = (Float(i) - 3) / 3 * 1.5
            let r = 1.75 + 0.1 * sinf(t * 12 + Float(i % 2) * .pi)
            e.put(at + turn.act([sinf(a) * r, 0.15 + cosf(a) * r * 0.85, -0.5]), scale: Curve.pop(u, 0.18, 0.28) * gone, turn: turn * .turn(-a, [0, 0, 1]))
        }
        for (i, e) in puffs.enumerated() {
            let a = Float(i) / Float(puffs.count) * 2 * .pi
            let out = Curve.out(u, land, land + 0.2)
            let p = stage.spot + [cosf(a) * (0.3 + 0.6 * out), 0.1, sinf(a) * (0.3 + 0.6 * out)]
            // Not between the ball and the lens.
            let near = simd_dot(p - stage.spot, stage.away) < -0.15
            e.put(p, scale: near ? 0 : Curve.pop(u, land, land + 0.08) * (1 - Curve.smooth(u, land + 0.2, land + 0.4)))
        }
        for (i, e) in streaks.enumerated() {
            let a = Float(i) / 5 * 2 * .pi
            let length = 0.5 * Curve.smooth(u, 0.02, 0.1) * (1 - Curve.smooth(u, land * 0.9, land + 0.03))
            let tail = stage.ball - stage.along(min(stage.share + 0.1, 1))
            let d = simd_length(tail) > 0.02 ? simd_normalize(tail) : SIMD3<Float>(0, 1, 0)
            let x = simd_normalize(simd_cross(d, [0.3, 0.2, 1])), y = simd_cross(d, x)
            e.put(stage.ball + (x * cosf(a) + y * sinf(a)) * 0.19 + d * (0.2 + length * 0.3), scale: [length, 1, 1], turn: .along(d))
        }
    }

    private var place: SIMD3<Float> = .zero

    /// On the hitter's floor, out from under the net, past the ball, where nobody's in the way.
    override func begin() {
        let players = stage.people(but: [stage.play.athlete])
        let allNow = stage.people()
        let allGoals: [SIMD3<Float>] = stage.state.motion.values.map { SIMD3($0.goal.x, 0, $0.goal.z) }
        let roof = stage.roof
        let look = roof + [0, 0.3, 0]
        let ballSamples = [stage.along(0.25), stage.along(0.55), stage.along(0.85), stage.spot + [0, 0.25, 0]]
        var best = Float.infinity
        for x in [max(Float(2.0), abs(stage.spot.x) + 1.0),
                  max(2.8, abs(stage.spot.x) + 1.4),
                  max(3.6, abs(stage.spot.x) + 2.2),
                  max(4.6, abs(stage.spot.x) + 3.0)] {
            for y in [Float(0.3), 0.85, 1.5] {
                for across in [Float(-3.8), -3.0, -2.2, -1.4, -0.7, 0, 0.7, 1.4, 2.2, 3.0, 3.8] {
                    let off = SIMD3<Float>(stage.hitters * x, y, across), at = roof * [1, 0, 1] + off
                    var cost = BigPlayCamera.crowded(at, simd_normalize(look - at), players) * 4
                    for b in ballSamples {
                        cost += BigPlayCamera.blocked(at, b, allNow) * 3.5
                        cost += BigPlayCamera.blocked(at, b, allGoals) * 2
                    }
                    cost += BigPlayCamera.blocked(at, look, players) * 1.5
                    cost += (y - 0.3) * 0.25 + abs(across) * 0.04 + (abs(at.z) > 5.4 ? 1.5 : 0)
                    if cost < best { (best, place) = (cost, off) }
                }
            }
        }
    }

    override func camera(_ u: Double) -> CameraShot? {
        let roof = stage.roof
        let hands = stage.hands(stage.play.athlete) ?? roof + [0, 0.4, 0]
        let p = roof * [1, 0, 1] + place
        let target = simd_mix(hands, stage.ball, SIMD3(repeating: 0.35 + 0.25 * Curve.smooth(u, 0, 0.6)))
        return CameraShot(position: p, target: target + [0, 0.25, 0], fov: 52)
    }
}
