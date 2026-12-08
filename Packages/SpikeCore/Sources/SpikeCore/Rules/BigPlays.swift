/// A play worth slowing the match for (thumb controls spec §3, "Big plays"): the shared match
/// decides which plays they are and how long each takes, so every phone slows together, and the
/// app draws the word, the effect and the camera.
public struct BigPlay: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case kill, bounce, tipKill, rollKill, toolKill, dumpKill, stuff, blockTouch, ace, campfireAce, dig, pancake, butter
    }

    public var kind: Kind
    /// Who made it: the hitter, server, blocker, digger or setter.
    public var athlete: AthleteID
    /// Where, on the floor: where the ball comes down for one that ends the point, else where it
    /// was touched.
    public var spot: Vec2
    /// For the app's choices, the same on every phone: `effectRoll` and `wordRoll`.
    public var bits: UInt32
    /// The real step it starts on.
    public var startStep: Int
    /// Real steps it lasts…
    public var steps: Int
    /// …and, after one in the middle of a rally, the real steps of slow time the camera has to come
    /// back in. The next touch's time to decide starts after those.
    public var returnSteps: Int
    /// A hard swing straight to the floor: the ball squashes where it lands, as slow as it gets, and then
    /// time is back at full speed and it flies off (the app's drawing).
    public var slams: Bool

    public init(kind: Kind, athlete: AthleteID, spot: Vec2, bits: UInt32, startStep: Int, steps: Int, returnSteps: Int,
                slams: Bool = false) {
        self.kind = kind
        self.athlete = athlete
        self.spot = spot
        self.bits = bits
        self.startStep = startStep
        self.steps = steps
        self.returnSteps = returnSteps
        self.slams = slams
    }

    /// The first real step after it, the camera's return and all.
    public var endStep: Int { startStep + steps + returnSteps }

    /// Takes an effect out of a pool of any size from 2 to 10 (`effectRoll % count`): two plays in a
    /// row from one pool (`Kind.pool`) never take the same one.
    public var effectRoll: Int { Int(bits & 0xFFFF) }
    /// Takes a word out of a list of any size.
    public var wordRoll: Int { Int(bits >> 16) }

    /// Refuses what no match makes.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        athlete = try c.decode(AthleteID.self, forKey: .athlete)
        spot = try c.decode(Vec2.self, forKey: .spot)
        bits = try c.decode(UInt32.self, forKey: .bits)
        startStep = try c.decode(Int.self, forKey: .startStep)
        steps = try c.decode(Int.self, forKey: .steps)
        returnSteps = try c.decode(Int.self, forKey: .returnSteps)
        slams = try c.decode(Bool.self, forKey: .slams)
        guard spot.x.isFinite, spot.z.isFinite, abs(spot.x) <= 100, abs(spot.z) <= 100,
              (0..<RosterGenerator.teamSize).contains(athlete.index), (0...SlowTime.lastTick).contains(startStep),
              (1...SlowTime.longest).contains(steps), (0...SlowTime.longest).contains(returnSteps),
              !slams || kind == .kill || kind == .bounce else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a match's big play"))
        }
    }
}

extension BigPlay.Kind {
    /// The plays that draw from one pool of effects.
    public enum Pool: Int, Sendable, CaseIterable {
        case power, soft, tool, stuff, touch, ace, dig, butter
    }

    public var pool: Pool {
        switch self {
        case .kill, .bounce: .power
        case .tipKill, .rollKill, .dumpKill: .soft
        case .toolKill: .tool
        case .stuff: .stuff
        case .blockTouch: .touch
        case .ace, .campfireAce: .ace
        case .dig, .pancake: .dig
        case .butter: .butter
        }
    }

    /// It ends the point, so it's slow around the ball's landing; the others are in the middle of a
    /// rally, slow from the touch.
    public var endsPoint: Bool {
        switch self {
        case .blockTouch, .dig, .pancake, .butter: false
        default: true
        }
    }

    /// The real steps it lasts; less off a touch whose ball hasn't the time (`PlayPlan`).
    public var steps: Int {
        switch self {
        case .dig, .pancake: Tuning.bigPlayDigSteps
        case .blockTouch, .butter: Tuning.bigPlayTouchSteps
        default: Tuning.bigPlayPointSteps
        }
    }
}

/// Which big plays slow the match.
public enum BigPlayMode: String, Codable, Sendable, CaseIterable {
    case all, pointsOnly, off
}

/// The match's big plays (`GameState.bigPlays`): the newest, and what the next one depends on.
public struct BigPlays: Codable, Equatable, Sendable {
    /// The newest one this rally: to come, on now or over (`GameState.bigPlay` is the one on now).
    public var newest: BigPlay?
    /// The contact its ball is on its way to.
    public var contact = ContactID.none
    /// The newest perfect pass this rally.
    public var dime: Dime?
    /// How many there have been in the middle of this rally.
    var inRally = 0
    /// Whether there's been one since the ball last came over the net.
    var inPossession = false
    /// Each pool's newest effect roll, by `Pool.rawValue`.
    var rolls: [UInt16]
    /// This state rests on a guess at another human's touch (a guest's prediction, until the host's
    /// snapshot replaces it): no big play or dime starts. Never on the host, so it isn't sent.
    public private(set) var isGuess = false

    /// A perfect pass (DIME!).
    public struct Dime: Codable, Equatable, Sendable {
        public var athlete: AthleteID
        /// The pass.
        public var contact: ContactID
        /// The real step it was made on.
        public var step: Int

        public init(athlete: AthleteID, contact: ContactID, step: Int) {
            self.athlete = athlete
            self.contact = contact
            self.step = step
        }
    }

    init(seed: UInt64) {
        var rng = SeededRNG(seed: seed ^ 0x42_4947_504C_4159)
        rolls = BigPlay.Kind.Pool.allCases.map { _ in UInt16(rng.int(in: 0..<BigPlays.rollSpan)) }
    }

    /// From here on this state rests on a guess.
    public mutating func guess() { isGuess = true }

    // MARK: From a peer or a file

    enum CodingKeys: String, CodingKey {
        case newest, contact, dime, inRally, inPossession, rolls
    }

    /// Refuses what no match makes.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        newest = try c.decodeIfPresent(BigPlay.self, forKey: .newest)
        contact = try c.decode(ContactID.self, forKey: .contact)
        dime = try c.decodeIfPresent(Dime.self, forKey: .dime)
        inRally = try c.decode(Int.self, forKey: .inRally)
        inPossession = try c.decode(Bool.self, forKey: .inPossession)
        rolls = try c.decode([UInt16].self, forKey: .rolls)
        let dimeIsSane = dime.map {
            (0..<RosterGenerator.teamSize).contains($0.athlete.index) && (0...SlowTime.lastTick).contains($0.step)
        }
        guard (0...Tuning.bigPlaysPerRally).contains(inRally), rolls.count == BigPlay.Kind.Pool.allCases.count,
              rolls.allSatisfy({ $0 < Self.rollSpan }), dimeIsSane ?? true else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a match's big plays"))
        }
    }

    // MARK: The bits

    /// A multiple of every size up to 10 that fits 16 bits: rolls go round it.
    static let rollSpan = 2520 * 26

    /// Random bits for a play of `pool` on the flight to contact `c`, from the match seed and the
    /// contact's number (never `GameState.rng`). The effect's half is the pool's last one moved on by
    /// a number with no factor in common with any size up to 10, so it's never the same effect again.
    mutating func bits(_ pool: BigPlay.Kind.Pool, _ c: ContactID, seed: UInt64) -> UInt32 {
        var mix = SeededRNG(seed: seed ^ (UInt64(c.raw) << 8 | 0x42) &* 0xD6E8_FEB8_6659_FD93)
        var rng = SeededRNG(seed: mix.next())
        var on = 0
        repeat { on = rng.int(in: 1..<210) } while [2, 3, 5, 7].contains { on % $0 == 0 }
        let roll = (Int(rolls[pool.rawValue]) + on) % Self.rollSpan
        rolls[pool.rawValue] = UInt16(roll)
        return UInt32(rng.int(in: 0..<0x1_0000)) << 16 | UInt32(roll)
    }
}

extension GameState {
    /// The big play on now, through the camera's return.
    public var bigPlay: BigPlay? {
        bigPlays.newest.flatMap { ($0.startStep..<$0.endStep).contains(step) ? $0 : nil }
    }

    /// The most real steps a big play on the flight to contact `id` adds to it: a phone that hasn't
    /// heard of the play yet takes the contact to be up to that much sooner. 0 without one.
    public func bigPlayStall(to id: ContactID) -> Int {
        let contact = notes.block.flatMap { $0.id == id ? $0.attack : nil } ?? id
        guard let p = bigPlays.newest, !p.kind.endsPoint, bigPlays.contact == contact else { return 0 }
        return p.steps + p.returnSteps
    }
}

// MARK: - What counts

extension BigPlays {
    /// What a step's touch made of the rally.
    struct Made: Equatable {
        var kind: BigPlay.Kind
        var athlete: AthleteID
        var spot: Vec2
        var slams = false
    }

    /// The big play the step just taken made, if it's one, whatever the limits: `events` are the
    /// step's, and `was` is the contact that was pending at its start.
    static func made(_ s: GameState, _ events: [GameEvent], was: PendingContact?) -> Made? {
        guard let next = s.pending, next.id != was?.id, let ball = s.ball else { return nil }
        guard next.kind != nil else { return point(next, ball, s, events, was: was) }
        guard let c = was, let toucher = c.athlete else { return nil }
        let at = ball.p0.xz
        switch c.kind {
        case .dig? where next.kind == .set && c.power >= Tuning.hardHit:
            guard let q = quality(.dig, events), q >= (c.owner == nil ? Tuning.greatDigAI : Tuning.greatDig) else { return nil }
            return Made(kind: c.slack <= Tuning.pancakeSlack ? .pancake : .dig, athlete: toucher, spot: at)
        case .set? where next.kind == .attack && c.owner != nil:
            // Aimed: they chose the hitter, rather than leaving it to the AI.
            guard events.contains(.judged(c.id, .perfect)),
                  case .setTo(_, next.athlete)? = HumanTouch.striking(c, inputs: s.inputs(for: c))?.action else { return nil }
            return Made(kind: .butter, athlete: toucher, spot: at)
        case .block? where next.kind == .dig:
            guard let w = s.notes.block, w.id == c.id, w.grade == .perfect || w.grade == .good, next.team == c.team,
                  events.contains(where: { if case .touched(.block, w.athlete, _) = $0 { true } else { false } }) else { return nil }
            return Made(kind: .blockTouch, athlete: w.athlete, spot: at)
        default:
            return nil
        }
    }

    /// The point `next` (the ball landing) is won with, if it's a big play.
    static func point(_ next: PendingContact, _ ball: Flight, _ s: GameState, _ events: [GameEvent], was: PendingContact?) -> Made? {
        let spot = ball.position(at: ball.endTime).xz
        switch next.reason {
        case .ace?:
            let server = s.lineups[next.team.rawValue].server()
            // One that came off a passer isn't between them.
            let untouched = quality(.receive, events) == nil
            return Made(kind: untouched && isBetweenPassers(spot, s, next.team.other) ? .campfireAce : .ace, athlete: server, spot: spot)
        case .block?:
            guard let blocker = s.lastTouch, blocker.team == next.team else { return nil }
            return Made(kind: .stuff, athlete: blocker, spot: spot)
        case .kill?:
            // Not a pass that went over and fell.
            guard let swing = s.notes.swing, swing.hitter.team == next.team else { return nil }
            var kind: BigPlay.Kind = switch swing.shot {
            case .tip: swing.isDump ? .dumpKill : .tipKill
            case .powerTip, .roll: .rollKill
            case .power, .downBall, .tool, .curveLeft, .curveRight, .float: .kill
            }
            if quality(.block, events) != nil {
                kind = .toolKill
            } else if swing.shot == .power, quality(.dig, events) == nil,
                      LocalFrame.toLocal(spot, team: next.team.other).d < Tuning.steepDepth {
                kind = .bounce
            }
            return Made(kind: kind, athlete: swing.hitter, spot: spot, slams: slams(kind, swing, ball, s, events))
        default:
            return nil
        }
    }

    /// Whether a `kind` the ball on `flight` lands for is a hard swing straight to the floor: nobody has touched
    /// it since `swing`, and it comes down fast.
    static func slams(_ kind: BigPlay.Kind, _ swing: Swing, _ flight: Flight, _ s: GameState, _ events: [GameEvent]) -> Bool {
        guard kind == .kill || kind == .bounce, swing.shot == .power, s.lastTouch == swing.hitter,
              quality(.dig, events) == nil, quality(.block, events) == nil else { return false }
        return kind == .bounce || flight.velocity(at: flight.endTime).length >= Tuning.slamSpeed
    }

    /// The quality of the step's `kind` touch, if it has one.
    static func quality(_ kind: TouchKind, _ events: [GameEvent]) -> Float? {
        for case .touched(kind, _, let q) in events { return q }
        return nil
    }

    /// Whether `spot` is between the two of `team`'s passers nearest it: they'd see each other past
    /// it.
    static func isBetweenPassers(_ spot: Vec2, _ s: GameState, _ team: TeamSide) -> Bool {
        let passers = Formations.passers(s.lineups[team.rawValue], roster: s.rosters[team.rawValue])
        let to = passers.compactMap { s.motion[$0].map { $0.pos - spot } }.sorted { $0.length < $1.length }
        guard to.count > 1 else { return false }
        return to[0].x * to[1].x + to[0].z * to[1].z < 0
    }

    /// The pass the step just taken made, if it's perfect and a human's team's: by its timing or how
    /// it came out.
    static func perfectPass(_ s: GameState, _ events: [GameEvent], was: PendingContact?) -> AthleteID? {
        guard let c = was, let passer = c.athlete, c.kind == .receive || c.kind == .dig,
              let next = s.pending, next.kind == .set, next.team == c.team,
              s.humans.contains(where: { $0.team == c.team }), let q = quality(c.kind!, events) else { return nil }
        return q >= Tuning.perfectPass || events.contains(.judged(c.id, .perfect)) ? passer : nil
    }
}

// MARK: - In the match

extension BigPlays {
    /// Looks at what the step just taken made, books a big play for it, and announces the one that
    /// starts now. Called as the contacts are numbered, before any time to decide starts. Returns whether a
    /// play off a touch was booked on the flight starting now, its time to decide with it.
    ///
    /// `made` is what it made, and `then` the touches humans have time to decide on as it flies: a
    /// play in the middle of a rally is booked at the touch or not at all, so the contacts after it
    /// are known at once.
    static func look(_ s: inout GameState, _ events: inout [GameEvent], was: PendingContact?, made: Made?,
                     then: [(kind: TouchKind, tick: Int)]) -> Bool {
        for e in events {
            switch e {
            case .served:
                s.bigPlays.newest = nil
                s.bigPlays.dime = nil
                s.bigPlays.inRally = 0
                s.bigPlays.inPossession = false
            case .touched(.attack, _, _), .erred(_, _, .overpass):
                s.bigPlays.inPossession = false
            default:
                break
            }
        }
        var planned = false
        if !s.bigPlays.isGuess {
            if let made { planned = book(made, &s, then: then) }
            if let passer = perfectPass(s, events, was: was), !planned {
                s.bigPlays.dime = Dime(athlete: passer, contact: was!.id, step: s.step)
                events.append(.dime(passer))
            }
        }
        if let p = s.bigPlays.newest, p.startStep == s.step { events.append(.bigPlay(p)) }
        return planned
    }

    /// Books `made`, if the setting and the limits allow it and there's time for it.
    static func book(_ made: Made, _ s: inout GameState, then: [(kind: TouchKind, tick: Int)]) -> Bool {
        guard let next = s.pending else { return false }
        let kind = made.kind
        var from = s.tick, plan: PlayPlan?
        if kind.endsPoint {
            guard s.settings.bigPlays != .off else { return false }
            from = max(s.tick, next.tick - Tuning.bigPlayLeadTicks)
            s.slow.slowLanding(at: next.tick, from: from, slams: made.slams)
        } else {
            guard s.settings.bigPlays == .all, !s.bigPlays.inPossession, s.bigPlays.inRally < Tuning.bigPlaysPerRally,
                  let touch = next.kind else { return false }
            let end = (then + [(touch, next.tick)]).map { SlowTime.playEnd($0.kind, contact: $0.tick, now: s.tick) }.min()!
            let extra = then.isEmpty ? 0 : nearestTicks(s.settings.difficulty.decisionSeconds)
            guard let p = PlayPlan.fit(steps: kind.steps, extra: extra, room: end - s.tick) else { return false }
            s.slow.slowTouch(at: s.tick, p)
            plan = p
            s.bigPlays.inPossession = true
            s.bigPlays.inRally += 1
        }
        s.bigPlays.contact = next.id
        s.bigPlays.newest = BigPlay(kind: kind, athlete: made.athlete, spot: made.spot,
                                    bits: s.bigPlays.bits(kind.pool, next.id, seed: s.settings.seed),
                                    startStep: s.slow.realStep(ofTick: from), steps: plan?.steps ?? kind.steps,
                                    returnSteps: plan?.backSteps ?? 0, slams: made.slams)
        return plan != nil
    }

    /// The play tick a big play that ends the point runs on to, past play tick `now`, on which it
    /// lands; `now` without one.
    static func pointEnd(_ s: GameState, now: Int) -> Int {
        guard let p = s.bigPlays.newest, p.kind.endsPoint, p.endStep > s.step else { return now }
        return max(s.slow.tick(atStep: p.endStep), now)
    }
}

extension SlowTime {
    /// Slows the ball down into its landing at play tick `landing`, from play tick `from`, and eases
    /// back out of it: slowest as it lands, at a tenth of full speed, and `Tuning.bigPlayPointSteps`
    /// in all. One that `slams` is held at its slowest for a moment instead, and then time is back.
    mutating func slowLanding(at landing: Int, from: Int, slams: Bool = false) {
        // A cubic's steepest is three times its average: n ticks and `ease` × n more steps.
        let ease = Tuning.bigPlayPointSteps / Tuning.bigPlayPointTicks - 1
        let to = from + Tuning.bigPlayPointTicks
        slow(fromTick: from, toTick: landing, extraSteps: ease * (landing - from), shape: .into)
        guard slams else {
            slow(fromTick: landing, toTick: to, extraSteps: ease * (to - landing), shape: .outOf)
            return
        }
        let held = landing + Tuning.slamHoldTicks, back = held + Tuning.slamBackTicks
        slow(fromTick: landing, toTick: held, extraSteps: Tuning.slamHoldSteps - Tuning.slamHoldTicks, shape: .hold)
        slow(fromTick: held, toTick: back, extraSteps: Tuning.slamBackSteps - Tuning.slamBackTicks, shape: .outOf)
    }

    /// Slows the ball down off a touch on play tick `now` for a big play and what follows it.
    mutating func slowTouch(at now: Int, _ p: PlayPlan) {
        var t = now
        for (ticks, extra, shape) in [(p.play, p.steps - p.play, Shape.hold), (p.back, p.backSteps - p.back, .hold),
                                      (p.hold, p.holdExtra, .hold), (p.ease, p.easeExtra, .outOf)] {
            slow(fromTick: t, toTick: t + ticks, extraSteps: extra, shape: shape)
            t += ticks
        }
    }
}

/// How a big play off a touch shares out the play ticks it has: the play, the camera's return, and
/// the time to decide, which is slow throughout and eases back to full speed at its end. Nothing in
/// it is slower than `Tuning.bigPlaySlowest` steps a tick.
struct PlayPlan: Equatable {
    /// The play: its ticks and its real steps. And the return's.
    var play: Int
    var steps: Int
    var back: Int
    var backSteps: Int
    /// The time to decide (or just the way back to full speed): ticks at one rate and ticks easing
    /// out of it, and the real steps each adds.
    var hold = 0
    var holdExtra = 0
    var ease = 0
    var easeExtra = 0

    var extra: Int { holdExtra + easeExtra }

    /// For a play of `steps` real steps before `extra` steps of time to decide, in `room` play ticks;
    /// nil if it doesn't fit. With less room everything gets slower together; then there's less time
    /// to decide, down to half; then the play is shorter, and last the return.
    static func fit(steps: Int, extra: Int, room: Int) -> PlayPlan? {
        let backSteps = Tuning.bigPlayReturnSteps, slowest = Tuning.bigPlaySlowest
        for k in 2...slowest {
            var p = PlayPlan(play: ticks(steps, k, atLeast: Tuning.bigPlayStepsPerTick), steps: steps,
                             back: ticks(backSteps, k, atLeast: Tuning.bigPlayReturnStepsPerTick), backSteps: backSteps)
            let left = room - p.play - p.back
            guard left >= 0 else { continue }
            if extra == 0 {
                // Some of it to ease out over, unless there's none to spare.
                guard left >= min(Tuning.slowEaseTicks / 2, p.play + p.back) || k == slowest else { continue }
                p.ease = min(left, Tuning.slowEaseTicks, p.play + p.back)
                p.easeExtra = p.ease
                return p
            }
            if p.decide(left, extra, slowest: k, shorterEase: false) { return p }
        }
        // Everything as slow as it may be: as much time to decide as there's room for.
        let least = ticks(steps, slowest, atLeast: 1), shortest = ticks(Tuning.bigPlayShortestSteps, slowest, atLeast: 1)
        var returns = [(ticks: ticks(backSteps, slowest, atLeast: 1), steps: backSteps)]
        // The quickest return is a tick that waits no longer than the time to decide already has one.
        if Tuning.bigPlayShortestReturn <= extra / 2 { returns.append((1, Tuning.bigPlayShortestReturn)) }
        for back in returns {
            for play in stride(from: least, through: shortest, by: -1) {
                var p = PlayPlan(play: play, steps: min(steps, play * slowest), back: back.ticks, backSteps: back.steps)
                let left = room - p.play - p.back
                guard left >= 0 else { continue }
                if extra == 0 {
                    p.ease = min(left, p.play + p.back)
                    p.easeExtra = p.ease
                    return p
                }
                for e in stride(from: extra, through: (extra + 1) / 2, by: -1) where p.decide(left, e, slowest: slowest, shorterEase: true) { return p }
            }
        }
        return nil
    }

    /// The ticks `steps` real steps take at `k` a tick, or at `least` if that's slower.
    private static func ticks(_ steps: Int, _ k: Int, atLeast least: Int) -> Int {
        let k = max(k, least)
        return (steps + k - 1) / k
    }

    /// Gives `n` ticks `extra` more steps, at most `slowest` a tick, easing out over the last third of
    /// them (at most `slowEaseTicks`), or with `shorterEase` fewer if it takes that, but always one;
    /// false if they can't take it.
    private mutating func decide(_ n: Int, _ extra: Int, slowest: Int, shorterEase: Bool) -> Bool {
        guard n > 1 else { return false }
        let most = min(max(n / 3, 1), Tuning.slowEaseTicks)
        for e in stride(from: most, through: shorterEase ? 1 : most, by: -1) {
            let h = n - e
            // An ease out of the hold's rate adds a third of what it would add held.
            let eased = extra * e / (3 * h + e)
            guard extra - eased <= (slowest - 1) * h else { continue }
            (hold, holdExtra, ease, easeExtra) = (h, extra - eased, e, eased)
            return true
        }
        return false
    }
}
