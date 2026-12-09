import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore
import UIKit

/// Draws a `GameState` with SpikeArt: the court and net for the match's game type, a cel-shaded
/// rig per athlete and the ball. It only reads state; `SceneMapping` holds the mapping rules.
///
/// Positions are interpolated between the client loop's previous and current states, so the
/// 60 Hz simulation draws smoothly at the display's rate.
@MainActor
final class CourtScene {
    /// Fixed camera shots. The moving camera is `CameraDirector`'s, applied with `apply(_:)`.
    enum Shot {
        /// The whole court from high on the near sideline, home on the left.
        case wideSideline
    }

    let root = Entity()
    let court: CourtModel
    let camera = PerspectiveCamera()
    let style: ArtStyle
    private(set) var rigs: [AthleteID: PlayerRig] = [:]

    private let ball: ModelEntity
    private let ballShadow: ModelEntity
    private var ballTrail: [ModelEntity] = []
    private var builtRosters: [Roster] = []
    private var yaws: [AthleteID: Float] = [:]
    private var strides: [AthleteID: Float] = [:]
    /// A pass or set pose held a moment after the contact, so the touch reads.
    private var holds: [AthleteID: (choice: SceneMapping.PoseChoice, until: Double)] = [:]
    private var lastRenderTime: Double?
    private var lastBall: SIMD3<Float>?
    /// The newest flight, for how the ball came down, and the play tick it lands on, if it's to land.
    private var lastFlight: Flight?
    private var landTick: Int?
    /// The slam on now: whose, its drawing, and the play time drawn.
    private(set) var slam: (play: BigPlay, ball: BallSlam)?
    private(set) var slamTime = 0.0
    private var fireTick = -1
    private var onFire: Set<AthleteID> = []
    /// Poses that take over from the match's, for players arguing a call (`ArgumentPlayer`):
    /// they face the first referee's stand once they've stopped there.
    var overrides: [AthleteID: SceneMapping.PoseChoice] = [:]
    /// Poses an effect holds players in (`WobbleEffect`).
    var held: [AthleteID: SceneMapping.PoseChoice] = [:]
    /// Poses for players with their feet on the floor and nothing to do, once a big play has won the point:
    /// the winners cheer and the losers can't believe it.
    var reactions: PlayReactions?
    /// Isolated Skills Camp practice cast: when non-nil, only `visibleAthletes` are shown on court
    /// and the Skills Camp Coach rig + optional floor target are rendered.
    var drillCast: DrillCast?

    private let coachRig: PlayerRig
    private var coachYaw: Float?
    private let passTargetRing: ModelEntity

    init(arView: ARView, style: ArtStyle = .placeholder) {
        self.style = style
        court = CourtModel(netHeight: CourtModel.menNetHeight, style: style)
        root.name = "CourtScene"
        root.addChild(court.entity)

        ball = ToonModel.make(.sphere(radii: SIMD3(repeating: SceneMapping.ballRadius), segments: 14, rings: 9),
                              color: [1, 0.93, 0.6], outlineWidth: 0.012, style: style, name: "ball")
        ball.isEnabled = false
        root.addChild(ball)
        // The same for each, smaller and redder the further back.
        let colors: [SIMD3<Float>] = [[1, 0.86, 0.1], [1, 0.68, 0.1], [1, 0.5, 0.08], [0.98, 0.34, 0.1], [0.96, 0.18, 0.14]]
        for (i, c) in colors.enumerated() {
            let e = ModelEntity(mesh: LowPolyMesh.sphere(radii: SIMD3(repeating: 0.15 - 0.018 * Float(i)), segments: 10, rings: 7).resource(),
                                materials: [ToonMaterial.flat(c)])
            e.name = "ballTrail"
            e.isEnabled = false
            root.addChild(e)
            ballTrail.append(e)
        }
        ballShadow = ModelEntity(mesh: .generateCylinder(height: 0.004, radius: 0.2),
                                 materials: [UnlitMaterial(color: UIColor(white: 0, alpha: 0.4))])
        ballShadow.name = "ballShadow"
        ballShadow.isEnabled = false
        root.addChild(ballShadow)

        coachRig = PlayerRig(official: OfficialLook(role: .coach, skinTone: 3, hair: .crop, hairColor: 1, build: .average),
                             heightM: 1.82, style: style)
        coachRig.entity.name = "SkillsCampCoach"
        coachRig.entity.isEnabled = false
        root.addChild(coachRig.entity)

        var ringMat = UnlitMaterial(color: UIColor(red: 0.32, green: 0.96, blue: 0.65, alpha: 0.32))
        ringMat.blending = .transparent(opacity: .init(floatLiteral: 1))
        passTargetRing = ModelEntity(mesh: .generateCylinder(height: 0.004, radius: 0.85), materials: [ringMat])
        passTargetRing.name = "campPassTarget"
        passTargetRing.isEnabled = false
        root.addChild(passTargetRing)

        root.addChild(camera)
        setShot(.wideSideline)

        arView.environment.background = .color(Palette.color(style.background))
        arView.renderOptions.insert(.disableMotionBlur)
        let anchor = AnchorEntity(world: .zero)
        anchor.addChild(root)
        arView.scene.addAnchor(anchor)
    }

    func setShot(_ shot: Shot) {
        switch shot {
        case .wideSideline:
            apply(CameraDirector.wideSideline)
        }
    }

    /// Puts the camera where `CameraDirector` says.
    func apply(_ shot: CameraShot) {
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = shot.fov
        camera.look(at: shot.target, from: shot.position, relativeTo: nil)
    }

    /// Draws the match `alpha` of the way from `prev` to `cur`, at real time `realTime` (the serve
    /// toss's clock; `cur`'s without it). Everyone and the ball move in play time.
    func update(prev: GameState, cur: GameState, alpha: Double, realTime: Double? = nil) {
        if cur.rosters != builtRosters { buildRigs(cur) }
        let netHeight = SceneMapping.netHeight(cur.settings)
        if court.netHeight != netHeight { court.netHeight = netHeight }

        let t = SceneMapping.renderTime(prev: prev, cur: cur, alpha: alpha)
        let frameDt = Float(min(max(t - (lastRenderTime ?? t), 0), 0.1))
        lastRenderTime = t
        // Not clamped to 1: in slow time it draws a little past the newest tick.
        let a = Float(max(alpha, 0))
        let drawnTick = t / Tuning.dt
        if cur.tick != fireTick {
            onFire = SceneMapping.onFire(in: cur)
            fireTick = cur.tick
        }
        let inRally = cur.phase == .rally

        for (id, rig) in rigs {
            if let visible = drillCast?.visibleAthletes, !visible.contains(id) {
                rig.entity.isEnabled = false
                continue
            }
            guard let m = cur.motion[id] else {
                rig.entity.isEnabled = false
                continue
            }
            rig.entity.isEnabled = true
            let before = prev.motion[id] ?? m
            let pos = SceneMapping.lerp(before.pos, m.pos, a)
            let lift = SceneMapping.lerp(before.height(atTick: prev.tick), m.height(atTick: cur.tick), a)
            rig.entity.position = [pos.x, max(lift, 0), pos.z]

            let override = overrides[id].flatMap { SceneMapping.lerp(before.vel, m.vel, a).length < 0.8 ? $0 : nil }
            let target = override == nil ? SceneMapping.facingYaw(team: id.team, gait: m.gait, velocity: m.vel)
                : SceneMapping.yaw(facing: Vec2(x: -pos.x, z: Officiating.standZ - pos.z))
            let yaw = SceneMapping.lerpAngle(yaws[id] ?? target, target, min(1, frameDt * 12))
            yaws[id] = yaw
            rig.entity.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])

            var choice = SceneMapping.pose(
                gait: m.gait, velocity: m.vel, jump: m.jump, tick: cur.tick,
                contact: SceneMapping.contact(for: id, in: cur, drawnTick: drawnTick), inRally: inRally,
                nearNet: abs(m.pos.x) < 1.4, arriveByTick: m.arriveByTick, drawnTick: drawnTick)
            if let override {
                choice = override
            } else if let reaction = reactions?.poses[id], !inRally, lift < 0.02, SceneMapping.lerp(before.vel, m.vel, a).length < 0.8 {
                choice = reaction
            }
            if choice.pose == .passPlatform || choice.pose == .setHands {
                holds[id] = (choice, t + 0.25)
            } else if let h = holds[id], t < h.until, !(m.jump?.isAirborne(atTick: cur.tick) ?? false) {
                choice = h.choice
            } else {
                holds[id] = nil
            }
            if let pose = held[id] { choice = pose }
            if choice.cycles {
                // The cycle advances with distance covered, so feet don't skate.
                let speed = SceneMapping.lerp(before.vel, m.vel, a).length
                let run = SceneMapping.strideLength(choice.pose) * rig.scale
                let phase = ((strides[id] ?? 0) + speed * frameDt / run).truncatingRemainder(dividingBy: 1)
                strides[id] = phase
                choice.phase = phase
            }
            if rig.currentPose != choice.pose || rig.currentPhase != choice.phase {
                rig.pose(choice.pose, phase: choice.phase)
            }
            if rig.isOnFire != onFire.contains(id) { rig.setOnFire(onFire.contains(id)) }
            rig.flickerFire(Float(t.truncatingRemainder(dividingBy: 1000)))
        }
        // A step behind the clock, like everything drawn.
        drawBall(cur, at: t, realTime: (realTime ?? cur.realTime) - Tuning.dt)
        updateCoach(cur, at: t, frameDt: frameDt)
    }

    /// Renders and poses the Skills Camp Coach + optional passing target ring during isolated drills.
    private func updateCoach(_ cur: GameState, at t: Double, frameDt: Float) {
        if let spot = drillCast?.homeTargetSpot {
            passTargetRing.position = [spot.x, 0.006, spot.z]
            if !passTargetRing.isEnabled { passTargetRing.isEnabled = true }
        } else if passTargetRing.isEnabled {
            passTargetRing.isEnabled = false
        }

        guard let coach = drillCast?.coach else {
            if coachRig.entity.isEnabled { coachRig.entity.isEnabled = false }
            coachYaw = nil
            return
        }
        if !coachRig.entity.isEnabled { coachRig.entity.isEnabled = true }
        coachRig.entity.position = [coach.pos.x, 0, coach.pos.z]

        let lookVec: Vec2
        if coach.action == .watch, let b = ballPosition {
            let delta = Vec2(x: b.x - coach.pos.x, z: b.z - coach.pos.z)
            lookVec = delta.length > 0.2 ? delta : coach.facing
        } else {
            lookVec = coach.facing
        }
        let targetYaw = SceneMapping.yaw(facing: lookVec)
        let yaw = SceneMapping.lerpAngle(coachYaw ?? targetYaw, targetYaw, min(1, frameDt * 10))
        coachYaw = yaw
        coachRig.entity.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])

        let elapsed = coach.actionTime.map { t - $0 }
        let choice: SceneMapping.PoseChoice
        if let elapsed, elapsed >= 0, elapsed < 0.55 {
            let u = Float(min(max(elapsed / 0.55, 0), 1))
            switch coach.action {
            case .toss:
                choice = SceneMapping.PoseChoice(pose: .setHands, phase: min(1, 0.45 + 0.55 * u))
            case .set:
                choice = SceneMapping.PoseChoice(pose: .setHands, phase: min(1, 0.55 + 0.45 * u))
            case .serve, .spike:
                choice = SceneMapping.PoseChoice(pose: .spikeSwing, phase: min(1, 0.5 + 0.5 * u))
            case .watch:
                choice = SceneMapping.PoseChoice(pose: .stand, phase: 0)
            }
        } else {
            choice = SceneMapping.PoseChoice(pose: .stand, phase: 0)
        }
        if coachRig.currentPose != choice.pose || coachRig.currentPhase != choice.phase {
            coachRig.pose(choice.pose, phase: choice.phase)
        }
    }

    private func drawBall(_ cur: GameState, at t: Double, realTime: Double) {
        var p: SIMD3<Float>?
        var flying = false
        var shape = BallSlam.Drawn(position: .zero)
        if let f = cur.ball {
            lastFlight = f
            landTick = cur.pending.flatMap { $0.kind == nil ? $0.tick : nil }
        }
        follow(cur)
        let fall = fall(cur)
        if let toss = cur.serveToss, let m = cur.motion[toss.server] {
            // A human's toss: up to the contact point as the timing ring closes on it.
            let heightM = cur.rosters[toss.server.team.rawValue][toss.server].heightM
            p = SceneMapping.tossBall(m.pos, team: toss.server.team, heightM: heightM, game: cur.settings.gameType,
                                      pressTime: toss.toss.start.time, contactTime: toss.toss.contactTime, at: realTime)
        } else if Self.isServeWaiting(cur), let rig = rigs[cur.lineups[cur.score.serving.rawValue].server()], rig.entity.isEnabled {
            // In the server's hand, waiting (for a human, until the toss).
            let server = cur.lineups[cur.score.serving.rawValue].server()
            let fwd = simd_quatf(angle: yaws[server] ?? 0, axis: [0, 1, 0]).act([0, 0, 1])
            p = rig.entity.position + fwd * 0.32 * rig.scale + [0, 1.05 * rig.scale, 0]
        } else if let flight = cur.ball, let at = fall?.position(at: t) ?? SceneMapping.ballPosition(flight, at: t) {
            p = at
            flying = t < flight.endTime
        } else if let slam {
            slamTime = t
            if !slam.ball.hasLanded(at: t), let f = lastFlight {
                p = fall?.position(at: t) ?? SceneMapping.ballPosition(f, at: t)
                flying = true
            } else if let drawn = slam.ball.drawn(at: t) {
                p = drawn.position
                shape = drawn
            }
        } else if let last = lastBall {
            // Dead ball: it lies where it came down.
            p = [last.x, SceneMapping.ballRadius, last.z]
        } else if let play = cur.bigPlay, play.kind.endsPoint {
            // A phone that has just joined.
            p = [play.spot.x, SceneMapping.ballRadius, play.spot.z]
        }
        // A slam that's taken back leaves the ball where it came down.
        lastBall = slam.map { $0.ball.spot } ?? p
        guard let p else {
            ball.isEnabled = false
            ballShadow.isEnabled = false
            for e in ballTrail where e.isEnabled { e.isEnabled = false }
            return
        }
        ball.isEnabled = true
        ball.transform = Transform(scale: shape.scale, rotation: shape.turn, translation: p)
        ballShadow.isEnabled = true
        ballShadow.position = [p.x, 0.004, p.z]
        let s = max(0.3, 1 - p.y / 8) * shape.scale.x
        ballShadow.scale = [s, 1, s]
        // A flaming trail off an on-fire hitter's touch.
        let hot = flying && (cur.lastTouch.map(onFire.contains) ?? false)
        for (i, e) in ballTrail.enumerated() {
            let back = t - 0.014 * Double(i + 1)
            guard hot, let f = lastFlight, back > f.startTime, let at = fall?.position(at: back) ?? SceneMapping.ballPosition(f, at: back) else {
                if e.isEnabled { e.isEnabled = false }
                continue
            }
            e.position = at
            if !e.isEnabled { e.isEnabled = true }
        }
    }

    /// Starts the slam the state has, or ends the one that's over or taken back.
    private func follow(_ s: GameState) {
        guard s.ball == nil, !Self.isServeWaiting(s), let p = s.bigPlays.newest, p.slams, s.step >= p.startStep else {
            slam = nil
            return
        }
        if let on = slam, on.play.isSame(as: p), on.play.spot == p.spot { return }
        let spot = SIMD3<Float>(p.spot.x, 0, p.spot.z)
        var incoming = SIMD3<Float>(p.athlete.team.dir * 14, -10, 0)
        // A phone that has just joined hasn't seen it come down: about when, then.
        var at = s.slow.playTime(atStep: Double(p.startStep + p.steps / 2)) - Tuning.dt
        if let f = lastFlight {
            let end = f.position(at: f.endTime), v = f.velocity(at: f.endTime)
            if hypot(end.x - spot.x, end.z - spot.z) < 0.5 {
                incoming = [v.x, v.y, v.z]
                at = BallFall.landTime(tick: landTick, f)
            }
        }
        slam = (p, BallSlam(spot: spot, incoming: incoming, landTime: at, high: p.kind == .bounce))
    }

    /// How the ball comes down, if it's to slam.
    private func fall(_ s: GameState) -> BallFall? {
        guard let f = lastFlight, let p = s.bigPlays.newest, p.slams, s.step >= p.startStep, s.ball == nil ? slam != nil : landTick != nil else { return nil }
        return BallFall(flight: f, landTime: BallFall.landTime(tick: landTick, f), from: s.slow.playTime(atStep: Double(p.startStep)) - Tuning.dt)
    }

    /// The slam's ball is drawn on the floor, or has been.
    var isSlamDown: Bool { slam.map { $0.ball.hasLanded(at: slamTime) } ?? false }

    /// The slam's ball is off the floor, or gone.
    var isFlung: Bool { slam.map { $0.ball.isFlying(at: slamTime) } ?? false }

    /// How long the slam's ball has been off the floor, in play seconds.
    var slamAir: Double? { slam.flatMap { $0.ball.isFlying(at: slamTime) ? slamTime - $0.ball.landTime - BallSlam.hold : nil } }

    /// Where the ball is drawn, if it is.
    var ballPosition: SIMD3<Float>? { ball.isEnabled ? ball.position : nil }

    /// The serve hasn't gone up yet:the line-ups are forming, or a human's serve clock runs.
    static func isServeWaiting(_ s: GameState) -> Bool {
        if case .preServe = s.phase { return true }
        guard case .rally = s.phase, let p = s.pending else { return false }
        return p.kind == .serve
    }

    private func buildRigs(_ s: GameState) {
        for rig in rigs.values { rig.entity.removeFromParent() }
        rigs = [:]
        yaws = [:]
        strides = [:]
        holds = [:]
        lastBall = nil
        lastFlight = nil
        landTick = nil
        slam = nil
        lastRenderTime = nil
        for roster in s.rosters {
            for a in roster.athletes {
                let rig = PlayerRig(look: SceneMapping.look(for: a, gameType: s.settings.gameType),
                                    heightM: a.heightM, style: style)
                rig.entity.isEnabled = false
                rig.prepareFire()
                root.addChild(rig.entity)
                rigs[a.id] = rig
            }
        }
        builtRosters = s.rosters
    }
}
