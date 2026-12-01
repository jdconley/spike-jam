import RealityKit
import simd
import SpikeCore

/// The big plays' effects, made once and shared by every match. They take a while to make, so they're made
/// one at a time, some frames apart, while a match stands between rallies, and not at all with big plays
/// off; one that's called for before that is made on the spot.
@MainActor
final class EffectPool {
    static let shared = EffectPool()

    let root = Entity()
    private var made: [EffectID: any BigPlayEffect] = [:]
    /// The one being drawn unseen for the first time, and for how many frames.
    private var warming: (effect: any BigPlayEffect, frames: Int)?
    private var frames = 0
    /// Made in parts, and not all of it made yet.
    private var building: EffectID?
    /// Whose match they're drawn in.
    private(set) weak var owner: BigPlayDirector?

    /// A match's first frames are its own.
    static let firstFrame = 30
    /// Frames each is drawn unseen for, so that its first frame in a play isn't the first time it's drawn.
    static let warmFrames = 3

    /// A slam's, whatever the effect.
    private(set) lazy var dust: ImpactDust = {
        let d = ImpactDust()
        root.addChild(d.root)
        return d
    }()

    init() { root.name = "BigPlays" }

    var isComplete: Bool { made.count == EffectID.allCases.count && building == nil }
    var count: Int { made.count }

    func effect(_ id: EffectID) -> any BigPlayEffect {
        if let e = made[id] { return e }
        let e = Self.make(id)
        made[id] = e
        root.addChild(e.root)
        return e
    }

    /// Nothing is drawn.
    var isClear: Bool { made.values.allSatisfy { !$0.root.isEnabled } && !dust.root.isEnabled }

    /// A frame of a match seen from `shot`: makes the next, if it's time for that.
    func prepare(_ s: GameState, _ shot: CameraShot) {
        frames += 1
        guard s.settings.bigPlays != .off, frames > Self.firstFrame, warming != nil || !isComplete else { return }
        if s.phase == .rally || s.bigPlay != nil {
            stopWarming()
            return
        }
        if let w = warming {
            // In parts, some of them.
            if (w.effect as? PooledEffect)?.makeMore() == true {
                (w.effect as? PooledEffect)?.warm(at: Self.unseen(shot))
                return
            }
            building = nil
            if w.frames < Self.warmFrames {
                warming!.frames += 1
            } else {
                stopWarming()
            }
            return
        }
        // One a rally interrupted, first.
        guard let next = building ?? EffectID.allCases.first(where: { made[$0] == nil }) else { return }
        building = next
        let e = effect(next)
        (e as? PooledEffect)?.warm(at: Self.unseen(shot))
        warming = (e, 0)
    }

    /// In view, under the floor.
    private static func unseen(_ shot: CameraShot) -> SIMD3<Float> {
        simd_mix(shot.position, shot.target, SIMD3(repeating: 0.95)) * [1, 0, 1] - [0, 0.4, 0]
    }

    func stopWarming() {
        guard let w = warming else { return }
        (w.effect as? PooledEffect)?.cool()
        warming = nil
    }

    /// Into `director`'s match's scene: nothing of the last one's is up, and its first frames are its own
    /// again.
    func attach(to parent: Entity, for director: BigPlayDirector) {
        clear()
        owner = director
        parent.addChild(root)
    }

    /// Out of it, if it's still the one they're in.
    func detach(from director: BigPlayDirector) {
        guard owner === director else { return }
        clear()
        owner = nil
        root.removeFromParent()
    }

    private func clear() {
        stopWarming()
        for e in made.values where e.root.isEnabled { e.end() }
        dust.hide()
        frames = 0
    }

    private static func make(_ id: EffectID) -> any BigPlayEffect {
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
}
