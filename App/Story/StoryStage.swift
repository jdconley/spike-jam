import CoreText
import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore
import UIKit

/// The story's set: the same gym the matches are played in, with the cast on it, a ball, the lamp over
/// you and the banners you've won. `StoryHost` tells it what to show; it never decides anything.
@MainActor
final class StoryStage {
    let root = Entity()
    let court: CourtModel
    private let camera = PerspectiveCamera()
    private weak var arView: ARView?
    private var style: ArtStyle { court.style }

    private var rigs: [Actor: PlayerRig] = [:]
    private var shadows: [Actor: ModelEntity] = [:]
    private var looks: [Actor: PlayerLook] = [:]
    private var marks: [Actor: Mark] = [:]
    /// Where everyone is drawn, and turned.
    private(set) var places: [Actor: SIMD2<Float>] = [:]
    private var yaws: [Actor: Float] = [:]
    private var strides: [Actor: Float] = [:]

    private let ball: ModelEntity
    private let ballShadow: ModelEntity
    private let mop = Entity()
    private let beam: ModelEntity
    private let pool: ModelEntity
    private var motes: [ModelEntity] = []
    private var dust: [ModelEntity] = []
    private var dustAt: (spot: SIMD3<Float>, time: Double)?
    private var confetti: [ModelEntity] = []
    private var confettiFrom: Double?
    private(set) var banners: [Mission.ID: Entity] = [:]
    private var bannerState: [Mission.ID: BannerArt.State] = [:]
    private var bannerNumber = 0
    private var drop: (id: Mission.ID, time: Double)?

    private(set) var shot = CameraShot(position: [-9, 2, 9], target: [-4, 1.4, 0], fov: 40)
    private(set) var gameType: GameType = .mens
    var reduceMotion = false

    /// Turns you on the spot, for a look at the back of the shirt.
    var heroTurn: Float = 0

    /// The ball as a swing has it, over whatever someone's holding.
    var ballAt: SIMD3<Float>?
    private var ballSpin: Float = 0

    init(arView: ARView, hero: Hero) {
        self.arView = arView
        let style = ArtStyle.placeholder
        court = CourtModel(size: SceneMapping.courtSize, style: style)
        ball = MatchBall.make(radius: SceneMapping.ballRadius, style: style)
        var dark = ToonMaterial.flat(Palette.navy)
        dark.blending = .transparent(opacity: .init(floatLiteral: 0.4))
        ballShadow = ModelEntity(mesh: .generateCylinder(height: 0.004, radius: 0.2), materials: [dark])
        beam = EffectKit.clear(.frustum(y0: 0, y1: 9, r0: 1.9, r1: 0.22, sides: 28), [0.80, 0.90, 1])
        pool = EffectKit.clear(.frustum(y0: 0, y1: 0.006, r0: 1.9, r1: 1.9, sides: 36), [0.80, 0.90, 1])
        root.name = "StoryStage"
        root.addChild(court.entity)
        root.addChild(camera)
        for e in [ball, ballShadow, beam, pool] {
            e.isEnabled = false
            root.addChild(e)
        }
        buildMop()
        buildPieces()
        setHero(hero)
        arView.renderOptions.insert(.disableMotionBlur)
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(root)
        arView.scene.addAnchor(anchor)
        apply(shot)
    }

    // MARK: The cast

    /// You as you are now. Everyone else plays in the same game.
    func setHero(_ h: Hero) {
        if h.gameType != gameType || looks.isEmpty {
            gameType = h.gameType
            court.netHeight = h.gameType == .mens ? CourtModel.menNetHeight : CourtModel.womenNetHeight
            looks[.pip] = Hero.pip(h.gameType)
            looks[.sloane] = Hero.sloane(h.gameType)
            func extra(_ i: Int, _ team: ArtTeam) -> PlayerLook {
                let hair: [PlayerLook.HairStyle] = h.gameType == .mens ? [.buzz, .locs, .crop, .afro] : [.ponytail, .afro, .bun, .locs]
                return PlayerLook(skinTone: [2, 8, 4, 9][i], number: [11, 16, 8, 14][i], team: team, hair: hair[i], hairColor: [3, 0, 1, 0][i],
                                  gear: i.isMultiple(of: 2) ? [.kneePads] : [.kneePads, .armSleeves], shoeColor: i, build: i == 1 ? .broad : .average)
            }
            looks[.mate1] = extra(0, .home)
            looks[.mate2] = extra(1, .home)
            looks[.rival1] = extra(2, .away)
            looks[.rival2] = extra(3, .away)
            for a in Actor.allCases where a != .coach { drop(a) }
        }
        guard looks[.hero] != h.look else { return }
        looks[.hero] = h.look
        drop(.hero)
        if marks[.hero] != nil { _ = rig(.hero) }
    }

    private func drop(_ a: Actor) {
        rigs[a]?.entity.removeFromParent()
        rigs[a] = nil
        shadows[a] = nil
    }

    private func height(_ a: Actor) -> Float {
        let mens = gameType == .mens
        return switch a {
        case .hero: mens ? 1.93 : 1.82
        case .pip: mens ? 1.72 : 1.64
        case .coach: 1.76
        case .sloane: mens ? 1.98 : 1.87
        default: mens ? 1.95 : 1.84
        }
    }

    private func rig(_ a: Actor) -> PlayerRig {
        if let r = rigs[a] { return r }
        let r: PlayerRig
        if a == .coach {
            // The same coach as in Skills Camp.
            r = PlayerRig(official: OfficialLook(role: .coach, skinTone: 3, hair: .crop, hairColor: 1), heightM: height(a), style: style)
        } else {
            r = PlayerRig(look: looks[a]!, heightM: height(a), style: style)
        }
        var ink = ToonMaterial.flat(Palette.navy)
        ink.blending = .transparent(opacity: .init(floatLiteral: 0.4))
        let shadow = ModelEntity(mesh: .generateCylinder(height: 0.003, radius: 1), materials: [ink])
        shadow.scale = [0.5, 1, 0.32]
        shadow.position.y = 0.012
        r.entity.addChild(shadow)
        shadows[a] = shadow
        rigs[a] = r
        root.addChild(r.entity)
        return r
    }

    /// Puts people where a beat wants them. Whoever it doesn't mention stays.
    func place(_ new: [Actor: Mark], cut: Bool) {
        for (a, m) in new {
            if marks[a] == m { continue }
            let fresh = marks[a] == nil
            marks[a] = m
            _ = rig(a)
            if let from = m.from, !reduceMotion { places[a] = from } else if fresh || cut { places[a] = m.at }
            if fresh || cut { yaws[a] = nil }
        }
    }

    func clear() {
        marks = [:]
        for r in rigs.values { r.entity.isEnabled = false }
    }

    func act(of a: Actor) -> Act? { marks[a]?.act }

    func setAct(_ act: Act, of a: Actor) { marks[a]?.act = act }

    // MARK: Light

    func light(_ l: Lighting) {
        court.crowdLevel = l.crowd
        court.showsSky = l.isOutdoors
        arView?.environment.background = .color(Palette.color(l.sky))
        let lamp = l == .dark
        beam.isEnabled = lamp
        pool.isEnabled = lamp
        beam.fade(lamp ? 0.10 : 0)
        pool.fade(lamp ? 0.20 : 0)
        for m in motes { m.isEnabled = lamp && !reduceMotion }
    }

    // MARK: Props

    private func buildMop() {
        mop.addChild(EffectKit.toon(.frustum(y0: 0.06, y1: 1.5, r0: 0.018, r1: 0.018, sides: 8), [0.86, 0.66, 0.36], outline: 0.008))
        let head = EffectKit.toon(.box([0.42, 0.07, 0.16], center: [0, 0.045, 0]), Palette.paper, outline: 0.01)
        mop.addChild(head)
        mop.isEnabled = false
        root.addChild(mop)
    }

    private func buildPieces() {
        var rnd = Scatter(11)
        motes = EffectKit.many(26, EffectKit.flat(.sphere(radii: [0.012, 0.012, 0.012], segments: 5, rings: 3), [0.75, 0.84, 0.95]))
        dust = EffectKit.many(14, EffectKit.flat(.sphere(radii: [0.16, 0.12, 0.16], segments: 8, rings: 5), FX.dust, outline: 0.012))
        for (i, color) in FX.party.enumerated() {
            confetti += EffectKit.many(16, EffectKit.flat(.box([0.09, 0.006, 0.055]), color)).map { e in
                e.name = "confetti\(i)"
                return e
            }
        }
        for e in motes + dust + confetti {
            e.isEnabled = false
            root.addChild(e)
        }
        for m in motes { m.position = [rnd.signed() * 1.3, rnd.unit() * 3.4 + 0.2, rnd.signed() * 1.3] }
    }

    func puff(at p: SIMD3<Float>, time: Double) { dustAt = reduceMotion ? nil : (p, time) }

    func throwConfetti(at time: Double) { confettiFrom = reduceMotion ? nil : time }

    // MARK: Banners

    /// Hangs all eight, as far as you've got.
    func hang(_ states: [Mission.ID: BannerArt.State], number: Int, dropping: Mission.ID? = nil, time: Double = 0) {
        for id in Mission.ID.allCases {
            let state = states[id] ?? .locked
            if bannerState[id] != state || (id == .theJam && bannerNumber != number) {
                banners[id]?.removeFromParent()
                let e = BannerArt.make(Mission(id), state: state, number: number)
                banners[id] = e
                bannerState[id] = state
                root.addChild(e)
            }
            banners[id]?.position = Self.bannerSpot(id)
            banners[id]?.isEnabled = true
        }
        bannerNumber = number
        drop = reduceMotion ? nil : dropping.map { ($0, time) }
    }

    func takeDownBanners() {
        for b in banners.values { b.isEnabled = false }
        drop = nil
    }

    static func bannerSpot(_ id: Mission.ID) -> SIMD3<Float> {
        [-5.0 + (Float(id.number) - 4.5) * 1.5, 4.95, -3.4]
    }

    // MARK: Camera

    func apply(_ s: CameraShot) {
        shot = s
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = s.fov
        camera.look(at: s.target, from: s.position, relativeTo: nil)
    }

    private func spot(_ a: Actor) -> SIMD2<Float> { marks[a]?.at ?? [-4, 0] }

    private func facing(_ a: Actor) -> SIMD2<Float> {
        guard let m = marks[a] else { return [1, 0] }
        let to: SIMD2<Float> = switch m.look {
        case .actor(let b): spot(b)
        case .spot(let p): p
        case .camera: m.at + [0, 4]
        }
        let d = to - m.at
        return simd_length(d) > 0.05 ? simd_normalize(d) : [1, 0]
    }

    /// The camera at a beat's start and end. It stays on the near side of whoever's talking, so left is
    /// always left.
    func framing(_ f: Framing) -> (CameraShot, CameraShot) {
        /// In front of `a`, swung `turn` radians toward the near sideline.
        func front(_ a: Actor, _ turn: Float) -> SIMD2<Float> {
            let d = facing(a)
            func turned(_ k: Float) -> SIMD2<Float> { [d.x * cosf(k) - d.y * sinf(k), d.x * sinf(k) + d.y * cosf(k)] }
            return turned(turn).y > turned(-turn).y ? turned(turn) : turned(-turn)
        }
        switch f {
        case .close(let a):
            let p = spot(a), h = height(a), d = front(a, 0.62)
            // They look across the empty side of the frame, and clear the words below them.
            let side = facing(a) * 0.22
            func at(_ r: Float) -> CameraShot {
                CameraShot(position: [p.x + d.x * r, h * 0.90, p.y + d.y * r], target: [p.x + side.x, h * 0.76, p.y + side.y], fov: 34)
            }
            return (at(2.75), at(2.45))
        case .low(let a):
            let p = spot(a), h = height(a), d = front(a, 0.5), side = facing(a) * 0.3
            func at(_ r: Float, _ y: Float) -> CameraShot {
                CameraShot(position: [p.x + d.x * r, y, p.y + d.y * r], target: [p.x + side.x, h * 0.60, p.y + side.y], fov: 42)
            }
            return (at(3.5, 0.35), at(3.1, 0.5))
        case .two(let a, let b):
            let p = spot(a), q = spot(b), mid = (p + q) / 2
            let gap = max(simd_length(q - p), 1.2)
            let r = gap * 0.75 + 2.5
            func at(_ k: Float) -> CameraShot {
                CameraShot(position: [mid.x + k, 1.75, mid.y + r], target: [mid.x, 1.12, mid.y], fov: 38)
            }
            return (at(-0.25), at(0.25))
        case .wide:
            return (CameraShot(position: [-6.4, 2.5, 8.6], target: [-3.8, 1.5, 0], fov: 40),
                    CameraShot(position: [-5.2, 1.9, 7.6], target: [-3.7, 1.6, 0], fov: 40))
        case .gym:
            return (CameraShot(position: [-11.5, 4.4, 10.2], target: [-4.2, 1.2, 0], fov: 42),
                    CameraShot(position: [-9.6, 2.7, 8.6], target: [-4.3, 1.25, 0.3], fov: 40))
        case .net:
            let s = CameraShot(position: [-4.9, 1.55, 6.9], target: [-2.5, 2.15, 0.4], fov: 48)
            return (s, s)
        case .fixed(let a, let b):
            return (a, b)
        }
    }

    // MARK: A swing

    /// Where your swing starts, and where you leave the floor.
    static let swingStart: SIMD2<Float> = [-4.1, 0.6]
    static let swingEnd: SIMD2<Float> = [-1.35, 0.6]
    /// The ball lands deep on their side.
    static let swingLands: SIMD3<Float> = [6.2, SceneMapping.ballRadius, -1.4]
    nonisolated static let tossSeconds = 1.75
    private static let jumpSeconds = 0.42
    private(set) var swingContact: SIMD3<Float> = [-1.0, 3.1, 0.6]

    /// You on your way to the ball: `t` seconds after the toss, with contact at `tossSeconds`.
    func swing(at t: Double, hitting: Bool) {
        let r = rig(.hero)
        marks[.hero] = Mark(at: Self.swingStart, look: .spot([4, 0.6]), act: .holdBall)
        let T = Self.tossSeconds, up = Self.jumpSeconds
        let run = Curve.smooth(t, 0.45, T - up)
        let p = simd_mix(Self.swingStart, Self.swingEnd, SIMD2(repeating: run * 0.86 + 0.14 * Curve.line(t, T - up, T + 0.3)))
        var lift: Float = 0
        if t > T - up {
            let u = Float((t - T) / up)
            lift = max(0, 0.78 * (1 - u * u))
        }
        r.entity.isEnabled = true
        r.entity.position = [p.x, lift, p.y]
        r.entity.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
        places[.hero] = p
        yaws[.hero] = .pi / 2
        shadows[.hero]?.position.y = (0.012 - lift) / r.scale
        r.compressLanding(t > T + up ? SceneMapping.landingCompression(ticksSince: (t - T - up) / Tuning.dt) : 0)
        switch t {
        case ..<0.4: r.pose(.serve, phase: Float(0.14 * max(t, 0) / 0.4))
        case ..<(T - up - 0.22): r.pose(.run, phase: (Float(run) * 1.9).truncatingRemainder(dividingBy: 1))
        case ..<(T - up): r.pose(.approach, phase: Curve.line(t, T - up - 0.22, T - up))
        case ..<(T - 0.24): r.pose(.jump, phase: Curve.line(t, T - up, T - 0.24))
        case ..<T: r.pose(.spikeSwing, phase: 0.5 * Curve.line(t, T - 0.24, T))
        case ..<(T + up): r.pose(.spikeSwing, phase: 0.5 + 0.5 * Curve.line(t, T, T + 0.22))
        default: r.pose(.idle, phase: 0)
        }
        if abs(t - T) < 0.02 { swingContact = r.handPosition(1) + [0.12, 0.06, 0] }

        // The ball: up out of the hand, down to the hand, and then whatever the thumb made of it.
        let start = SIMD3<Float>(Self.swingStart.x + 0.45, 1.25, Self.swingStart.y - 0.1)
        if t <= 0 {
            ballAt = r.handPosition(0) + [0, SceneMapping.ballRadius, 0]
        } else if t <= T || !hitting {
            let g: Float = 9.8, time = Float(t), total = Float(T)
            let v = (swingContact.y - start.y) / total + g * total / 2
            let k = time / total
            ballAt = [start.x + (swingContact.x - start.x) * min(k, 1.25), max(start.y + v * time - g * time * time / 2, SceneMapping.ballRadius),
                      start.z + (swingContact.z - start.z) * k]
        } else {
            let k = Float(min((t - T) / Self.flightSeconds, 1))
            var p = simd_mix(swingContact, Self.swingLands, SIMD3(repeating: k))
            let after = t - T - Self.flightSeconds
            if after > 0 {
                // Off the floor, over the stands.
                p += [Float(after) * 9, max(Float(after) * 7 - Float(after * after) * 5, 0), Float(after) * -3]
            }
            ballAt = p
        }
    }

    nonisolated static let flightSeconds = 0.30

    // MARK: Every frame

    func frame(time t: Double, dt: Double) {
        for (a, m) in marks {
            let r = rig(a)
            if a == .hero, ballAt != nil, swinging { continue }
            r.entity.isEnabled = true
            var p = places[a] ?? m.at
            let gap = m.at - p, far = simd_length(gap)
            let walking = far > 0.04
            if walking {
                let speed: Float = far > 2.5 ? 3.2 : 1.9
                p += gap / far * min(far, speed * Float(dt))
                strides[a] = ((strides[a] ?? 0) + speed * Float(dt) / (SceneMapping.strideLength(.run) * r.scale)).truncatingRemainder(dividingBy: 1)
            }
            places[a] = p
            let heading: SIMD2<Float>
            if walking {
                heading = gap / far
            } else {
                switch m.look {
                case .actor(let b): heading = (places[b] ?? marks[b]?.at ?? p + [1, 0]) - p
                case .spot(let s): heading = s - p
                case .camera: heading = [shot.position.x - p.x, shot.position.z - p.y]
                }
            }
            let want = simd_length(heading) > 0.05 ? SceneMapping.yaw(facing: Vec2(x: heading.x, z: heading.y)) : yaws[a] ?? 0
            let yaw = SceneMapping.lerpAngle(yaws[a] ?? want, want, min(1, Float(dt) * 9))
            yaws[a] = yaw
            var sway: Float = 0
            if m.act == .mop, !reduceMotion { sway = sinf(Float(t) * 0.8) * 0.25 }
            r.entity.position = [p.x, 0, p.y]
            r.entity.orientation = simd_quatf(angle: yaw + sway + (a == .hero ? heroTurn : 0), axis: [0, 1, 0])
            shadows[a]?.position.y = 0.012
            r.compressLanding(0)
            let off = Double(Self.offset(a))
            func cycle(_ seconds: Double) -> Float { reduceMotion ? 0 : Float((t / seconds + off).truncatingRemainder(dividingBy: 1)) }
            if walking {
                r.pose(.run, phase: strides[a] ?? 0)
            } else {
                switch m.act {
                case .idle: r.pose(.idle, phase: cycle(3.2))
                case .talk: r.pose(.talk, phase: cycle(1.5))
                case .crossed: r.pose(.armsCrossed, phase: cycle(3.4))
                case .mop: r.pose(.mop, phase: cycle(1.7))
                case .cheer:
                    let c = cycle(0.62)
                    r.pose(.celebrate, phase: c)
                    r.entity.position.y = reduceMotion ? 0 : max(0, sinf(c * 2 * .pi)) * 0.16
                    shadows[a]?.position.y = (0.012 - r.entity.position.y) / r.scale
                case .despair: r.pose(.handsOnHead, phase: cycle(2.2))
                case .ready: r.pose(.shuffle, phase: cycle(1.1))
                case .holdBall: r.pose(.serve, phase: 0)
                }
            }
        }
        for (a, r) in rigs where r.entity.isEnabled && (marks[a] == nil || blocksShot(a)) { r.entity.isEnabled = false }
        drawMop()
        drawBall(dt)
        drawLamp(t)
        drawDust(t)
        drawConfetti(t)
        drawBanners(t)
        if !reduceMotion, court.crowdLevel > 0 { court.animateCrowd(time: t, cheering: confettiFrom != nil) }
    }

    /// Whoever a close-up is of. Anyone else that near the lens is out of the shot.
    var subject: Actor?

    private func blocksShot(_ a: Actor) -> Bool {
        guard let subject, a != subject, let p = places[a] else { return false }
        let eye = SIMD2<Float>(shot.position.x, shot.position.z)
        if simd_distance(p, eye) < 2 { return true }
        // Or stands between the lens and them.
        guard let face = places[subject] else { return false }
        let way = face - eye, far = simd_length(way)
        guard far > 0.1 else { return false }
        let along = simd_dot(p - eye, way / far)
        return along < far - 0.25 && simd_distance(p, eye + way / far * along) < 0.6
    }

    /// Your swing is on: `swing(at:hitting:)` has you, not your mark.
    var swinging = false

    private static func offset(_ a: Actor) -> Float {
        switch a {
        case .hero: 0
        case .pip: 0.37
        case .coach: 0.61
        case .sloane: 0.2
        case .mate1: 0.83
        case .mate2: 0.45
        case .rival1: 0.7
        case .rival2: 0.12
        }
    }

    private func drawMop() {
        guard marks[.hero]?.act == .mop, !swinging, let r = rigs[.hero] else { return mop.hide() }
        let top = (r.handPosition(0) + r.handPosition(1)) / 2
        let d = r.entity.orientation.act([0, 0, 1])
        let foot = SIMD3<Float>(top.x, 0, top.z) + d * 0.62
        let along = simd_normalize(top - foot)
        let lean = simd_quatf(from: [0, 1, 0], to: along)
        mop.put(foot, turn: lean)
    }

    private func drawBall(_ dt: Double) {
        var p = ballAt
        var held = false
        if p == nil, let holder = marks.first(where: { $0.value.act == .holdBall })?.key, let r = rigs[holder] {
            p = r.handPosition(0) + [0, SceneMapping.ballRadius + 0.01, 0]
            held = true
        }
        guard let p else {
            ball.hide()
            ballShadow.hide()
            return
        }
        if !held { ballSpin += Float(dt) * 7 }
        ball.put(p, turn: simd_quatf(angle: ballSpin, axis: simd_normalize([0.2, 0.3, -1])))
        let s = max(0.3, 1 - p.y / 8)
        ballShadow.put([p.x, 0.006, p.z], scale: [s, 1, s])
    }

    private func drawLamp(_ t: Double) {
        guard beam.isEnabled else { return }
        let p = places[.hero] ?? [-4.6, 0.6]
        beam.position = [p.x, 0, p.y]
        pool.position = [p.x, 0.008, p.y]
        for (i, m) in motes.enumerated() where m.isEnabled {
            let k = Float(i)
            let drift = Float(t) * 0.05
            let a = k * 2.4 + drift * (1 + k.truncatingRemainder(dividingBy: 3))
            let r = 0.35 + 0.9 * (k * 0.618).truncatingRemainder(dividingBy: 1)
            let y = (k * 0.37 + drift * 1.6).truncatingRemainder(dividingBy: 3.6) + 0.1
            m.position = [p.x + cosf(a) * r, y, p.y + sinf(a) * r]
        }
    }

    private func drawDust(_ t: Double) {
        guard let d = dustAt else { return }
        let u = (t - d.time) / 0.55
        guard u < 1 else {
            for e in dust { e.hide() }
            dustAt = nil
            return
        }
        for (i, e) in dust.enumerated() {
            let a = Float(i) / Float(dust.count) * 2 * .pi
            let r = 0.2 + 1.5 * Curve.out(u, 0, 1)
            e.put(d.spot + [cosf(a) * r, 0.1 + 0.5 * Curve.out(u, 0, 1), sinf(a) * r], scale: 1.1 * (1 - Curve.smooth(u, 0.3, 1)))
        }
    }

    private func drawConfetti(_ t: Double) {
        guard let from = confettiFrom else { return }
        let age = Float(t - from)
        guard age < 6.5 else {
            for e in confetti { e.hide() }
            confettiFrom = nil
            return
        }
        for (i, e) in confetti.enumerated() {
            let k = Float(i)
            let a = k * 2.399, r = 0.5 + 4.2 * (k * 0.618).truncatingRemainder(dividingBy: 1)
            let fall = age * (1.0 + 0.35 * (k * 0.31).truncatingRemainder(dividingBy: 1))
            let y = 6.4 + 1.6 * (k * 0.77).truncatingRemainder(dividingBy: 1) - fall * 1.15
            guard y > 0.02 else { e.put([-4 + cosf(a) * r, 0.02, sinf(a) * r], scale: 1 - Curve.smooth(Double(age), 5.2, 6.4)); continue }
            e.put([-4 + cosf(a) * r + sinf(age * 2.2 + k) * 0.16, y, sinf(a) * r],
                  turn: simd_quatf(angle: age * 5 + k, axis: simd_normalize([sinf(k), 0.4, cosf(k)])))
        }
    }

    private func drawBanners(_ t: Double) {
        for (id, b) in banners where b.isEnabled {
            var p = Self.bannerSpot(id)
            let k = Float(id.number)
            var swing: Float = reduceMotion ? 0 : sinf(Float(t) * 0.7 + k) * 0.02
            if let drop, drop.id == id {
                let u = t - drop.time
                // Down out of the rafters on its ropes, and settling.
                p.y += 5 * (1 - Curve.pop(u, 0.5, 1.15))
                swing += 0.22 * Curve.line(u, 0.5, 0.7) * expf(-Float(max(u - 0.7, 0)) * 1.6) * sinf(Float(u) * 6)
                if u > 5 { self.drop = nil }
            }
            b.position = p
            b.orientation = simd_quatf(angle: swing, axis: [0, 0, 1])
        }
    }
}

/// The banners you win, one a chapter: printed cloth with a swallowtail, hung from the roof.
@MainActor
enum BannerArt {
    enum State: Equatable { case locked, next, won }

    static let width: Float = 1.34
    static let height: Float = 1.9

    static func make(_ mission: Mission, state: State, number: Int) -> Entity {
        let e = Entity()
        e.name = "banner-\(mission.id.rawValue)"
        let w = width / 2, h = height / 2
        var cloth = LowPolyMesh()
        // Two leaves meeting on the notch, so the tails are cut out of the print as well.
        func point(_ x: Float, _ y: Float) -> (SIMD3<Float>, SIMD2<Float>) { ([x, y, 0], [(x + w) / width, (y + h) / height]) }
        let corners = [point(-w, h), point(w, h), point(w, -h), point(0, -h + 0.26), point(-w, -h)]
        for c in corners {
            cloth.positions.append(c.0)
            cloth.normals.append([0, 0, 1])
            cloth.uvs.append(c.1)
        }
        cloth.indices = [0, 4, 3, 0, 3, 1, 1, 3, 2]
        var m = UnlitMaterial(applyPostProcessToneMap: false)
        if let image = print(mission, state: state, number: number),
           let texture = try? TextureResource(image: image, options: .init(semantic: .color)) {
            m.color = .init(tint: .white, texture: .init(texture))
        } else {
            m.color = .init(tint: Palette.color(state == .won ? Palette.pink : Palette.navy))
        }
        m.faceCulling = .none
        e.addChild(ModelEntity(mesh: cloth.resource(), materials: [m]))
        var rig = LowPolyMesh.rod(from: [-w - 0.08, h, 0], to: [w + 0.08, h, 0], radius: 0.035)
        for x in [-w * 0.8, w * 0.8] { rig.append(.rod(from: [x, h, 0], to: [x, h + 7, 0], radius: 0.012, sides: 4)) }
        e.addChild(EffectKit.flat(rig, state == .locked ? [0.25, 0.28, 0.5] : Palette.paper))
        return e
    }

    private static func print(_ mission: Mission, state: State, number: Int) -> CGImage? {
        let w = 268, h = 380
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        func color(_ c: SIMD3<Float>, _ a: CGFloat = 1) -> CGColor { UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: a).cgColor }
        let last = mission.id == .theJam
        let cloth: SIMD3<Float>, ink: SIMD3<Float>, trim: SIMD3<Float>
        switch state {
        case .won: (cloth, ink, trim) = last ? (Palette.mint, Palette.navy, Palette.pink) : mission.isClassic ? (Palette.cobalt, Palette.paper, Palette.mint) : (Palette.pink, Palette.paper, Palette.navy)
        case .next: (cloth, ink, trim) = (Palette.paper, Palette.navy, Palette.mint)
        case .locked: (cloth, ink, trim) = ([0.09, 0.11, 0.33], [0.30, 0.35, 0.66], [0.14, 0.17, 0.42])
        }
        let size = CGSize(width: w, height: h)
        g.setFillColor(color(cloth))
        g.fill(CGRect(origin: .zero, size: size))
        g.setFillColor(color(trim))
        g.fill(CGRect(x: 0, y: h - 34, width: w, height: 34))
        g.setFillColor(color(ink, 0.12))
        g.addLines(between: [CGPoint(x: 0, y: 90), CGPoint(x: w, y: 190), CGPoint(x: w, y: 250), CGPoint(x: 0, y: 150)])
        g.fillPath()
        func draw(_ s: String, _ points: CGFloat, y: CGFloat, _ c: SIMD3<Float>) {
            var fontSize = points
            var line: CTLine
            var bounds: CGRect
            repeat {
                let font = CTFontCreateWithName("AvenirNextCondensed-HeavyItalic" as CFString, fontSize, nil)
                line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(c),
                ]))
                bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                fontSize *= 0.92
            } while bounds.width > CGFloat(w) - 26 && fontSize > 10
            g.textPosition = CGPoint(x: CGFloat(w) / 2 - bounds.midX, y: y - bounds.midY)
            CTLineDraw(line, g)
        }
        // The last one carries your number.
        draw(last && state == .won ? "\(number)" : "\(mission.id.number)", 190, y: 238, ink)
        let words = mission.title.split(separator: " ").map(String.init)
        if words.count == 2, mission.title.count > 8 {
            draw(words[0], 50, y: 136, ink)
            draw(words[1], 50, y: 92, ink)
        } else {
            draw(mission.title, 56, y: 112, ink)
        }
        return g.makeImage()
    }
}
