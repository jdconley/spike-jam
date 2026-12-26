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
    private let speedLines: ModelEntity
    private let flightTrail: ModelEntity
    private var landingTicks: [AthleteID: Int] = [:]
    private let contactBurst: ModelEntity
    private var playerShadows: [AthleteID: ModelEntity] = [:]
    private var ballTrail: [ModelEntity] = []
    private var builtRosters: [Roster] = []
    private var yaws: [AthleteID: Float] = [:]
    private var strides: [AthleteID: Float] = [:]
    /// A pass or set pose held a moment after the contact, so the touch reads.
    private var holds: [AthleteID: (choice: SceneMapping.PoseChoice, until: Double)] = [:]
    /// The touch each player is making, and the step drawn for it (`Reach`).
    private(set) var reaches: [AthleteID: Reach] = [:]
    private var steps: [AthleteID: SIMD3<Float>] = [:]
    /// How far off their place in the match each player's drawn.
    private(set) var offsets: [AthleteID: SIMD3<Float>] = [:]
    /// Where each player's hands are, from their feet, as they make each touch.
    private var touching: [AthleteID: [Reach.Kind: SIMD3<Float>]] = [:]
    private var reaching: Set<AthleteID> = []
    /// When a bot's serve is struck, for its toss: the line-ups' deadline it was worked out for, and the play tick.
    private var botServe: (until: Int, owner: HumanID?, tick: Int?)?
    /// The touch the ball's on its way to: whose, when, and where it waits for them.
    private var meeting: (athlete: AthleteID, time: Double, at: SIMD3<Float>)?
    /// The last one they made: a phone put right about when they did still has where it waited.
    private var met: (athlete: AthleteID, time: Double, at: SIMD3<Float>)?
    /// How far off the contact point a human's toss is, struck early or late.
    private var tossOff = SIMD3<Float>.zero
    /// The flight on now and the one before it, each with when the ball's to be played: the drawing's a tick behind,
    /// so the ball's still on the last one as the next starts.
    private var flights: (now: (flight: Flight, until: Double?), before: (flight: Flight, until: Double?)?)?
    /// How far from where the match has it a ball played late leaves from, by its flight's start.
    private var late: (start: Double, by: SIMD3<Float>)?
    /// When each player an effect holds let go of the ball they'd just played.
    private var letGo: [AthleteID: Double] = [:]
    private var lastRenderTime: Double?
    private var lastBall: SIMD3<Float>?
    private var tossOrigin: SIMD3<Float>?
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
    /// Players who look like someone in particular: you, and Sloane. Set before the first frame.
    var looks: [AthleteID: PlayerLook] = [:]

    private let coachRig: PlayerRig
    private var coachYaw: Float?
    private let passTargetRing: ModelEntity

    init(arView: ARView, style: ArtStyle = .placeholder) {
        self.style = style
        court = CourtModel(size: SceneMapping.courtSize, netHeight: CourtModel.menNetHeight, style: style)
        root.name = "CourtScene"
        root.addChild(court.entity)

        ball = MatchBall.make(radius: SceneMapping.ballRadius, style: style)
        // A short tapered tail makes the ball's direction legible against the crowd.
        var trailMaterial = ToonMaterial.flat(Palette.mint)
        trailMaterial.blending = .transparent(opacity: .init(floatLiteral: 0.65))
        flightTrail = ModelEntity(mesh: LowPolyMesh.cone(radius: 0.11, height: 1).resource(), materials: [trailMaterial])
        flightTrail.isEnabled = false
        root.addChild(flightTrail)
        // Tapered ink strokes run parallel to a power shot, leaving daylight around the ball.
        var streaks = LowPolyMesh()
        for i in 0..<3 {
            let streak = LowPolyMesh.cone(radius: 0.024, height: 0.65 + Float(i) * 0.16)
                .translated([0.115, 0.10, 0])
            streaks.append(streak.transformed(simd_float4x4(simd_quatf(angle: Float(i) * 2 * .pi / 3, axis: [0, 1, 0]))))
        }
        speedLines = EffectKit.flat(streaks, FX.ice)
        speedLines.isEnabled = false
        root.addChild(speedLines)
        var rays = LowPolyMesh()
        for i in 0..<9 {
            let length: Float = i.isMultiple(of: 3) ? 0.65 : 0.44
            let shard = LowPolyMesh.extruded([[-0.033, 0.22], [0.035, 0.25], [0.02, length]], depth: 0.016)
            rays.append(shard.transformed(simd_float4x4(simd_quatf(angle: Float(i) * 2 * .pi / 9, axis: [0, 0, 1]))))
        }
        contactBurst = EffectKit.flat(rays, FX.ice, outline: 0.012)
        contactBurst.isEnabled = false
        root.addChild(contactBurst)
        ball.isEnabled = false
        root.addChild(ball)
        // The same for each, smaller and pinker the further back.
        let colors: [SIMD3<Float>] = [Palette.paper, Palette.mint, [1, 0.62, 0.85], Palette.pink, [0.76, 0.07, 0.46]]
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

    /// Lights the arena for a chapter of the story: how full the stands are, and what's outside.
    func light(_ l: Lighting, in arView: ARView) {
        court.crowdLevel = l.crowd
        court.showsSky = l.isOutdoors
        arView.environment.background = .color(Palette.color(l.sky))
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
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        court.setScore(home: cur.score.points(.home), away: cur.score.points(.away))
        if !reduceMotion {
            let cheering: Bool
            if case .deadBall = cur.phase { cheering = true } else { cheering = false }
            court.animateCrowd(time: t, cheering: cheering)
        }

        let server = cur.lineups[cur.score.serving.rawValue].server()
        let waiting = Self.isServeWaiting(cur)
        let drawClock = (realTime ?? cur.realTime) - Tuning.dt
        let botToss = botToss(cur, at: t)
        followTouch(cur)
        updateReaches(cur, at: t)
        for (id, rig) in rigs {
            if let visible = drillCast?.visibleAthletes, !visible.contains(id) {
                leave(id)
                continue
            }
            guard let m = cur.motion[id] else {
                leave(id)
                continue
            }
            rig.entity.isEnabled = true
            let before = prev.motion[id] ?? m
            let pos = SceneMapping.lerp(before.pos, m.pos, a)
            var lift = SceneMapping.lerp(before.height(atTick: prev.tick), m.height(atTick: cur.tick), a)
            var servePhase: Float?
            if id == server {
                // The simulation supplies the contact height, but no jump track for a serve.
                let since = cur.serveToss.map { drawClock - $0.toss.contactTime }
                    ?? (cur.lastTouch == id && !waiting ? cur.ball.map { t - $0.startTime } : nil) ?? botToss
                if let since, since > -Tuning.tossSeconds, cur.serveToss != nil || botToss != nil, cur.ball == nil || waiting {
                    var hit = SceneMapping.tossContact(pos, team: id.team, game: cur.settings.gameType)
                    // Struck late, it's struck lower.
                    if let toss = cur.serveToss?.toss {
                        hit.y = SceneMapping.tossBall(pos, team: id.team, heightM: 0, game: cur.settings.gameType, pressTime: toss.start.time,
                                                      contactTime: toss.contactTime, at: max(drawClock, toss.contactTime)).y
                    }
                    expect(Reach(kind: .serve, ball: hit, time: t - since, wait: max(0, since)), from: id, at: t)
                }
                if waiting || (rig.currentPose == .serve && (since ?? 1) < 0.32) {
                    let dt = Float(since ?? -Tuning.tossSeconds)
                    servePhase = max(0, 0.5 + dt * (dt < 0 ? 0.5 : 0.95))
                    let rise = max(0, Tuning.serveContactHeight(cur.settings.gameType) - 2.28 * rig.scale)
                    let u = dt / 0.32
                    lift += max(0, 1 - u * u) * rise
                }
            }
            rig.entity.position = [pos.x, max(lift, 0), pos.z]
            if let jump = m.jump { landingTicks[id] = jump.endTick }
            let compression = landingTicks[id].map { SceneMapping.landingCompression(ticksSince: drawnTick - Double($0)) } ?? 0
            rig.compressLanding(reduceMotion ? 0 : compression)
            if let shadow = playerShadows[id] {
                // Child visibility follows drill casts and substitutions. Cancel the rig's lift.
                shadow.position.y = (0.012 - max(lift, 0)) / rig.scale
                let size = 1 / (1 + 0.35 * max(lift, 0))
                shadow.scale = [0.52 * size, 1, 0.32 * size]
            }

            let override = overrides[id].flatMap { SceneMapping.lerp(before.vel, m.vel, a).length < 0.8 ? $0 : nil }
            var reach = override == nil ? reaches[id] : nil
            var hold = held[id]
            if hold == nil {
                letGo[id] = nil
            } else if let r = reach, hold!.pose != r.kind.pose.pose {
                // The drawing's behind the match: they play the ball before they go down.
                if t <= r.end + Tuning.dt {
                    hold = nil
                } else {
                    letGo[id] = t
                    reaches[id] = nil
                    reach = nil
                }
            }
            if let from = letGo[id] { hold?.phase *= Float(Curve.smooth(t, from - Tuning.dt, from + 2 * Tuning.dt)) }
            let toBall = reach.flatMap { r in t - r.time > -SceneMapping.contactLead ? r.facing(id.team) : nil }
            let target = override != nil ? SceneMapping.yaw(facing: Vec2(x: -pos.x, z: Officiating.standZ - pos.z))
                : toBall.map(SceneMapping.yaw(facing:)) ?? SceneMapping.facingYaw(team: id.team, gait: m.gait, velocity: m.vel)
            let yaw = SceneMapping.lerpAngle(yaws[id] ?? target, target, min(1, frameDt * 12))
            yaws[id] = yaw
            rig.entity.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])

            var choice = SceneMapping.pose(
                gait: m.gait, velocity: m.vel, jump: m.jump, tick: cur.tick,
                contact: SceneMapping.contact(for: id, in: cur, drawnTick: drawnTick), inRally: inRally,
                nearNet: abs(m.pos.x) < 1.4, arriveByTick: m.arriveByTick, drawnTick: drawnTick)
            if let servePhase {
                choice = .init(pose: .serve, phase: servePhase)
            } else if rig.currentPose == .spikeSwing, choice.pose != .spikeSwing,
                      m.jump?.isAirborne(atTick: cur.tick) == true {
                // Keep the swing through descent, even if the block already touched the ball.
                choice = .init(pose: .spikeSwing, phase: min(1, rig.currentPhase + frameDt / 0.44))
            } else if rig.currentPose == .spikeSwing, choice.pose != .spikeSwing, cur.lastTouch == id,
               let flight = cur.ball {
                let age = t - flight.startTime
                if (-Tuning.dt...0.22).contains(age) {
                    choice = .init(pose: .spikeSwing, phase: 0.5 + 0.5 * Float(max(0, age) / 0.22))
                }
            }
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
            if let hold { choice = hold }
            if choice.cycles {
                // The cycle advances with distance covered, so feet don't skate.
                let speed = SceneMapping.lerp(before.vel, m.vel, a).length
                let run = SceneMapping.strideLength(choice.pose) * rig.scale
                let phase = ((strides[id] ?? 0) + speed * frameDt / run).truncatingRemainder(dividingBy: 1)
                strides[id] = phase
                choice.phase = phase
            }
            // Arms that were off reaching start from the pose again.
            if rig.currentPose != choice.pose || rig.currentPhase != choice.phase || reaching.contains(id) {
                rig.pose(choice.pose, phase: choice.phase)
            }
            meet(reach, rig, id, at: t, lift: max(lift, 0), frameDt: frameDt)
            if rig.isOnFire != onFire.contains(id) { rig.setOnFire(onFire.contains(id)) }
            rig.flickerFire(Float(t.truncatingRemainder(dividingBy: 1000)))
        }
        // A step behind the clock, like everything drawn.
        drawBall(cur, at: t, realTime: (realTime ?? cur.realTime) - Tuning.dt, reduceMotion: reduceMotion)
        updateCoach(cur, at: t, frameDt: frameDt)
    }

    /// Who's making a touch, and where: the contact coming, corrected by where the ball left from once it's played.
    private func updateReaches(_ cur: GameState, at t: Double) {
        var coming: Set<AthleteID> = []
        // One that isn't on any more, as when a phone's put right about whose ball it is, is off.
        defer {
            let waiting = Self.isServeWaiting(cur)
            reaches = reaches.filter { id, r in
                !r.isOver(at: t) && (r.time <= cur.time || (r.kind == .serve ? waiting : coming.contains(id)))
            }
        }
        if let r = Reach.coming(in: cur), let p = cur.pending {
            if r.kind == .block {
                // Whoever's up at the net may be the one to touch it.
                for (id, m) in cur.motion where id.team == p.team && abs(m.pos.x) < 1.4 && abs(m.pos.z - r.ball.z) < 2
                    && m.jump?.isAirborne(atTick: p.tick) == true {
                    expect(r, from: id, at: t)
                    coming.insert(id)
                }
            } else if let id = p.athlete {
                expect(r, from: id, at: t)
                coming.insert(id)
            }
        }
        guard let id = cur.lastTouch, let f = cur.ball, abs(t - f.startTime) < 0.5 else { return }
        let from = SIMD3<Float>(f.p0.x, max(f.p0.y, SceneMapping.ballRadius), f.p0.z) + struckOff(cur)
        if var r = reaches[id], abs(r.end - f.startTime) < 0.2 {
            r.ball = from
            r.played(at: f.startTime)
            reaches[id] = r
        } else if serveOffset(cur) != nil {
            expect(Reach(kind: .serve, ball: from, time: f.startTime), from: id, at: t)
        } else if let m = cur.motion[id], abs(m.pos.x) < 1.4, from.y > 1.8, abs(from.x) < 1 {
            expect(Reach(kind: .block, ball: from, time: f.startTime), from: id, at: t)
        }
    }

    /// One already under way only has its place and time put right. One that's news too late, as on a phone
    /// catching up, isn't drawn: the player would jump to it.
    private func expect(_ reach: Reach, from id: AthleteID, at t: Double) {
        var r = reach
        if let now = reaches[id], now.kind == r.kind, abs(now.time - r.time) < 0.5 {
            r.known = now.known
            r.isSure = r.isSure || now.isSure
        } else {
            guard t <= r.time + Tuning.dt else { return }
            r.known = t
        }
        reaches[id] = r
    }

    /// The player's step to the ball and their hands on it, for `reach`; without one, back to their place.
    private func meet(_ reach: Reach?, _ rig: PlayerRig, _ id: AthleteID, at t: Double, lift: Float, frameDt: Float) {
        let was = offsets[id] ?? .zero
        var offset = was * expf(-frameDt / 0.08)
        if let reach, !reach.isOver(at: t) {
            // Once it's played they only go back: the feet don't follow the ball, or the arms through.
            if t <= reach.end || steps[id] == nil {
                let turn = simd_quatf(angle: SceneMapping.yaw(facing: reach.facing(id.team)), axis: [0, 1, 0]), at = rig.entity.position
                let palms = reach.kind.hands.map { reach.palm($0, forward: turn.act([0, 0, 1])) }
                let hands = at + turn.act(hands(of: rig, id, touching: reach.kind))
                steps[id] = reach.step(from: hands, to: palms.reduce(.zero, +) / Float(palms.count), at: at, lift: lift, side: id.team)
            }
            offset = steps[id]! * reach.weight(at: t, reach.kind.step)
        } else {
            steps[id] = nil
        }
        // Whatever comes up, nobody's drawn jumping to it.
        let move = offset - was, most = Reach.fastest * frameDt
        if simd_length(move) > most { offset = was + move * (most / simd_length(move)) }
        offsets[id] = simd_length(offset) < 0.005 ? nil : offset
        rig.entity.position += offset
        // Its shadow stays on the floor.
        playerShadows[id]?.position.y = (0.012 - rig.entity.position.y) / rig.scale

        guard let reach, reach.isSure, !reach.isOver(at: t), reach.weight(at: t, reach.kind.arms) > 0 else {
            reaching.remove(id)
            return
        }
        let f = rig.entity.orientation.act([0, 0, 1])
        for side in reach.kind.hands { rig.reach(side, to: reach.palm(side, forward: f), weight: reach.weight(at: t, reach.kind.arms)) }
        reaching.insert(id)
    }

    private func hands(of rig: PlayerRig, _ id: AthleteID, touching kind: Reach.Kind) -> SIMD3<Float> {
        if let known = touching[id]?[kind] { return known }
        let now = (rig.currentPose, rig.currentPhase), squash = rig.compression
        rig.compressLanding(0)
        rig.pose(kind.pose.pose, phase: kind.pose.phase)
        let hands = kind.hands.map(rig.handPosition).reduce(.zero, +) / Float(kind.hands.count)
        rig.pose(now.0, phase: now.1)
        rig.compressLanding(squash)
        let from = rig.entity.orientation.inverse.act(hands - rig.entity.position)
        touching[id, default: [:]][kind] = from
        return from
    }

    /// The play time since a bot's serve is struck (negative before), once it's on. The match has no toss for
    /// it, so its tick is found by playing the line-ups forward, again if a human comes to serve it or leaves.
    private func botToss(_ cur: GameState, at t: Double) -> Double? {
        guard case .preServe(let until) = cur.phase else { return nil }
        let server = cur.lineups[cur.score.serving.rawValue].server()
        let owner = Ownership.owner(for: server, kind: .serve, cur)
        if botServe?.until != until || botServe?.owner != owner {
            var s = cur
            var tick: Int?
            for _ in 0..<600 {
                _ = step(&s, inputs: [])
                if case .preServe = s.phase { continue }
                if s.ball != nil { tick = s.tick }
                break
            }
            botServe = (until, owner, tick)
        }
        guard let tick = botServe?.tick else { return nil }
        return min(t - Double(tick) * Tuning.dt, 0)
    }

    /// How far in front of where the match has it a serve is struck, if `s`'s ball is one: where the toss was.
    private func serveOffset(_ s: GameState) -> SIMD3<Float>? {
        // Not the Coach's, from across the net.
        guard let f = s.ball, let id = s.lastTouch, abs(f.startTime - Double(s.serveTick) * Tuning.dt) < 1e-6,
              f.p0.x * id.team.dir < 0 else { return nil }
        let at = Vec2(x: f.p0.x, z: f.p0.z), toss = SceneMapping.tossSpot(at, team: id.team)
        return [toss.x - at.x, 0, toss.z - at.z]
    }

    /// How far from where the match has it `s`'s ball is struck: a serve's where it was tossed, and one played
    /// late's where it waited. The match has that one flying on until it's played, so it'd leave from past the player.
    private func struckOff(_ s: GameState) -> SIMD3<Float> {
        if let by = serveOffset(s) { return by + tossOff }
        guard let late, let f = s.ball, late.start == f.startTime else { return .zero }
        return late.by
    }

    /// Keeps where the ball's to be played, and once it has been, how far off that it left from.
    private func followTouch(_ s: GameState) {
        guard let f = s.ball else {
            flights = nil
            return
        }
        let until = s.pending.flatMap { $0.kind == nil ? nil : Double($0.tick) * Tuning.dt }
        flights = ((f, until), flights.flatMap { $0.now.flight.startTime == f.startTime ? $0.before : $0.now })
        if let m = meeting, m.athlete == s.lastTouch, f.startTime > m.time - 0.5 * Tuning.dt { met = m }
        if let m = met, m.athlete == s.lastTouch, f.startTime > m.time + 0.5 * Tuning.dt, f.startTime < m.time + 0.3 {
            if late?.start != f.startTime { late = (f.startTime, m.at - [f.p0.x, max(f.p0.y, SceneMapping.ballRadius), f.p0.z]) }
        }
        meeting = nil
        guard let p = s.pending, let kind = p.kind, kind != .block, let id = p.athlete else { return }
        let time = Double(p.tick) * Tuning.dt
        if let at = SceneMapping.ballPosition(f, at: time, until: time) { meeting = (id, time, at) }
    }

    /// Where the ball in play is drawn: where it's played it waits for the touch, and then leaves from there.
    private func ballInPlay(_ s: GameState, _ fall: BallFall?, at t: Double) -> SIMD3<Float>? {
        guard let f = s.ball else { return nil }
        if t < f.startTime, let last = flights?.before { return SceneMapping.ballPosition(last.flight, at: t, until: last.until) }
        guard let at = fall?.position(at: t) ?? SceneMapping.ballPosition(f, at: t, until: flights?.now.until) else { return nil }
        return at + astray(s, f, at: t)
    }

    /// How far from where the match has it on `f`, `s`'s flight, the ball's drawn at `t`.
    func astray(_ s: GameState, _ f: Flight, at t: Double) -> SIMD3<Float> {
        // A serve's soon on its way. One played late evens out over the whole flight, short of where it's played or
        // lands: that's a throw from the hands to there, where any sooner it could go back before it goes.
        let k: Double
        if serveOffset(s) != nil {
            k = 1 - Double(Curve.smooth(t, f.startTime, f.startTime + min(0.2, f.duration * 0.6)))
        } else {
            // A block may miss it.
            let end = min(f.endTime, s.pending?.kind == .block ? f.endTime : flights?.now.until ?? f.endTime) - 3 * Tuning.dt
            k = 1 - min(max((t - f.startTime) / max(end - f.startTime, Tuning.dt), 0), 1)
        }
        return struckOff(s) * Float(k)
    }

    /// Off the court: back later, they start afresh.
    private func leave(_ id: AthleteID) {
        rigs[id]?.entity.isEnabled = false
        reaches[id] = nil
        steps[id] = nil
        offsets[id] = nil
        reaching.remove(id)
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

    private func drawBall(_ cur: GameState, at t: Double, realTime: Double, reduceMotion: Bool) {
        var p: SIMD3<Float>?
        var flying = false
        var shape = BallSlam.Drawn(position: .zero)
        if let f = cur.ball {
            lastFlight = f
            landTick = cur.pending.flatMap { $0.kind == nil ? $0.tick : nil }
        }
        follow(cur)
        if cur.ball != nil { tossOrigin = nil }
        let fall = fall(cur)
        if let toss = cur.serveToss, let m = cur.motion[toss.server] {
            // A human's toss: up to the contact point as the timing ring closes on it.
            let heightM = cur.rosters[toss.server.team.rawValue][toss.server].heightM
            let at = SceneMapping.tossBall(m.pos, team: toss.server.team, heightM: heightM, game: cur.settings.gameType,
                                           pressTime: toss.toss.start.time, contactTime: toss.toss.contactTime, at: realTime)
            let u = Float(min(1, max(0, (realTime - toss.toss.start.time) / Tuning.tossSeconds)))
            let top = SceneMapping.tossContact(m.pos, team: toss.server.team, game: cur.settings.gameType)
            let start = SIMD3(top.x, SceneMapping.handHeight(heightM), top.z)
            p = at + ((tossOrigin ?? start) - start) * (1 - u)
            tossOff = p! - top
        } else if let since = botToss(cur, at: t), since > -SceneMapping.botTossSeconds,
                  let m = cur.motion[cur.lineups[cur.score.serving.rawValue].server()] {
            let team = cur.score.serving, server = cur.lineups[team.rawValue].server()
            p = SceneMapping.tossBall(m.pos, team: team, heightM: cur.rosters[team.rawValue][server].heightM, game: cur.settings.gameType,
                                      pressTime: -SceneMapping.botTossSeconds, contactTime: 0, at: since)
            let u = Float(-since / SceneMapping.botTossSeconds)
            tossOff = .zero
            if let held = tossOrigin { p! += (held - SIMD3(p!.x, SceneMapping.handHeight(cur.rosters[team.rawValue][server].heightM), p!.z)) * u }
        } else if Self.isServeWaiting(cur), let rig = rigs[cur.lineups[cur.score.serving.rawValue].server()], rig.entity.isEnabled {
            // In the server's hand, waiting (for a human, until the toss).
            p = rig.handPosition(0) + [0, SceneMapping.ballRadius, 0]
            tossOrigin = p
            tossOff = .zero
        } else if let flight = cur.ball, let at = ballInPlay(cur, fall, at: t) {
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
        } else if let fall {
            // The rest of the way down (the drawing is a tick behind the match), and then where it was judged.
            p = fall.position(at: t)
            flying = t < fall.landTime
        } else if let last = lastBall {
            // Dead ball: it lies where it came down.
            p = [last.x, SceneMapping.ballRadius, last.z]
        } else if let play = cur.bigPlay, play.kind.endsPoint {
            // A phone that has just joined.
            p = [play.spot.x, SceneMapping.ballRadius, play.spot.z]
        }
        // A slam that's taken back leaves the ball where it came down.
        lastBall = slam.map { $0.ball.spot } ?? p
        updateBurst(flight: cur.ball, off: struckOff(cur), time: t, flying: !reduceMotion && flying && cur.lastTouch != nil)
        speedLines.isEnabled = false
        flightTrail.isEnabled = false
        guard let p else {
            ball.isEnabled = false
            ballShadow.isEnabled = false
            for e in ballTrail where e.isEnabled { e.isEnabled = false }
            return
        }
        ball.isEnabled = true
        var turn = shape.turn
        if flying, let f = lastFlight {
            let axis = simd_normalize(SIMD3<Float>(-f.v0.z, 0.6, f.v0.x))
            let angle = Float(t - f.startTime) * min(30, f.v0.length * 1.4)
            turn = simd_quatf(angle: angle, axis: axis)
        }
        let hot = flying && (cur.lastTouch.map { OnFire.isOnFire($0, cur) } ?? false)
        if !reduceMotion, flying, !hot, let f = cur.ball, t >= f.startTime, cur.bigPlay == nil,
           let past = ballInPlay(cur, nil, at: max(f.startTime, t - 0.075)) {
            let length = min(1.25, simd_distance(past, p))
            if length > SceneMapping.ballRadius {
                let trail = Transform(scale: [1, length, 1],
                                      rotation: simd_quatf(from: [0, 1, 0], to: simd_normalize(past - p)), translation: p)
                flightTrail.transform = trail
                flightTrail.isEnabled = true
                if let swing = cur.notes.swing, swing.shot == .power, cur.lastTouch == swing.hitter, length > 0.52 {
                    speedLines.transform = trail
                    speedLines.isEnabled = true
                }
            }
        }
        ball.transform = Transform(scale: shape.scale, rotation: turn, translation: p)
        ballShadow.isEnabled = true
        ballShadow.position = [p.x, 0.004, p.z]
        let s = max(0.3, 1 - p.y / 8) * shape.scale.x
        ballShadow.scale = [s, 1, s]
        // A flaming trail off an on-fire hitter's touch.
        for (i, e) in ballTrail.enumerated() {
            let back = t - 0.014 * Double(i + 1)
            guard hot, let f = lastFlight, back > f.startTime,
                  let at = ballInPlay(cur, fall, at: back) ?? fall?.position(at: back) ?? SceneMapping.ballPosition(f, at: back) else {
                if e.isEnabled { e.isEnabled = false }
                continue
            }
            e.position = at
            if !e.isEnabled { e.isEnabled = true }
        }
    }

    private func updateBurst(flight: Flight?, off: SIMD3<Float>, time: Double, flying: Bool) {
        guard flying, let flight, flight.v0.length > 9 else {
            contactBurst.isEnabled = false
            return
        }
        let u = Float((time - flight.startTime) / 0.16)
        guard u >= 0, u < 1 else { contactBurst.isEnabled = false; return }
        contactBurst.position = SIMD3(flight.p0.x, flight.p0.y, flight.p0.z) + off
        contactBurst.orientation = camera.orientation
        contactBurst.scale = SIMD3(repeating: 0.55 + u * 1.15)
        contactBurst.components.set(OpacityComponent(opacity: 1 - u * u))
        contactBurst.isEnabled = true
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

    /// How the ball comes down, if it's to land.
    private func fall(_ s: GameState) -> BallFall? {
        guard let f = lastFlight else { return nil }
        let land = BallFall.landTime(tick: landTick, f)
        if let p = s.bigPlays.newest, p.slams, s.step >= p.startStep, s.ball == nil ? slam != nil : landTick != nil {
            return BallFall(flight: f, landTime: land, from: s.slow.playTime(atStep: Double(p.startStep)) - Tuning.dt)
        }
        return landTick == nil ? nil : BallFall(flight: f, landTime: land, from: land - BallFall.lead)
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
        playerShadows = [:]
        landingTicks = [:]
        yaws = [:]
        strides = [:]
        holds = [:]
        reaches = [:]
        steps = [:]
        offsets = [:]
        touching = [:]
        reaching = []
        botServe = nil
        meeting = nil
        met = nil
        tossOff = .zero
        flights = nil
        late = nil
        letGo = [:]
        lastBall = nil
        tossOrigin = nil
        lastFlight = nil
        landTick = nil
        slam = nil
        lastRenderTime = nil
        let shadowMesh = MeshResource.generateCylinder(height: 0.003, radius: 1)
        var shadowMaterial = ToonMaterial.flat(Palette.navy)
        shadowMaterial.blending = .transparent(opacity: .init(floatLiteral: 0.40))
        for roster in s.rosters {
            for a in roster.athletes {
                let rig = PlayerRig(look: looks[a.id] ?? SceneMapping.look(for: a, gameType: s.settings.gameType),
                                    heightM: a.heightM, style: style)
                rig.entity.isEnabled = false
                rig.prepareFire()
                let shadow = ModelEntity(mesh: shadowMesh, materials: [shadowMaterial])
                rig.entity.addChild(shadow)
                playerShadows[a.id] = shadow
                root.addChild(rig.entity)
                rigs[a.id] = rig
            }
        }
        builtRosters = s.rosters
    }
}
