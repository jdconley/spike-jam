/// A player argues a close call with the first referee (JD, after plan 8's officials): a comic
/// scene between the dead ball and the next serve, about twice a match. Everything about it is
/// decided here, deterministically from the match seed and the rally's number, so every phone
/// shows the same scene at the same time; the app draws it (speech bubbles, gestures, babble).
///
/// It never touches `GameState.rng`, so a match plays out the same points with or without it.
public struct Dispute: Codable, Equatable, Sendable {
    /// What was argued.
    public enum Call: String, Codable, Sendable {
        /// A ball by a line, in or out.
        case line
        /// A ball out off a player: "I never touched it!".
        case touched
        /// A ball into the net.
        case net
    }

    /// How it ends.
    public enum Ending: String, Codable, Sendable {
        /// The referee holds firm; the player trudges back.
        case holdsFirm
        /// The referee whistles and shows the player a yellow card: a warning, no penalty.
        case yellowCard
        /// The player storms off and kicks the floor.
        case stormsOff
    }

    /// Who storms over to the stand: from the team that lost the point.
    public var arguer: AthleteID
    /// A teammate who joins in, sometimes.
    public var joiner: AthleteID?
    public var call: Call
    public var ending: Ending
    /// The match's disputes before this one: the app picks a different script for each.
    public var number: Int
    /// Random bits for the app's choices (line variants, who chimes in), the same on every phone.
    public var roll: UInt32
    /// When the scene starts (after the dead ball).
    public var startTick: Int

    public init(arguer: AthleteID, joiner: AthleteID?, call: Call, ending: Ending, number: Int, roll: UInt32,
                startTick: Int) {
        self.arguer = arguer
        self.joiner = joiner
        self.call = call
        self.ending = ending
        self.number = number
        self.roll = roll
        self.startTick = startTick
    }
}

/// The match's disputes: the one on (or coming after this dead ball), how many there have been,
/// and the yellow cards shown, which stand for the rest of the set (the match is one set).
public struct Disputes: Codable, Equatable, Sendable {
    public var current: Dispute?
    public var count: Int
    /// The rally the latest dispute followed; −1 before any.
    public var lastRally: Int
    /// Players shown a yellow card, in order.
    public var cards: [AthleteID]

    public init() {
        current = nil
        count = 0
        lastRally = -1
        cards = []
    }

    // MARK: Rules

    /// No dispute before this many rallies have been played.
    public static let firstRally = 5
    /// Rallies between two disputes, at least.
    public static let gap = 4
    /// At most this many a match.
    public static let maxPerMatch = 3
    /// The chance a close call is argued: about two a match.
    public static let chance: Double = 0.3
    /// A ball this close to a line, in or out, is a close call (metres).
    public static let closeToLine: Float = 0.6

    /// The close call in a rally that ended with the ball coming down at `landing` (on the floor,
    /// or into the net when `intoNet`), won for `reason`; nil when it wasn't close.
    public static func closeCall(reason: PointReason, landing: Vec3?, intoNet: Bool) -> Dispute.Call? {
        if intoNet { return .net }
        guard let l = landing, l.y < 0.5 else { return nil }
        let outLong = abs(l.x) - Court.halfLength, outWide = abs(l.z) - Court.halfWidth
        let out = outLong > 0 || outWide > 0
        // A kill or an ace that lands out came off a player (a tool, a shank).
        if out && (reason == .kill || reason == .ace) { return .touched }
        let nearest = out ? max(outLong, outWide) : min(-outLong, -outWide)
        return nearest <= closeToLine ? .line : nil
    }

    /// Whether either team is at match point (one point from winning) with `score`.
    public static func matchPoint(_ score: Score, settings: MatchSettings) -> Bool {
        TeamSide.allCases.contains { side in
            let p = score.points(side) + 1, o = score.points(side.other)
            return p >= settings.pointsToWin && p - o >= settings.winBy
        }
    }

    /// Whether the rally just finished (number `rally`, from 1) may be argued: not in the first
    /// few, not right after another dispute, not too many, and never at or after match point.
    /// `before` is the score before the rally, `after` after it.
    public func eligible(rally: Int, before: Score, after: Score, settings: MatchSettings) -> Bool {
        guard rally >= Self.firstRally, count < Self.maxPerMatch, rally - lastRally >= Self.gap,
              after.winner == nil else { return false }
        return !Self.matchPoint(before, settings: settings) && !Self.matchPoint(after, settings: settings)
    }

    /// 32 well-mixed bits from the match seed, the rally's number and a salt.
    public static func hash(seed: UInt64, rally: Int, salt: UInt64) -> UInt32 {
        var z = seed &+ UInt64(bitPattern: Int64(rally)) &* 0x9E37_79B9_7F4A_7C15 &+ salt &* 0xD1B5_4A32_D192_ED03
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return UInt32(truncatingIfNeeded: z >> 16)
    }

    static func unit(_ bits: UInt32) -> Double { Double(bits) / Double(UInt32.max) }

    /// Decides at the end of rally `s.rallyCount` (won by `winner` for `reason`, the ball last
    /// coming down at `landing`) whether it's argued, and if so sets up the scene to start on
    /// `startTick`. `before` is the score before the rally.
    mutating func consider(_ s: GameState, winner: TeamSide, reason: PointReason, landing: Vec3?, intoNet: Bool,
                           lastTouch: AthleteID?, before: Score, startTick: Int) {
        current = nil
        guard eligible(rally: s.rallyCount, before: before, after: s.score, settings: s.settings),
              let call = Self.closeCall(reason: reason, landing: landing, intoNet: intoNet) else { return }
        let seed = s.settings.seed, rally = s.rallyCount
        guard Self.unit(Self.hash(seed: seed, rally: rally, salt: 1)) < Self.chance else { return }
        let loser = winner.other
        let lineup = s.lineups[loser.rawValue]
        let court = Zone.allCases.map { lineup.occupant($0, isServing: s.isServing(loser)) }
            .filter { $0 != lineup.libero && s.motion[$0] != nil }
        guard !court.isEmpty else { return }
        // Whoever touched it last argues, if it was one of theirs; else someone does.
        let pick = Int(Self.hash(seed: seed, rally: rally, salt: 2) % UInt32(court.count))
        let arguer = lastTouch.flatMap { court.contains($0) ? $0 : nil } ?? court[pick]
        let others = court.filter { $0 != arguer }
        let joinRoll = Self.hash(seed: seed, rally: rally, salt: 3)
        let joiner = joinRoll % 2 == 0 && !others.isEmpty ? others[Int(joinRoll / 2 % UInt32(others.count))] : nil
        let end = Self.unit(Self.hash(seed: seed, rally: rally, salt: 4))
        let ending: Dispute.Ending = end < 1.0 / 3 ? .yellowCard : end < 0.45 ? .stormsOff : .holdsFirm
        current = Dispute(arguer: arguer, joiner: joiner, call: call, ending: ending, number: count,
                          roll: Self.hash(seed: seed, rally: rally, salt: 5), startTick: startTick)
        count += 1
        lastRally = rally
    }

    /// Opens the scene: nobody has skipped yet.
    static func begin(_ s: inout GameState) {
        guard s.disputes.current != nil else { return }
        for i in s.humans.indices { s.humans[i].ready = false }
        s.phase = .dispute(untilTick: s.tick + nearestTicks(Tuning.disputeSeconds))
    }

    /// The scene is over: the card stands, and the match goes on to the huddle or the serve.
    static func end(_ s: inout GameState) {
        if let d = s.disputes.current, d.ending == .yellowCard { s.disputes.cards.append(d.arguer) }
        s.disputes.current = nil
        if s.humans.isEmpty {
            s.phase = .preServe(untilTick: s.tick + ticks(Tuning.serveDelay))
        } else {
            Huddle.begin(&s)
        }
    }
}
