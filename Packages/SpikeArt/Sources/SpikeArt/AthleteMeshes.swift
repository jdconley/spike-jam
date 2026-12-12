import simd

extension LowPolyMesh {
    /// A continuous faceted contour around the biceps, calves or thigh. Measurements run
    /// down from the joint, with the muscle belly biased toward the front or back.
    static func muscle(length: Float, top: Float, belly: Float, end: Float, bulge: Float) -> LowPolyMesh {
        let profile: [(y: Float, r: Float, z: Float)] = [(0, top, 0), (0.30, belly, bulge),
                                                          (0.64, belly * 0.86, bulge * 0.6), (1, end, 0)]
        var mesh = LowPolyMesh()
        func vertex(_ level: (Float, Float, Float), _ i: Int) -> SIMD3<Float> {
            let a = Float(i) * .pi / 4 + .pi / 8
            return [sin(a) * level.1, -length * level.0, cos(a) * level.1 + level.2]
        }
        for i in 0..<8 {
            for (high, low) in zip(profile, profile.dropFirst()) {
                mesh.quad(vertex(low, i), vertex(low, i + 1), vertex(high, i + 1), vertex(high, i))
            }
            mesh.triangle(.zero, vertex(profile[0], i), vertex(profile[0], i + 1))
            mesh.triangle([0, -length, 0], vertex(profile[3], i + 1), vertex(profile[3], i))
        }
        return mesh
    }

    /// Clipped corners give the uniform a broad chest, sloping shoulders and a tapered waist.
    /// Split the atlas at the same heights as the garment so numbers cross seams continuously.
    static func jersey(width: Float, height: Float) -> LowPolyMesh {
        let levels: [(t: Float, x: Float, z: Float)] = [(0, 0.187, 0.119), (0.24, 0.175, 0.108),
                                                         (0.78, 0.242, 0.144), (0.92, 0.247, 0.128), (1, 0.155, 0.104)]
        func ring(_ level: (Float, Float, Float)) -> [SIMD3<Float>] {
            let (t, halfW, halfD) = level
            let x = halfW * width, z = halfD * width, y = t * height - 0.04
            return [[-0.79 * x, y, z], [0.79 * x, y, z], [x, y, 0.56 * z], [x, y, -0.56 * z],
                    [0.79 * x, y, -z], [-0.79 * x, y, -z], [-x, y, -0.56 * z], [-x, y, 0.56 * z]]
        }
        var mesh = LowPolyMesh()
        for (low, high) in zip(levels, levels.dropFirst()) {
            let a = ring(low), b = ring(high)
            for i in a.indices {
                let j = (i + 1) % a.count
                var uv = JerseyTexture.Region.jerseySolid
                if i == 0 || i == 4 {
                    let panel = i == 0 ? JerseyTexture.Region.front : JerseyTexture.Region.back
                    let span = panel.y1 - panel.y0
                    uv = UVRect(panel.x0, panel.y0 + span * (1 - high.t), panel.x1, panel.y0 + span * (1 - low.t))
                }
                mesh.quad(a[i], a[j], b[j], b[i], uv: uv)
            }
        }
        let top = ring(levels[levels.count - 1]), base = ring(levels[0])
        for i in top.indices {
            let j = (i + 1) % top.count
            mesh.triangle([0, top[i].y, 0], top[i], top[j], uv: JerseyTexture.Region.jerseySolid)
            mesh.triangle([0, base[i].y, 0], base[j], base[i], uv: JerseyTexture.Region.jerseySolid)
        }
        return mesh
    }

    /// An ankle collar, a sloped instep and a turned-up toe box.
    static var courtShoe: LowPolyMesh {
        let stations: [(z: Float, halfWidth: Float, top: Float)] = [(-0.088, 0.049, 0.044),
            (-0.028, 0.062, 0.064), (0.076, 0.070, -0.004), (0.17, 0.050, -0.034)]
        var mesh = LowPolyMesh()
        func section(_ s: (Float, Float, Float)) -> [SIMD3<Float>] {
            let (z, w, h) = s
            return [[-w, -0.065, z], [w, -0.065, z], [w * 0.85, h, z], [-w * 0.85, h, z]]
        }
        for (back, front) in zip(stations, stations.dropFirst()) {
            let a = section(back), b = section(front)
            for i in a.indices {
                let j = (i + 1) % a.count
                mesh.quad(a[i], a[j], b[j], b[i])
            }
        }
        let b = section(stations[0]), f = section(stations[3])
        mesh.quad(b[3], b[2], b[1], b[0])
        mesh.quad(f[0], f[1], f[2], f[3])
        return mesh
    }
}
