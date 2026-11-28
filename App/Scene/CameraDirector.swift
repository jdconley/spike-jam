import Foundation
import simd
import SpikeCore

/// Where the camera is, what it looks at, and how wide it sees.
struct CameraShot: Equatable, Sendable {
    var position: SIMD3<Float>
    var target: SIMD3<Float>
    /// The vertical field of view, in degrees.
    var fov: Float

    /// The camera's right, up and forward axes, with world up as up (as `Entity.look(at:from:)`).
    var basis: (right: SIMD3<Float>, up: SIMD3<Float>, forward: SIMD3<Float>) {
        let forward = simd_normalize(target - position)
        let right = simd_normalize(simd_cross(forward, [0, 1, 0]))
        return (right, simd_cross(right, forward), forward)
    }

    /// Where `p` lands on screen in normalized device coordinates, −1...1 across and up the view,
    /// for a viewport `aspect` (width / height). Nil when `p` is behind the camera.
    func project(_ p: SIMD3<Float>, aspect: Float) -> SIMD2<Float>? {
        let b = basis
        let d = p - position
        let z = simd_dot(d, b.forward)
        guard z > 1e-3 else { return nil }
        let t = tanf(fov * .pi / 360)
        return [simd_dot(d, b.right) / (z * t * aspect), simd_dot(d, b.up) / (z * t)]
    }

    /// `self` blended `t` of the way to `o`.
    func mixed(_ o: CameraShot, _ t: Float) -> CameraShot {
        CameraShot(position: simd_mix(position, o.position, SIMD3(repeating: t)),
                   target: simd_mix(target, o.target, SIMD3(repeating: t)),
                   fov: fov + (o.fov - fov) * t)
    }

    /// This shot with its field of view widened, if needed, so every point in `points` lands
    /// within `edge` of the view's sides, below `top` and above `-bottom` (the bottom keeps room
    /// for the switch strip). Capped at `maxFov`.
    func fitting(_ points: [SIMD3<Float>], aspect: Float, edge: Float = 0.92, top: Float? = nil, bottom: Float = 0.78,
                 maxFov: Float = 75) -> CameraShot {
        let top = top ?? edge
        let b = basis
        var need = tanf(fov * .pi / 360)
        for p in points {
            let d = p - position
            let z = simd_dot(d, b.forward)
            guard z > 1e-3 else { continue }
            let x = simd_dot(d, b.right), y = simd_dot(d, b.up)
            need = max(need, abs(x) / (z * aspect * edge), y >= 0 ? y / (z * top) : -y / (z * bottom))
        }
        var out = self
        out.fov = max(fov, min(2 * atanf(need) * 180 / .pi, maxFov))
        return out
    }
}

/// Picks and moves the camera (spec §4.4): behind the server for your own team's serve, behind
/// your own back line when the other team serves (the serve comes at you, until your pass),
/// swooping on attacks, a wide sideline shot otherwise, and a punch-in on the last moments of a
/// kill or a stuff. With nobody playing (`-demo autoplay`) every serve is from behind the server.
/// During the local player's aimed touches (`LocalOwnership.aimWindow`) the other team's court
/// stays in view, because that's where you aim.
///
/// `shot(for:events:)` is the shot a state calls for; `frame(for:events:dt:)` eases the camera
/// toward it, cuts to the serve, and shakes it on kills. The slow motion itself is the
/// presentation clock's (`Presentation`): this only ever sees the state being drawn.
@MainActor
final class CameraDirector {
    enum Kind: Equatable, Sendable {
        case wide, serve, receive, swoop, killFinish, huddle, dispute
    }

    /// The whole court from high on the near sideline, home on the left.
    static let wideSideline = CameraShot(position: [0, 11.5, 15], target: [0, 0.2, 0.9], fov: 36)

    var ownership: any LocalOwnership
    /// The viewport's width over height. Landscape phones run from 1.78 (SE) to 2.17 (17 Pro).
    var aspect: Float = 2.17
    /// Where the HUD leaves the court clear during the local player's aimed touches, as the
    /// highest and lowest NDC y their court may reach (Review Focus 5). `HUDLayout` sets them for
    /// the view's size.
    var aimBands = AimBands()

    struct AimBands: Equatable, Sendable {
        var top: Float = 0.92
        var bottom: Float = 0.78
    }
    /// The shot drawn last frame.
    private(set) var current: CameraShot = CameraDirector.wideSideline
    private(set) var kind: Kind = .wide
    /// The kill or stuff close-up, held through the dead ball after it.
    private var finish: CameraShot?
    private var shakeLeft: Double = 0
    private var clock: Double = 0

    /// How long and how hard the camera shakes on a kill or a stuff.
    static let shakeDuration = 0.35
    static let shakeAmplitude: Float = 0.1

    init(ownership: any LocalOwnership = HumanOwnership.nobody) {
        self.ownership = ownership
    }

    // MARK: The shot a state calls for

    /// The shot for `s`. `events` are the ones that just happened.
    func shot(for s: GameState, events: [GameEvent]) -> CameraShot {
        pick(s, events).shot
    }

    /// The kind of shot `s` calls for, and the shot.
    func pick(_ s: GameState, _ events: [GameEvent]) -> (kind: Kind, shot: CameraShot) {
        switch s.phase {
        case .preServe:
            finish = nil
            return serveOrReceive(s)
        case .rally:
            if let p = s.pending, p.kind == nil, let reason = p.reason, reason == .kill || reason == .block,
               let landing = landingSpot(s) {
                // The attacker is the winner for a kill, the stuffed hitter's team for a block.
                let attacking = reason == .kill ? p.team : p.team.other
                let shot = finishShot(attacking: attacking, landing: landing)
                finish = shot
                return (.killFinish, shot)
            }
            finish = nil
            if let p = s.pending, p.kind == .serve {
                // A human's serve clock: the line-ups are set and the server waits for the toss.
                return serveOrReceive(s)
            }
            if let p = s.pending, p.kind == .attack {
                return (.swoop, swoopShot(attacking: p.team, contact: landingSpot(s) ?? contactGuess(p, s),
                                          aiming: ownership.aimWindow(in: s) == .attack))
            }
            if let hitter = s.lastTouch, isAttackInFlight(s), let from = s.ball?.p0 {
                // The block and the dig, still from behind the hitter.
                return (.swoop, swoopShot(attacking: hitter.team, contact: [from.x, from.y, from.z]))
            }
            if isServeFlight(s), let local = ownership.localSide, local != s.score.serving {
                // Their serve coming at you, until your pass.
                return (.receive, receiveShot(s, local: local))
            }
            if isServeApproaching(s) {
                return (.serve, serveShot(s))
            }
            return (.wide, Self.wideSideline)
        case .deadBall:
            if let finish { return (.killFinish, finish) }
            return (.wide, Self.wideSideline)
        case .huddle:
            finish = nil
            // The huddle on the court: looking down over your own half, where you tap a player.
            if let local = ownership.localSide { return (.huddle, huddleShot(s, local: local)) }
            return (.wide, Self.wideSideline)
        case .dispute:
            finish = nil
            // A player arguing with the first referee: the two of them, close.
            if let d = s.disputes.current { return (.dispute, disputeShot(s, d)) }
            return (.wide, Self.wideSideline)
        default:
            finish = nil
            return (.wide, Self.wideSideline)
        }
    }

    /// The argument: a two-shot from the arguer's side of the court, low and close, of them and
    /// the first referee up on the stand, with room above their heads for the speech bubbles.
    func disputeShot(_ s: GameState, _ d: Dispute) -> CameraShot {
        let spot = Choreographer.disputeSpot(team: d.arguer.team, second: false)
        let ref = Officiating.post(.first, netHeight: SceneMapping.netHeight(s.settings)).position
        let refHead = ref + [0, Officiating.height(.first), 0]
        // Side-on to the two of them, from the free zone behind the stand, the court beyond.
        let player = SIMD2<Float>(spot.x, spot.z), stand = SIMD2<Float>(ref.x, ref.z)
        let mid = (player + stand) / 2
        let along = simd_normalize(stand - player)
        var side = SIMD2<Float>(-along.y, along.x)
        if side.y > 0 { side = -side }
        let at = mid + side * 3.4 + along * 0.2
        let shot = CameraShot(position: [at.x, 2.3, at.y], target: [mid.x, 2.0, mid.y], fov: 34)
        return shot.fitting([[spot.x, 0, spot.z], [spot.x, 2.7, spot.z], refHead + [0, 1.1, 0], [ref.x, 0, ref.z]],
                            aspect: aspect, edge: 0.8, top: 0.75, bottom: 0.85)
    }

    /// The serve as the local player sees it: from behind the server when it's their own team's
    /// (or nobody plays), from behind their own back line when the other team serves.
    private func serveOrReceive(_ s: GameState) -> (kind: Kind, shot: CameraShot) {
        if let local = ownership.localSide, local != s.score.serving { return (.receive, receiveShot(s, local: local)) }
        return (.serve, serveShot(s))
    }

    /// The serving side's server: where they stand, and their side.
    private func server(_ s: GameState) -> (pos: Vec2, side: TeamSide) {
        let side = s.score.serving
        let server = s.lineups[side.rawValue].server()
        return (s.motion[server]?.pos ?? LocalFrame.toWorld(Formations.serverSpot, team: side), side)
    }

    /// High behind the server, over their shoulder, at the other court: the server from about the
    /// knees up and the toss's contact point stay on screen (above the switch strip), and
    /// their court opens up over the net, where you aim.
    func serveShot(_ s: GameState) -> CameraShot {
        let (p, side) = server(s)
        let dir = side.dir
        let shot = CameraShot(position: [p.x - dir * 8, 8, p.z * 0.6], target: [-dir * 1, 0, p.z * 0.15], fov: 30)
        let toss = SceneMapping.tossContact(p, team: side, game: s.settings.gameType)
        let body: [SIMD3<Float>] = [[p.x, 0.7, p.z], toss + [0, 0.3, 0]]
        // Your own serve keeps clear of the HUD from the line-ups on, so the server is never under
        // the switch strip.
        let yours = ownership.localSide == side
        return fit(shot, Self.courtCorners(side.other) + body, aiming: yours || ownership.aimWindow(in: s) == .serve)
    }

    /// Their serve, from high behind `local`'s back line, looking across the net at the server:
    /// the serve flies at you. Your passers' half of the court and the server with their toss
    /// stay on screen.
    func receiveShot(_ s: GameState, local: TeamSide) -> CameraShot {
        let (p, side) = server(s)
        let dir = local.dir
        let shot = CameraShot(position: [-dir * 16, 7.5, p.z * 0.3], target: [dir * 2, 0, p.z * 0.4], fov: 34)
        let toss = SceneMapping.tossContact(p, team: side, game: s.settings.gameType)
        let mine: [SIMD3<Float>] = [[-dir * 6, 0, -Court.halfWidth], [-dir * 6, 0, Court.halfWidth],
                                    [0, 0, -Court.halfWidth], [0, 0, Court.halfWidth]]
        return shot.fitting(mine + [[p.x, 0, p.z], toss + [0, 0.3, 0]], aspect: aspect)
    }

    /// The huddle (radial huddle design): a high three-quarter view over `local`'s half from
    /// behind their back line and off the near sideline, the net across the top. All six of
    /// `local`'s players stand in view below the top bar, with room around them for the ring.
    func huddleShot(_ s: GameState, local: TeamSide) -> CameraShot {
        let dir = local.dir
        let shot = CameraShot(position: [-dir * 14.5, 11.5, 7.5], target: [-dir * 4.4, 0, 0.6], fov: 40)
        let lineup = s.lineups[local.rawValue]
        var points = Self.courtCorners(local)
        for (_, id) in lineup.onCourt(isServing: s.isServing(local)) {
            guard let m = s.motion[id] else { continue }
            let h = s.rosters[local.rawValue][id].heightM
            points += [[m.pos.x, 0, m.pos.z], [m.pos.x, h + 0.9, m.pos.z]]
        }
        return shot.fitting(points, aspect: aspect, edge: 0.9, top: min(aimBands.top, 0.92) - 0.06, bottom: 0.88)
    }

    /// Low behind the hitter on their side, toward the near sideline, looking over the net at the
    /// court they hit into, with the contact point in view.
    func swoopShot(attacking side: TeamSide, contact: SIMD3<Float>, aiming: Bool = false) -> CameraShot {
        let dir = side.dir
        let shot = CameraShot(position: [contact.x - dir * 7.0, 4.6, contact.z * 0.45 + 3.2],
                              target: [dir * 3.8, 0.8, contact.z * 0.25], fov: 44)
        return fit(shot, Self.courtCorners(side.other) + [contact], aiming: aiming)
    }

    /// `shot` widened to show `points`; while the local player aims, clear of the HUD's bands.
    private func fit(_ shot: CameraShot, _ points: [SIMD3<Float>], aiming: Bool) -> CameraShot {
        guard aiming else { return shot.fitting(points, aspect: aspect) }
        return shot.fitting(points, aspect: aspect, top: min(aimBands.top, 0.92), bottom: min(aimBands.bottom, 0.78))
    }

    /// The punch-in on where a kill or a stuff comes down, from the hitter's side.
    func finishShot(attacking side: TeamSide, landing: SIMD3<Float>) -> CameraShot {
        let dir = side.dir
        return CameraShot(position: [-dir * 6.5, 3.6, landing.z * 0.4 + 3.6],
                          target: [landing.x, 0.4, landing.z], fov: 30)
    }

    /// The four corners of `side`'s court, on the floor.
    static func courtCorners(_ side: TeamSide) -> [SIMD3<Float>] {
        let far = side.dir * -Court.halfLength
        return [[0, 0, -Court.halfWidth], [0, 0, Court.halfWidth], [far, 0, -Court.halfWidth], [far, 0, Court.halfWidth]]
    }

    /// Where the ball in the air comes down (or reaches its contact).
    private func landingSpot(_ s: GameState) -> SIMD3<Float>? {
        guard let f = s.ball else { return nil }
        let p = f.position(at: f.endTime)
        return [p.x, p.y, p.z]
    }

    /// The hitter's spot at the net, when there's no set in the air to read the contact from.
    private func contactGuess(_ p: PendingContact, _ s: GameState) -> SIMD3<Float> {
        let at = p.athlete.flatMap { s.motion[$0]?.pos } ?? Vec2(x: -p.team.dir, z: 0)
        return [at.x, 3, at.z]
    }

    /// The ball in the air is an attack, on its way to the block or the dig.
    private func isAttackInFlight(_ s: GameState) -> Bool {
        guard let p = s.pending, p.kind == .block || p.kind == .dig, s.touchesThisSide == 0,
              let hitter = s.lastTouch, p.team == hitter.team.other else { return false }
        return !isServeFlight(s)
    }

    /// The serve is in the air and hasn't crossed the net yet.
    private func isServeApproaching(_ s: GameState) -> Bool {
        guard isServeFlight(s), let f = s.ball else { return false }
        return f.position(at: s.time).x * s.score.serving.dir < 0
    }

    private func isServeFlight(_ s: GameState) -> Bool {
        guard let f = s.ball, s.serveTick >= 0 else { return false }
        return abs(f.startTime - Double(s.serveTick) * Tuning.dt) < Tuning.dt / 2
    }

    // MARK: Moving the camera

    /// The camera for this frame: eased toward `shot(for:events:)` by `dt` seconds of
    /// presentation time (so slow motion slows it too), cut straight to the serve, and shaken on
    /// a kill or a stuff.
    func frame(for s: GameState, events: [GameEvent], dt: Double) -> CameraShot {
        clock += dt
        for e in events {
            if case .point(_, let reason) = e, reason == .kill || reason == .block {
                shakeLeft = Self.shakeDuration
            }
        }
        let (next, want) = pick(s, events)
        if (next == .serve || next == .receive || next == .dispute) && kind != next {
            current = want
        } else {
            let rate: Double = switch next {
            case .swoop: 4.5
            case .killFinish: 5
            case .serve, .receive: 4
            case .wide: 2.4
            case .huddle: 2.2
            case .dispute: 3
            }
            current = current.mixed(want, Float(1 - exp(-rate * max(dt, 0))))
        }
        kind = next
        guard shakeLeft > 0 else { return current }
        shakeLeft = max(0, shakeLeft - dt)
        let k = Self.shakeAmplitude * Float(shakeLeft / Self.shakeDuration)
        let jolt = SIMD3<Float>(sinf(Float(clock) * 53), sinf(Float(clock) * 71 + 1), sinf(Float(clock) * 37 + 2)) * k
        var shaken = current
        shaken.position += jolt
        shaken.target += jolt * 0.5
        return shaken
    }

    /// Jumps straight to the shot for `s`, as at the start of a match.
    func reset(to s: GameState) {
        finish = nil
        shakeLeft = 0
        let (k, shot) = pick(s, [])
        kind = k
        current = shot
    }
}
