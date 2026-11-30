import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore
import UIKit

/// Draws `GlowState`: unlit, translucent planes a few millimetres above the court, depth-tested so
/// the players stand on them, and soft lights on the blockers' hands. It reads as the court
/// lighting up, never as a sticker on the screen. Each piece fades with an `OpacityComponent` and is
/// switched off when it has nothing to show.
@MainActor
final class AimGlowView {
    let root = Entity()

    /// A warm light on the orange court.
    static let warm = UIColor(red: 1, green: 0.95, blue: 0.78, alpha: 1)

    /// One for each direction, so a zone keeps its own.
    private var zones: [ModelEntity] = []
    private var hands: [ModelEntity] = []
    private var lanes: [ModelEntity] = []
    private var discs: [ModelEntity] = []

    /// Heights over the floor: over the lines (3 mm) and the ball's shadow, under any foot.
    private static let zoneY: Float = 0.008
    private static let litY: Float = 0.010
    private static let laneY: Float = 0.009
    private static let discY: Float = 0.011

    static let laneWidth: Float = 0.8
    static let discDiameter: Float = 1.8
    static let handsSize: Float = 1.2
    /// The zone texture's opacity inside its edge.
    private static let zoneFill: Float = 0.7
    /// The same for a hitter's spot.
    private static let discFill: Float = 0.7

    init() {
        root.name = "AimGlow"
        let round = Self.texture(.disc), spot = Self.texture(.spot)
        for _ in PadDirection.allCases {
            zones.append(Self.plane("aimZone", texture: Self.texture(.zone), order: 1))
        }
        for _ in 0..<3 {
            let light = Self.piece("hands", mesh: .generatePlane(width: 1, height: 1), texture: round, order: 5)
            light.scale = SIMD3(repeating: Self.handsSize)
            hands.append(light)
        }
        for _ in 0..<6 {
            lanes.append(Self.plane("setLane", texture: Self.texture(.lane), order: 2))
            let disc = Self.plane("hitterDisc", texture: spot, order: 3)
            disc.scale = [Self.discDiameter, 1, Self.discDiameter]
            discs.append(disc)
        }
        for e in zones + hands + lanes + discs { root.addChild(e) }
    }

    /// Draws `g`, the hands' lights turned to `camera`.
    func update(_ g: GlowState, camera: SIMD3<Float>) {
        for d in PadDirection.allCases {
            let e = zones[Int(d.rawValue)]
            guard let z = g.zones.first(where: { $0.direction == d }) else {
                hide(e)
                continue
            }
            e.position = [z.area.center.x, z.lit == .no ? Self.zoneY : Self.litY, z.area.center.z]
            e.scale = [z.area.depth, 1, z.area.across]
            show(e, z.alpha / Self.zoneFill)
        }
        for i in hands.indices {
            guard i < g.blockers.count else {
                hide(hands[i])
                continue
            }
            let b = g.blockers[i]
            let p = SIMD3<Float>(b.hands.x, b.hands.y, b.hands.z)
            // The plane faces +z, and `look` turns -z: away from the camera.
            hands[i].look(at: p * 2 - camera, from: p, relativeTo: root)
            hands[i].scale = SIMD3(repeating: Self.handsSize)
            show(hands[i], b.alpha * Self.handsBoost)
        }
        for i in lanes.indices {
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
                lanes[i].scale = [Self.laneWidth * (l.lit == .no ? 1 : 1.4), 1, length]
                show(lanes[i], min(AimGlow.laneOpacity * l.level, AimGlow.pushedAlpha))
            } else {
                // A read: the disc alone.
                hide(lanes[i])
            }
            discs[i].position = [l.to.x, Self.discY, l.to.z]
            show(discs[i], min(AimGlow.discOpacity * l.level, AimGlow.flashAlpha) / Self.discFill)
        }
    }

    /// A light on small hands in the air needs more than one on the floor.
    private static let handsBoost: Float = 2

    func reset() {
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

    // MARK: Pieces

    /// A 1×1 m floor plane (x across, z along), its texture's alpha the shape.
    private static func plane(_ name: String, texture: TextureResource?, order: Int32) -> ModelEntity {
        piece(name, mesh: .generatePlane(width: 1, depth: 1), texture: texture, order: order)
    }

    private static func piece(_ name: String, mesh: MeshResource, texture: TextureResource?, order: Int32) -> ModelEntity {
        var m = UnlitMaterial()
        if let texture {
            m.color = .init(tint: warm, texture: .init(texture))
        } else {
            m.color = .init(tint: warm)
        }
        m.blending = .transparent(opacity: .init(floatLiteral: 1))
        let e = ModelEntity(mesh: mesh, materials: [m])
        e.name = name
        e.isEnabled = false
        e.components.set(ModelSortGroupComponent(group: sortGroup, order: order))
        e.components.set(OpacityComponent(opacity: 0))
        return e
    }

    private static let sortGroup = ModelSortGroup(depthPass: nil)

    enum Shape { case zone, lane, disc, spot }

    /// White, with the shape in the alpha:
    /// - zone: an even light, brighter at its edge, its corners rounded;
    /// - lane: a full core, soft at its edges and ends;
    /// - disc: full in the middle, falling off softly to its rim;
    /// - spot: an even disc, brighter at its rim.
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
                case .zone:
                    // Distance in from a rounded rectangle's edge.
                    let r: Float = 0.12
                    let qx = abs(u - 0.5) - 0.5 + r, qy = abs(v - 0.5) - 0.5 + r
                    let edge = r - hypot(max(qx, 0), max(qy, 0)) - min(max(qx, qy), 0)
                    a = smooth(edge / 0.03) * (zoneFill + (1 - zoneFill) * smooth(1 - edge / 0.06))
                case .lane:
                    a = smooth((1 - abs(u - 0.5) * 2) / 0.5) * smooth(min(v, 1 - v) / 0.1)
                case .disc:
                    let r = min(1, hypot(u - 0.5, v - 0.5) * 2)
                    a = smooth((1 - r) / 0.7)
                case .spot:
                    let r = min(1, hypot(u - 0.5, v - 0.5) * 2)
                    a = max(discFill * smooth((1 - r) / 0.05), smooth(1 - abs(r - 0.9) / 0.1))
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
}
