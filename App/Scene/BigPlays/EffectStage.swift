import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore

/// What an effect sees of the match each frame: where the ball, the players and the camera are drawn.
@MainActor
final class EffectStage {
    /// Weak: the effects outlive a match, and its scene mustn't.
    weak var scene: CourtScene?
    private(set) var play: BigPlay
    /// The live state.
    private(set) var state: GameState
    /// Which way is up the screen from behind your team: the x to look along.
    let up: Float
    /// Where the ball is drawn.
    private(set) var ball: SIMD3<Float>
    /// There's a ball to see: a slam's flies out of the arena.
    private(set) var ballIsThere = true
    /// What the camera stands by: the ball, or where it was slammed.
    private(set) var anchor: SIMD3<Float>
    /// What it looks at: the same, and after a slammed ball for a moment as it goes.
    private(set) var eye: SIMD3<Float>
    /// Real seconds since a slammed ball left the floor; nil before.
    private(set) var flung: Double?
    private var flungAt: Double?
    /// Its flight, kept once it's down.
    private(set) var flight: Flight?
    /// Where the touch was that the play is (or whose ball comes down).
    private(set) var touch: SIMD3<Float>
    /// The play's spot on the floor.
    var spot: SIMD3<Float> { [play.spot.x, 0, play.spot.z] }
    /// How far through the effect the ball comes down, for a play that ends the point; 0 for one that
    /// starts as it's touched.
    private(set) var landsAt: Double
    /// The effect's length, in real seconds.
    let seconds: Double
    /// The camera drawn.
    var shot: CameraShot
    /// Where it's going in: what "behind the ball, as you look" means, from the first frame.
    var framing: CameraShot?
    let screen: BigPlayScreen
    /// Reduce Motion: the camera stays where it is.
    let still: Bool
    /// Points a shot has to keep in view, to fill again each frame.
    private(set) var kept: [SIMD3<Float>] = []
    var aspect: Float { Float(screen.size.width / max(screen.size.height, 1)) }

    func keep(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>? = nil) {
        kept.removeAll(keepingCapacity: true)
        kept.append(a)
        kept.append(b)
        kept.append(c)
        if let d { kept.append(d) }
    }

    init(_ play: BigPlay, state: GameState, scene: CourtScene, up: Float, shot: CameraShot, screen: BigPlayScreen, still: Bool = false) {
        self.play = play
        self.still = still
        self.scene = scene
        self.up = up
        self.shot = shot
        self.screen = screen
        self.state = state
        seconds = Double(Self.life(play)) * Tuning.dt
        flight = state.ball
        ball = [play.spot.x, SceneMapping.ballRadius, play.spot.z]
        touch = ball
        anchor = ball
        eye = ball
        landsAt = 0
        update(play, state)
        touch = state.ball.map { [$0.p0.x, $0.p0.y, $0.p0.z] + scene.astray(state, $0, at: $0.startTime) } ?? ball
        landsAt = Self.landing(play, state)
    }

    /// The real steps an effect lasts: it's gone well before control comes back.
    static func life(_ p: BigPlay) -> Int { p.steps + p.returnSteps / 2 }

    /// How far through it the ball lands.
    private static func landing(_ p: BigPlay, _ s: GameState) -> Double {
        guard p.kind.endsPoint else { return 0 }
        // Once it's down (a phone that has just joined), where the usual one is.
        let step = s.pending.flatMap { $0.kind == nil ? s.slow.realStep(ofTick: $0.tick) : nil } ?? min(s.step, p.startStep + p.steps / 2)
        return min(max(Double(step - p.startStep) / Double(life(p)), 0), 1)
    }

    /// Takes a frame: the play (a correction can move it a little), the state, and the ball as drawn.
    func update(_ p: BigPlay, _ s: GameState, now: Double? = nil) {
        play = p
        state = s
        if let f = s.ball { flight = f }
        if s.pending != nil { landsAt = Self.landing(p, s) }
        if let b = scene?.ballPosition { ball = b }
        ballIsThere = scene?.ballPosition != nil
        guard scene?.isFlung == true else {
            flung = nil
            flungAt = nil
            anchor = ball
            eye = ball
            return
        }
        let now = now ?? 0
        let at = flungAt ?? now
        flungAt = at
        flung = now - at
        anchor = spot + [0, SceneMapping.ballRadius, 0]
        let way = ball - anchor, far = simd_length(way)
        guard far > 0.01 else { return eye = anchor }
        // Quick, and settling.
        let k = Curve.smooth(now - at, 0, 0.07) * (1 - Curve.smooth(now - at, 0.35, 0.85))
        eye = anchor + way / far * min(far, 1.7) * k
    }

    // MARK: Where things are

    /// The way the ball flies, on the floor.
    var heading: SIMD3<Float> {
        guard let f = flight, hypot(f.v0.x, f.v0.z) > 0.2 else { return [up, 0, 0] }
        return simd_normalize([f.v0.x, 0, f.v0.z])
    }

    /// Where the ball is on its flight `seconds` of play time before now, not before the touch.
    func trail(_ seconds: Double) -> SIMD3<Float> {
        guard let f = flight else { return ball }
        // Found from the ball as drawn, so that it's smooth.
        let now = f.startTime + share * f.duration
        let then = max(now - seconds, f.startTime), p = f.position(at: then)
        let off = state.ball == nil ? .zero : scene?.astray(state, f, at: then) ?? .zero
        return [p.x + off.x, max(p.y + off.y, SceneMapping.ballRadius), p.z + off.z]
    }

    /// How much of its flight the ball has flown.
    var share: Double {
        guard let f = flight, state.ball != nil else { return 1 }
        let a = SIMD3<Float>(f.p0.x, f.p0.y, f.p0.z) + (scene?.astray(state, f, at: f.startTime) ?? .zero), e = f.position(at: f.endTime)
        let across = SIMD2<Float>(e.x - a.x, e.z - a.z), length = simd_length_squared(across)
        guard length > 0.01 else { return min(max((state.time - f.startTime) / max(f.duration, 1e-3), 0), 1) }
        return Double(min(max(simd_dot(SIMD2<Float>(ball.x - a.x, ball.z - a.z), across) / length, 0), 1))
    }

    /// A point of the ball's flight, 0...1 along it.
    func along(_ share: Double) -> SIMD3<Float> {
        guard let f = flight else { return ball }
        let then = f.startTime + share * f.duration, p = f.position(at: then), off = scene?.astray(state, f, at: then) ?? .zero
        return [p.x + off.x, max(p.y + off.y, SceneMapping.ballRadius), p.z + off.z]
    }

    func rig(_ id: AthleteID) -> PlayerRig? { scene?.rigs[id].flatMap { $0.entity.isEnabled ? $0 : nil } }

    func feet(_ id: AthleteID) -> SIMD3<Float>? { rig(id)?.entity.position }

    /// Between a player's hands.
    func hands(_ id: AthleteID) -> SIMD3<Float>? { rig(id).map { ($0.handPosition(0) + $0.handPosition(1)) / 2 } }

    /// Everyone who could be in a camera's way but `some`: feet, and the officials at their posts.
    func people(but some: [AthleteID] = []) -> [SIMD3<Float>] {
        let officials = Officiating.Official.allCases.map { Officiating.post($0, netHeight: netHeight).position }
        // The first referee's stand too.
        return state.motion.keys.compactMap { some.contains($0) ? nil : feet($0) } + officials + officials.filter { $0.y > 0.5 }.map { $0 * [1, 0, 1] }
    }

    /// The other team's players, nearest `p` on the floor first.
    func nearest(_ team: TeamSide, to p: SIMD3<Float>, where passes: (Motion) -> Bool = { _ in true }) -> [AthleteID] {
        state.motion.filter { $0.key.team == team && passes($0.value) }
            .map { ($0.key, hypot($0.value.pos.x - p.x, $0.value.pos.z - p.z)) }
            .sorted { ($0.1, $0.0.index) < ($1.1, $1.0.index) }
            .map(\.0)
    }

    /// The other team's blockers by the ball's touch, at the net.
    func blockers(_ team: TeamSide) -> [AthleteID] {
        Array(nearest(team, to: touch) { abs($0.pos.x) < 1.5 }.prefix(3)).filter {
            abs(state.motion[$0]!.pos.z - touch.z) < 1.8
        }
    }

    /// Where the stuff was: the hitter's side of the net is the losing team's.
    var netHeight: Float { SceneMapping.netHeight(state.settings) }

    /// `p`, kept on the touch's side of the net, so that the net isn't drawn over it.
    func nearSide(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let side: Float = touch.x >= 0 ? 1 : -1
        return [side * max(side * p.x, 0.16), p.y, p.z]
    }

    // MARK: The camera

    /// Faces a piece in the xy plane at the camera.
    var facing: simd_quatf {
        let b = shot.basis
        return simd_quatf(simd_float3x3(b.right, b.up, -b.forward))
    }

    /// Turned about y only, to face the camera.
    var facingUpright: simd_quatf {
        let f = (framing ?? shot).basis.forward
        return .turn(atan2f(-f.x, -f.z))
    }

    /// Whether a piece `size` across at `p` would come over the ball.
    func covers(_ p: SIMD3<Float>, _ size: Float) -> Bool {
        guard ballIsThere else { return false }
        let d = ball - shot.position, k = simd_dot(p - shot.position, d) / max(simd_length_squared(d), 0.01)
        return k < 1 && simd_distance(p, shot.position + d * k) < size + 0.15
    }

    /// Away from the camera, on the floor.
    var away: SIMD3<Float> {
        let f = (framing ?? shot).basis.forward
        return simd_length(SIMD2<Float>(f.x, f.z)) < 0.05 ? [up, 0, 0] : simd_normalize([f.x, 0, f.z])
    }
}
