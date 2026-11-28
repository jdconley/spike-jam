/// What a human's inputs for one contact add up to (spec §4.2).
public struct HumanPlay: Equatable, Sendable {
    public var grade: Grade
    /// The timing the touch plays with (`TouchContext.timing`).
    public var timing: Float
    /// Where a serve or attack is aimed: a world point on the other court's
    /// floor.
    public var aim: Vec2?
    /// The hitter a set goes to; nil leaves the choice to the AI setter.
    public var hitter: AthleteID?
    /// A float serve (a quick tap tossed it): softer, and it moves, so it's
    /// tougher to pass.
    public var float: Bool

    public init(grade: Grade, timing: Float? = nil, aim: Vec2? = nil, hitter: AthleteID? = nil, float: Bool = false) {
        self.grade = grade
        self.timing = timing ?? grade.quality
        self.aim = aim
        self.hitter = hitter
        self.float = float
    }
}

/// A human's touch (spec §4.2): their inputs graded by `TimingJudge`, then
/// rolled by the touch model with that timing (`TouchContext.timing`), so the
/// athlete's traits still count but the difficulty and the catch-up never do.
/// Each kind reads its own gesture:
/// - serve: the press starts the toss; the release is judged against the
///   toss's contact moment (`Tuning.tossSeconds` after the press) and aims
///   the serve. A release within `floatTap` of the press (or a tap) tosses a
///   float instead: the next release (the second tap, on their court) is the
///   contact, judged the same way and aimed where it lands. A toss nobody
///   strikes in time is WAY LATE.
/// - pass and dig: the tap.
/// - set: the `setTo` hitter (or a tap, for the AI's choice) and its timing.
/// - attack: the release's timing and aim; an aim within `tipZone` of the
///   net is a tip.
/// - block: the jump starts at the input and its peak is judged against
///   the attack (`Rally` does this as the input arrives).
/// A miss (no input in time) always errs.
public enum HumanTouch {
    /// The input that strikes the ball for contact `c`, if there is one yet.
    /// `inputs` are the owner's inputs for `c`.
    public static func striking(_ c: PendingContact, inputs: [PlayerInput]) -> PlayerInput? {
        switch c.kind {
        case .serve?:
            guard let toss = toss(inputs) else { return nil }
            return toss.strike
        case .receive?, .dig?:
            return inputs.first {
                switch $0.action {
                case .tap, .press: true
                default: false
                }
            }
        case .set?:
            return inputs.first {
                switch $0.action {
                case .setTo, .tap: true
                default: false
                }
            }
        case .attack?:
            return inputs.first {
                switch $0.action {
                case .release, .tap: true
                default: false
                }
            }
        case .block?, nil:
            return nil
        }
    }

    /// A serve toss read from its owner's inputs: when it went up, whether
    /// it's a float, and the input that strikes it, if any yet.
    public struct Toss: Equatable, Sendable {
        /// The press (or tap) that tossed it.
        public var start: PlayerInput
        public var float: Bool
        public var strike: PlayerInput?

        /// When the ball reaches the contact point.
        public var contactTime: Double { HumanTouch.apexTime(pressTime: start.time) }
    }

    /// The serve toss in `inputs`, if it's up. A tap, or a press let go
    /// within `floatTap`, tosses a float, which the next release strikes; a
    /// held press is struck by its release.
    public static func toss(_ inputs: [PlayerInput]) -> Toss? {
        guard let start = press(inputs) else { return nil }
        let releases = inputs.filter { if case .release = $0.action { $0.time >= start.time } else { false } }
        if case .tap = start.action { return Toss(start: start, float: true, strike: releases.first) }
        guard let first = releases.first else { return Toss(start: start, float: false, strike: nil) }
        if first.time - start.time < Tuning.floatTap {
            return Toss(start: start, float: true, strike: releases.dropFirst().first)
        }
        return Toss(start: start, float: false, strike: first)
    }

    /// The serve toss's first press (or tap).
    static func press(_ inputs: [PlayerInput]) -> PlayerInput? {
        inputs.first {
            switch $0.action {
            case .press, .tap: true
            default: false
            }
        }
    }

    /// When the serve toss reaches the contact point for a press at
    /// `pressTime`.
    public static func apexTime(pressTime: Double) -> Double {
        pressTime + Tuning.tossSeconds
    }

    /// The moment contact `c` is judged against: the toss's contact moment
    /// for a tossed serve, else the contact tick.
    public static func contactTime(_ c: PendingContact, inputs: [PlayerInput]) -> Double {
        if c.kind == .serve, let p = press(inputs) { return apexTime(pressTime: p.time) }
        return Double(c.tick) * Tuning.dt
    }

    /// The play `inputs` make of contact `c`: a miss without a striking
    /// input, except a serve toss nobody struck, which is WAY LATE.
    public static func play(for c: PendingContact, inputs: [PlayerInput]) -> HumanPlay {
        if c.kind == .serve, let toss = toss(inputs) {
            guard let hit = toss.strike else { return HumanPlay(grade: .wayLate, float: toss.float) }
            let grade = TimingJudge.grade(inputTime: hit.time, contactTime: toss.contactTime)
            var aim: Vec2?
            if case .release(_, let a) = hit.action { aim = a }
            return HumanPlay(grade: grade, aim: aim, float: toss.float)
        }
        guard let hit = striking(c, inputs: inputs) else { return HumanPlay(grade: .miss) }
        let grade = TimingJudge.grade(inputTime: hit.time, contactTime: contactTime(c, inputs: inputs))
        switch hit.action {
        case .release(_, let aim): return HumanPlay(grade: grade, aim: aim)
        case .setTo(_, let hitter): return HumanPlay(grade: grade, hitter: hitter)
        default: return HumanPlay(grade: grade)
        }
    }

    /// Rolls a human's touch: the touch model with the play's timing, then
    /// the gesture's own rules (a miss errs, a float is safe, the aim and
    /// the tip are the human's).
    public static func result(_ play: HumanPlay, _ c: TouchContext, rng: inout SeededRNG, settings: MatchSettings) -> TouchResult {
        var context = c
        context.timing = play.timing
        context.catchUp = 0
        var r = TouchModel.resolve(context, rng: &rng, settings: settings)
        let game = settings.gameType
        if play.grade == .miss {
            // No touch at all: a pass or dig comes off the arms anywhere.
            let error: TouchError = c.kind == .receive || c.kind == .dig ? .shank : TouchModel.errorType(c.kind, rng: &rng)
            return TouchResult(quality: 0, error: error, power: r.power, target: nil, tip: false)
        }
        let team = c.toucher.id.team
        switch c.kind {
        case .serve:
            if play.float {
                // Softer, and it moves: a float that goes over is never easy to pass.
                r.power = Tuning.floatServePower
                if r.error == nil { r.quality = max(r.quality, Tuning.floatMinQuality) }
            }
            guard r.error == nil else { return r }
            if let aim = play.aim {
                r.target = aimed(aim, at: team.other, quality: r.quality, noise: Tuning.serveAimNoise * (1.2 - r.quality),
                                 depth: 1.5...8.6, width: 4.2, rng: &rng).atHeight(0)
            } else if r.target == nil {
                r.target = TouchModel.serveTarget(quality: r.quality, receiving: team.other, rng: &rng)
            }
        case .attack:
            guard let aim = play.aim else {
                // Struck without an aim (a tap): a swing, never a tip.
                r.tip = false
                if r.error == nil { r.power = TouchModel.attackPower(quality: r.quality, game: game, onFire: c.onFire) }
                return r
            }
            let defending = team.other
            r.tip = LocalFrame.toLocal(aim, team: defending).d < Tuning.tipZone
            r.power = r.tip ? Tuning.tipPower : TouchModel.attackPower(quality: r.quality, game: game, onFire: c.onFire)
            guard r.error == nil else { return r }
            r.target = aimed(aim, at: defending, quality: r.quality, noise: Tuning.aimNoise * (1 - r.quality) * (r.tip ? 0.5 : 1),
                             depth: 0.5...8.6, width: 4.3, rng: &rng).atHeight(0)
        default:
            break
        }
        return r
    }

    /// `aim` kept on `team`'s court and wandering up to `noise` metres.
    static func aimed(_ aim: Vec2, at team: TeamSide, quality: Float, noise: Float, depth: ClosedRange<Float>, width: Float,
                      rng: inout SeededRNG) -> Vec2 {
        var spot = LocalFrame.toLocal(aim, team: team)
        spot.d += max(noise, 0) * rng.float(in: -1...1)
        spot.l += max(noise, 0) * rng.float(in: -1...1)
        spot.d = min(max(spot.d, depth.lowerBound), depth.upperBound)
        spot.l = min(max(spot.l, -width), width)
        return LocalFrame.toWorld(spot, team: team)
    }

    /// Contact `c` rolled as its owner's touch from `inputs`, as the rally
    /// rolls it: the ball coming in is the contact's, and an attack counts
    /// the blockers lined up where the ball is now.
    public static func resolve(_ c: PendingContact, inputs: [PlayerInput], _ s: inout GameState) -> TouchResult {
        guard let kind = c.kind, let athlete = c.athlete else {
            return TouchResult(quality: 0, error: nil, power: 0, target: nil, tip: false)
        }
        let play = play(for: c, inputs: inputs)
        var blockers = 0
        if kind == .attack, let ball = s.ball { blockers = Rally.blockersAligned(s, at: ball.position(at: s.time), defending: c.team.other) }
        let context = Rally.context(kind, athlete, s, timing: play.timing, quality: c.quality, power: c.power,
                                    slack: c.slack, blockers: blockers)
        return result(play, context, rng: &s.rng, settings: s.settings)
    }
}

extension GameState {
    /// A human's serve toss in the air, for drawing it: the server and the
    /// toss, from the inputs buffered for the pending serve. Nil before the
    /// toss and once the serve is struck.
    public var serveToss: (server: AthleteID, toss: HumanTouch.Toss)? {
        guard case .rally = phase, let c = pending, c.kind == .serve, let server = c.athlete,
              let toss = HumanTouch.toss(inputs(for: c)) else { return nil }
        return (server, toss)
    }
}
