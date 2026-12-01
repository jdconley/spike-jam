import Foundation
import RealityKit
import simd
import SpikeCore

/// Draws the match's big plays (thumb controls spec §3): the effect and the camera of the one on now. It
/// reads nothing but the state (`GameState.bigPlay`), so a phone that rejoins, or whose prediction is
/// corrected, shows what the match says: a play that's taken back is gone at once.
@MainActor
final class BigPlayDirector {
    let screen = BigPlayScreen()
    /// The play on now, and its effect.
    private(set) var play: BigPlay?
    private(set) var effect: EffectID?
    /// How far through the effect it is, 0...1; past 1 while the camera comes back.
    private(set) var u: Double = 0
    /// The sounds called for since they were last taken.
    private var cues: [Sounds.Cue] = []
    /// How far from the usual shot the camera is, 0...1.
    private(set) var weight: Float = 0

    /// Reduce Motion: no camera flight, and only effects without one.
    var reduceMotion: () -> Bool = { false }
    /// `-bigplay`: every play of its pool gets this effect.
    var forced: EffectID?

    /// The effects, which every match shares.
    private let pool: EffectPool
    private var stage: EffectStage?
    private var camera: BigPlayCamera?
    /// The play's own shot, as last drawn: where the camera is, or is going in to.
    private(set) var own: CameraShot?
    private var cuts = false
    private var still = false
    /// The newest play whose sounds were called for, and whether its landing's were.
    private var once = PlayLatch()
    private var landed = false
    /// What the camera keeps in view, filled again each frame.
    private var subjects: [SIMD3<Float>] = []
    private var reactions = PlayReactions()

    init(pool: EffectPool = .shared) {
        self.pool = pool
    }

    /// Puts what's drawn into a scene.
    func attach(to parent: Entity) {
        pool.clear()
        parent.addChild(pool.root)
    }

    /// Takes a frame, with the players and the ball drawn for it: the play on now starts, goes on or ends.
    /// `base` is the usual shot; returns the one to draw.
    func frame(_ live: GameState, realTime: Double, scene: CourtScene, base: CameraShot, localSide: TeamSide?, size: CGSize) -> CameraShot {
        screen.size = size
        pool.prepare(live, base)
        guard let p = live.bigPlay else {
            end()
            return base
        }
        let age = realTime / Tuning.dt - Double(p.startStep)
        // Another play, not this one a step later or an inch over.
        if play.map({ !$0.isSame(as: p) }) ?? true {
            end()
            start(p, live, scene, base, localSide)
        }
        guard let stage, let effect else { return base }
        play = p
        stage.update(p, live)
        u = max(age, 0) / Double(EffectStage.life(p))
        let drawing = pool.effect(effect)
        // A clock that goes back (a guest's) can be before its end again.
        if u < 1, !drawing.root.isEnabled { drawing.start(p, in: stage) }
        weight = still ? 0 : BigPlayCamera.weight(p, age: age)
        if u < 1, !still {
            subjects.removeAll(keepingCapacity: true)
            drawing.subjects(&subjects)
            if camera == nil { camera = BigPlayCamera(stage, subjects: subjects, aspect: stage.aspect) }
            let now = drawing.shot(u) ?? camera!.shot(stage, subjects: &subjects, u: u, aspect: stage.aspect)
            if own == nil { cuts = BigPlayCamera.turn(base, now) > BigPlayCamera.easedTurn }
            own = now
            stage.framing = now
        }
        let shot = own.map { BigPlayCamera.drawn($0, over: base, weight: weight, cut: cuts) } ?? base
        stage.shot = shot
        if p.kind.endsPoint, !landed, u >= stage.landsAt {
            landed = true
            // Not one that came down before this phone was there to see it.
            if u < stage.landsAt + 0.2, once.lands(p) {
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
        pool.stopWarming()
        still = reduceMotion()
        let id = forced.flatMap { Self.suits($0, p) ? $0 : nil } ?? BigPlayEffects.pick(p, reduceMotion: still)
        let up = (localSide ?? p.athlete.team).dir
        let s = EffectStage(p, state: live, scene: scene, up: up, shot: base, screen: screen, still: still)
        stage = s
        play = p
        effect = id
        camera = nil
        own = nil
        pool.effect(id).start(p, in: s)
        landed = false
        // A play a correction turns into another has been heard.
        guard once.starts(p), live.step - p.startStep < Tuning.stepsPerSecond / 3 else { return }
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
    /// for good, until the huddle. `confirmed` is the newest play known to be for good.
    func reactions(_ s: GameState, realTime: Double, confirmed: BigPlay?) -> [AthleteID: SceneMapping.PoseChoice] {
        reactions.update(s, realTime: realTime, confirmed: confirmed)
        return reactions.poses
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
        let drawing = pool.effect(effect)
        if drawing.root.isEnabled { drawing.end() }
        screen.clear()
        stage = nil
        play = nil
        self.effect = nil
        camera = nil
        own = nil
        weight = 0
        u = 0
    }

    /// A new match: its steps start over.
    func startOver() {
        end()
        once = PlayLatch()
        cues = []
    }

    /// Nothing is drawn.
    var isClear: Bool { pool.isClear && screen.isClear }
}

/// Tells a play from the same one corrected: a correction moves it a few steps at most, or turns it into
/// another kind, and two plays are never as near each other as that.
struct PlayLatch {
    private var started: Int?
    private var landed: Int?

    private static func isNew(_ p: BigPlay, _ last: Int?) -> Bool { last.map { abs(p.startStep - $0) >= 30 } ?? true }

    /// True once for each play.
    mutating func starts(_ p: BigPlay) -> Bool {
        defer { started = p.startStep }
        return Self.isNew(p, started)
    }

    /// True once for each, as it lands.
    mutating func lands(_ p: BigPlay) -> Bool {
        defer { landed = p.startStep }
        return Self.isNew(p, landed)
    }
}

/// How the players take a big play's point. Who does is settled once; after that only the poses move on.
@MainActor
private struct PlayReactions {
    private(set) var poses: [AthleteID: SceneMapping.PoseChoice] = [:]
    private var play: BigPlay?

    mutating func update(_ s: GameState, realTime: Double, confirmed: BigPlay?) {
        let over = switch s.phase {
        case .deadBall, .matchOver: true
        default: false
        }
        guard over, let p = s.bigPlays.newest, p.kind.endsPoint, s.step >= p.startStep, let confirmed, p.isSame(as: confirmed) else {
            if play != nil {
                play = nil
                poses.removeAll(keepingCapacity: true)
            }
            return
        }
        if play.map({ !$0.isSame(as: p) }) ?? true {
            play = p
            poses.removeAll(keepingCapacity: true)
            for id in s.motion.keys where id.team == p.athlete.team { poses[id] = .init(pose: .celebrate, phase: 0) }
            let losers = s.motion.filter { $0.key.team != p.athlete.team }
                .map { (id: $0.key, far: hypot($0.value.pos.x - p.spot.x, $0.value.pos.z - p.spot.z)) }
                .sorted { ($0.far, $0.id.index) < ($1.far, $1.id.index) }
            for l in losers.prefix(2) { poses[l.id] = .init(pose: .handsOnHead, phase: 0) }
        }
        var i = poses.startIndex
        while i != poses.endIndex {
            let id = poses.keys[i], seconds = poses.values[i].pose == .celebrate ? 0.62 : 1.6
            poses.values[i].phase = Float((realTime / seconds + Double(id.index) * 0.31).truncatingRemainder(dividingBy: 1))
            poses.formIndex(after: &i)
        }
    }
}

extension BigPlay {
    /// The same play, if a correction moved it a little.
    func isSame(as o: BigPlay) -> Bool { kind == o.kind && bits == o.bits && athlete == o.athlete }
}
