import CoreGraphics
import CoreText
import Foundation
import RealityKit
import simd

/// Physical scoreboards at the ends and far side of the arena. All three use the same
/// printed fascia and digit meshes. Only a score change touches their display entities.
@MainActor
final class ArenaScoreboard {
    let entity = Entity()
    private var boards: [Entity] = []
    private let digits: [MeshResource]
    private var numbers: [Entity] = []
    private var previous: [Int] = []

    init() {
        digits = (0...9).map(Self.digit)
        let face = Self.face()
        let trim = ToonMaterial.flat(Palette.cobalt)
        let metal = ToonMaterial.flat([0.12, 0.16, 0.49])
        let lamps = ToonMaterial.flat(Palette.paper)
        let fascia = ModelEntity(mesh: .generateBox(size: [7.2, 2.7, 0.22]), materials: [metal])
        let screen = ModelEntity(mesh: .generatePlane(width: 7, height: 2.48), materials: [face])
        screen.position.z = 0.12
        fascia.addChild(screen)
        var frame = LowPolyMesh(), lights = LowPolyMesh(), rails = LowPolyMesh()
        for side: Float in [-1, 1] {
            // Cantilevered light bars and lattice supports ground the board in the stands.
            let x = side * 3.05
            frame.append(.box([0.16, 5.6, 0.19], center: [x, -2.75, -0.18]))
            frame.append(.box([0.13, 5.6, 0.16], center: [x + side * 0.57, -2.75, -0.18]))
            for i in 0..<5 {
                let y = Float(-i)
                frame.append(.rod(from: [x, y, -0.18], to: [x + side * 0.57, y - 1, -0.18], radius: 0.048, sides: 4))
            }
            frame.append(.box([3.6, 0.23, 0.32], center: [side * 5.2, 0.7, 0]))
            rails.append(.box([3.65, 0.06, 0.06], center: [side * 5.2, 0.50, 0.17]))
            for i in 0..<6 {
                lights.append(.box([0.35, 0.16, 0.05], center: [side * (3.8 + Float(i) * 0.54), 0.7, 0.18]))
            }
        }
        fascia.addChild(ModelEntity(mesh: frame.resource(), materials: [metal]))
        fascia.addChild(ModelEntity(mesh: lights.resource(), materials: [lamps]))
        fascia.addChild(ModelEntity(mesh: rails.resource(), materials: [trim]))
        let sites: [(SIMD3<Float>, Float)] = [([0, 5.2, -18], 0), ([-22, 5.2, 0], .pi / 2), ([22, 5.2, 0], -.pi / 2)]
        for (pos, yaw) in sites {
            let board = fascia.clone(recursive: true)
            board.position = pos
            board.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])
            entity.addChild(board)
            boards.append(board)
        }
        set(home: 0, away: 0)
    }

    func set(home: Int, away: Int) {
        guard previous.first != home || previous.last != away else { return }
        previous = [home, away]
        for n in numbers { n.removeFromParent() }
        numbers.removeAll(keepingCapacity: true)
        for (team, score) in previous.enumerated() {
            let values = String(max(0, score)).compactMap(\.wholeNumberValue)
            let spacing = min(0.64, 2.35 / Float(values.count))
            let color: SIMD3<Float> = team == 0 ? Palette.pink : Palette.mint
            for (i, value) in values.enumerated() {
                let digit = ModelEntity(mesh: digits[value], materials: [ToonMaterial.flat(color)])
                let offset = (Float(i) - Float(values.count - 1) / 2) * spacing
                digit.position = [(team == 0 ? -1.66 : 1.66) + offset, -0.16, 0.15]
                digit.scale.x = spacing / 0.64
                for board in boards {
                    let copy = digit.clone(recursive: false)
                    board.addChild(copy)
                    numbers.append(copy)
                }
            }
        }
    }

    private static func digit(_ value: Int) -> MeshResource {
        // Clockwise from the top, with the middle bar last.
        let masks = [0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f]
        let bars: [(Float, Float, Bool)] = [(0, 0.46, true), (0.23, 0.23, false), (0.23, -0.23, false),
                                             (0, -0.46, true), (-0.23, -0.23, false), (-0.23, 0.23, false), (0, 0, true)]
        var mesh = LowPolyMesh()
        for (i, bar) in bars.enumerated() where masks[value] & (1 << i) != 0 {
            let (x, y, horizontal) = bar
            let size: SIMD3<Float> = horizontal ? [0.39, 0.076, 0.012] : [0.076, 0.38, 0.012]
            mesh.append(.box(size, center: [x, y, 0]))
        }
        return mesh.resource()
    }

    private static func face() -> UnlitMaterial {
        let w = 700, h = 248
        var material = ToonMaterial.flat(Palette.navy)
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return material }
        g.setFillColor(Palette.cgColor(Palette.navy))
        g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for x in stride(from: 3, to: w, by: 6) {
            for y in stride(from: 3, to: h, by: 6) {
                g.setFillColor(Palette.cgColor(Palette.cobalt))
                g.fill(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        func text(_ string: String, middle: CGFloat, baseline: CGFloat, size: CGFloat) {
            let font = CTFontCreateWithName("AvenirNextCondensed-HeavyItalic" as CFString, size, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): Palette.cgColor(Palette.paper)
            ]))
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            g.textPosition = CGPoint(x: middle - bounds.midX, y: baseline)
            CTLineDraw(line, g)
        }
        text("SPIKE JAM", middle: 350, baseline: 181, size: 58)
        text("HOME", middle: 184, baseline: 17, size: 25)
        text("AWAY", middle: 516, baseline: 17, size: 25)
        for i in 0..<2 {
            g.setFillColor(Palette.cgColor(i == 0 ? Palette.homeJersey : Palette.awayJersey))
            g.fill(CGRect(x: 14 + i * 350, y: 3, width: 322, height: 6))
            g.fill(CGRect(x: 14 + i * 528, y: 196, width: 144, height: 9))
        }
        if let image = g.makeImage(), let texture = try? TextureResource(image: image, options: .init(semantic: .color)) {
            material.color = .init(tint: .white, texture: .init(texture))
        }
        return material
    }
}
