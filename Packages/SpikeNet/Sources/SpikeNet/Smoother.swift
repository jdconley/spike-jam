import SpikeCore

/// What a frame shows: `alpha` of the way, in play time, from the state before the newest play tick
/// to the newest.
struct Picture {
    var previous: GameState
    var current: GameState
    var alpha: Double

    var ball: Vec3? {
        // A flight is drawn only as far as it goes.
        current.ball.map { $0.position(at: min(max(time, $0.startTime), $0.endTime)) }
    }

    var time: Double { previous.time + (current.time - previous.time) * alpha }

    func player(_ id: AthleteID) -> Vec2? {
        guard let m = current.motion[id] else { return nil }
        let a = previous.motion[id]?.pos ?? m.pos
        return a + (m.pos - a) * Float(alpha)
    }
}

/// Eases what's drawn from an old prediction into a corrected one (spec §5.3), so a correction
/// is never a jump: the drawn ball and players carry the difference as an offset that falls to
/// nothing over `duration`, easing out. A correction during another adds to what's left of it.
///
/// It runs in real time, frame by frame: slow time doesn't hold a wrong picture on the screen.
///
/// It only changes what's drawn, never the prediction itself.
public struct Smoother: Sendable {
    /// Real seconds (spec: 100–200 ms).
    public static let duration: Double = 0.150
    /// The fastest an offset may close, in metres a second, so a correction adds little to the
    /// drawn ball's own speed; one of more than about 0.75 m takes a little longer than
    /// `duration`.
    public static let maxSpeed: Float = 10

    struct Offset: Sendable {
        /// At the correction.
        var start: Vec3
        /// As last drawn.
        var now: Vec3

        init(_ o: Vec3) {
            start = o
            now = o
        }

        /// Moves on `dt`, to `u` of the way through: eased out, at most `maxSpeed`.
        mutating func advance(_ dt: Double, u: Double) {
            let k = Float(1 - u)
            let d = start * (k * k) - now
            let most = Smoother.maxSpeed * Float(dt)
            now = d.length > most ? now + d * (most / d.length) : start * (k * k)
        }

        var spent: Bool { now.length <= 1e-4 }
    }

    var ball: Offset?
    var players: [AthleteID: Offset] = [:]
    /// When the latest correction was, and when the offsets were last moved on, in real match
    /// seconds.
    var since: Double = -.infinity
    var time: Double = -.infinity

    public init() {}

    /// Whether anything is still easing.
    public var isActive: Bool { ball != nil || !players.isEmpty }

    /// At real match time `t` the picture was `old` (with the offsets there are) and is now `new`:
    /// the drawn ball and players start from where they were.
    mutating func correct(from old: Picture, to new: Picture, at t: Double) {
        let leftBall = ball?.now ?? .zero
        ball = nil
        if let a = old.ball, let b = new.ball {
            let o = leftBall + (a - b)
            if o.length > 1e-5 { ball = Offset(o) }
        }
        var next: [AthleteID: Offset] = [:]
        for id in new.current.motion.keys {
            guard let b = new.player(id) else { continue }
            let o = (players[id]?.now ?? .zero) + (old.player(id).map { ($0 - b).atHeight(0) } ?? .zero)
            if o.length > 1e-5 { next[id] = Offset(o) }
        }
        players = next
        since = t
        time = t
    }

    /// Moves the offsets on to real match time `t`; they're dropped once spent.
    public mutating func advance(to t: Double) {
        guard isActive, t > time else { return }
        let dt = t - time, u = min(max((t - since) / Smoother.duration, 0), 1)
        time = t
        ball?.advance(dt, u: u)
        if ball?.spent == true { ball = nil }
        for id in players.keys {
            players[id]!.advance(dt, u: u)
            if players[id]!.spent { players[id] = nil }
        }
    }

    /// `s` as drawn now: its ball and players moved by what's left of the corrections.
    public func draw(_ s: GameState) -> GameState {
        guard isActive else { return s }
        var d = s
        if let b = ball, let f = d.ball {
            d.ball = Flight(p0: f.p0 + b.now, v0: f.v0, startTime: f.startTime, duration: f.duration)
        }
        for (id, o) in players where d.motion[id] != nil {
            d.motion[id]!.pos = d.motion[id]!.pos + o.now.xz
        }
        return d
    }
}
