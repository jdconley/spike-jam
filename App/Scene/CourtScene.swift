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
    private let ballTrail = Entity()
    private var builtRosters: [Roster] = []
    private var yaws: [AthleteID: Float] = [:]
    private var strides: [AthleteID: Float] = [:]
    /// A pass or set pose held a moment after the contact, so the touch reads.
    private var holds: [AthleteID: (choice: SceneMapping.PoseChoice, until: Double)] = [:]
    private var lastRenderTime: Double?
    private var lastBall: SIMD3<Float>?
    private var fireTick = -1
    private var onFire: Set<AthleteID> = []
    /// Poses that take over from the match's, for players arguing a call (`ArgumentPlayer`):
    /// they face the first referee's stand once they've stopped there.
    var overrides: [AthleteID: SceneMapping.PoseChoice] = [:]
    /// Poses an effect holds players in (`WobbleEffect`).
    var held: [AthleteID: SceneMapping.PoseChoice] = [:]
    /// Poses for players with their feet on the floor and nothing to do, once a big play has won the point:
    /// the winners cheer and the losers can't believe it.
    var reactions: [AthleteID: SceneMapping.PoseChoice] = [:]

    init(arView: ARView, style: ArtStyle = .placeholder) {
        self.style = style
        court = CourtModel(netHeight: CourtModel.menNetHeight, style: style)
        root.name = "CourtScene"
        root.addChild(court.entity)

        ball = ToonModel.make(.sphere(radii: SIMD3(repeating: SceneMapping.ballRadius), segments: 14, rings: 9),
                              color: [1, 0.93, 0.6], outlineWidth: 0.012, style: style, name: "ball")
        ball.isEnabled = false
        root.addChild(ball)
        ballTrail.name = "ballTrail"
        ballTrail.components.set(Self.trailEmitter())
        ball.addChild(ballTrail)
        ballShadow = ModelEntity(mesh: .generateCylinder(height: 0.004, radius: 0.2),
                                 materials: [UnlitMaterial(color: UIColor(white: 0, alpha: 0.4))])
        ballShadow.name = "ballShadow"
        ballShadow.isEnabled = false
        root.addChild(ballShadow)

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
            } else if let reaction = reactions[id], !inRally, lift < 0.02, SceneMapping.lerp(before.vel, m.vel, a).length < 0.8 {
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
        }
        // A step behind the clock, like everything drawn.
        drawBall(cur, at: t, realTime: (realTime ?? cur.realTime) - Tuning.dt)
    }

    private func drawBall(_ cur: GameState, at t: Double, realTime: Double) {
        var p: SIMD3<Float>?
        var flying = false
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
        } else if let flight = cur.ball, let at = SceneMapping.ballPosition(flight, at: t) {
            p = at
            flying = t < flight.endTime
        } else if let last = lastBall {
            // Dead ball: it lies where it came down.
            p = [last.x, SceneMapping.ballRadius, last.z]
        } else if let play = cur.bigPlay, play.kind.endsPoint {
            // A phone that has just joined.
            p = [play.spot.x, SceneMapping.ballRadius, play.spot.z]
        }
        lastBall = p
        guard let p else {
            ball.isEnabled = false
            ballShadow.isEnabled = false
            return
        }
        ball.isEnabled = true
        ball.position = p
        ballShadow.isEnabled = true
        ballShadow.position = [p.x, 0.004, p.z]
        let s = max(0.3, 1 - p.y / 8)
        ballShadow.scale = [s, 1, s]
        // A flaming trail off an on-fire hitter's touch.
        let hot = flying && (cur.lastTouch.map(onFire.contains) ?? false)
        if ballTrail.components[ParticleEmitterComponent.self]?.isEmitting != hot {
            ballTrail.components[ParticleEmitterComponent.self]?.isEmitting = hot
        }
    }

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
        lastRenderTime = nil
        for roster in s.rosters {
            for a in roster.athletes {
                let rig = PlayerRig(look: SceneMapping.look(for: a, gameType: s.settings.gameType),
                                    heightM: a.heightM, style: style)
                rig.entity.isEnabled = false
                root.addChild(rig.entity)
                rigs[a.id] = rig
            }
        }
        builtRosters = s.rosters
    }

    private static func trailEmitter() -> ParticleEmitterComponent {
        var pe = ParticleEmitterComponent()
        pe.emitterShape = .point
        pe.mainEmitter.birthRate = 500
        pe.mainEmitter.lifeSpan = 0.35
        pe.mainEmitter.size = 0.2
        pe.mainEmitter.sizeMultiplierAtEndOfLifespan = 0.05
        pe.mainEmitter.blendMode = .additive
        pe.mainEmitter.color = .evolving(start: .single(Palette.color([1, 0.9, 0.3])),
                                         end: .single(Palette.color([1, 0.1, 0])))
        pe.speed = 0.05
        pe.isEmitting = false
        return pe
    }
}
