import Foundation
import RealityKit
import simd

/// Shapes for the big plays' effects: thick, flat-colored, simple.
extension LowPolyMesh {
    /// A flat outline in the xy plane given a thickness along z, centered on z = 0. `outline` is any simple
    /// polygon, either way round.
    public static func extruded(_ outline: [SIMD2<Float>], depth: Float) -> LowPolyMesh {
        var points = outline
        if area(points) < 0 { points.reverse() }
        var m = LowPolyMesh()
        let h = depth / 2
        func at(_ p: SIMD2<Float>, _ z: Float) -> SIMD3<Float> { [p.x, p.y, z] }
        for (a, b, c) in triangles(points) {
            m.triangle(at(a, h), at(b, h), at(c, h))
            m.triangle(at(c, -h), at(b, -h), at(a, -h))
        }
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            m.quad(at(a, -h), at(b, -h), at(b, h), at(a, h))
        }
        return m
    }

    /// The same lying on the floor: the outline's x and y are the floor's x and −z, up is +y, its bottom on
    /// y = 0.
    public static func slab(_ outline: [SIMD2<Float>], depth: Float) -> LowPolyMesh {
        extruded(outline, depth: depth)
            .transformed(simd_float4x4(simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])))
            .translated([0, depth / 2, 0])
    }

    /// A flat ring on the floor, `height` thick, its bottom on y = 0.
    public static func annulus(inner: Float, outer: Float, height: Float, sides: Int = 40) -> LowPolyMesh {
        var m = LowPolyMesh()
        func p(_ r: Float, _ y: Float, _ i: Int) -> SIMD3<Float> {
            let a = Float(i) / Float(sides) * 2 * .pi
            return [sinf(a) * r, y, cosf(a) * r]
        }
        for i in 0..<sides {
            let j = i + 1
            m.quad(p(inner, height, i), p(outer, height, i), p(outer, height, j), p(inner, height, j))
            m.quad(p(outer, 0, i), p(inner, 0, i), p(inner, 0, j), p(outer, 0, j))
            m.quad(p(outer, 0, i), p(outer, 0, j), p(outer, height, j), p(outer, height, i))
            m.quad(p(inner, 0, j), p(inner, 0, i), p(inner, height, i), p(inner, height, j))
        }
        return m
    }

    /// A flat ring on the floor with no thickness, for see-through ones (drawn on both its sides).
    public static func hoop(inner: Float, outer: Float, sides: Int = 48) -> LowPolyMesh {
        var m = LowPolyMesh()
        func p(_ r: Float, _ i: Int) -> SIMD3<Float> {
            let a = Float(i) / Float(sides) * 2 * .pi
            return [sinf(a) * r, 0, cosf(a) * r]
        }
        for i in 0..<sides { m.quad(p(inner, i), p(outer, i), p(outer, i + 1), p(inner, i + 1)) }
        return m
    }

    /// A flat disc on the floor with no thickness.
    public static func disc(radius: Float, sides: Int = 40) -> LowPolyMesh {
        var m = LowPolyMesh()
        func p(_ i: Int) -> SIMD3<Float> {
            let a = Float(i) / Float(sides) * 2 * .pi
            return [sinf(a) * radius, 0, cosf(a) * radius]
        }
        for i in 0..<sides { m.triangle([0, 0, 0], p(i), p(i + 1)) }
        return m
    }

    /// A ring of round section in the xz plane: a halo.
    public static func torus(radius: Float, tube: Float, sides: Int = 24, tubeSides: Int = 8) -> LowPolyMesh {
        var m = LowPolyMesh()
        func p(_ i: Int, _ k: Int) -> SIMD3<Float> {
            let a = Float(i) / Float(sides) * 2 * .pi, b = Float(k) / Float(tubeSides) * 2 * .pi
            let r = radius + tube * cosf(b)
            return [sinf(a) * r, tube * sinf(b), cosf(a) * r]
        }
        for i in 0..<sides {
            for k in 0..<tubeSides {
                m.quad(p(i, k), p(i + 1, k), p(i + 1, k + 1), p(i, k + 1))
            }
        }
        return m
    }

    /// A cone from y = 0 to its tip at `height`.
    public static func cone(radius: Float, height: Float, sides: Int = 8) -> LowPolyMesh {
        frustum(y0: 0, y1: height, r0: radius, r1: radius * 0.02, sides: sides)
    }

    /// A drop: round at the bottom, its tip up at `height`. The bottom is on y = 0.
    public static func drop(radius: Float, height: Float, sides: Int = 10) -> LowPolyMesh {
        var m = LowPolyMesh.sphere(radii: SIMD3(repeating: radius), center: [0, radius, 0], segments: sides, rings: 6)
        m.append(frustum(y0: radius * 1.25, y1: height, r0: radius * 0.95, r1: radius * 0.04, sides: sides))
        return m
    }

    // MARK: Outlines

    /// A star of `points` tips.
    public static func star(points: Int, inner: Float, outer: Float) -> [SIMD2<Float>] {
        (0..<points * 2).map { i in
            let a = Float(i) * .pi / Float(points), r = i % 2 == 0 ? outer : inner
            return [sinf(a) * r, cosf(a) * r]
        }
    }

    /// A comic burst: a star whose tips and dents wander a little, the same every time for a `seed`.
    public static func burst(points: Int, inner: Float, outer: Float, seed: UInt64) -> [SIMD2<Float>] {
        var state = seed &+ 0x9E37_79B9_7F4A_7C15
        func next() -> Float {
            state = state &* 0x5851_F42D_4C95_7F2D &+ 0x1405_7B7E_F767_814F
            return Float(state >> 40) / Float(1 << 24)
        }
        return (0..<points * 2).map { i in
            let a = (Float(i) + (next() - 0.5) * 0.35) * .pi / Float(points)
            let r = (i % 2 == 0 ? outer : inner) * (0.86 + 0.28 * next())
            return [sinf(a) * r, cosf(a) * r]
        }
    }

    /// A lightning bolt from its point at the origin up to y = 1.
    public static let bolt: [SIMD2<Float>] = [
        [0, 0], [0.17, 0.4], [0.06, 0.4], [0.2, 0.7], [0.08, 0.7], [0.22, 1], [-0.08, 1], [-0.14, 0.6], [-0.02, 0.6],
        [-0.1, 0.32], [-0.01, 0.32],
    ]

    /// A flame from its foot at the origin up to its tip at y = 1.
    public static let flame: [SIMD2<Float>] = [
        [0, 0], [0.2, 0.03], [0.33, 0.14], [0.36, 0.28], [0.3, 0.44], [0.24, 0.58], [0.27, 0.72], [0.14, 0.6], [0.12, 0.72], [0.05, 1],
        [-0.06, 0.8], [-0.08, 0.64], [-0.2, 0.72], [-0.18, 0.58], [-0.28, 0.46], [-0.36, 0.3], [-0.33, 0.14], [-0.2, 0.03],
    ]

    /// A feather, 1 long, its quill at the bottom.
    public static let feather: [SIMD2<Float>] = [
        [-0.015, -0.5], [0.015, -0.5], [0.02, -0.28], [0.13, -0.16], [0.17, 0.04], [0.13, 0.08], [0.16, 0.14], [0.12, 0.34],
        [0.02, 0.5], [-0.08, 0.36], [-0.13, 0.16], [-0.1, 0.1], [-0.14, 0.04], [-0.11, -0.16], [-0.02, -0.28],
    ]

    /// A jagged crack from the origin along +x to x = 1.
    public static let crack: [SIMD2<Float>] = [
        [0, -0.06], [0.22, -0.11], [0.35, -0.02], [0.6, -0.1], [0.72, 0], [1, -0.03], [0.74, 0.06], [0.58, -0.02], [0.38, 0.09],
        [0.2, 0.0], [0, 0.07],
    ]

    /// A crystal, its points up and down at ±`height`.
    public static func gem(radius: Float, height: Float, sides: Int = 6) -> LowPolyMesh {
        var m = frustum(y0: height * 0.25, y1: height, r0: radius, r1: radius * 0.45, sides: sides)
        m.append(frustum(y0: -height, y1: height * 0.25, r0: radius * 0.03, r1: radius, sides: sides))
        return m
    }

    /// The other hand's: left and right swapped.
    public func mirrored() -> LowPolyMesh {
        var m = self
        m.positions = positions.map { $0 * [-1, 1, 1] }
        m.normals = normals.map { $0 * [-1, 1, 1] }
        for i in stride(from: 0, to: indices.count, by: 3) { m.indices.swapAt(i, i + 1) }
        return m
    }

    /// It as RealityKit draws it.
    @MainActor
    public func resource() -> MeshResource {
        (try? MeshResource.generate(from: [descriptor()])) ?? .generateBox(size: 0.01)
    }

    // MARK: Triangles

    static func area(_ p: [SIMD2<Float>]) -> Float {
        var a: Float = 0
        for i in p.indices {
            let q = p[(i + 1) % p.count]
            a += p[i].x * q.y - q.x * p[i].y
        }
        return a / 2
    }

    /// `outline` (counter-clockwise) cut into triangles by clipping ears.
    static func triangles(_ outline: [SIMD2<Float>]) -> [(SIMD2<Float>, SIMD2<Float>, SIMD2<Float>)] {
        var p = outline
        var out: [(SIMD2<Float>, SIMD2<Float>, SIMD2<Float>)] = []
        func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        while p.count > 3 {
            let ear = p.indices.first { i in
                let a = p[(i + p.count - 1) % p.count], b = p[i], c = p[(i + 1) % p.count]
                guard cross(a, b, c) > 1e-9 else { return false }
                return !p.contains { q in
                    q != a && q != b && q != c && cross(a, b, q) >= 0 && cross(b, c, q) >= 0 && cross(c, a, q) >= 0
                }
            }
            // Nothing left but slivers.
            guard let i = ear else { break }
            out.append((p[(i + p.count - 1) % p.count], p[i], p[(i + 1) % p.count]))
            p.remove(at: i)
        }
        if p.count == 3 { out.append((p[0], p[1], p[2])) }
        return out
    }
}
