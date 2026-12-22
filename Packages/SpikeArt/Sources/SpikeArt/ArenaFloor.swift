import Foundation
import CoreGraphics
import CoreText
import RealityKit

/// The printed surround and two-tone court share one opaque surface. Regulation lines remain
/// geometry so they stay crisp at the long end of the court.
@MainActor
enum ArenaFloor {
    /// `length` and `width` are the court's, as its lines are drawn.
    static func make(style: ArtStyle, length: Float, width: Float) -> ModelEntity? {
        let hl = CGFloat(length / 2), hw = CGFloat(width / 2)
        let ppm = 80
        let w = 26 * ppm, h = 15 * ppm
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        g.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        g.scaleBy(x: CGFloat(ppm), y: CGFloat(ppm))
        func paint(_ c: SIMD3<Float>, _ a: Float = 1) { g.setFillColor(Palette.cgColor(c, alpha: a)) }
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            g.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        func polygon(_ points: [CGPoint]) {
            g.addLines(between: points)
            g.closePath()
            g.fillPath()
        }
        let paper = Palette.paper
        let mint = Palette.mint
        paint(style.freeZoneColor)
        rect(-13, -7.5, 26, 15)
        for end in 0..<2 {
            // The cover ribbon sweeps through each service zone, clear of the boundary.
            let accent = end == 0 ? Palette.mint : Palette.pink
            g.saveGState()
            g.clip(to: CGRect(x: hl + 0.05, y: -7.5, width: 13 - hl - 0.05, height: 15))
            paint(Palette.cobalt, 0.74)
            g.move(to: CGPoint(x: 13, y: -7.5))
            g.addQuadCurve(to: CGPoint(x: 9.1, y: 7.5), control: CGPoint(x: 9, y: -4))
            g.addLine(to: CGPoint(x: 13, y: 7.5))
            g.fillPath()
            paint(accent, 0.91)
            g.move(to: CGPoint(x: 13, y: -6.4))
            g.addQuadCurve(to: CGPoint(x: 9.6, y: 7.5), control: CGPoint(x: 9.6, y: -2))
            g.addQuadCurve(to: CGPoint(x: 13, y: -4.6), control: CGPoint(x: 10.2, y: -1.2))
            g.fillPath()
            for i in 0..<3 {
                let y = CGFloat(i) * 0.5 - 3
                paint(paper, 0.88)
                polygon([CGPoint(x: 11.8, y: y), CGPoint(x: 13, y: y - 0.9),
                         CGPoint(x: 13, y: y - 0.7), CGPoint(x: 11.8, y: y + 0.2)])
            }
            g.restoreGState()
            paint(accent, 0.91)
            rect(-13, 7.37, 26, 0.06)
            let font = CTFontCreateWithName("AvenirNextCondensed-HeavyItalic" as CFString, 1.02, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "SPIKE JAM", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): Palette.cgColor(paper, alpha: 0.78)
            ]))
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            g.textPosition = CGPoint(x: -bounds.midX, y: 5.5)
            CTLineDraw(line, g)
            for side in [-1, 1] {
                for i in 0..<4 {
                    let x = CGFloat(side) * (3.2 + CGFloat(i) * 0.42)
                    paint(i == 0 ? paper : accent, 0.77 - Float(i) * 0.13)
                    polygon([CGPoint(x: x, y: 5.5), CGPoint(x: x + 0.18, y: 5.5),
                             CGPoint(x: x + 0.54, y: 6.2), CGPoint(x: x + 0.36, y: 6.2)])
                }
            }
            g.rotate(by: .pi)
        }

        g.saveGState()
        g.clip(to: CGRect(x: -hl, y: -hw, width: 2 * hl, height: 2 * hw))
        paint(style.courtColor)
        rect(-hl, -hw, 2 * hl, 2 * hw)
        // The crossing arcs sit below the value of every gameplay signal.
        for _ in 0..<2 {
            paint(style.freeZoneColor, 0.16)
            g.move(to: CGPoint(x: -9, y: -4.5))
            g.addLine(to: CGPoint(x: -9, y: 4.5))
            g.addLine(to: CGPoint(x: 4, y: 4.5))
            g.addQuadCurve(to: CGPoint(x: -9, y: -4.5), control: CGPoint(x: -6, y: 2.6))
            g.fillPath()
            paint(mint, 0.22)
            g.move(to: CGPoint(x: -9, y: -3.3))
            g.addQuadCurve(to: CGPoint(x: 0, y: 4.5), control: CGPoint(x: -6.5, y: 2.5))
            g.addQuadCurve(to: CGPoint(x: -9, y: -2.2), control: CGPoint(x: -6.8, y: 2.8))
            g.fillPath()
            g.rotate(by: .pi)
        }
        paint(paper, 0.075)
        rect(-3, -hw, 6, 2 * hw)
        // Three swept seams echo the white ball on the cover and launcher icon.
        g.setStrokeColor(Palette.cgColor(paper, alpha: 0.16))
        g.setLineWidth(0.075)
        g.strokeEllipse(in: CGRect(x: -1.64, y: -1.64, width: 3.28, height: 3.28))
        for _ in 0..<3 {
            g.move(to: .zero)
            g.addCurve(to: CGPoint(x: 1.64, y: 0), control1: CGPoint(x: 0.48, y: 0.79),
                       control2: CGPoint(x: 1.30, y: 0.57))
            g.move(to: CGPoint(x: 0.24, y: 0.27))
            g.addQuadCurve(to: CGPoint(x: 0.95, y: 1.33), control: CGPoint(x: 0.11, y: 1.07))
            g.strokePath()
            g.rotate(by: 2 * .pi / 3)
        }
        g.restoreGState()

        guard let image = g.makeImage(), let texture = try? TextureResource(image: image, options: .init(semantic: .color)) else { return nil }
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: .white, texture: .init(texture))
        return ModelEntity(mesh: .generatePlane(width: 26, depth: 15), materials: [material])
    }
}
