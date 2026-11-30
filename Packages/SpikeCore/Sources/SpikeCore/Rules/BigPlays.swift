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

    public init(kind: Kind, athlete: AthleteID, spot: Vec2, bits: UInt32, startStep: Int, steps: Int, returnSteps: Int) {
        self.kind = kind
        self.athlete = athlete
        self.spot = spot
        self.bits = bits
        self.startStep = startStep
        self.steps = steps
        self.returnSteps = returnSteps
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
        guard spot.x.isFinite, spot.z.isFinite, abs(spot.x) <= 100, abs(spot.z) <= 100,
              (0..<RosterGenerator.teamSize).contains(athlete.index), (0...SlowTime.lastTick).contains(startStep),
              (1...SlowTime.longest).contains(steps), (0...SlowTime.longest).contains(returnSteps) else {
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

    /// The real steps it lasts.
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
            case .roll: .rollKill
            case .power, .tool: .kill
            }
            if quality(.block, events) != nil {
                kind = .toolKill
            } else if swing.shot == .power, quality(.dig, events) == nil,
                      LocalFrame.toLocal(spot, team: next.team.other).d < Tuning.steepDepth {
                kind = .bounce
            }
            return Made(kind: kind, athlete: swing.hitter, spot: spot)
        default:
            return nil
        }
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
    /// starts now. Called as the contacts are numbered, before any time to decide starts. Returns the
    /// play tick by which a play on the flight starting now gives the ball back, if one is.
    ///
    /// `made` is what it made, and `then` the touches humans have time to decide on as it flies: a
    /// play in the middle of a rally is booked at the touch or not at all, so the contacts after it
    /// are known at once.
    static func look(_ s: inout GameState, _ events: inout [GameEvent], was: PendingContact?, made: Made?,
                     then: [(kind: TouchKind, tick: Int)]) -> Int? {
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
        var back: Int?
        if !s.bigPlays.isGuess {
            if let made { back = book(made, &s, then: then) }
            if let passer = perfectPass(s, events, was: was), back == nil {
                s.bigPlays.dime = Dime(athlete: passer, contact: was!.id, step: s.step)
                events.append(.dime(passer))
            }
        }
        if let p = s.bigPlays.newest, p.startStep == s.step { events.append(.bigPlay(p)) }
        return back
    }

    /// Books `made`, if the setting and the limits allow it and there's time for it.
    static func book(_ made: Made, _ s: inout GameState, then: [(kind: TouchKind, tick: Int)]) -> Int? {
        guard let next = s.pending else { return nil }
        let kind = made.kind
        var from = s.tick, back: Int?
        if kind.endsPoint {
            guard s.settings.bigPlays != .off else { return nil }
            from = max(s.tick, next.tick - Tuning.bigPlayLeadTicks)
            s.slow.slowLanding(at: next.tick, from: from)
        } else {
            guard s.settings.bigPlays == .all, !s.bigPlays.inPossession, s.bigPlays.inRally < Tuning.bigPlaysPerRally,
                  let touch = next.kind else { return nil }
            let end = (then + [(touch, next.tick)]).map { SlowTime.playEnd($0.kind, contact: $0.tick, now: s.tick) }.min()!
            let decides = !then.isEmpty && s.settings.difficulty.decisionSeconds > 0
            guard let t = s.slow.slowTouch(at: s.tick, steps: kind.steps, by: end, decides: decides) else { return nil }
            back = t
            s.bigPlays.inPossession = true
            s.bigPlays.inRally += 1
        }
        s.bigPlays.contact = next.id
        s.bigPlays.newest = BigPlay(kind: kind, athlete: made.athlete, spot: made.spot,
                                    bits: s.bigPlays.bits(kind.pool, next.id, seed: s.settings.seed),
                                    startStep: s.slow.realStep(ofTick: from), steps: kind.steps,
                                    returnSteps: kind.endsPoint ? 0 : Tuning.bigPlayReturnSteps)
        return back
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
    /// back out of it: slowest as it lands, at `Tuning.bigPlayRate`, and `Tuning.bigPlayPointSteps`
    /// in all.
    mutating func slowLanding(at landing: Int, from: Int) {
        // A cubic's steepest is three times its average: n ticks and `ease` × n more steps.
        let ease = Tuning.bigPlayPointSteps / Tuning.bigPlayPointTicks - 1
        let to = from + Tuning.bigPlayPointTicks
        slow(fromTick: from, toTick: landing, extraSteps: ease * (landing - from), shape: .into)
        slow(fromTick: landing, toTick: to, extraSteps: ease * (to - landing), shape: .outOf)
    }

    /// Slows the ball down off a touch on play tick `now` for a big play of `steps` real steps, and
    /// then the camera's return; without time to decide after that it eases back to full speed.
    /// Returns the play tick the return ends on, or nil (and nothing changes) if it can't all be over
    /// by `end`, with time to decide if `decides`.
    ///
    /// With less play time it's slower, down to `Tuning.bigPlaySlowest`, and returns sooner.
    mutating func slowTouch(at now: Int, steps: Int, by end: Int, decides: Bool) -> Int? {
        func atLeast(_ rate: Double, _ steps: Int) -> Int { Int((Double(steps) * rate - 1e-9).rounded(.up)) }
        func nearest(_ rate: Double, _ steps: Int) -> Int { Int((Double(steps) * rate).rounded()) }
        let back = Tuning.bigPlayReturnSteps
        let leastPlay = atLeast(Tuning.bigPlaySlowest, steps), leastBack = atLeast(Tuning.bigPlaySlowest, back)
        var spare = end - now - leastPlay - leastBack - (decides ? 1 : 0)
        guard spare >= 0 else { return nil }
        let play = min(nearest(Tuning.bigPlayRate, steps), leastPlay + spare)
        spare -= play - leastPlay
        let returning = min(nearest(Tuning.bigPlayReturnRate, back), leastBack + spare / 2)
        spare -= returning - leastBack
        slow(fromTick: now, toTick: now + play, extraSteps: steps - play, shape: .hold)
        let returned = now + play + returning
        slow(fromTick: now + play, toTick: returned, extraSteps: back - returning, shape: .hold)
        if !decides {
            let ease = min(spare, Tuning.slowEaseTicks)
            slow(fromTick: returned, toTick: returned + ease, extraSteps: ease, shape: .outOf)
        }
        return returned
    }
}
