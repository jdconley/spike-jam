import RealityKit
import simd
import SpikeCore

/// One of the big plays' effects (thumb controls spec §3). It's a drawing of the moment `u`, 0...1 through
/// the effect, so it can start late, as on a phone that hears of a play late.
@MainActor
protocol BigPlayEffect: AnyObject {
    var id: EffectID { get }
    /// What it draws: nothing but the pieces it was made with, whatever it does.
    var root: Entity { get }
    func start(_ p: BigPlay, in stage: EffectStage)
    func frame(_ u: Double)
    /// Everything it drew is gone, and everything it changed is as it was.
    func end()
    /// Its own camera, if it's a camera's effect; else nil, for the play's.
    func shot(_ u: Double) -> CameraShot?
    /// Adds what the camera keeps in view besides the ball.
    func subjects(_ out: inout [SIMD3<Float>])
}

/// An effect's pieces, made once and hidden but while it's on.
@MainActor
class PooledEffect: BigPlayEffect {
    let id: EffectID
    let root = Entity()
    private(set) var parts: [Entity] = []
    /// Only there while it's on: `draw`, `camera`, `gather` and `begin` aren't called without it.
    private(set) var stage: EffectStage!

    init(_ id: EffectID) {
        self.id = id
        root.name = "effect-\(id.rawValue)"
        root.isEnabled = false
    }

    func add(_ e: ModelEntity) -> ModelEntity {
        e.isEnabled = false
        root.addChild(e)
        parts.append(e)
        return e
    }

    func add(_ es: [ModelEntity]) -> [ModelEntity] { es.map { add($0) } }

    func start(_ p: BigPlay, in stage: EffectStage) {
        while makeMore() {}
        self.stage = stage
        root.isEnabled = true
        begin()
    }

    /// Makes more of its pieces, if it's made in parts: true if it did, false with nothing left to make.
    func makeMore() -> Bool { false }

    /// What it has to know before its first frame.
    func begin() {}

    /// Draws the moment `u`.
    func draw(_ u: Double) {}

    /// Its own camera, if it has one.
    func camera(_ u: Double) -> CameraShot? { nil }

    /// Adds what the camera keeps in view besides the ball.
    func gather(_ out: inout [SIMD3<Float>]) {}

    final func frame(_ u: Double) {
        guard stage != nil else { return }
        draw(u)
    }

    final func shot(_ u: Double) -> CameraShot? { stage == nil ? nil : camera(u) }

    final func subjects(_ out: inout [SIMD3<Float>]) {
        guard stage != nil else { return }
        gather(&out)
    }

    func end() {
        for e in parts { e.hide() }
        root.isEnabled = false
        stage?.screen.clear()
        stage?.scene?.held = [:]
        stage = nil
    }

    /// Shows everything, too small to see and under the floor, so that nothing is drawn for the first time
    /// in the middle of a rally.
    func warm(at p: SIMD3<Float>) {
        root.isEnabled = true
        for e in parts {
            e.put(p, scale: 0.005)
            if e.name == EffectKit.clearName { e.fade(0.5) }
        }
    }

    func cool() {
        for e in parts { e.hide() }
        root.isEnabled = false
    }
}
