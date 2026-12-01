import RealityKit
import simd

/// A cartoon flame, red round orange round yellow: two flat ones crossed, so that it's one from any side.
/// (Not particles: RealityKit's particle simulation now and then brought the app down.)
@MainActor
public enum Flame {
    private static var made: [SIMD2<Float>: ModelEntity] = [:]

    /// Its foot at the origin, up +y: one model. Copies share their mesh.
    public static func make(width: Float, height: Float) -> ModelEntity {
        let key = SIMD2<Float>(width, height)
        let flame = made[key] ?? build(width, height)
        made[key] = flame
        return flame.clone(recursive: true)
    }

    private static func build(_ width: Float, _ height: Float) -> ModelEntity {
        var all = LowPolyMesh(), faces: [UInt32] = []
        func add(_ m: LowPolyMesh, _ material: UInt32) {
            all.append(m)
            faces += Array(repeating: material, count: m.triangleCount)
        }
        for turn: Float in [0, .pi / 2] {
            let side = simd_float4x4(simd_quatf(angle: turn, axis: [0, 1, 0]))
            for (i, k) in [Float(1), 0.7, 0.4].enumerated() {
                // Each sticks out of the one round it, on both sides.
                let mesh = LowPolyMesh.extruded(LowPolyMesh.flame.map { [$0.x * width * k, $0.y * height * k + 0.01] }, depth: 0.02 + 0.03 * (1 - k))
                add(mesh.transformed(side), UInt32(i))
                if i == 0 { add(mesh.outlineHull(width: 0.018).transformed(side), 3) }
            }
        }
        let mesh = (try? MeshResource.generate(from: [all.descriptor(name: "flame", faceMaterials: faces)])) ?? .generateBox(size: 0.01)
        return ModelEntity(mesh: mesh, materials: [ToonMaterial.flat([0.96, 0.18, 0.14]), ToonMaterial.flat([1, 0.5, 0.08]),
                                                   ToonMaterial.flat([1, 0.86, 0.1]), ToonMaterial.outline()])
    }
}
