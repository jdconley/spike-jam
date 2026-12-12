import RealityKit
import simd

/// Three curved seams between the poles, each with a branch that cuts across its panel.
/// Ink and paper share vertices along every seam so the pattern holds through a slam.
@MainActor
public enum MatchBall {
    static func panels(radius: Float) -> (mesh: LowPolyMesh, materials: [UInt32]) {
        var mesh = LowPolyMesh()
        var materials: [UInt32] = []
        let rows = 25, columns = 19
        for panel in 0..<3 {
            func vertex(_ row: Int, _ column: Int) -> SIMD3<Float> {
                if row == 0 { return [0, 0, radius] }
                if row == rows { return [0, 0, -radius] }
                let v = Float(column) / Float(columns)
                // Row 12 sweeps from the upper third of one seam to the lower third of the next.
                let split = 0.29 + v * 0.42
                let lat = row <= 12 ? split * Float(row) / 12 : split + (1 - split) * Float(row - 12) / 13
                let theta = lat * Float.pi
                let phi = (Float(panel) + v) * (2 * Float.pi / 3) + 0.95 * cosf(theta)
                return SIMD3(sinf(theta) * cosf(phi), sinf(theta) * sinf(phi), cosf(theta)) * radius
            }
            for row in 0..<rows {
                for column in 0..<columns {
                    let a = vertex(row, column), b = vertex(row + 1, column)
                    let c = vertex(row + 1, column + 1), d = vertex(row, column + 1)
                    let seam = column == 0 || row == 12
                    let shadow = (a + b + c + d).y < -2.6 * radius
                    let ink: UInt32 = seam ? 0 : shadow ? 1 : 2
                    if row == 0 {
                        mesh.triangle(a, b, c)
                    } else if row == rows - 1 {
                        mesh.triangle(a, b, d)
                    } else {
                        mesh.quad(a, b, c, d)
                        materials.append(ink)
                    }
                    materials.append(ink)
                }
            }
        }
        return (mesh, materials)
    }

    public static func make(radius: Float, style: ArtStyle) -> ModelEntity {
        let (mesh, faces) = panels(radius: radius)
        let descriptor = mesh.descriptor(name: "matchBall", faceMaterials: faces)
        guard let resource = try? MeshResource.generate(from: [descriptor]) else {
            return ToonModel.make(mesh, color: Palette.paper, outlineWidth: 0.008, style: style, name: "ball")
        }
        let colors = [Palette.navy, SIMD3<Float>(0.72, 0.96, 1), Palette.paper]
        let ball = ModelEntity(mesh: resource, materials: colors.map { ToonMaterial.flat($0) })
        ball.addChild(ModelEntity(mesh: .generateSphere(radius: radius + 0.012), materials: [ToonMaterial.outline(style: style)]))
        ball.name = "ball"
        return ball
    }
}
