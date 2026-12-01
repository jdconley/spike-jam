import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore

/// What the effects are made of: cel-shaded pieces with an ink outline, and flat unlit ones, all made once
/// as a match's scene is and only shown, moved and hidden after that.
@MainActor
enum EffectKit {
    /// A cel-shaded piece.
    static func toon(_ mesh: LowPolyMesh, _ color: SIMD3<Float>, outline: Float = 0.018) -> ModelEntity {
        ToonModel.make(mesh, color: color, outlineWidth: outline, name: "fx")
    }

    /// A flat piece of one color, with an ink outline if it has a width.
    static func flat(_ mesh: LowPolyMesh, _ color: SIMD3<Float>, outline: Float = 0) -> ModelEntity {
        let e = ModelEntity(mesh: resource(mesh), materials: [ToonMaterial.flat(color)])
        e.name = "fx"
        if outline > 0 {
            let o = ModelEntity(mesh: resource(mesh.outlineHull(width: outline)), materials: [ToonMaterial.outline()])
            o.name = "outline"
            e.addChild(o)
        }
        return e
    }

    /// A see-through piece: its opacity goes up and down, and it never hides what's behind it.
    static func clear(_ mesh: LowPolyMesh, _ color: SIMD3<Float>) -> ModelEntity {
        var m = UnlitMaterial(color: Palette.color(color))
        m.blending = .transparent(opacity: .init(floatLiteral: 1))
        m.faceCulling = .none
        let e = ModelEntity(mesh: resource(mesh), materials: [m])
        e.name = clearName
        e.components.set(OpacityComponent(opacity: 0))
        e.components.set(ModelSortGroupComponent(group: sortGroup, order: 0))
        return e
    }

    /// A flame standing in the xy plane, its foot at the origin: red round orange round yellow.
    static func flame(_ width: Float, _ height: Float) -> ModelEntity {
        func layer(_ k: Float, _ c: SIMD3<Float>, _ z: Float, outline: Float = 0) -> ModelEntity {
            flat(LowPolyMesh.extruded(LowPolyMesh.flame.map { [$0.x * width * k, $0.y * height * k + 0.01] }, depth: 0.02).translated([0, 0, z]), c, outline: outline)
        }
        let e = layer(1, FX.red, 0, outline: 0.022)
        e.addChild(layer(0.72, FX.orange, 0.03))
        e.addChild(layer(0.42, FX.yellow, 0.06))
        return e
    }

    /// `count` of a piece, sharing its mesh and materials.
    static func many(_ count: Int, _ e: ModelEntity) -> [ModelEntity] {
        [e] + (1..<max(count, 1)).map { _ in e.clone(recursive: true) }
    }

    /// What a see-through piece is called.
    static let clearName = "fxClear"
    private static let sortGroup = ModelSortGroup(depthPass: nil)

    private static func resource(_ mesh: LowPolyMesh) -> MeshResource { mesh.resource() }
}

/// The effects' colors: few, flat and bright.
enum FX {
    static let ink: SIMD3<Float> = [0.1, 0.07, 0.12]
    static let white: SIMD3<Float> = [1, 1, 1]
    static let cream: SIMD3<Float> = [1, 0.96, 0.84]
    static let yellow: SIMD3<Float> = [1, 0.86, 0.1]
    static let gold: SIMD3<Float> = [1, 0.74, 0.12]
    static let orange: SIMD3<Float> = [1, 0.5, 0.08]
    static let red: SIMD3<Float> = [0.96, 0.18, 0.14]
    static let pink: SIMD3<Float> = [1, 0.36, 0.68]
    static let purple: SIMD3<Float> = [0.62, 0.32, 0.96]
    static let blue: SIMD3<Float> = [0.2, 0.52, 1]
    static let sky: SIMD3<Float> = [0.5, 0.85, 1]
    static let cyan: SIMD3<Float> = [0.1, 0.9, 0.95]
    static let green: SIMD3<Float> = [0.25, 0.85, 0.3]
    static let steel: SIMD3<Float> = [0.72, 0.76, 0.82]
    static let brick: SIMD3<Float> = [0.78, 0.28, 0.18]
    static let brown: SIMD3<Float> = [0.48, 0.28, 0.14]
    static let hole: SIMD3<Float> = [0.2, 0.11, 0.09]
    static let dust: SIMD3<Float> = [0.93, 0.87, 0.76]
    static let party: [SIMD3<Float>] = [red, yellow, green, blue, pink, purple]
}

/// Curves from 0 to 1 as `u` goes from `a` to `b`.
enum Curve {
    static func line(_ u: Double, _ a: Double, _ b: Double) -> Float { Float(min(max((u - a) / (b - a), 0), 1)) }

    static func smooth(_ u: Double, _ a: Double, _ b: Double) -> Float {
        let t = line(u, a, b)
        return t * t * (3 - 2 * t)
    }

    /// Fast, then settling.
    static func out(_ u: Double, _ a: Double, _ b: Double) -> Float {
        let t = 1 - line(u, a, b)
        return 1 - t * t * t
    }

    /// Cartoon: past 1 and back.
    static func pop(_ u: Double, _ a: Double, _ b: Double) -> Float {
        let t = line(u, a, b)
        guard t > 0, t < 1 else { return t }
        let k: Float = 2.2, x = t - 1
        return 1 + (k + 1) * x * x * x + k * x * x
    }

    /// 1, and 0 again by the end: everything shrinks away.
    static func gone(_ u: Double, from: Double = 0.88) -> Float { 1 - smooth(u, from, 0.99) }
}

extension Entity {
    /// Shown at `p`, or hidden when it's too small to see.
    func put(_ p: SIMD3<Float>, scale: SIMD3<Float>, turn: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)) {
        guard min(abs(scale.x), abs(scale.y), abs(scale.z)) > 0.004 else { return hide() }
        transform = Transform(scale: scale, rotation: turn, translation: p)
        if !isEnabled { isEnabled = true }
    }

    func put(_ p: SIMD3<Float>, scale: Float = 1, turn: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)) {
        put(p, scale: SIMD3(repeating: scale), turn: turn)
    }

    /// A see-through piece's opacity.
    func fade(_ a: Float) {
        if components[OpacityComponent.self]?.opacity != a { components.set(OpacityComponent(opacity: a)) }
    }

    func hide() {
        if isEnabled { isEnabled = false }
    }
}

extension simd_quatf {
    static func turn(_ angle: Float, _ axis: SIMD3<Float> = [0, 1, 0]) -> simd_quatf { simd_quatf(angle: angle, axis: axis) }

    /// Takes +x to `d`.
    static func along(_ d: SIMD3<Float>) -> simd_quatf {
        let n = simd_normalize(d)
        return simd_dot(n, [1, 0, 0]) < -0.9999 ? simd_quatf(angle: .pi, axis: [0, 1, 0]) : simd_quatf(from: [1, 0, 0], to: n)
    }
}

/// Numbers that look random and are always the same, for where the pieces of an effect go.
struct Scatter {
    private var rng: SeededRNG

    init(_ seed: UInt64) { rng = SeededRNG(seed: seed &* 0x9E37_79B9 &+ 17) }

    mutating func unit() -> Float { rng.unit() }
    mutating func signed() -> Float { rng.float(in: -1...1) }
    mutating func pick(_ r: ClosedRange<Float>) -> Float { rng.float(in: r) }

    /// A direction, up and out.
    mutating func up(_ spread: Float = 1) -> SIMD3<Float> {
        let a = unit() * 2 * .pi
        return simd_normalize([cosf(a) * spread, 0.5 + unit(), sinf(a) * spread])
    }
}
