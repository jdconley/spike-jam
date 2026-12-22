import Foundation
import RealityKit
import simd

/// An original low-poly volleyball player built from cel-shaded meshes.
///
/// Built at the 1.9 m reference height and scaled uniformly by `heightM / 1.9`. The figure faces
/// +z with its left side toward +x; turn `entity` about y to face elsewhere (home faces +x, a
/// quarter turn of +π/2). Every pose keeps the lowest point of the body on y = 0, so the app
/// places `entity` on the floor and adds jump height itself.
@MainActor
public final class PlayerRig {
    public nonisolated static let referenceHeight: Float = 1.9

    /// The uniform scale for an athlete of `heightM`.
    public nonisolated static func scale(forHeight heightM: Float) -> Float { heightM / referenceHeight }

    /// The root to add to a scene. Position and turn it; don't scale it.
    public let entity: Entity
    public let look: PlayerLook
    public let heightM: Float
    public let style: ArtStyle
    public var scale: Float { Self.scale(forHeight: heightM) }
    public private(set) var currentPose: Pose = .stand
    public private(set) var currentPhase: Float = 0
    public private(set) var isOnFire = false
    /// Set for a match official, who wears `Palette.Official`'s uniform and takes `OfficialPose`s.
    public let official: OfficialLook?
    public private(set) var currentOfficialPose: OfficialPose?
    public private(set) var currentMirrored = false
    /// Cartoon hands: how many times their own size (1 is the pose's).
    public var handScale: Float = 1 {
        didSet {
            guard handScale != oldValue else { return }
            for h in hands { h.scale = SIMD3(repeating: handScale) }
        }
    }
    /// Arms of jelly: how far, in radians, each segment bends off its pose, one way then the other.
    public var armWobble: Float = 0 {
        didSet { if armWobble != oldValue { wobble() } }
    }

    // Joints. `body` carries the grounding offset; `pelvis` the whole-body tilt (dives).
    let body = Entity()
    let pelvis = Entity()
    let spine = Entity()
    let neck = Entity()
    let shoulder: [Entity] = [Entity(), Entity()] // 0 left (+x), 1 right
    let elbow: [Entity] = [Entity(), Entity()]
    let hip: [Entity] = [Entity(), Entity()]
    let knee: [Entity] = [Entity(), Entity()]
    let ankle: [Entity] = [Entity(), Entity()]
    var probes: [Entity] = []
    var hands: [Entity] = []
    /// The shoulders and elbows as posed, before any `armWobble`.
    private var armPose: [(shoulder: simd_quatf, elbow: simd_quatf)] = []
    var fire: Entity?
    private var flames: [Entity] = []
    /// An official's fingers, per hand (shown for the finger signals), and a line judge's flag.
    var fingers: [[Entity]] = [[], []]
    var flag: Entity?
    var card: Entity?

    // Proportions at the reference height, in meters.
    enum Dim {
        static let hipY: Float = 0.98
        static let thigh: Float = 0.44
        static let shin: Float = 0.46
        static let shoeH: Float = 0.08
        static let upperArm: Float = 0.3
        static let forearm: Float = 0.28
        static let torsoH: Float = 0.56
        static let spineY: Float = 0.1
        static let shoulderY: Float = 0.5
        static let headR = SIMD3<Float>(0.115, 0.135, 0.125)
    }

    public init(look: PlayerLook, heightM: Float, style: ArtStyle = .placeholder) {
        self.look = look
        self.heightM = heightM
        self.style = style
        official = nil
        entity = Entity()
        entity.name = "PlayerRig #\(look.number)"
        entity.scale = SIMD3(repeating: Self.scale(forHeight: heightM))
        build()
        pose(.stand, phase: 0)
    }

    /// A match official on the same rig: polo, trousers and shoes from `Palette.Official`, a
    /// whistle on a lanyard for the referees, a flag for a line judge.
    public init(official: OfficialLook, heightM: Float, style: ArtStyle = .placeholder) {
        look = PlayerLook(skinTone: official.skinTone, number: 0, team: .home, hair: official.hair,
                          hairColor: official.hairColor, build: official.build)
        self.official = official
        self.heightM = heightM
        self.style = style
        entity = Entity()
        entity.name = "Official \(official.role)"
        entity.scale = SIMD3(repeating: Self.scale(forHeight: heightM))
        build()
        pose(.stand, phase: 0, mirrored: false)
    }

    /// Eye height above the soles, standing, for an official or player of `heightM`.
    public nonisolated static func eyeHeight(forHeight heightM: Float) -> Float {
        (Dim.hipY + Dim.spineY + Dim.torsoH - 0.05 + 0.21) * scale(forHeight: heightM)
    }

    // MARK: Building

    private func part(_ mesh: LowPolyMesh, _ color: SIMD3<Float>, texture: TextureResource? = nil,
                      outline: Bool = true, rim: Bool = false, name: String) -> ModelEntity {
        ToonModel.make(mesh, color: color, texture: texture, outlineWidth: outline ? style.outlineWidth : 0,
                       style: style, name: name, rimLight: rim && official == nil)
    }

    private func probe(_ at: SIMD3<Float>, on parent: Entity) {
        let p = Entity()
        p.position = at
        parent.addChild(p)
        probes.append(p)
    }

    private func build() {
        let w = look.build.widthScale
        let skin = Palette.skin[min(max(look.skinTone, 0), Palette.skin.count - 1)]
        let hairColor = Palette.hair[min(max(look.hairColor, 0), Palette.hair.count - 1)]
        let isOfficial = official != nil
        let shoe = isOfficial ? Palette.Official.shoes : Palette.shoes[min(max(look.shoeColor, 0), Palette.shoes.count - 1)]
        let gear = look.gear.contains(.darkGear) ? Palette.gearDark : Palette.gearLight
        let jerseyTex = isOfficial ? nil : try? JerseyTexture.texture(team: look.team, number: look.number, libero: look.isLibero)
        let isCoach = official?.role == .coach
        let jersey = isCoach ? Palette.Official.coachShirt : (isOfficial ? Palette.Official.shirt : Palette.jersey(look.team, libero: look.isLibero))
        let shorts = isOfficial ? Palette.Official.trousers : Palette.shorts(look.team, libero: look.isLibero)
        // Trousers to the shoe for an official; bare legs for a player.
        let thighColor = isOfficial ? Palette.Official.trousers : skin
        let legGrow: Float = isOfficial ? 1.12 : 1
        let white: SIMD3<Float> = [1, 1, 1]
        let texColor = { (fallback: SIMD3<Float>) in jerseyTex == nil ? fallback : white }

        entity.addChild(body)
        body.addChild(pelvis)
        pelvis.position.y = Dim.hipY

        // Shorts.
        let shortsMesh = LowPolyMesh.box([0.37 * w, 0.26, 0.23 * w], center: [0, 0.02, 0]) { face in
            face == .front ? JerseyTexture.Region.shortsFront : JerseyTexture.Region.shortsSolid
        }
        pelvis.addChild(part(shortsMesh, texColor(shorts), texture: jerseyTex, name: "shorts"))
        probe([0, -0.11, 0], on: pelvis)

        // Torso with the jersey atlas: front and back numbers.
        pelvis.addChild(spine)
        spine.position.y = Dim.spineY
        let torsoMesh = isOfficial ? LowPolyMesh.box([0.46 * w, Dim.torsoH, 0.25 * w], center: [0, Dim.torsoH / 2 - 0.04, 0]) { face in
            switch face {
            case .front: JerseyTexture.Region.front
            case .back: JerseyTexture.Region.back
            default: JerseyTexture.Region.jerseySolid
            }
        }
        : LowPolyMesh.jersey(width: w, height: Dim.torsoH)
        spine.addChild(part(torsoMesh, texColor(jersey), texture: jerseyTex, name: "torso"))
        for x: Float in [-0.2, 0.2] {
            for y: Float in [0, Dim.torsoH - 0.06] { probe([x * w, y, 0.13 * w], on: spine) }
        }

        // Neck and head.
        spine.addChild(neck)
        neck.position.y = Dim.torsoH - 0.05
        neck.addChild(part(.limb(length: 0.1, topRadius: 0.05, bottomRadius: 0.055).translated([0, 0.1, 0]),
                           skin, name: "neck"))
        let headC = SIMD3<Float>(0, 0.2, 0.01)
        var head = LowPolyMesh.sphere(radii: Dim.headR, center: headC, segments: 10, rings: 7)
        head.append(.sphere(radii: [0.022, 0.027, 0.026], center: headC + [0, -0.012, 0.117], segments: 6, rings: 4))
        for side: Float in [-1, 1] {
            head.append(.sphere(radii: [0.022, 0.033, 0.020], center: headC + [side * 0.109, 0, -0.003], segments: 6, rings: 4))
        }
        neck.addChild(part(head, skin, rim: true, name: "head"))
        for x: Float in [-0.045, 0.045] {
            var features = LowPolyMesh.box([0.022, 0.024, 0.012], center: headC + [x, 0.01, Dim.headR.z - 0.004])
            let brow = LowPolyMesh.rod(from: headC + [x * 0.55, 0.031, 0.125],
                                       to: headC + [x * 1.5, 0.043, 0.107], radius: 0.009, sides: 5)
            features.append(brow)
            let eye = part(features,
                           Palette.navy, outline: false, name: "eye")
            neck.addChild(eye)
        }
        probe(headC + [0, -Dim.headR.y, 0], on: neck)
        probe(headC + [0, Dim.headR.y, 0], on: neck)
        probe(headC + [0, 0, Dim.headR.z], on: neck)
        buildHair(center: headC, color: hairColor)
        if look.gear.contains(.headband) {
            let band = LowPolyMesh.frustum(y0: -0.025, y1: 0.025, r0: Dim.headR.x + 0.012, r1: Dim.headR.x + 0.008,
                                           sides: 10, depthScale: Dim.headR.z / Dim.headR.x)
                .translated(headC + [0, 0.065, 0])
            neck.addChild(part(band, gear, name: "headband"))
        }

        // Arms.
        let armSkin = look.gear.contains(.armSleeves) ? gear : skin
        for side in 0..<2 {
            let sx: Float = side == 0 ? 1 : -1
            let s = shoulder[side]
            s.position = [sx * 0.27 * w, Dim.shoulderY, 0]
            spine.addChild(s)
            s.addChild(part(.muscle(length: Dim.upperArm, top: 0.067 * w, belly: 0.076 * w, end: 0.047, bulge: 0.012), armSkin, rim: true, name: "upperArm"))
            // Sleeveless competition kits and broad wrist tape match the covers.
            if isOfficial {
                s.addChild(part(.limb(length: 0.13, topRadius: 0.078 * w, bottomRadius: 0.068 * w)
                    .translated([0, 0.03, 0]), jersey, name: "sleeve"))
            } else {
                s.addChild(part(.sphere(radii: [0.078 * w, 0.085, 0.079 * w], center: [0, -0.02, 0],
                                        segments: 8, rings: 5), armSkin, rim: true, name: "deltoid"))
            }
            let e = elbow[side]
            e.position.y = -Dim.upperArm
            s.addChild(e)
            e.addChild(part(.muscle(length: Dim.forearm, top: 0.049, belly: 0.055, end: 0.035, bulge: 0.006), armSkin, rim: true, name: "forearm"))
            if !isOfficial {
                let tape = LowPolyMesh.limb(length: 0.066, topRadius: 0.051, bottomRadius: 0.043)
                    .translated([0, -Dim.forearm + 0.078, 0])
                e.addChild(part(tape, Palette.paper, name: "wristTape"))
            }
            // Scaled about the wrist (`handScale`).
            let hand = Entity()
            hand.position.y = -Dim.forearm
            var palm = LowPolyMesh.sphere(radii: [0.052, 0.065, 0.035], center: [0, -0.04, 0], segments: 8, rings: 5)
            palm.append(.sphere(radii: [0.022, 0.033, 0.02], center: [-sx * 0.044, -0.028, 0.018], segments: 6, rings: 4))
            hand.addChild(part(palm, skin, rim: true, name: "hand"))
            e.addChild(hand)
            hands.append(hand)
            probe([0, -Dim.forearm - 0.09, 0], on: e)
        }

        // Legs.
        for side in 0..<2 {
            let sx: Float = side == 0 ? 1 : -1
            let h = hip[side]
            h.position = [sx * 0.1 * w, -0.02, 0]
            pelvis.addChild(h)
            h.addChild(part(.muscle(length: Dim.thigh, top: 0.10 * w * legGrow, belly: 0.103 * w * legGrow, end: 0.067 * legGrow, bulge: 0.018), thighColor,
                            rim: true, name: "thigh"))
            // Shorts legs over the top of the thigh.
            h.addChild(part(.limb(length: 0.17, topRadius: 0.105 * w, bottomRadius: 0.095 * w, uv: JerseyTexture.Region.shortsSolid)
                .translated([0, 0.04, 0]), texColor(shorts), texture: jerseyTex, name: "shortsLeg"))
            let k = knee[side]
            k.position.y = -Dim.thigh
            h.addChild(k)
            if isOfficial {
                // Straight trouser legs, a little flare at the hem over the shoe.
                k.addChild(part(.limb(length: Dim.shin, topRadius: 0.072, bottomRadius: 0.068), thighColor, name: "shin"))
            } else {
                k.addChild(part(.muscle(length: Dim.shin, top: 0.068, belly: 0.074, end: 0.046, bulge: -0.018), skin, rim: true, name: "shin"))
            }
            if look.gear.contains(.kneePads) {
                k.addChild(part(.limb(length: 0.12, topRadius: 0.082, bottomRadius: 0.078).translated([0, 0.05, 0.008]),
                                gear, name: "kneePad"))
            }
            // A white sock, then the shoe.
            if !isOfficial {
                k.addChild(part(.limb(length: 0.09, topRadius: 0.052, bottomRadius: 0.05).translated([0, -Dim.shin + 0.09, 0]),
                                [0.95, 0.95, 0.95], outline: false, name: "sock"))
            }
            probe([0, 0, 0.07], on: k)
            let a = ankle[side]
            a.position.y = -Dim.shin
            k.addChild(a)
            let upper = isOfficial ? LowPolyMesh.box([0.11, Dim.shoeH, 0.27], center: [0, -Dim.shoeH / 2, 0.045]) : .courtShoe
            a.addChild(part(upper, shoe, name: "shoe"))
            if !isOfficial {
                var trim = LowPolyMesh.box([0.134, 0.023, 0.26], center: [0, -0.068, 0.04])
                for i in 0..<3 {
                    let n = Float(i)
                    trim.append(.rod(from: [-0.044, 0.047 - n * 0.014, -0.004 + n * 0.021],
                                     to: [0.044, 0.042 - n * 0.014, 0.004 + n * 0.021], radius: 0.007, sides: 5))
                }
                a.addChild(part(trim, Palette.paper, name: "soleAndLaces"))
            }
            probe([0, -Dim.shoeH, 0.17], on: a)
            probe([0, -Dim.shoeH, -0.08], on: a)
        }
        if let official { buildOfficialKit(official, width: w) }
    }

    /// The polo's collar and placket, a belt, the lanyard and whistle, fingers, and the flag.
    private func buildOfficialKit(_ o: OfficialLook, width w: Float) {
        let kit = Palette.Official.self
        let collarColor = o.role == .coach ? kit.coachCollar : kit.collar
        let collar = LowPolyMesh.frustum(y0: -0.03, y1: 0.03, r0: 0.085, r1: 0.075, sides: 10, depthScale: 0.9)
            .translated([0, Dim.torsoH - 0.06, 0])
        spine.addChild(part(collar, collarColor, name: "collar"))
        spine.addChild(part(.box([0.06, 0.16, 0.012], center: [0, Dim.torsoH - 0.16, 0.128 * w]), collarColor, outline: false,
                            name: "placket"))
        pelvis.addChild(part(.box([0.38 * w, 0.05, 0.24 * w], center: [0, 0.13, 0]), kit.belt, outline: false, name: "belt"))
        if o.hasWhistle {
            // A V of cord from the collar to the breastbone, in alternating bands.
            var dark = LowPolyMesh(), light = LowPolyMesh()
            let bottom = SIMD3<Float>(0, Dim.torsoH - 0.3, 0.135 * w)
            for sx: Float in [-1, 1] {
                let top = SIMD3<Float>(sx * 0.075, Dim.torsoH - 0.06, 0.1 * w)
                for i in 0..<4 {
                    let a = simd_mix(top, bottom, SIMD3(repeating: Float(i) / 4))
                    let b = simd_mix(top, bottom, SIMD3(repeating: Float(i + 1) / 4))
                    let seg = LowPolyMesh.rod(from: a, to: b, radius: 0.008, sides: 5)
                    if i % 2 == 0 { dark.append(seg) } else { light.append(seg) }
                }
            }
            spine.addChild(part(dark, kit.lanyard.0, outline: false, name: "lanyard"))
            spine.addChild(part(light, kit.lanyard.1, outline: false, name: "lanyard"))
            spine.addChild(part(.box([0.035, 0.03, 0.06], center: bottom + [0, -0.03, 0.02]), kit.whistle, name: "whistle"))
        }
        // Fingers, hidden until a signal shows them: four in a fan, pointing on from the hand.
        let skin = Palette.skin[min(max(look.skinTone, 0), Palette.skin.count - 1)]
        for side in 0..<2 {
            let sx: Float = side == 0 ? 1 : -1
            for i in 0..<4 {
                let spread = (Float(i) - 1.5) * 0.11
                let f = Entity()
                f.name = "finger"
                f.position = [sx * (Float(i) - 1.5) * 0.017, -Dim.forearm - 0.08, 0.005]
                f.orientation = simd_quatf(angle: sx * spread, axis: [0, 0, 1])
                f.addChild(part(.limb(length: 0.075, topRadius: 0.011, bottomRadius: 0.009, sides: 5), skin, outline: false,
                                name: "fingerMesh"))
                f.isEnabled = false
                elbow[side].addChild(f)
                fingers[side].append(f)
            }
        }
        if o.hasWhistle {
            // A yellow card, palmed until it's shown.
            // Cartoon-sized and held upright whatever the arm does; crossed, so it reads from the
            // side as well as the front.
            var cardMesh = LowPolyMesh.box([0.15, 0.21, 0.014], center: [0, 0.13, 0.02])
            cardMesh.append(.box([0.014, 0.21, 0.15], center: [0, 0.13, 0.02]))
            let c = part(cardMesh, Palette.Official.yellowCard, outline: true, name: "yellowCard")
            c.position = [0, -Dim.forearm - 0.04, 0]
            c.isEnabled = false
            elbow[1].addChild(c)
            card = c
        }
        if o.holdsFlag {
            let f = LineFlag.make(style: style)
            f.position = [0, -Dim.forearm - 0.04, 0]
            elbow[1].addChild(f)
            flag = f
        }
    }

    private func buildHair(center c: SIMD3<Float>, color: SIMD3<Float>) {
        let r = Dim.headR
        var meshes: [LowPolyMesh] = []
        switch look.hair {
        case .buzz:
            meshes.append(.sphere(radii: r * 1.04, center: c + [0, 0.004, -0.004], segments: 10, rings: 4, yMin: 0.2))
        case .crop:
            meshes.append(.sphere(radii: r * [1.1, 1.08, 1.1], center: c + [0, 0.012, -0.012], segments: 10, rings: 5, yMin: 0.05))
            // Swept, pointed locks cut a clear silhouette from either side.
            for i in -2...2 {
                let x = Float(i) * 0.042
                let peak = 0.18 - abs(x) * 0.56
                let lock = LowPolyMesh.cone(radius: 0.054, height: peak - 0.035, sides: 5)
                let tilt = simd_quatf(angle: -0.67, axis: [1, 0, 0]) * simd_quatf(angle: 0.30, axis: [0, 0, 1])
                meshes.append(lock.transformed(simd_float4x4(tilt)).translated(c + [x, 0.066, 0.042]))
            }
        case .afro:
            meshes.append(.sphere(radii: [0.185, 0.17, 0.18], center: c + [0, 0.06, -0.025], segments: 12, rings: 8, yMin: -0.25))
        case .ponytail:
            meshes.append(.sphere(radii: r * 1.08, center: c + [0, 0.008, -0.01], segments: 10, rings: 5, yMin: 0))
            let tie = c + SIMD3<Float>(0, 0.09, -0.105)
            for strand in -1...1 {
                var last = tie
                for i in 1...6 {
                    let u = Float(i) / 6
                    let dx = Float(strand) * 0.053 * u + (i.isMultiple(of: 2) ? 0.006 : -0.006)
                    let tip = tie + SIMD3<Float>(dx, 0.11 * u - 0.33 * u * u, -0.28 * u)
                    meshes.append(.rod(from: last, to: tip, radius: 0.026 - 0.012 * u, sides: 5))
                    last = tip
                }
            }
        case .bun:
            meshes.append(.sphere(radii: r * 1.07, center: c + [0, 0.006, -0.008], segments: 10, rings: 5, yMin: 0))
            meshes.append(.sphere(radii: [0.06, 0.055, 0.06], center: c + [0, 0.13, -0.07], segments: 8, rings: 5))
        case .locs:
            meshes.append(.sphere(radii: r * 1.1, center: c + [0, 0.01, -0.01], segments: 10, rings: 5, yMin: 0))
            for i in 0..<7 {
                let a = Float(i) / 6 * 2.6 - 1.3 // around the back and sides
                let lx = sinf(a) * 0.12, lz = -cosf(a) * 0.11
                meshes.append(LowPolyMesh.limb(length: 0.2, topRadius: 0.022, bottomRadius: 0.018, sides: 5)
                    .translated(c + [lx, 0.04, lz]))
            }
        }
        var hair = LowPolyMesh()
        for m in meshes { hair.append(m) }
        neck.addChild(part(hair, color, rim: true, name: "hair"))
    }

    // MARK: Fire

    /// Makes the flames, out, so that lighting them in a rally makes nothing.
    public func prepareFire() {
        guard fire == nil else { return }
        let fx = Entity()
        fx.name = "fire"
        for spot in Self.flameSpots {
            let f = Flame.make(width: 0.42, height: 0.62)
            f.position = spot
            fx.addChild(f)
            flames.append(f)
        }
        fx.isEnabled = false
        body.addChild(fx)
        fire = fx
    }

    /// Lights or puts out the flames: only shown and hidden, once they're made.
    public func setOnFire(_ on: Bool) {
        if on { prepareFire() }
        isOnFire = on
        if fire?.isEnabled != on { fire?.isEnabled = on }
        if on { flickerFire(0) }
    }

    /// Where the flames lick up: behind the shoulders, at the hips and off the feet.
    private static let flameSpots: [SIMD3<Float>] = [
        [0.3, 1.25, -0.16], [-0.3, 1.25, -0.16], [0, 1.45, -0.2], [0.34, 0.75, 0], [-0.34, 0.75, 0], [0.26, 0.05, 0.06], [-0.26, 0.05, 0.06],
        [0, 0.05, -0.28],
    ]

    /// Moves the flames, `t` seconds on.
    public func flickerFire(_ t: Float) {
        guard isOnFire else { return }
        for (i, f) in flames.enumerated() {
            let k = Float(i)
            let tall = 1 + 0.26 * sinf(t * (9 + k) + k * 1.9)
            f.scale = [1.12 - 0.12 * tall, tall, 1.12 - 0.12 * tall]
            f.orientation = simd_quatf(angle: 0.14 * sinf(t * 7 + k * 2.3), axis: [0, 0, 1])
        }
    }

    // MARK: Posing

    /// Sets a procedural pose. `phase` 0...1 is a cycle for `run` and `shuffle`, progress otherwise.
    public func pose(_ p: Pose, phase: Float) {
        currentPose = p
        currentPhase = phase
        currentOfficialPose = nil
        apply(PoseLibrary.spec(p, phase: phase))
    }

    /// Sets an official's pose. Side signals are toward the official's right; `mirrored` gives the
    /// left-handed one, toward their left.
    public func pose(_ p: OfficialPose, phase: Float, mirrored: Bool) {
        currentOfficialPose = p
        currentPhase = phase
        currentMirrored = mirrored
        let spec = PoseLibrary.official(p, phase: phase)
        apply(mirrored ? spec.mirrored : spec)
    }

    func apply(_ s: PoseSpec) {
        body.position = .zero
        pelvis.position = [0, Dim.hipY, s.forward]
        pelvis.orientation = simd_quatf(angle: s.pelvisPitch, axis: [1, 0, 0])
        spine.orientation = simd_quatf(angle: s.spineTwist, axis: [0, 1, 0])
            * simd_quatf(angle: s.spineLean, axis: [1, 0, 0])
        neck.orientation = simd_quatf(angle: -s.headPitch, axis: [1, 0, 0])
        for side in 0..<2 {
            let arm = side == 0 ? s.armL : s.armR
            let leg = side == 0 ? s.legL : s.legR
            let su = Self.aim(arm.upper)
            shoulder[side].orientation = su
            elbow[side].orientation = su.inverse * Self.aim(arm.lower)
            let hu = Self.aim(leg.upper)
            let kq = Self.aim(leg.lower)
            hip[side].orientation = hu
            knee[side].orientation = hu.inverse * kq
            // Feet stay level with the pelvis, toes tipped by `toePoint`.
            ankle[side].orientation = kq.inverse * simd_quatf(angle: s.toePoint, axis: [1, 0, 0])
            let shown = side == 0 ? s.fingersL : s.fingersR
            // One finger is the index; two, the index and middle; four, the open hand.
            let order = shown == 1 ? [1] : shown == 2 ? [1, 2] : Array(0..<min(shown, 4))
            for (i, f) in fingers[side].enumerated() where f.isEnabled != order.contains(i) {
                f.isEnabled = order.contains(i)
            }
        }
        if let card {
            if card.isEnabled != s.showCard { card.isEnabled = s.showCard }
            // Upright and facing the way the chest does.
            card.orientation = Self.aim(s.armR.lower).inverse
        }
        if let flag {
            // The flag on along the forearm, or held along `flagDir` (in the torso's frame).
            flag.orientation = s.flagDir.map { Self.aim(s.armR.lower).inverse * Self.aim($0) } ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        }
        armPose = (0..<2).map { (shoulder[$0].orientation, elbow[$0].orientation) }
        if armWobble != 0 { wobble() }
        // Ground the lowest point.
        let minY = probes.map { $0.position(relativeTo: entity).y }.min() ?? 0
        body.position.y = -minY
    }

    /// How far `compressLanding` has them down.
    public private(set) var compression: Float = 0

    /// Compress around the soles on landing. Scale the grounding offset with the body
    /// so a held pose stays planted even on frames where its joints do not change.
    public func compressLanding(_ amount: Float) {
        compression = amount
        let y = 1 - 0.14 * amount
        guard body.scale.y != y else { return }
        body.position.y *= y / body.scale.y
        let width = 1 + 0.075 * amount
        body.scale = [width, y, width]
    }

    private func wobble() {
        guard armPose.count == 2 else { return }
        for side in 0..<2 {
            let a = side == 0 ? armWobble : -armWobble
            shoulder[side].orientation = armPose[side].shoulder * simd_quatf(angle: a, axis: [0, 0, 1])
            elbow[side].orientation = armPose[side].elbow * simd_quatf(angle: -2.4 * a, axis: [0, 0, 1])
        }
    }

    /// Puts a palm `weight` of the way from where the pose has it to `target`, in the world, as far as the arm
    /// goes: the shoulder and the elbow turn, the elbow staying out on its side. Setting a pose undoes it.
    public func reach(_ side: Int, to target: SIMD3<Float>, weight: Float) {
        guard weight > 0, armWobble == 0 else { return }
        let upper = Dim.upperArm, lower = Dim.forearm + Self.palm
        let root = shoulder[side].position
        let now = spine.convert(position: [0, -lower, 0], from: elbow[side])
        let bend = spine.convert(position: .zero, from: elbow[side]) - root
        let to = simd_mix(now, spine.convert(position: target, from: nil), SIMD3(repeating: min(weight, 1))) - root
        let length = simd_length(to)
        guard length > 1e-3 else { return }
        let way = to / length
        let far = min(max(length, abs(upper - lower) + 0.06), upper + lower - 0.002)
        // The elbow is off the line to the palm, on the side it was.
        var out = bend - way * simd_dot(bend, way)
        if simd_length(out) < 0.01 {
            let aside = SIMD3<Float>(side == 0 ? 1 : -1, -0.4, 0)
            out = aside - way * simd_dot(aside, way)
        }
        let along = (upper * upper - lower * lower + far * far) / (2 * far)
        let joint = way * along + simd_normalize(out) * max(upper * upper - along * along, 0).squareRoot()
        let turn = Self.aim(joint)
        shoulder[side].orientation = turn
        elbow[side].orientation = turn.inverse * Self.aim(way * far - joint)
    }

    /// The middle of the palm, down from the wrist.
    static let palm: Float = 0.04

    /// Where a hand is (0 the left, 1 the right), in the world.
    public func handPosition(_ side: Int) -> SIMD3<Float> {
        hands[side].convert(position: [0, -Self.palm, 0], to: nil)
    }

    /// The top of the head, in the world.
    public var headTop: SIMD3<Float> { neck.convert(position: [0, 0.2 + Dim.headR.y, 0], to: nil) }

    /// Turns the whole figure into a flat shape of one color, for an after-image of a player.
    public func flatten(to material: UnlitMaterial) {
        var stack: [Entity] = [entity]
        while let e = stack.popLast() {
            for c in e.children where c.name == "outline" { c.removeFromParent() }
            stack.append(contentsOf: e.children)
            if let m = e as? ModelEntity, let count = m.model?.materials.count {
                m.model?.materials = Array(repeating: material, count: count)
            }
        }
    }

    /// The rotation taking a hanging segment (pointing −y) to point along `d`.
    nonisolated static func aim(_ d: SIMD3<Float>) -> simd_quatf {
        let n = simd_normalize(d)
        let down = SIMD3<Float>(0, -1, 0)
        if simd_dot(n, down) < -0.9999 { return simd_quatf(angle: .pi, axis: [1, 0, 0]) }
        return simd_quatf(from: down, to: n)
    }
}
