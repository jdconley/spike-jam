import RealityKit
import simd

/// A cartoon flame, red round orange round yellow: two flat ones crossed, so that it's one from any side.
/// (Not particles: RealityKit's particle simulation now and then brought the app down.)
@MainActor
public enum Flame {
    private static var made: [SIMD2<Float>: Entity] = [:]

    /// Its foot at the origin, up +y. Copies share their meshes.
    public static func make(width: Float, height: Float) -> Entity {
        let key = SIMD2<Float>(width, height)
        if let e = made[key] { return e.clone(recursive: true) }
        let flame = Entity()
        for turn: Float in [0, .pi / 2] {
            let side = Entity()
            for (k, color, outline) in [(Float(1), SIMD3<Float>(0.96, 0.18, 0.14), Float(0.018)), (0.7, [1, 0.5, 0.08], 0), (0.4, [1, 0.86, 0.1], 0)] {
                // Each sticks out of the one round it, on both sides.
                let mesh = LowPolyMesh.extruded(LowPolyMesh.flame.map { [$0.x * width * k, $0.y * height * k + 0.01] }, depth: 0.02 + 0.03 * (1 - k))
                let e = ModelEntity(mesh: mesh.resource(), materials: [ToonMaterial.flat(color)])
                if outline > 0 {
                    e.addChild(ModelEntity(mesh: mesh.outlineHull(width: outline).resource(), materials: [ToonMaterial.outline()]))
                }
                side.addChild(e)
            }
            side.orientation = simd_quatf(angle: turn, axis: [0, 1, 0])
            flame.addChild(side)
        }
        made[key] = flame
        return flame.clone(recursive: true)
    }
}
