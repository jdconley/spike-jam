import Foundation
import RealityKit
import simd
import SpikeCore

/// Draws the match's big plays (thumb controls spec §3): the effect and the camera of the one on now. It
/// reads nothing but the state (`GameState.bigPlay`), so a phone that rejoins, or whose prediction is
/// corrected, shows what the match says: a play that's taken back is gone at once.
@MainActor
final class BigPlayDirector {
    let root = Entity()
    let screen = BigPlayScreen()
    /// The play on now, and its effect.
    private(set) var play: BigPlay?
    private(set) var effect: EffectID?
    /// How far through the effect it is, 0...1; past 1 while the camera comes back.
    private(set) var u: Double = 0
    /// The sounds called for since they were last taken.
    private var cues: [Sounds.Cue] = []
    private var landed = false
    /// How far from the usual shot the camera is, 0...1.
    private(set) var weight: Float = 0

    /// Reduce Motion: no camera flight, and only effects without one.
    var reduceMotion: () -> Bool = { false }
    /// `-bigplay`: every play of its pool gets this effect.
    var forced: EffectID?

    private let effects: [EffectID: any BigPlayEffect]
    private var stage: EffectStage?
    private var camera: BigPlayCamera?
    /// The play's own shot, as last drawn: where the camera is, or is going in to.
    private(set) var own: CameraShot?
    private var cuts = false
    private var still = false
    private var warming: Int? = 0

    init() {
        root.name = "BigPlays"
        effects = Dictionary(uniqueKeysWithValues: EffectID.allCases.map { ($0, Self.make($0)) })
        for e in EffectID.allCases { root.addChild(effects[e]!.root) }
    }

    static func make(_ id: EffectID) -> any BigPlayEffect {
        switch id {
        case .crater: CraterEffect()
        case .comet: CometEffect()
        case .comic: ComicEffect()
        case .floorCam: FloorCamEffect()
        case .confetti: ConfettiEffect()
        case .feather: FeatherEffect()
        case .paperPlane: PaperPlaneEffect()
        case .sneaky: SneakyEffect()
        case .bubble: BubbleEffect()
        case .pinball: PinballEffect()
        case .wobble: WobbleEffect()
        case .ricochet: RicochetEffect()
        case .brickWall: BrickWallEffect()
        case .giantHands: GiantHandsEffect()
        case .gate: GateEffect()
        case .underNetCam: UnderNetCamEffect()
        case .sparks: SparksEffect()
        case .glass: GlassEffect()
        case .lightning: LightningEffect()
        case .bullseye: BullseyeEffect()
        case .dizzy: DizzyEffect()
        case .campfire: CampfireEffect()
        case .skid: SkidEffect()
        case .echo: EchoEffect()
        case .ripple: RippleEffect()
        case .ballCam: BallCamEffect()
        case .pancake: PancakeEffect()
        case .goldenDrip: GoldenDripEffect()
        case .halo: HaloEffect()
        case .gem: GemEffect()
        case .ribbon: RibbonEffect()
        }
    }

    /// Takes a frame, with the players and the ball drawn for it: the play on now starts, goes on or ends.
    /// `base` is the usual shot; returns the one to draw.
    func frame(_ live: GameState, realTime: Double, scene: CourtScene, base: CameraShot, localSide: TeamSide?, size: CGSize) -> CameraShot {
        screen.size = size
        warm(base)
        guard let p = live.bigPlay else {
            end()
            return base
        }
        let age = realTime / Tuning.dt - Double(p.startStep)
        // Another play, not this one a step later or an inch over.
        if play.map({ $0.kind != p.kind || $0.bits != p.bits || $0.athlete != p.athlete }) ?? true {
            end()
            start(p, live, scene, base, localSide)
        }
        guard let stage, let effect else { return base }
        play = p
        stage.update(p, live)
        u = max(age, 0) / Double(EffectStage.life(p))
        let drawing = effects[effect]!
        weight = still ? 0 : BigPlayCamera.weight(p, age: age)
        if u < 1, !still {
            let aspect = Float(size.width / max(size.height, 1))
            let subjects = drawing.subjects
            if camera == nil { camera = BigPlayCamera(stage, subjects: subjects, aspect: aspect) }
            let now = drawing.shot(u) ?? camera!.shot(stage, subjects: subjects, u: u, aspect: aspect)
            if own == nil { cuts = BigPlayCamera.turn(base, now) > BigPlayCamera.easedTurn }
            own = now
            stage.framing = now
        }
        let shot = own.map { BigPlayCamera.drawn($0, over: base, weight: weight, cut: cuts) } ?? base
        stage.shot = shot
        if p.kind.endsPoint, !landed, u >= stage.landsAt {
            landed = true
            // Not one that came down before this phone was there to see it.
            if u < stage.landsAt + 0.2 {
                cues.append(.boom)
                if !effect.soundsAtStart { cues.append(.effect(effect)) }
            }
        }
        if u < 1 {
            drawing.frame(u)
        } else if drawing.root.isEnabled {
            drawing.end()
        }
        return shot
    }

    private func start(_ p: BigPlay, _ live: GameState, _ scene: CourtScene, _ base: CameraShot, _ localSide: TeamSide?) {
        warming = nil
        for e in effects.values { (e as? PooledEffect)?.cool() }
        still = reduceMotion()
        let id = forced.flatMap { Self.suits($0, p) ? $0 : nil } ?? BigPlayEffects.pick(p, reduceMotion: still)
        let up = (localSide ?? p.athlete.team).dir
        let s = EffectStage(p, state: live, scene: scene, up: up, shot: base, screen: screen)
        stage = s
        play = p
        effect = id
        camera = nil
        own = nil
        effects[id]!.start(p, in: s)
        landed = false
        guard live.step - p.startStep < Tuning.stepsPerSecond / 3 else { return }
        cues.append(.whoosh)
        // A point's crowd comes with the point.
        if !p.kind.endsPoint { cues += [.boom, .crowd(level: 0.8)] }
        if !p.kind.endsPoint || id.soundsAtStart { cues.append(.effect(id)) }
    }

    /// What to play now.
    func takeCues() -> [Sounds.Cue] {
        defer { cues = [] }
        return cues
    }

    // MARK: The players

    /// The winners cheer, and the losers by the ball can't believe it: once a big play's point is down and
    /// for good, until the huddle.
    static func reactions(_ s: GameState, realTime: Double, confirmed: Bool) -> [AthleteID: SceneMapping.PoseChoice] {
        guard let p = s.bigPlays.newest, p.kind.endsPoint, s.step >= p.startStep, s.bigPlay == nil || confirmed else { return [:] }
        switch s.phase {
        case .deadBall, .matchOver: break
        default: return [:]
        }
        func cycle(_ seconds: Double, _ id: AthleteID) -> Float {
            Float((realTime / seconds + Double(id.index) * 0.31).truncatingRemainder(dividingBy: 1))
        }
        var out: [AthleteID: SceneMapping.PoseChoice] = [:]
        var losers: [(id: AthleteID, far: Float)] = []
        for (id, m) in s.motion {
            if id.team == p.athlete.team {
                out[id] = .init(pose: .celebrate, phase: cycle(0.62, id))
            } else {
                losers.append((id, hypot(m.pos.x - p.spot.x, m.pos.z - p.spot.z)))
            }
        }
        for l in losers.sorted(by: { ($0.far, $0.id.index) < ($1.far, $1.id.index) }).prefix(2) {
            out[l.id] = .init(pose: .handsOnHead, phase: cycle(1.6, l.id))
        }
        return out
    }

    private static func suits(_ e: EffectID, _ p: BigPlay) -> Bool {
        switch e {
        case .campfire: p.kind.pool == .ace
        case .pancake: p.kind.pool == .dig
        default: BigPlayEffects.effects(p.kind.pool).contains(e)
        }
    }

    /// Everything it drew is gone.
    func end() {
        guard let effect else { return }
        if effects[effect]!.root.isEnabled { effects[effect]!.end() }
        screen.clear()
        stage = nil
        play = nil
        self.effect = nil
        camera = nil
        own = nil
        weight = 0
        u = 0
    }

    /// Nothing is drawn.
    var isClear: Bool { effects.values.allSatisfy { !$0.root.isEnabled } && screen.isClear }

    // MARK: Warming up

    /// Frames everything is drawn for, unseen, at the start, so that no effect's first frame is the first
    /// time its pieces are drawn.
    static let warmFrames = 30

    private func warm(_ shot: CameraShot) {
        guard let n = warming else { return }
        guard n < Self.warmFrames else {
            for e in effects.values { (e as? PooledEffect)?.cool() }
            warming = nil
            return
        }
        // In view, under the floor.
        let at = simd_mix(shot.position, shot.target, SIMD3(repeating: 0.95)) * [1, 0, 1] - [0, 0.4, 0]
        if n == 0 { for e in effects.values { (e as? PooledEffect)?.warm(at: at) } }
        warming = n + 1
    }
}
