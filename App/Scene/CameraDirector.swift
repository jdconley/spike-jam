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
    /// for the thumbs). Capped at `maxFov`.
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

/// Picks and moves the camera (thumb controls design §2). In a match a person plays it's behind
/// their team for everything: their serve, the other team's serve coming at them, and the whole
/// rally whoever has the ball. Those shots are one family, all looking exactly the same way and
/// only sliding and closing in with the play, so "up" on screen always means over the net. The
/// last moments of a kill or a stuff that isn't a big play get a punch-in, and the huddle and an argument
/// their own shots. A big play's shot comes over these (`BigPlayDirector`, `frame`'s `over`).
///
/// With nobody playing (`-demo autoplay`) it's the TV look (spec §4.4): behind the server,
/// swooping on attacks, and a wide sideline shot otherwise.
///
/// `shot(for:events:)` is the shot a state calls for; `frame(for:events:dt:)` eases the camera
/// toward it, cuts to the serve, and shakes it on kills, stuffs and aces. It moves in real time, however
/// slow the match runs.
@MainActor
final class CameraDirector {
    enum Kind: Equatable, Sendable {
        case wide, serve, receive, behind, swoop, killFinish, huddle, dispute
    }

    /// The whole court from high on the near sideline, home on the left.
    static let wideSideline = CameraShot(position: [0, 11.5, 15], target: [0, 0.2, 0.9], fov: 36)

    var ownership: any LocalOwnership
    /// The viewport's width over height. Landscape phones run from 1.78 (SE) to 2.17 (17 Pro).
    var aspect: Float = 2.17
    /// Where the HUD leaves the court clear. `HUDLayout` sets them for the view's size.
    var aimBands = AimBands()

    struct AimBands: Equatable, Sendable {
        /// The highest NDC y the court you aim on may reach, under the top band.
        var top: Float = 0.92
        /// How far below the view's middle it may reach, above the corner hints.
        var bottom: Float = 0.78
        /// How far below the middle your server may reach, above the thumbs' room.
        var thumbs: Float = 0.78
    }
    /// Reduce Motion: no punch-in and no shake.
    var reduceMotion: () -> Bool = { false }
    /// Optional isolated Skills Camp filter: only frame visible athletes so hidden parked players
    /// never pull the camera back.
    var visibleAthletes: Set<AthleteID>?
    /// The shot drawn last frame, but for a big play's.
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
               !isBigPlay(s, p), !reduceMotion(), let landing = landingSpot(s) {
                // The attacker is the winner for a kill, the stuffed hitter's team for a block.
                let attacking = reason == .kill ? p.team : p.team.other
                let shot = finishShot(attacking: attacking, landing: landing)
                finish = shot
                return (.killFinish, shot)
            }
            finish = nil
            return ownership.localSide.map { playedRally(s, local: $0) } ?? watchedRally(s)
        case .deadBall:
            if let finish { return (.killFinish, finish) }
            return betweenPlays(s)
        case .huddle:
            finish = nil
            // The huddle on the court: looking down over your own half, where you tap a player.
            if let local = ownership.localSide { return (.huddle, huddleShot(s, local: local)) }
            return (.wide, Self.wideSideline)
        case .dispute:
            finish = nil
            // A player arguing with the first referee: the two of them, close.
            if let d = s.disputes.current { return (.dispute, disputeShot(s, d)) }
            return betweenPlays(s)
        default:
            finish = nil
            return betweenPlays(s)
        }
    }

    /// The ball coming down is a big play's, which has a shot of its own.
    private func isBigPlay(_ s: GameState, _ p: PendingContact) -> Bool {
        s.bigPlays.newest?.kind.endsPoint == true && s.bigPlays.contact == p.id
    }

    /// A rally `local` plays in: the serve until it's over the net, theirs until your pass, then
    /// behind your team whoever has the ball.
    private func playedRally(_ s: GameState, local: TeamSide) -> (kind: Kind, shot: CameraShot) {
        if s.pending?.kind == .serve { return serveOrReceive(s) }
        let focus = landingSpot(s)
        let mine = s.score.serving == local
        if isServeFlight(s), !mine || isServeApproaching(s) {
            return (mine ? .serve : .receive, behindShot(s, local: local, focus: focus))
        }
        return (.behind, behindShot(s, local: local, focus: focus))
    }

    /// A rally nobody plays in.
    private func watchedRally(_ s: GameState) -> (kind: Kind, shot: CameraShot) {
        if let p = s.pending, p.kind == .serve { return serveOrReceive(s) }
        if let p = s.pending, p.kind == .attack {
            return (.swoop, swoopShot(attacking: p.team, contact: landingSpot(s) ?? contactGuess(p, s)))
        }
        if let hitter = s.lastTouch, isAttackInFlight(s), let from = s.ball?.p0 {
            // The block and the dig, still from behind the hitter.
            return (.swoop, swoopShot(attacking: hitter.team, contact: [from.x, from.y, from.z]))
        }
        if isServeApproaching(s) { return (.serve, serveShot(s)) }
        return (.wide, Self.wideSideline)
    }

    /// Between rallies, and after the last one.
    private func betweenPlays(_ s: GameState) -> (kind: Kind, shot: CameraShot) {
        guard let local = ownership.localSide else { return (.wide, Self.wideSideline) }
        return (.behind, behindShot(s, local: local, focus: nil))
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

    // MARK: Behind your team

    /// How steeply the camera behind your team looks down, in degrees: high enough to see their
    /// floor over the net, low enough that a high set stays on screen.
    static let behindPitch: Float = 36
    /// How far it stands from the spot it looks at. Far, with a long lens, so the court's lines
    /// hardly lean and their side isn't small.
    static let behindDistance: Float = 30
    /// How much of the play's distance off the middle the camera slides along, and at most.
    static let behindSlide: Float = 0.14
    static let behindSlideLimit: Float = 0.6
    /// Your back line's usual depth and a usual set's height, always kept in view, so the shot only
    /// moves for something further out.
    static let behindDepth: Float = 7.6
    static let behindLoft: Float = 4.2
    /// Where your six's feet and the ball may reach, in NDC y: just inside the bottom and the top.
    static let behindFeet: Float = 0.95
    static let behindBall: Float = 0.94

    /// The camera behind `local`'s team: their court over the net, under the top band and above the
    /// corner hints; all six of `local`'s players; and the ball's whole flight. It always looks the
    /// same way (straight over the net, `behindPitch` down) and only slides toward `focus`, the spot
    /// the play is going to, and comes closer when everyone is.
    func behindShot(_ s: GameState, local: TeamSide, focus: SIMD3<Float>?) -> CameraShot {
        let dir = local.dir
        /// A point, and how far above (+) or below (−) the middle of the view it may land.
        var limits: [(p: SIMD3<Float>, up: Float, down: Float)] = []
        func keep(_ p: SIMD3<Float>, up: Float = CameraDirector.behindBall, down: Float = CameraDirector.behindFeet) {
            limits.append((p, up, down))
        }
        for c in Self.courtCorners(local.other) {
            keep(c, up: min(aimBands.top, Self.behindBall), down: min(aimBands.bottom, Self.behindFeet))
        }
        keep([-dir * Self.behindDepth, 0, 0])
        keep([-dir, Self.behindLoft, 0])
        // Your visible players, feet to head (and up, when they jump).
        for (_, id) in s.lineups[local.rawValue].onCourt(isServing: s.isServing(local)) {
            if let visibleAthletes, !visibleAthletes.contains(id) { continue }
            guard let m = s.motion[id] else { continue }
            let feet = m.height(atTick: s.tick)
            keep([m.pos.x, feet, m.pos.z])
            keep([m.pos.x, feet + s.rosters[local.rawValue][id].heightM, m.pos.z])
        }
        // The server and the toss, before it's struck. Your own stands clear of your thumbs.
        if isServeComing(s) {
            let (p, side) = server(s)
            let toss = SceneMapping.tossContact(p, team: side, game: s.settings.gameType) + [0, 0.3, 0]
            keep(toss)
            if side == local { keep([p.x, 0.7, p.z], down: min(aimBands.thumbs, Self.behindFeet)) }
        }
        // The ball's flight, so the shot is ready for its top before it gets there, and as far past
        // its end as a late touch lets it go. A ball shanked far off the court is let go.
        if let f = s.ball, s.phase == .rally {
            let span = f.endTime + Tuning.graceWindow - f.startTime
            for k in 0...8 {
                let p = f.position(at: f.startTime + span * Double(k) / 8)
                keep([min(max(p.x, -11), 11), min(max(p.y, 0), 7), min(max(p.z, -6.5), 6.5)], down: 1)
            }
        }
        let slide = min(max((focus?.z ?? 0) * Self.behindSlide, -Self.behindSlideLimit), Self.behindSlideLimit)
        return Self.behind(dir: dir, slide: slide, limits: limits, aspect: aspect)
    }

    /// The shot from behind the team facing `dir`, closest in, that keeps each point within its
    /// limits. Its direction is fixed: what it finds is how far up the court it looks, where the
    /// highest and the lowest points need the same width of view, and that width.
    private static func behind(dir: Float, slide: Float, limits: [(p: SIMD3<Float>, up: Float, down: Float)],
                               aspect: Float) -> CameraShot {
        let pitch = behindPitch * .pi / 180
        let back = SIMD3<Float>(-dir * cosf(pitch), sinf(pitch), 0) * behindDistance
        /// The view half-width (a tangent) the top, the bottom and the sides need, looking at `x`.
        func needs(_ x: Float) -> (shot: CameraShot, up: Float, down: Float, side: Float) {
            let target = SIMD3<Float>(x * dir, 0, slide)
            let shot = CameraShot(position: target + back, target: target, fov: 90)
            let b = shot.basis
            var up: Float = 0, down: Float = 0, side: Float = 0
            for l in limits {
                let d = l.p - shot.position
                let z = max(simd_dot(d, b.forward), 1)
                let y = simd_dot(d, b.up) / z
                up = max(up, y / l.up)
                down = max(down, -y / l.down)
                side = max(side, abs(simd_dot(d, b.right)) / (z * aspect * 0.95))
            }
            return (shot, up, down, side)
        }
        var lo: Float = -8, hi: Float = 8
        for _ in 0..<20 {
            let mid = (lo + hi) / 2
            let n = needs(mid)
            if n.up > n.down { lo = mid } else { hi = mid }
        }
        let n = needs((lo + hi) / 2)
        var shot = n.shot
        shot.fov = min(2 * atanf(max(n.up, n.down, n.side)) * 180 / .pi, 60)
        return shot
    }

    /// The serve: from behind your team, whoever serves, or behind the server when nobody plays.
    private func serveOrReceive(_ s: GameState) -> (kind: Kind, shot: CameraShot) {
        guard let local = ownership.localSide else { return (.serve, serveShot(s)) }
        return (local == s.score.serving ? .serve : .receive, behindShot(s, local: local, focus: nil))
    }

    // MARK: The other shots

    /// The serving side's server: where they stand, and their side.
    private func server(_ s: GameState) -> (pos: Vec2, side: TeamSide) {
        let side = s.score.serving
        let server = s.lineups[side.rawValue].server()
        return (s.motion[server]?.pos ?? LocalFrame.toWorld(Formations.serverSpot, team: side), side)
    }

    /// With nobody playing: high behind the server, over their shoulder, at the other court.
    func serveShot(_ s: GameState) -> CameraShot {
        let (p, side) = server(s)
        let dir = side.dir
        let shot = CameraShot(position: [p.x - dir * 8, 8, p.z * 0.6], target: [-dir * 1, 0, p.z * 0.15], fov: 30)
        let toss = SceneMapping.tossContact(p, team: side, game: s.settings.gameType)
        let body: [SIMD3<Float>] = [[p.x, 0.7, p.z], toss + [0, 0.3, 0]]
        return shot.fitting(Self.courtCorners(side.other) + body, aspect: aspect)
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

    /// With nobody playing: low behind the hitter on their side, toward the near sideline, looking
    /// over the net at the court they hit into, with the contact point in view.
    func swoopShot(attacking side: TeamSide, contact: SIMD3<Float>) -> CameraShot {
        let dir = side.dir
        let shot = CameraShot(position: [contact.x - dir * 7.0, 4.6, contact.z * 0.45 + 3.2],
                              target: [dir * 3.8, 0.8, contact.z * 0.25], fov: 44)
        return shot.fitting(Self.courtCorners(side.other) + [contact], aspect: aspect)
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

    /// The server has the ball, or has tossed it.
    private func isServeComing(_ s: GameState) -> Bool {
        if case .preServe = s.phase { return true }
        return s.phase == .rally && s.pending?.kind == .serve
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

    /// The most a shot may turn the view and still be eased to, in degrees. Past it, the camera
    /// would swing round through nothing, so it cuts.
    static let easedTurn: Float = 40

    /// Whether going from the drawn shot to `want`, of kind `next`, is a cut.
    private func cuts(to next: Kind, _ want: CameraShot) -> Bool {
        guard next != kind else { return false }
        switch next {
        case .dispute:
            return true
        case .serve, .receive, .behind:
            // Within the family it glides. From anywhere else it's behind you at once, so you're
            // never asked to aim while it moves.
            return ownership.localSide == nil || ![.serve, .receive, .behind].contains(kind)
        case .killFinish, .huddle:
            // Your own kill is a glide ahead; theirs is seen from their side.
            return ownership.localSide != nil && simd_dot(current.basis.forward, want.basis.forward) < cosf(Self.easedTurn * .pi / 180)
        case .swoop, .wide:
            return false
        }
    }

    /// The camera for this frame: eased toward `shot(for:events:)` by `dt` seconds
    /// (`Presentation.Frame.dt`: real ones), cut where easing would swing it, and shaken on a kill, a stuff
    /// or an ace. `over` puts a big play's shot over it.
    func frame(for s: GameState, events: [GameEvent], dt: Double, over: (CameraShot) -> CameraShot = { $0 }) -> CameraShot {
        clock += dt
        for e in events where !reduceMotion() {
            if case .point(_, let reason) = e, reason == .kill || reason == .block || reason == .ace {
                shakeLeft = Self.shakeDuration
            }
        }
        let (next, want) = pick(s, events)
        if cuts(to: next, want) {
            current = want
        } else {
            let rate: Double = switch next {
            case .swoop: 4.5
            case .killFinish: 5
            case .serve, .receive: 4
            case .behind: 3.6
            case .wide: 2.4
            case .huddle: 2.2
            case .dispute: 3
            }
            current = current.mixed(want, Float(1 - exp(-rate * max(dt, 0))))
        }
        kind = next
        let drawn = over(current)
        guard shakeLeft > 0 else { return drawn }
        shakeLeft = max(0, shakeLeft - dt)
        let k = Self.shakeAmplitude * Float(shakeLeft / Self.shakeDuration)
        let jolt = SIMD3<Float>(sinf(Float(clock) * 53), sinf(Float(clock) * 71 + 1), sinf(Float(clock) * 37 + 2)) * k
        var shaken = drawn
        shaken.position += jolt
        // Never into the floor, from a camera lying on it.
        shaken.position.y = max(shaken.position.y, min(drawn.position.y, 0.08))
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
