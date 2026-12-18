import RealityKit
import simd

/// Four banks of bleachers. Spectators are baked into sections by color, so a wave
/// moves four transforms irrespective of the number of people in the stands.
@MainActor
enum ArenaCrowd {
    static func install(in arena: Entity) -> [Entity] {
        let shirts = Palette.Crowd.shirts
        let faces = Palette.Crowd.faces
        let ink = shirts.count + faces.count, sticks = ink + 1
        let colors = shirts + faces + [Palette.Crowd.ink, Palette.Crowd.sticks]
        var batches = Array(repeating: Array(repeating: LowPolyMesh(), count: colors.count), count: 4)
        var strips = LowPolyMesh(), wall = LowPolyMesh(), steel = LowPolyMesh(), lamps = LowPolyMesh()
        var flags = [LowPolyMesh(), LowPolyMesh()]
        let shirt = LowPolyMesh.sphere(radii: [0.25, 0.35, 0.23], center: [0, 0.23, 0], segments: 7, rings: 5)
        let head = LowPolyMesh.sphere(radii: [0.16, 0.19, 0.16], center: [0, 0.64, 0], segments: 6, rings: 4)
        let hair = LowPolyMesh.sphere(radii: [0.17, 0.16, 0.17], center: [0, 0.68, 0], segments: 6, rings: 3, yMin: 0.2)
        for bank in 0..<4 {
            let sideline = bank == 0 || bank == 3
            let side: Float = bank == 1 ? -1 : 1
            let along: SIMD3<Float> = sideline ? [1, 0, 0] : [0, 0, 1]
            let outward: SIMD3<Float> = sideline ? [0, 0, bank == 0 ? -1 : 1] : [side, 0, 0]
            let width: Float = sideline ? 36 : 18
            let front: Float = sideline ? 12.5 : 17
            let offset: Float = sideline ? 0 : -1.8
            let back = outward * (front + 6.8)
            let span: Float = sideline ? 48 : 32
            func girder(_ a: Float, _ y: Float, _ b: Float, _ h: Float) -> LowPolyMesh {
                .rod(from: back + along * a + [0, y, 0], to: back + along * b + [0, h, 0], radius: 0.082, sides: 4)
            }
            let wallSize: SIMD3<Float> = sideline ? [span, 3.3, 0.2] : [0.2, 3.3, span]
            // Leave the near wall open for the sideline camera.
            if bank != 3 { installWall() }
            func installWall() {
                wall.append(.box(wallSize, center: back + outward * 0.3 + [0, 1.65, 0]))
                steel.append(girder(span / 2, 2, span / 2, 9.2))
                for i in 0..<Int(span / 4) {
                    let a = Float(i) * 4 - span / 2
                    steel.append(girder(a, 2, a, 9.2))
                    steel.append(girder(a, 7.9, a + 4, 7.9))
                    steel.append(girder(a, 9.2, a + 4, 9.2))
                    steel.append(girder(a, 7.9, a + 2, 9.2))
                    steel.append(girder(a + 2, 9.2, a + 4, 7.9))
                    // Hang pennants from the lighting truss, clear of the scoreboard.
                    if abs(a + 2) > 6 {
                        let top = back + along * (a + 2) + [0, 7.9, 0]
                        let left = top - along * 0.90, right = top + along * 0.90
                        let drop: SIMD3<Float> = [0, 1.8, 0]
                        // A white chevron repeats the angled stripes on the court surround.
                        let edge = drop * 0.65 + outward * 0.015
                        let middle = top - edge - [0, 0.52, 0]
                        let band: SIMD3<Float> = [0, 0.22, 0]
                        lamps.quad(left - edge, middle, middle - band, left - edge - band)
                        lamps.quad(middle, right - edge, right - edge - band, middle - band)
                        flags[i % 2].quad(left, right, right - drop, left - drop)
                        flags[i % 2].triangle(left - drop, right - drop, top - [0, 2.5, 0])
                    }
                    for j in 0..<3 {
                        let pos = back + along * (a + 1.25 + 0.48 * Float(j)) - outward * 0.19 + [0, 7.85, 0]
                        lamps.append(.box(bank == 0 ? [0.31, 0.13, 0.12] : [0.12, 0.13, 0.31], center: pos))
                    }
                }
            }
            for row in 0..<3 {
                let level = Float(row) * 0.9 + 0.9
                let center = outward * (front + Float(row) * 1.6) + along * offset
                for seat in 0..<Int(width / 0.78) {
                    let seed = seat * 31 + row * 47 + bank * 13
                    if seed % 11 == 0 { continue }
                    let group = (seat / 4 + bank + row) % batches.count
                    let x = Float(seat) * 0.78 - width / 2 + (row.isMultiple(of: 2) ? 0.4 : 0.65)
                    let pos = center + along * x + SIMD3<Float>(0, level + Float(seed % 3) * 0.04, 0)
                    let skin = shirts.count + (seed / 3) % faces.count
                    let cloth = (seed / 3 + row) % shirts.count
                    batches[group][cloth].append(shirt.translated(pos))
                    // Seated thighs project over each tier. Arms rest on knees or rise above the crowd.
                    for hand: Float in [-1, 1] {
                        let thigh = pos + along * (hand * 0.115)
                        let knee = thigh - outward * 0.31
                        batches[group][ink].append(.rod(from: thigh, to: knee, radius: 0.098, sides: 5))
                        batches[group][ink].append(.rod(from: knee, to: knee + [0, -0.22, 0], radius: 0.075, sides: 5))
                        if hand < 0 || seed % 4 != 0 {
                            let shoulder = pos + along * (hand * 0.16) + [0, 0.42, 0]
                            let elbow = shoulder + along * (hand * 0.13) + [0, -0.20, 0]
                            let wrist = elbow - outward * 0.17 + [0, seed % 3 == 0 ? 0.18 : -0.13, 0]
                            batches[group][cloth].append(.rod(from: shoulder, to: elbow, radius: 0.085, sides: 5))
                            batches[group][skin].append(.rod(from: elbow, to: wrist, radius: 0.058, sides: 5))
                        }
                    }
                    batches[group][skin].append(head.translated(pos))
                    batches[group][ink].append(hair.translated(pos))
                    if seed % 4 == 0 {
                        let shoulder = pos + along * 0.17 + [0, 0.35, 0]
                        let fist = shoulder + along * 0.21 + [0, 0.37, 0]
                        batches[group][skin].append(.rod(from: shoulder, to: fist, radius: 0.055, sides: 5))
                        if seed.isMultiple(of: 8) {
                            batches[group][sticks].append(.rod(from: fist, to: fist + [0, 0.28, 0], radius: 0.045, sides: 4))
                        }
                    }
                }
            }
            for i in 0..<Int(width / 1.2) {
                let pos = outward * (front - 0.82) + along * (offset - width / 2 + (Float(i) + 0.5) * 1.2)
                let size: SIMD3<Float> = sideline ? [0.96, 0.06, 0.05] : [0.05, 0.06, 0.96]
                strips.append(.box(size, center: pos + [0, 0.72, 0]))
            }
        }
        arena.addChild(ModelEntity(mesh: strips.resource(), materials: [ToonMaterial.flat(Palette.Crowd.sticks)]))
        let fixtures: [(LowPolyMesh, SIMD3<Float>)] = [
            (wall, [0.23, 0.52, 0.96]), (steel, [0.15, 0.30, 0.66]),
            (lamps, Palette.paper), (flags[0], Palette.cobalt), (flags[1], Palette.pink),
        ]
        for (mesh, color) in fixtures {
            var material = ToonMaterial.flat(color)
            material.faceCulling = .none
            arena.addChild(ModelEntity(mesh: mesh.resource(), materials: [material]))
        }
        return batches.map { batch in
            let section = Entity()
            for (i, mesh) in batch.enumerated() where mesh.triangleCount > 0 {
                section.addChild(ModelEntity(mesh: mesh.resource(), materials: [ToonMaterial.flat(colors[i])]))
            }
            arena.addChild(section)
            return section
        }
    }

    /// Flat-bottomed cutouts beyond the lighting rigs. One static mesh for all camera angles.
    static func installSky(in arena: Entity) -> Entity {
        var clouds = LowPolyMesh()
        let lobes: [(Float, Float)] = [(-4.2, 2.3), (-0.6, 4.2), (4.1, 2.8)]
        for i in 0..<12 {
            let a = (Float(i) + 0.23) * .pi / 6
            let center = SIMD3<Float>(cos(a) * 44, 7 + Float(i * 7 % 5) * 1.9, sin(a) * 44)
            let across = SIMD3<Float>(-sin(a), 0, cos(a))
            let size: Float = 0.7 + Float(i % 3) * 0.18
            for (offset, radius) in lobes {
                clouds.append(.sphere(radii: [radius * 1.25, radius, radius] * size,
                                      center: center + across * offset * size, segments: 12, rings: 6, yMin: 0))
            }
            clouds.append(.sphere(radii: [9, 0.4, 9] * size, center: center, segments: 16, rings: 4))
        }
        let sky = ModelEntity(mesh: clouds.resource(), materials: [ToonMaterial.flat([0.92, 0.99, 1])])
        arena.addChild(sky)
        return sky
    }
}
