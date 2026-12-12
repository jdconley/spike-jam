import Foundation
import RealityKit
import simd

/// What a match official looks like. They wear the uniform in `Palette.Official`; only the person
/// inside it varies.
public struct OfficialLook: Sendable, Hashable {
    public enum Role: Int, Sendable, Hashable, CaseIterable {
        /// Up on the stand at one post.
        case firstReferee
        /// On the floor at the other post.
        case secondReferee
        /// At a corner, with a flag.
        case lineJudge
        /// Skills Camp coach on the practice court: cobalt polo, mint collar trim, whistle.
        case coach
    }

    public var role: Role
    /// Index into `Palette.skin`.
    public var skinTone: Int
    public var hair: PlayerLook.HairStyle
    /// Index into `Palette.hair`.
    public var hairColor: Int
    public var build: PlayerLook.Build

    public init(role: Role, skinTone: Int, hair: PlayerLook.HairStyle = .crop, hairColor: Int = 0,
                build: PlayerLook.Build = .average) {
        self.role = role
        self.skinTone = skinTone
        self.hair = hair
        self.hairColor = hairColor
        self.build = build
    }

    /// The referees wear a whistle on a lanyard.
    public var hasWhistle: Bool { role != .lineJudge }
    /// Line judges hold a flag in the right hand.
    public var holdsFlag: Bool { role == .lineJudge }
}

/// An official's poses: the FIVB Official Hand Signals and Line Judge Flag Signals, and the stances
/// between them. Side signals (team to serve, ball in, the net) are built for the right arm,
/// toward the official's right; `PlayerRig.pose(_:phase:mirrored:)` mirrors them to the left.
/// `phase` runs 0...1 as progress (a cycle for `watch`).
public enum OfficialPose: String, Sendable, Hashable, CaseIterable {
    /// Standing, arms at the sides.
    case stand
    /// Standing, hands clasped behind the back (the second referee between rallies).
    case handsBehind
    /// The ball is in play: the first referee leans on the rail and bobs a little (`phase` cycles).
    case watch
    /// The ball is in play: a line judge crouches, hands on knees.
    case crouch
    /// Authorization to serve: the hand moves from the serving side toward the court.
    case authorizeServe
    /// Team to serve: the arm extended toward the side of the team that serves next.
    case teamToServe
    /// Ball in: arm and fingers pointed at the floor, toward that court.
    case ballIn
    /// Ball out: both forearms raised vertically, hands open, palms toward the body.
    case ballOut
    /// Ball touched: the fingers of one hand brush the top of the other, held vertically.
    case ballTouched
    /// The net: the hand indicates (touches) the net on the side of the team at fault. Also the
    /// served ball failing to pass the net.
    case netSide
    /// Penetration into the opponent's court: pointing to the center line.
    case centerLine
    /// Double contact: two fingers raised, spread.
    case doubleContact
    /// End of set or match: forearms crossed in front of the chest, hands open.
    case endOfSet
    /// Line judge, ball in: the flag pointed down.
    case flagIn
    /// Line judge, ball out: the flag raised vertically.
    case flagOut
    /// Line judge, ball touched: the flag raised, the free palm on top of it.
    case flagTouched
    /// Arguing with a player, calmly: a finger wagging no (`phase` cycles).
    case fingerWag
    /// "I saw it": two fingers at the eyes, then pointing at the spot.
    case pointEyes
    /// The FIVB sanction signal: a yellow card held high toward the player (a warning).
    case yellowCard
}

extension LowPolyMesh {
    /// A round rod from `a` to `b`.
    public static func rod(from a: SIMD3<Float>, to b: SIMD3<Float>, radius: Float, sides: Int = 6) -> LowPolyMesh {
        let d = b - a
        let length = simd_length(d)
        guard length > 1e-5 else { return LowPolyMesh() }
        return limb(length: length, topRadius: radius, bottomRadius: radius, sides: sides)
            .transformed(simd_float4x4(PlayerRig.aim(d)))
            .translated(a)
    }
}

/// A line judge's flag: a 40 cm square of pink and white checks on a short stick, held at the
/// stick's foot. Built pointing along −y from the hand, the cloth flying toward −x (out to the
/// right of a right hand).
@MainActor
public enum LineFlag {
    /// From the grip to the top of the stick.
    public nonisolated static let handToTop: Float = 0.5
    /// The cloth's side, and its checks across.
    public nonisolated static let size: Float = 0.4
    public nonisolated static let checks = 4

    public static func make(style: ArtStyle = .placeholder) -> Entity {
        let root = Entity()
        root.name = "lineFlag"
        let stick = LowPolyMesh.rod(from: [0, 0.08, 0], to: [0, -handToTop, 0], radius: 0.012)
        root.addChild(ToonModel.make(stick, color: Palette.Official.flagStick, outlineWidth: 0.006, style: style, name: "flagStick"))
        var red = LowPolyMesh(), yellow = LowPolyMesh()
        let cell = size / Float(checks)
        let top = -handToTop + 0.01
        for i in 0..<checks {
            for j in 0..<checks {
                let c = LowPolyMesh.box([cell, cell, 0.008], center: [-0.012 - cell * (Float(i) + 0.5), top - cell * (Float(j) + 0.5) + size, 0])
                if (i + j) % 2 == 0 { red.append(c) } else { yellow.append(c) }
            }
        }
        // Flat, unshaded checks: a flag reads bright from any side, as the real ones do.
        for (mesh, color, name) in [(red, Palette.Official.flagRed, "flagRed"), (yellow, Palette.Official.flagYellow, "flagYellow")] {
            if let res = try? MeshResource.generate(from: [mesh.descriptor(name: name)]) {
                var m = ToonMaterial.flat(color)
                m.faceCulling = .none
                let e = ModelEntity(mesh: res, materials: [m])
                e.name = name
                root.addChild(e)
            }
        }
        return root
    }
}

/// The first referee's stand:a steel frame with a platform, a rail in front and a ladder behind.
/// Built facing +z (the court) with the platform centered on the origin; the referee stands at
/// `(0, platformHeight, 0)`.
@MainActor
public enum RefereeStand {
    public static let platformSize = SIMD2<Float>(0.62, 0.56)
    /// The front rail's height above the platform.
    public static let railHeight: Float = 0.95

    public static func make(platformHeight h: Float, style: ArtStyle = .placeholder) -> Entity {
        let root = Entity()
        root.name = "refereeStand"
        let frame = Palette.Official.standFrame
        let hx = platformSize.x / 2, hz = platformSize.y / 2
        var steel = LowPolyMesh()
        // Legs, splayed a little at the foot.
        for sx: Float in [-1, 1] {
            for sz: Float in [-1, 1] {
                steel.append(.rod(from: [sx * (hx + 0.06), 0, sz * (hz + 0.06)], to: [sx * hx, h - 0.06, sz * hz], radius: 0.025))
            }
            // Side braces.
            steel.append(.rod(from: [sx * (hx + 0.03), h * 0.35, -hz - 0.03], to: [sx * (hx + 0.03), h * 0.35, hz + 0.03], radius: 0.018))
            // The rail's posts, front and back, and its side bars.
            steel.append(.rod(from: [sx * hx, h, hz], to: [sx * hx, h + railHeight, hz], radius: 0.02))
            steel.append(.rod(from: [sx * hx, h, -hz + 0.05], to: [sx * hx, h + railHeight * 0.85, -hz + 0.05], radius: 0.02))
            steel.append(.rod(from: [sx * hx, h + railHeight, hz], to: [sx * hx, h + railHeight * 0.85, -hz + 0.05], radius: 0.018))
        }
        steel.append(.rod(from: [-hx, h + railHeight, hz], to: [hx, h + railHeight, hz], radius: 0.022))
        steel.append(.rod(from: [-hx, h * 0.35, hz + 0.03], to: [hx, h * 0.35, hz + 0.03], radius: 0.018))
        // The ladder behind, leaning back to the floor.
        let foot: Float = -hz - 0.55
        for sx: Float in [-0.22, 0.22] {
            steel.append(.rod(from: [sx, 0, foot], to: [sx, h, -hz], radius: 0.02))
        }
        let rungs = max(Int(h / 0.3), 2)
        for i in 1..<rungs {
            let t = Float(i) / Float(rungs)
            let z = foot + (-hz - foot) * t
            steel.append(.rod(from: [-0.22, h * t, z], to: [0.22, h * t, z], radius: 0.016))
        }
        root.addChild(ToonModel.make(steel, color: frame, outlineWidth: style.propOutlineWidth * 0.6, style: style, name: "standFrame"))
        // The platform and a pad on the front rail.
        let deck = ToonModel.make(.box([platformSize.x + 0.04, 0.06, platformSize.y + 0.04], center: [0, h - 0.03, 0]),
                                  color: Palette.Official.standPad, outlineWidth: style.propOutlineWidth * 0.6, style: style,
                                  name: "standDeck")
        root.addChild(deck)
        let pad = ToonModel.make(.box([platformSize.x + 0.04, 0.12, 0.08], center: [0, h + railHeight, hz]),
                                 color: Palette.Official.standPad, outlineWidth: style.propOutlineWidth * 0.6, style: style,
                                 name: "standPad")
        root.addChild(pad)
        return root
    }
}
