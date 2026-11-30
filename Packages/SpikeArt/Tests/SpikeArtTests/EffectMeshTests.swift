import RealityKit
import simd
import Testing
@testable import SpikeArt

/// The big plays' shapes, and what they do to a player's rig.
@MainActor @Suite struct EffectMeshTests {
    private var meshes: [(String, LowPolyMesh)] {
        [("star", .extruded(LowPolyMesh.star(points: 5, inner: 0.4, outer: 1), depth: 0.2)),
         ("burst", .slab(LowPolyMesh.burst(points: 12, inner: 0.7, outer: 1, seed: 4), depth: 0.05)),
         ("bolt", .extruded(LowPolyMesh.bolt, depth: 0.1)),
         ("feather", .extruded(LowPolyMesh.feather, depth: 0.04)),
         ("crack", .slab(LowPolyMesh.crack, depth: 0.02)),
         ("annulus", .annulus(inner: 0.8, outer: 1, height: 0.1)),
         ("torus", .torus(radius: 1, tube: 0.2)),
         ("cone", .cone(radius: 1, height: 2)),
         ("drop", .drop(radius: 0.3, height: 1)),
         ("gem", .gem(radius: 0.5, height: 1))]
    }

    @Test func shapesAreClosedAndFacingOut() {
        for (name, m) in meshes {
            #expect(m.triangleCount > 8, "\(name)")
            #expect(m.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, "\(name)")
            #expect(m.normals.allSatisfy { abs(simd_length($0) - 1) < 1e-3 }, "\(name)")
            // Signed volume by the triangles' own winding: positive is counter-clockwise from outside.
            var volume: Float = 0
            for i in stride(from: 0, to: m.indices.count, by: 3) {
                let a = m.positions[Int(m.indices[i])], b = m.positions[Int(m.indices[i + 1])], c = m.positions[Int(m.indices[i + 2])]
                volume += simd_dot(a, simd_cross(b, c)) / 6
            }
            #expect(volume > 1e-4, "\(name) \(volume)")
            #expect((try? MeshResource.generate(from: [m.descriptor()])) != nil, "\(name)")
        }
    }

    /// Cutting an outline into triangles covers it exactly, dents and all, either way round.
    @Test func outlinesAreCovered() {
        for outline in [LowPolyMesh.bolt, LowPolyMesh.feather, LowPolyMesh.crack, LowPolyMesh.star(points: 7, inner: 0.3, outer: 1),
                        LowPolyMesh.burst(points: 16, inner: 0.6, outer: 1, seed: 9)] {
            let ccw = LowPolyMesh.area(outline) > 0 ? outline : outline.reversed()
            let cut = LowPolyMesh.triangles(ccw)
            let sum = cut.reduce(Float(0)) { $0 + LowPolyMesh.area([$1.0, $1.1, $1.2]) }
            #expect(abs(sum - LowPolyMesh.area(ccw)) < 1e-3)
            #expect(LowPolyMesh.extruded(outline, depth: 1).positions == LowPolyMesh.extruded(outline.reversed(), depth: 1).positions
                        || LowPolyMesh.extruded(outline.reversed(), depth: 1).triangleCount == LowPolyMesh.extruded(outline, depth: 1).triangleCount)
        }
    }

    @Test func cartoonHandsAndJellyArms() {
        let rig = PlayerRig(look: .init(skinTone: 3, number: 7, team: .home), heightM: 1.9)
        rig.pose(.block, phase: 1)
        let hand = rig.handPosition(0), head = rig.headTop
        #expect(hand.y > head.y && abs(head.y - 1.9) < 0.15)
        rig.armWobble = 0.4
        #expect(simd_distance(rig.handPosition(0), hand) > 0.05)
        // It stays on through a new pose, and goes without a trace.
        rig.pose(.block, phase: 0.9)
        rig.pose(.block, phase: 1)
        rig.armWobble = 0
        #expect(simd_distance(rig.handPosition(0), hand) < 1e-4)
        let size = rig.entity.visualBounds(relativeTo: nil).extents
        rig.handScale = 4
        #expect(rig.entity.visualBounds(relativeTo: nil).extents.y > size.y + 0.1)
        rig.handScale = 1
        #expect(simd_distance(rig.entity.visualBounds(relativeTo: nil).extents, size) < 1e-4)
    }
}
