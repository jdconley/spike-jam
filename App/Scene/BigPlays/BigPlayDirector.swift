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
    private var flew = false
    private var pulses: [Haptics.Pulse] = []
    /// The newest slam felt as it was squashed, which its point's pulse makes way for: its step and contact.
    private var smacked: (step: Int, contact: ContactID)?
    /// What the camera keeps in view, filled again each frame.
    private var subjects: [SIMD3<Float>] = []
    /// How the players take it: the scene reads it.
    let reactions = PlayReactions()

    init(pool: EffectPool = .shared) {
        self.pool = pool
    }

    /// Puts what's drawn into a scene.
    func attach(to parent: Entity) { pool.attach(to: parent, for: self) }

    /// The match is left: nothing's up, and the effects are out of its scene.
    func detach() {
        end()
        pool.detach(from: self)
    }

    /// Takes a frame, with the players and the ball drawn for it: the play on now starts, goes on or ends.
    /// `base` is the usual shot; returns the one to draw.
    func frame(_ live: GameState, realTime: Double, scene: CourtScene, base: CameraShot, localSide: TeamSide?, size: CGSize) -> CameraShot {
        screen.size = size
        // A match that's been left can draw a last frame after the next one has the effects.
        guard pool.owner === self else { return base }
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
        stage.update(p, live, now: realTime)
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
        var shot = own.map { BigPlayCamera.drawn($0, over: base, weight: weight, cut: cuts) } ?? base
        if !still, !cuts, weight > 0, weight < 1, stage.ballIsThere, stage.flung == nil {
            shot = shot.fitting([stage.ball], aspect: stage.aspect, edge: 0.9, top: 0.9, bottom: 0.9, maxFov: 78)
        }
        stage.shot = shot
        let yours = p.athlete.team == localSide
        // A slam is down when it's drawn down.
        if p.kind.endsPoint, !landed, p.slams ? scene.isSlamDown : u >= stage.landsAt {
            landed = true
            // Not one that came down before this phone was there to see it.
            if u < stage.landsAt + 0.2, once.lands(p, live.bigPlays.contact) {
                cues.append(p.slams ? .smack : .boom)
                if p.slams {
                    cues.append(.ooh)
                    if localSide != nil {
                        pulses.append(.init(style: .heavy, intensity: yours ? 1 : 0.7))
                        smacked = (p.startStep, live.bigPlays.contact)
                    }
                }
                if !effect.soundsAtStart { cues.append(.effect(effect)) }
            }
        }
        if p.slams, stage.flung != nil, !flew {
            flew = true
            // Nor one that had gone.
            if let air = scene.slamAir, air < 0.1, once.flies(p, live.bigPlays.contact) {
                cues.append(.fly)
                if localSide != nil { pulses.append(.init(style: .light, intensity: 0.6)) }
            }
        }
        if p.slams, landed, u < 1 {
            pool.dust.draw(Float((u - stage.landsAt) * stage.seconds), stage)
        } else {
            pool.dust.hide()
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
        flew = false
        // A play a correction turns into another has been heard.
        guard once.starts(p, live.bigPlays.contact), live.step - p.startStep < Tuning.stepsPerSecond / 3 else { return }
        cues.append(.whoosh)
        // A point's crowd comes with the point.
        if !p.kind.endsPoint {
            cues += [.boom, .crowd(level: 0.8)]
            _ = once.lands(p, live.bigPlays.contact)
        }
        if !p.kind.endsPoint || id.soundsAtStart { cues.append(.effect(id)) }
    }

    /// What to play now.
    func takeCues() -> [Sounds.Cue] {
        defer { cues = [] }
        return cues
    }

    /// What to feel of a frame, the slams' pulses with the rest: a slam's point is felt as it's squashed, if it
    /// was, and not again.
    func feel(_ events: [FeltEvent], ownership: any LocalOwnership, in s: GameState) -> [Haptics.Pulse] {
        let rest = events.filter { e in
            guard case .point(_, .kill) = e.event, let p = s.bigPlays.newest, p.slams, let smacked else { return true }
            return abs(smacked.step - p.startStep) >= 30 && (smacked.contact != s.bigPlays.contact || smacked.contact == .none)
        }
        return Haptics.pulses(for: rest, ownership: ownership, in: s) + takePulses()
    }

    /// A slam's smack and launch, since they were last taken.
    func takePulses() -> [Haptics.Pulse] {
        defer { pulses = [] }
        return pulses
    }

    // MARK: The players

    /// The winners cheer, and the losers by the ball can't believe it: once a big play's point is down and
    /// for good, until the huddle. `confirmed` is the newest play known to be for good.
    func react(_ s: GameState, realTime: Double, confirmed: BigPlay?) {
        reactions.update(s, realTime: realTime, confirmed: confirmed)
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
        if pool.owner === self {
            let drawing = pool.effect(effect)
            if drawing.root.isEnabled { drawing.end() }
            pool.dust.hide()
        }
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
        pulses = []
        smacked = nil
    }

    /// Nothing is drawn.
    var isClear: Bool { pool.isClear && screen.isClear }
}

/// Tells a play from the same one corrected, which is on the flight to the same contact, or a few steps off
/// at most, whatever kind it has become: two plays are never as near each other as that.
struct PlayLatch {
    private struct Mark {
        var step: Int
        var contact: ContactID
    }

    private var started: Mark?
    private var landed: Mark?
    private var flown: Mark?

    private static func take(_ mark: inout Mark?, _ p: BigPlay, _ c: ContactID) -> Bool {
        let isNew = mark.map { abs(p.startStep - $0.step) >= 30 && (c != $0.contact || c == .none) } ?? true
        mark = Mark(step: p.startStep, contact: c)
        return isNew
    }

    /// True once for each play, on the flight to contact `c`.
    mutating func starts(_ p: BigPlay, _ c: ContactID) -> Bool { Self.take(&started, p, c) }

    /// True once for each, as it lands (or is touched, in the middle of a rally).
    mutating func lands(_ p: BigPlay, _ c: ContactID) -> Bool { Self.take(&landed, p, c) }

    /// True once for each, as its ball flies off.
    mutating func flies(_ p: BigPlay, _ c: ContactID) -> Bool { Self.take(&flown, p, c) }
}

/// How the players take a big play's point. Who does is settled once; after that only the poses move on.
@MainActor
final class PlayReactions {
    private(set) var poses: [AthleteID: SceneMapping.PoseChoice] = [:]
    private var play: BigPlay?

    func update(_ s: GameState, realTime: Double, confirmed: BigPlay?) {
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
