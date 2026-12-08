/// What a human's inputs for one contact add up to (spec §4.2).
public struct HumanPlay: Equatable, Sendable {
    public var grade: Grade
    /// The timing the touch plays with (`TouchContext.timing`).
    public var timing: Float
    /// Where a serve, attack or dump is aimed: a world point on the other
    /// court's floor.
    public var aim: Vec2?
    /// The hitter a set goes to; nil leaves the choice to the AI setter.
    public var hitter: AthleteID?
    /// How a serve or attack is struck.
    public var shot: Shot
    /// The setter dumps instead of setting.
    public var dump: Bool

    public init(grade: Grade, timing: Float? = nil, aim: Vec2? = nil, hitter: AthleteID? = nil, shot: Shot = .power,
                dump: Bool = false) {
        self.grade = grade
        self.timing = timing ?? grade.quality
        self.aim = HumanTouch.usable(aim)
        self.hitter = hitter
        self.shot = shot
        self.dump = dump
    }

    /// On a serve, a float: softer, and it wobbles, so it's tougher to pass.
    public var float: Bool { shot == .float || shot == .tip }
}

/// A human's touch (spec §4.2): their inputs graded by `TimingJudge`, then
/// rolled by the touch model with that timing (`TouchContext.timing`), so the
/// athlete's traits still count but the difficulty and the catch-up never do.
/// Each kind reads its own gesture:
/// - serve: the press starts the toss; the release is judged against the
///   toss's contact moment (`Tuning.tossSeconds` after the press), aims the
///   serve, and its shot makes it a jump serve or a float. A toss nobody
///   strikes in time is WAY LATE.
/// - pass and dig: the tap.
/// - set: the `setTo` hitter (or a tap, for the AI's choice) and its timing,
///   or the dump's timing and aim.
/// - attack: the release's timing, aim and shot.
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
                case .setTo, .tap, .dump: true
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

    /// A serve toss read from its owner's inputs: when it went up, and the
    /// input that strikes it, if any yet.
    public struct Toss: Equatable, Sendable {
        /// The press that tossed it.
        public var start: PlayerInput
        public var strike: PlayerInput?

        /// When the ball reaches the contact point.
        public var contactTime: Double { HumanTouch.apexTime(pressTime: start.time) }
    }

    /// The serve toss in `inputs`, if it's up: the press tosses it and the
    /// first release after that strikes it.
    public static func toss(_ inputs: [PlayerInput]) -> Toss? {
        guard let start = press(inputs) else { return nil }
        let strike = inputs.first { if case .release = $0.action { $0.time >= start.time } else { false } }
        return Toss(start: start, strike: strike)
    }

    /// The serve toss's press.
    static func press(_ inputs: [PlayerInput]) -> PlayerInput? {
        inputs.first { if case .press = $0.action { true } else { false } }
    }

    /// When the serve toss reaches the contact point for a press at
    /// `pressTime`.
    public static func apexTime(pressTime: Double) -> Double {
        pressTime + Tuning.tossSeconds
    }

    /// The moment contact `c` is judged against, in real time: the toss's
    /// contact moment for a tossed serve, else when `slow` takes its tick.
    public static func contactTime(_ c: PendingContact, inputs: [PlayerInput], slow: SlowTime) -> Double {
        if c.kind == .serve, let p = press(inputs) { return apexTime(pressTime: p.time) }
        return Double(slow.realStep(ofTick: c.tick)) * Tuning.dt
    }

    /// The play `inputs` make of contact `c`: a miss without a striking
    /// input, except a serve toss nobody struck, which is WAY LATE. `slow` is
    /// the match's slow time.
    public static func play(for c: PendingContact, inputs: [PlayerInput], slow: SlowTime) -> HumanPlay {
        if c.kind == .serve, let toss = toss(inputs) {
            guard let hit = toss.strike, case .release(_, let aim, let shot) = hit.action else {
                return HumanPlay(grade: .wayLate)
            }
            return HumanPlay(grade: TimingJudge.grade(inputTime: hit.time, contactTime: toss.contactTime), aim: aim, shot: shot)
        }
        guard let hit = striking(c, inputs: inputs) else { return HumanPlay(grade: .miss) }
        let grade = TimingJudge.grade(inputTime: hit.time, contactTime: contactTime(c, inputs: inputs, slow: slow))
        switch hit.action {
        case .release(_, let aim, let shot): return HumanPlay(grade: grade, aim: aim, shot: shot)
        case .setTo(_, let hitter): return HumanPlay(grade: grade, hitter: hitter)
        case .dump(_, let aim): return HumanPlay(grade: grade, aim: aim, shot: .tip, dump: true)
        default: return HumanPlay(grade: grade)
        }
    }

    /// Rolls a human's touch: the touch model with the play's timing, then
    /// the gesture's own rules (a miss errs, a float is safe, the aim and
    /// the shot are the human's).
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
            } else if play.shot == .curveLeft || play.shot == .curveRight {
                // Curving jump serve: slightly less raw velocity than straight topspin,
                // breaks laterally to disrupt passers.
                r.power = Tuning.curveServePower
                if r.error == nil { r.quality = max(r.quality, Tuning.curveServeMinQuality) }
            }
            guard r.error == nil else { return r }
            if let aim = play.aim {
                r.target = aimed(aim, at: team.other, quality: r.quality, noise: Tuning.serveAimNoise * (1.2 - r.quality),
                                 depth: 1.5...8.6, width: 4.2, rng: &rng).atHeight(0)
            } else if r.target == nil {
                r.target = TouchModel.serveTarget(quality: r.quality, receiving: team.other, rng: &rng)
            }
        case .attack:
            let swing = TouchModel.attackPower(quality: r.quality, game: game, onFire: c.onFire)
            if play.shot == .downBall, r.error != nil,
               play.grade != .wayEarly && play.grade != .wayLate && play.grade != .miss,
               !rng.chance(Tuning.downBallErrorShare) {
                // A controlled down ball keeps the ball in play far more reliably than a full swing.
                r.error = nil
                r.quality = max(r.quality, 0.35)
            }
            r.tip = play.shot == .tip || play.shot == .roll || play.shot == .powerTip
            r.power = switch play.shot {
            case .power: swing
            case .tip: Tuning.tipPower
            case .powerTip: Tuning.powerTipPower
            case .roll: Tuning.rollPower
            case .downBall: swing * Tuning.downBallPowerShare
            case .tool: swing * Tuning.toolPower
            case .curveLeft, .curveRight, .float: swing
            }
            // A tip, power tip or roll only reaches so deep; a dump or down ball goes anywhere.
            let deepest: Float = switch play.shot {
            case .tip where !play.dump: Tuning.tipDepth
            case .powerTip: Tuning.powerTipDepth
            case .roll: Tuning.rollDepth
            default: 8.6
            }
            // Without an aim the rally picks the spot, as for the AI.
            guard r.error == nil, let aim = play.aim else { return r }
            r.target = aimed(aim, at: team.other, quality: r.quality, noise: Tuning.aimNoise * (1 - r.quality) * (r.tip ? 0.5 : 1),
                             depth: 0.5...deepest, width: 4.3, rng: &rng).atHeight(0)
        default:
            break
        }
        return r
    }

    /// `aim`, unless it isn't a place at all: a client can send anything.
    static func usable(_ aim: Vec2?) -> Vec2? {
        aim.flatMap { $0.x.isFinite && $0.z.isFinite ? $0 : nil }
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
    /// the blockers lined up where the ball is now (where its flight ended, once
    /// it's over).
    public static func resolve(_ c: PendingContact, inputs: [PlayerInput], _ s: inout GameState) -> TouchResult {
        guard let kind = c.kind, let athlete = c.athlete else {
            return TouchResult(quality: 0, error: nil, power: 0, target: nil, tip: false)
        }
        let play = play(for: c, inputs: inputs, slow: s.slow)
        var blockers = 0
        if kind == .attack, let ball = s.ball {
            blockers = Rally.blockersAligned(s, at: ball.position(at: min(s.time, ball.endTime)), defending: c.team.other)
        }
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
