import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore
import UIKit

/// Draws `GlowState`: unlit, translucent planes a few millimetres above the court, depth-tested so
/// the players stand on them, and lights on the blockers' hands. It reads as the court
/// lighting up, never as a sticker on the screen. Each piece fades with an `OpacityComponent` and is
/// switched off when it has nothing to show.
@MainActor
final class AimGlowView {
    let root = Entity()

    /// A warm light on the orange court.
    static let warm = UIColor(red: 1, green: 0.95, blue: 0.78, alpha: 1)
    /// Vivid gold highlight for Skills Camp target zones.
    static let targetGold = UIColor(red: 1, green: 0.85, blue: 0.22, alpha: 1)

    /// One for each direction, so a zone keeps its own.
    private var zones: [ModelEntity] = []
    private let zoneEdge = Edge(order: 4)
    private let targetFill: ModelEntity
    private let targetEdge = Edge(order: 5, tint: targetGold)
    private var hands: [(fill: ModelEntity, edge: Edge)] = []
    private var lanes: [ModelEntity] = []
    private var discs: [ModelEntity] = []
    private var hoops: [ModelEntity] = []

    /// Heights over the floor: over the lines (3 mm) and the ball's shadow, under any foot.
    private static let zoneY: Float = 0.008
    private static let litY: Float = 0.010
    private static let laneY: Float = 0.009
    private static let discY: Float = 0.011
    private static let edgeY: Float = 0.013

    static let laneWidth: Float = 0.8
    static let discDiameter: Float = 1.8
    /// The light on a blocker's hands, across and up, and how far in front of them.
    static let handsSize: SIMD2<Float> = [0.78, 0.7]
    static let handsNearer: Float = 0.35
    /// The chosen piece's edge, in points on screen.
    static let edgePoints: Float = 2.5
    /// How much bigger a piece is as it pops, how much thicker its edge and how much fuller.
    private static let popSize: Float = 0.12
    private static let popEdge: Float = 0.8
    private static let popFill: Float = 0.2
    /// A lane's opacity, of its disc's.
    private static let laneShare: Float = 0.85
    /// The zone texture's opacity inside its edge.
    private static let zoneFill: Float = 0.7

    /// A rectangle's outline in its own x and y, `width` × `height` with edges drawn inside it.
    @MainActor
    private struct Edge {
        let root = Entity()
        private let sides: [ModelEntity]

        init(order: Int32, tint: UIColor = .white) {
            sides = (0..<4).map { _ in
                let e = AimGlowView.piece("edge", mesh: .generatePlane(width: 1, height: 1), texture: nil, order: order, tint: tint)
                e.components.remove(OpacityComponent.self)
                e.isEnabled = true
                return e
            }
            root.isEnabled = false
            for e in sides { root.addChild(e) }
        }

        /// `x` and `y` are the edges' thicknesses along those axes.
        func lay(_ width: Float, _ height: Float, x: Float, y: Float) {
            let x = min(x, width / 2), y = min(y, height / 2)
            for (i, sign) in [Float(-1), 1].enumerated() {
                sides[i].position = [0, sign * (height - y) / 2, 0]
                sides[i].scale = [width, y, 1]
                sides[i + 2].position = [sign * (width - x) / 2, 0, 0]
                sides[i + 2].scale = [x, max(height - 2 * y, 0.001), 1]
            }
        }
    }

    init() {
        root.name = "AimGlow"
        let patch = Self.texture(.zone), spot = Self.texture(.spot), hoop = Self.texture(.hoop), lane = Self.texture(.lane)
        targetFill = Self.plane("campTarget", texture: patch, order: 2, tint: Self.targetGold)
        for _ in PadDirection.allCases { zones.append(Self.plane("aimZone", texture: patch, order: 1)) }
        for _ in 0..<3 {
            let fill = Self.piece("hands", mesh: .generatePlane(width: 1, height: 1), texture: patch, order: 5)
            hands.append((fill, Edge(order: 6)))
        }
        for _ in 0..<6 {
            lanes.append(Self.plane("setLane", texture: lane, order: 2))
            discs.append(Self.plane("hitterDisc", texture: spot, order: 3))
            hoops.append(Self.plane("hitterHoop", texture: hoop, order: 4, tint: .white))
        }
        for e in zones + [targetFill] + hands.map(\.fill) + lanes + discs + hoops { root.addChild(e) }
        for e in [zoneEdge, targetEdge] + hands.map(\.edge) { root.addChild(e.root) }
    }

    /// Draws `g` as seen by `view`.
    func update(_ g: GlowState, view: ScreenProjector) {
        let camera = view.shot.position
        let basis = view.shot.basis
        let facing = simd_quatf(simd_float3x3(basis.right, basis.up, -basis.forward))
        for d in PadDirection.allCases {
            let e = zones[Int(d.rawValue)]
            guard let z = g.zones.first(where: { $0.direction == d }) else {
                hide(e)
                continue
            }
            e.position = [z.area.center.x, z.lit == .no ? Self.zoneY : Self.litY, z.area.center.z]
            let grown = 1 + Self.popSize * z.light.pop
            e.scale = [z.area.depth * grown, 1, z.area.across * grown]
            show(e, fill(z.light) / Self.zoneFill)
        }
        if let z = g.zones.first(where: { $0.light.edge > 0 }) {
            let p = SIMD3<Float>(z.area.center.x, Self.edgeY, z.area.center.z)
            let t = thickness(z.light, at: p, view), grown = 1 + Self.popSize * z.light.pop
            zoneEdge.root.position = p
            // Flat on the floor: its x along the court, its y across.
            zoneEdge.root.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            // Lying down, the depth is foreshortened.
            let slope = max(-simd_normalize(p - camera).y, 0.2)
            zoneEdge.lay(z.area.depth * grown, z.area.across * grown, x: t / slope, y: t)
            show(zoneEdge.root, z.light.edge)
        } else {
            hide(zoneEdge.root)
        }
        if let target = g.target {
            let pulse = g.targetPulse
            let p = SIMD3<Float>(target.center.x, Self.litY + 0.002, target.center.z)
            targetFill.position = p
            targetFill.scale = [target.depth, 1, target.across]
            show(targetFill, (0.24 + 0.12 * pulse) / Self.zoneFill)
            let edgeP = SIMD3<Float>(target.center.x, Self.edgeY + 0.002, target.center.z)
            let edgeLight = Light(lit: .pushed, alpha: 0.4, edge: 0.9, pop: 0.25 * pulse)
            let t = thickness(edgeLight, at: edgeP, view)
            let slope = max(-simd_normalize(edgeP - camera).y, 0.2)
            targetEdge.root.position = edgeP
            targetEdge.root.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            targetEdge.lay(target.depth, target.across, x: t / slope, y: t)
            show(targetEdge.root, 0.72 + 0.28 * pulse)
        } else {
            hide(targetFill)
            hide(targetEdge.root)
        }
        for i in hands.indices {
            let (light, edge) = hands[i]
            guard i < g.blockers.count else {
                hide(light)
                hide(edge.root)
                continue
            }
            let b = g.blockers[i]
            let at = SIMD3<Float>(b.hands.x, b.hands.y, b.hands.z)
            // Just in front of the hands, square to the screen.
            let toCamera = simd_normalize(camera - at)
            let p = at + toCamera * Self.handsNearer
            let size = Self.handsSize * (1 + Self.popSize * b.light.pop), t = thickness(b.light, at: p, view)
            light.position = p
            light.orientation = facing
            light.scale = [size.x, size.y, 1]
            show(light, fill(b.light) / Self.zoneFill)
            edge.root.position = p + toCamera * 0.02
            edge.root.orientation = facing
            edge.lay(size.x, size.y, x: t, y: t)
            show(edge.root, b.light.edge)
        }
        for i in lanes.indices {
            guard i < g.lanes.count else {
                for e in [lanes[i], discs[i], hoops[i]] { hide(e) }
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
                show(lanes[i], l.light.alpha * Self.laneShare)
            } else {
                // A read: the disc alone.
                hide(lanes[i])
            }
            let diameter = Self.discDiameter * (1 + 2 * Self.popSize * l.light.pop)
            for (e, y) in [(discs[i], Self.discY), (hoops[i], Self.edgeY)] {
                e.position = [l.to.x, y, l.to.z]
                e.scale = [diameter, 1, diameter]
            }
            show(discs[i], fill(l.light))
            show(hoops[i], l.light.edge)
        }
    }

    private func fill(_ l: Light) -> Float { l.alpha + Self.popFill * l.pop * (l.alpha > 0 ? 1 : 0) }

    /// The edge's thickness in metres at `p`, facing the camera.
    private func thickness(_ l: Light, at p: SIMD3<Float>, _ view: ScreenProjector) -> Float {
        guard view.size.height > 0 else { return 0 }
        let depth = max(simd_dot(p - view.shot.position, view.shot.basis.forward), 1)
        let metresPerPoint = 2 * depth * tanf(view.shot.fov * .pi / 360) / Float(view.size.height)
        return Self.edgePoints * (1 + Self.popEdge * l.pop) * metresPerPoint
    }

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
    private static func plane(_ name: String, texture: TextureResource?, order: Int32, tint: UIColor = warm) -> ModelEntity {
        piece(name, mesh: .generatePlane(width: 1, depth: 1), texture: texture, order: order, tint: tint)
    }

    private static func piece(_ name: String, mesh: MeshResource, texture: TextureResource?, order: Int32,
                              tint: UIColor = warm) -> ModelEntity {
        var m = UnlitMaterial()
        if let texture {
            m.color = .init(tint: tint, texture: .init(texture))
        } else {
            m.color = .init(tint: tint)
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

    enum Shape { case zone, lane, spot, hoop }

    /// White, with the shape in the alpha:
    /// - zone: an even light, brighter at its edge, its corners rounded;
    /// - lane: a full core, soft at its edges and ends;
    /// - spot: an even disc;
    /// - hoop: its rim alone.
    private static func texture(_ shape: Shape) -> TextureResource? {
        let w = 256, h = 256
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
                case .spot:
                    a = smooth((1 - min(1, hypot(u - 0.5, v - 0.5) * 2)) / 0.03)
                case .hoop:
                    let r = min(1, hypot(u - 0.5, v - 0.5) * 2)
                    a = smooth((1 - r) / 0.02) * smooth((r - 0.89) / 0.02)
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
