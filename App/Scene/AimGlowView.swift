import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore
import UIKit

/// Draws `GlowState` on the floor: unlit, translucent planes a few millimetres above the court,
/// depth-tested so the players stand on them (aim-glow plan). It reads as the court lighting up,
/// never as a sticker on the screen. Each piece fades with an `OpacityComponent` and is switched
/// off when it has nothing to show.
@MainActor
final class AimGlowView {
    let root = Entity()

    /// A warm light on the orange court, and the tip strip a paler one.
    static let warm = UIColor(red: 1, green: 0.93, blue: 0.7, alpha: 1)
    static let tipTint = UIColor(white: 1, alpha: 1)

    private let court: ModelEntity
    private let tip: ModelEntity
    private let tipLabel: ModelEntity
    private let spot: ModelEntity
    private var lanes: [ModelEntity] = []
    private var discs: [ModelEntity] = []
    private var spotAt: SIMD3<Float>?

    /// Heights over the floor: over the lines (3 mm) and the ball's shadow, under any foot.
    private static let courtY: Float = 0.008
    private static let tipY: Float = 0.010
    private static let labelY: Float = 0.012
    private static let laneY: Float = 0.009
    private static let discY: Float = 0.011
    private static let spotY: Float = 0.013

    static let laneWidth: Float = 0.8
    static let discDiameter: Float = 1.8
    static let spotDiameter: Float = 3

    init() {
        root.name = "AimGlow"
        let edge = Self.texture(.court)
        let soft = Self.texture(.strip)
        let round = Self.texture(.disc)
        court = Self.plane("courtGlow", tint: Self.warm, texture: edge, order: 0)
        court.scale = [Court.halfLength, 1, Court.halfWidth * 2]
        tip = Self.plane("tipStrip", tint: Self.tipTint, texture: soft, order: 1)
        tip.scale = [AimGlow.tipDepth, 1, Court.halfWidth * 2]
        tipLabel = Self.plane("tipLabel", tint: Self.tipTint, texture: Self.label("TIP"), order: 3)
        tipLabel.scale = [1.3, 1, 0.65]
        spot = Self.plane("aimSpot", tint: Self.warm, texture: round, order: 4)
        spot.scale = [Self.spotDiameter, 1, Self.spotDiameter]
        for _ in 0..<6 {
            let lane = Self.plane("setLane", tint: Self.warm, texture: Self.texture(.lane), order: 1)
            lanes.append(lane)
            let disc = Self.plane("hitterDisc", tint: Self.warm, texture: round, order: 2)
            disc.scale = [Self.discDiameter, 1, Self.discDiameter]
            discs.append(disc)
        }
        for e in [court, tip, tipLabel, spot] + lanes + discs { root.addChild(e) }
    }

    /// Draws `g` at match time `time`, the TIP label turned to read from `camera`.
    func update(_ g: GlowState, time: Double, camera: SIMD3<Float>) {
        if let c = g.court {
            let center = LocalFrame.toWorld(LocalSpot(d: Court.halfLength / 2, l: 0), team: c.side)
            court.position = [center.x, Self.courtY, center.z]
            show(court, AimGlow.courtAlpha(level: c.level, time: time))
            if c.tip {
                let mid = LocalFrame.toWorld(LocalSpot(d: AimGlow.tipDepth / 2, l: 0), team: c.side)
                tip.position = [mid.x, Self.tipY, mid.z]
                show(tip, AimGlow.tipOpacity * c.level)
                let at = LocalFrame.toWorld(LocalSpot(d: AimGlow.tipDepth / 2, l: 0), team: c.side)
                let p = SIMD3<Float>(at.x, Self.labelY, at.z)
                tipLabel.position = p
                tipLabel.orientation = Self.reading(from: camera, at: p)
                show(tipLabel, 0.3 * c.level)
            } else {
                hide(tip)
                hide(tipLabel)
            }
            if let s = c.spot {
                // Eased toward the finger, so it glides rather than jumps.
                let want = SIMD3<Float>(s.x, Self.spotY, s.z)
                let p = spotAt.map { $0 + (want - $0) * 0.5 } ?? want
                spotAt = p
                spot.position = p
                show(spot, AimGlow.spotOpacity)
            } else {
                spotAt = nil
                hide(spot)
            }
        } else {
            spotAt = nil
            for e in [court, tip, tipLabel, spot] { hide(e) }
        }

        for i in 0..<lanes.count {
            guard i < g.lanes.count else {
                hide(lanes[i])
                hide(discs[i])
                continue
            }
            let l = g.lanes[i]
            let a = SIMD3<Float>(l.from.x, Self.laneY, l.from.z), b = SIMD3<Float>(l.to.x, Self.laneY, l.to.z)
            let d = b - a
            let length = simd_length(d)
            if length > 0.5 {
                lanes[i].position = (a + b) / 2
                lanes[i].orientation = simd_quatf(angle: atan2(d.x, d.z), axis: [0, 1, 0])
                lanes[i].scale = [Self.laneWidth * (l.lit ? 1.4 : 1), 1, length]
                show(lanes[i], min(AimGlow.laneOpacity * l.level, 0.25))
            } else {
                // A dump: the setter's own disc, no lane.
                hide(lanes[i])
            }
            discs[i].position = [l.to.x, Self.discY, l.to.z]
            show(discs[i], min(AimGlow.discOpacity * l.level, 0.3))
        }
    }

    func reset() {
        spotAt = nil
        for e in root.children { e.isEnabled = false }
    }

    private func show(_ e: Entity, _ opacity: Float) {
        guard opacity > 0.002 else { return hide(e) }
        if !e.isEnabled { e.isEnabled = true }
        if e.components[OpacityComponent.self]?.opacity != opacity { e.components.set(OpacityComponent(opacity: opacity)) }
    }

    private func hide(_ e: Entity) {
        if e.isEnabled { e.isEnabled = false }
    }

    /// Turns a floor label so its top points away from the camera: it reads from where you are.
    static func reading(from camera: SIMD3<Float>, at p: SIMD3<Float>) -> simd_quatf {
        let away = SIMD2<Float>(p.x - camera.x, p.z - camera.z)
        guard simd_length(away) > 0.01 else { return simd_quatf(angle: 0, axis: [0, 1, 0]) }
        // The plane's -z is the texture's top.
        return simd_quatf(angle: atan2(-away.x, -away.y), axis: [0, 1, 0])
    }

    // MARK: Pieces

    /// A 1×1 m floor plane (x across, z along), tinted, its texture's alpha the shape.
    private static func plane(_ name: String, tint: UIColor, texture: TextureResource?, order: Int32) -> ModelEntity {
        var m = UnlitMaterial()
        if let texture {
            m.color = .init(tint: tint, texture: .init(texture))
        } else {
            m.color = .init(tint: tint)
        }
        m.blending = .transparent(opacity: .init(floatLiteral: 1))
        let e = ModelEntity(mesh: .generatePlane(width: 1, depth: 1), materials: [m])
        e.name = name
        e.isEnabled = false
        e.components.set(ModelSortGroupComponent(group: sortGroup, order: order))
        e.components.set(OpacityComponent(opacity: 0))
        return e
    }

    private static let sortGroup = ModelSortGroup(depthPass: nil)

    enum Shape { case court, strip, lane, disc }

    /// White, with the shape in the alpha:
    /// - court: an even light that brightens toward the lines, as if they glowed;
    /// - strip: even, soft at its edges;
    /// - lane: a full core, soft at its edges and ends;
    /// - disc: full in the middle, falling off softly to its rim.
    private static func texture(_ shape: Shape) -> TextureResource? {
        let w = 128, h = 128
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for y in 0..<h {
            for x in 0..<w {
                // u across (plane x), v along (plane z), 0...1.
                let u = (Float(x) + 0.5) / Float(w), v = (Float(y) + 0.5) / Float(h)
                let a: Float
                switch shape {
                case .court:
                    let edge = min(min(u, 1 - u), min(v, 1 - v))
                    a = 0.85 + 0.15 * max(0, 1 - edge / 0.08)
                case .strip:
                    a = smooth(min(u, 1 - u) / 0.12) * smooth(min(v, 1 - v) / 0.02)
                case .lane:
                    a = smooth((1 - abs(u - 0.5) * 2) / 0.5) * smooth(min(v, 1 - v) / 0.1)
                case .disc:
                    let r = min(1, hypot(u - 0.5, v - 0.5) * 2)
                    a = smooth((1 - r) / 0.7)
                }
                let byte = UInt8(max(0, min(1, a)) * 255)
                let i = (y * w + x) * 4
                data[i] = byte
                data[i + 1] = byte
                data[i + 2] = byte
                data[i + 3] = byte
            }
        }
        guard let image = ctx.makeImage() else { return nil }
        return try? TextureResource(image: image, options: .init(semantic: .color))
    }

    private static func smooth(_ x: Float) -> Float {
        let t = max(0, min(1, x))
        return t * t * (3 - 2 * t)
    }

    /// Floor lettering: white text, its alpha the letters.
    private static func label(_ text: String) -> TextureResource? {
        let size = CGSize(width: 256, height: 128)
        let renderer = UIGraphicsImageRenderer(size: size, format: {
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1
            f.opaque = false
            return f
        }())
        let image = renderer.image { _ in
            let font = UIFont.systemFont(ofSize: 96, weight: .black)
            let italic = UIFontDescriptor.SymbolicTraits.traitItalic
            let f = font.fontDescriptor.withSymbolicTraits([.traitBold, italic]).map { UIFont(descriptor: $0, size: 96) } ?? font
            let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: UIColor.white]
            let s = NSAttributedString(string: text, attributes: attrs)
            let m = s.size()
            s.draw(at: CGPoint(x: (size.width - m.width) / 2, y: (size.height - m.height) / 2))
        }
        guard let cg = image.cgImage else { return nil }
        return try? TextureResource(image: cg, options: .init(semantic: .color))
    }
}
