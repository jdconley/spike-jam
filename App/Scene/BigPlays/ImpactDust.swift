import RealityKit
import simd
import SpikeArt

/// Where a slammed ball squashes: a ring running out and a burst of dust.
@MainActor
final class ImpactDust {
    let root = Entity()
    private let ring: ModelEntity, puffs: [ModelEntity], streaks: [ModelEntity]

    init() {
        root.name = "slamDust"
        ring = EffectKit.clear(.hoop(inner: 0.78, outer: 1), FX.white)
        puffs = EffectKit.many(10, EffectKit.flat(.sphere(radii: [0.16, 0.12, 0.16], segments: 10, rings: 7), FX.dust, outline: 0.018))
        // Tapered paper slivers fan out along the floor as the ball rebounds.
        let blade = LowPolyMesh.extruded([[-0.5, -0.048], [0.5, 0], [-0.42, 0.082]], depth: 0.042)
        streaks = [FX.pink, FX.mint, FX.white].flatMap { EffectKit.many(4, EffectKit.flat(blade, $0, outline: 0.01)) }
        for e in [ring] + puffs + streaks {
            e.isEnabled = false
            root.addChild(e)
        }
        root.isEnabled = false
    }

    /// `t` real seconds after it landed.
    func draw(_ t: Float, _ stage: EffectStage) {
        root.isEnabled = true
        let k = Curve.out(Double(t), 0, 0.4)
        ring.fade((1 - k) * 0.95)
        let size = k < 1 ? 0.25 + 1.5 * k : 0
        ring.put(stage.spot + [0, 0.025, 0], scale: [size, 1, size])
        let burst = Curve.out(Double(t), 0, 0.5), gone = 1 - Curve.smooth(Double(t), 0.25, 0.6)
        for (i, e) in puffs.enumerated() {
            let a = (Float(i) + 0.5) / Float(puffs.count) * 2 * .pi
            let p = stage.spot + [cosf(a) * (0.24 + 0.55 * burst), 0.09 + 0.1 * burst, sinf(a) * (0.24 + 0.55 * burst)]
            e.put(p, scale: stage.covers(p, 0.16) ? 0 : gone * (0.7 + 0.4 * Float(i % 3) / 2))
        }
        for (i, e) in streaks.enumerated() {
            let a = Float(i) / Float(streaks.count) * 2 * .pi
            let way = SIMD3<Float>(cosf(a), 0.18, sinf(a))
            let long = (i.isMultiple(of: 2) ? Float(0.71) : 0.49) * (1 - Curve.smooth(Double(t), 0.05, 0.3))
            let p = stage.spot + way * (0.4 + 0.9 * burst) + [0, 0.05, 0]
            e.put(p, scale: stage.covers(p, 0.3) ? .zero : [long, 1, 1], turn: .along(way))
        }
    }

    func hide() {
        if root.isEnabled { root.isEnabled = false }
    }
}
