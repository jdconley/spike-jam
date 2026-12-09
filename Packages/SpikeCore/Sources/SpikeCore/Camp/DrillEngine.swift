/// The five practice stations in Skills Camp, ordered from foundational touch to full net play.
public enum DrillStation: String, CaseIterable, Codable, Sendable, Identifiable {
    case passing
    case serving
    case setting
    case hitting
    case blocking

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .passing: "PASSING DRILLS"
        case .serving: "SERVING PRACTICE"
        case .setting: "SETTER DRILLS"
        case .hitting: "HITTING LINES"
        case .blocking: "BLOCKING & DEFENSE"
        }
    }

    public var positionRole: String {
        switch self {
        case .passing: "LIBERO · SERVE RECEIVE"
        case .serving: "BASELINE · SERVE"
        case .setting: "SETTER · RUN THE OFFENSE"
        case .hitting: "HITTER · ATTACK & CRAFT"
        case .blocking: "MIDDLE · READ & ROOF"
        }
    }

    public var summary: String {
        switch self {
        case .passing: "Coach feeds free balls and serves — nail the green timing ring."
        case .serving: "Toss, aim open-court zones, and master topspin, curve, and float."
        case .setting: "Coach tosses to your hands — feed your hitters and mix in dumps."
        case .hitting: "Coach sets you at the net — crush spikes, tips, and down balls."
        case .blocking: "Read Coach's sets across the net and roof the hitter."
        }
    }
}

/// Progressive mastery levels within each Skills Camp station.
public enum DrillTier: Int, CaseIterable, Codable, Sendable, Comparable, Identifiable {
    case basic = 0
    case club = 1
    case pro = 2

    public var id: Int { rawValue }

    public static func < (lhs: DrillTier, rhs: DrillTier) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String {
        switch self {
        case .basic: "BASIC"
        case .club: "CLUB"
        case .pro: "PRO"
        }
    }

    public var next: DrillTier? { DrillTier(rawValue: rawValue + 1) }
    public var previous: DrillTier? { DrillTier(rawValue: rawValue - 1) }
}

/// Uniquely identifies one of the 15 Skills Camp drills.
public struct DrillID: Hashable, Codable, Sendable, Identifiable {
    public var station: DrillStation
    public var tier: DrillTier

    public var id: String { "\(station.rawValue).\(tier.rawValue)" }

    public init(_ station: DrillStation, _ tier: DrillTier) {
        self.station = station
        self.tier = tier
    }

    /// All 15 drills in recommended learning order (Basic → Club → Pro per station).
    public static var all: [DrillID] {
        DrillStation.allCases.flatMap { station in
            DrillTier.allCases.map { DrillID(station, $0) }
        }
    }

    /// Recommended progression order for brand-new players: all 5 Basic drills first,
    /// then Club, then Pro, so they learn every position before ramping up difficulty.
    public static var curriculumOrder: [DrillID] {
        DrillTier.allCases.flatMap { tier in
            DrillStation.allCases.map { DrillID($0, tier) }
        }
    }

    /// The next drill after this one within the same station, or the next station's Basic.
    public var nextInStation: DrillID? {
        if let nextTier = tier.next { return DrillID(station, nextTier) }
        let stations = DrillStation.allCases
        if let idx = stations.firstIndex(of: station), idx + 1 < stations.count {
            return DrillID(stations[idx + 1], .basic)
        }
        return nil
    }
}

/// A checkable sub-goal inside variety or precision drills (e.g. Topspin / Curve / Float).
public struct DrillSubGoal: Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

/// The Skills Camp Coach on the isolated practice court: tosses, serves, hits, sets, or watches.
public struct DrillCoach: Equatable, Sendable {
    public enum Action: String, Equatable, Sendable {
        case watch
        case toss
        case serve
        case spike
        case set
    }

    public var pos: Vec2
    /// Direction vector the coach faces on the floor.
    public var facing: Vec2
    public var action: Action
    /// Play time when the coach launched the ball, for pose animation.
    public var actionTime: Double?

    public init(pos: Vec2, facing: Vec2, action: Action, actionTime: Double? = nil) {
        self.pos = pos
        self.facing = facing
        self.action = action
        self.actionTime = actionTime
    }
}

/// Who is on the isolated practice court for the current rep.
/// Every other player on the 12-player roster is hidden and kept completely out of play.
public struct DrillCast: Equatable, Sendable {
    /// Only these athletes are rendered and participate in the drill.
    public var visibleAthletes: Set<AthleteID>
    /// For setting drills: only these teammates are live set targets.
    public var activeHitters: Set<AthleteID>?
    /// For blocking drills: only these opponent hitters are on court and readable.
    public var activeReads: Set<AthleteID>?
    /// The Skills Camp Coach running the drill on court.
    public var coach: DrillCoach?
    /// Optional target spot on home's floor (e.g. setter target ring during Passing drills).
    public var homeTargetSpot: Vec2?

    public init(visibleAthletes: Set<AthleteID> = [],
                activeHitters: Set<AthleteID>? = nil,
                activeReads: Set<AthleteID>? = nil,
                coach: DrillCoach? = nil,
                homeTargetSpot: Vec2? = nil) {
        self.visibleAthletes = visibleAthletes
        self.activeHitters = activeHitters
        self.activeReads = activeReads
        self.coach = coach
        self.homeTargetSpot = homeTargetSpot
    }
}

/// Static specification for a single Skills Camp drill.
public struct DrillSpec: Equatable, Sendable {
    public var id: DrillID
    public var name: String
    public var goalLine: String
    public var coachCue: String
    public var goalCount: Int
    public var minPerfects: Int
    public var subGoals: [DrillSubGoal]
    public var tempo: Tempo
    public var difficulty: Difficulty

    public static func spec(for id: DrillID) -> DrillSpec {
        switch (id.station, id.tier) {
        // MARK: Passing (You + Coach)
        case (.passing, .basic):
            DrillSpec(id: id, name: "Coach Toss",
                      goalLine: "5 GOOD-or-better passes",
                      coachCue: "Coach tosses free balls — tap anywhere right on GREEN!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .fast, difficulty: .easy)
        case (.passing, .club):
            DrillSpec(id: id, name: "Serve Receive",
                      goalLine: "6 passes (at least 3 PERFECT)",
                      coachCue: "Coach serves faster — lock onto the green ring!",
                      goalCount: 6, minPerfects: 3, subGoals: [],
                      tempo: .faster, difficulty: .medium)
        case (.passing, .pro):
            DrillSpec(id: id, name: "Libero Lock-In",
                      goalLine: "5 PERFECT passes",
                      coachCue: "Coach hits & serves full speed! Drop 5 PERFECT dimes!",
                      goalCount: 5, minPerfects: 5, subGoals: [],
                      tempo: .stupidFast, difficulty: .hard)

        // MARK: Serving (You + Coach)
        case (.serving, .basic):
            DrillSpec(id: id, name: "Toss & Strike",
                      goalLine: "5 clean serves in",
                      coachCue: "Hold RIGHT thumb to toss, release on GREEN (or tap twice)!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .fast, difficulty: .easy)
        case (.serving, .club):
            DrillSpec(id: id, name: "Spin & Float",
                      goalLine: "4 good serves using Topspin, Curve & Float",
                      coachCue: "Hold RIGHT & push ↑ Topspin, ←/→ Curve, or ↓ Float!",
                      goalCount: 4, minPerfects: 0,
                      subGoals: [
                          DrillSubGoal(id: "topspin", label: "↑ TOPSPIN"),
                          DrillSubGoal(id: "curve", label: "←/→ CURVE"),
                          DrillSubGoal(id: "float", label: "↓ FLOAT"),
                      ],
                      tempo: .faster, difficulty: .medium)
        case (.serving, .pro):
            DrillSpec(id: id, name: "Target Sniper",
                      goalLine: "5 target-zone hits (at least 2 PERFECT)",
                      coachCue: "Aim LEFT thumb into the GOLD box & serve with RIGHT!",
                      goalCount: 5, minPerfects: 2, subGoals: [],
                      tempo: .faster, difficulty: .hard)

        // MARK: Setting (You + Coach + 1 or 2 Hitters)
        case (.setting, .basic):
            DrillSpec(id: id, name: "Quick Hands",
                      goalLine: "5 GOOD-or-better sets",
                      coachCue: "Coach tosses to you — tap RIGHT on GREEN to set your hitter!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .fast, difficulty: .easy)
        case (.setting, .club):
            DrillSpec(id: id, name: "Run the Offense",
                      goalLine: "5 aimed sets to both hitters",
                      coachCue: "Hold LEFT thumb toward a hitter, tap RIGHT on GREEN!",
                      goalCount: 5, minPerfects: 0,
                      subGoals: [
                          DrillSubGoal(id: "hitter1", label: "1ST HITTER"),
                          DrillSubGoal(id: "hitter2", label: "2ND HITTER"),
                      ],
                      tempo: .faster, difficulty: .medium)
        case (.setting, .pro):
            DrillSpec(id: id, name: "Setter IQ & Dump",
                      goalLine: "4 aimed sets + 2 sneaky Setter Dumps",
                      coachCue: "Hold LEFT to set — or hold RIGHT ↓ on GREEN to DUMP!",
                      goalCount: 6, minPerfects: 0,
                      subGoals: [
                          DrillSubGoal(id: "sets", label: "4 AIMED SETS"),
                          DrillSubGoal(id: "dumps", label: "2 DUMPS"),
                      ],
                      tempo: .faster, difficulty: .hard)

        // MARK: Hitting (You + Coach [+ 1 Blocker / + 1 Digger])
        case (.hitting, .basic):
            DrillSpec(id: id, name: "Rip the Spike",
                      goalLine: "5 clean open-net spikes",
                      coachCue: "Coach sets you open-net! Tap (or hold R & release) on GREEN!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .fast, difficulty: .easy)
        case (.hitting, .club):
            DrillSpec(id: id, name: "Place & Craft",
                      goalLine: "6 hits using at least 3 shot types",
                      coachCue: "Hold RIGHT: Spike, ↑ Pwr Tip, ↓ Tip, ←/→ Down Ball!",
                      goalCount: 6, minPerfects: 0,
                      subGoals: [
                          DrillSubGoal(id: "spike", label: "SPIKE"),
                          DrillSubGoal(id: "powerTip", label: "↑ PWR TIP"),
                          DrillSubGoal(id: "tip", label: "↓ TIP"),
                          DrillSubGoal(id: "downBall", label: "←/→ DOWN"),
                      ],
                      tempo: .faster, difficulty: .medium)
        case (.hitting, .pro):
            DrillSpec(id: id, name: "Burn the Block",
                      goalLine: "5 kills vs. live block (at least 2 PERFECT)",
                      coachCue: "Aim LEFT thumb around the defender & crush 5 kills!",
                      goalCount: 5, minPerfects: 2, subGoals: [],
                      tempo: .faster, difficulty: .hard)

        // MARK: Blocking (You + Coach + 1 or 2 Hitters)
        case (.blocking, .basic):
            DrillSpec(id: id, name: "Time the Roof",
                      goalLine: "5 GOOD-or-better block jumps",
                      coachCue: "Coach sets in front of you — tap RIGHT on GREEN to jump!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .fast, difficulty: .easy)
        case (.blocking, .club):
            DrillSpec(id: id, name: "Read the Hitter",
                      goalLine: "5 reads + timed block jumps",
                      coachCue: "Hold LEFT thumb to read their hitter, then tap RIGHT to jump!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .faster, difficulty: .medium)
        case (.blocking, .pro):
            DrillSpec(id: id, name: "Shut Down the Net",
                      goalLine: "5 block touches or stuffs (at least 2 PERFECT)",
                      coachCue: "Read fast, jump PERFECT, and shut down their swings!",
                      goalCount: 5, minPerfects: 2, subGoals: [],
                      tempo: .faster, difficulty: .hard)
        }
    }
}

/// Coach feedback flash shown cleanly in the upper HUD after each rep.
public struct CoachFeedback: Equatable, Sendable {
    public enum Tone: Equatable, Sendable {
        case cheer
        case perfect
        case tip
    }

    public var id: Int
    public var headline: String
    public var detail: String
    public var tone: Tone

    public init(id: Int, headline: String, detail: String, tone: Tone) {
        self.id = id
        self.headline = headline
        self.detail = detail
        self.tone = tone
    }
}

/// Live progress snapshot of an active Skills Camp drill.
public struct DrillStatus: Equatable, Sendable {
    public var spec: DrillSpec
    public var repsCompleted: Int = 0
    public var repsAttempted: Int = 0
    public var perfects: Int = 0
    public var streak: Int = 0
    public var bestStreak: Int = 0
    public var checkedSubs: Set<String> = []
    /// For Pro Serving (Target Sniper), the zone the coach wants you to hit on the current rep.
    public var targetZone: PadDirection?
    /// World spot of `targetZone` on the opponent court, for highlighting.
    public var targetSpot: Vec2?
    /// Isolated cast currently on the practice court (just you + coach + optional drill partner).
    public var cast: DrillCast = DrillCast()
    public var feedback: CoachFeedback?
    public var isComplete: Bool = false
    /// Stays true even after `continuePracticing()` dismisses the mastery overlay.
    public var hasMastered: Bool = false
    /// Active rep index (1-based) for deterministic coaching variety.
    public var repNumber: Int = 1

    public init(spec: DrillSpec) {
        self.spec = spec
    }

    /// Whether all sub-goal requirements for this drill are satisfied.
    public var subGoalsMet: Bool {
        switch (spec.id.station, spec.id.tier) {
        case (.serving, .club):
            checkedSubs.count >= 3
        case (.setting, .club):
            checkedSubs.count >= 2
        case (.setting, .pro):
            checkedSubs.contains("sets") && checkedSubs.contains("dumps")
        case (.hitting, .club):
            checkedSubs.count >= 3
        default:
            true
        }
    }

    public var goalMet: Bool {
        repsCompleted >= spec.goalCount && perfects >= spec.minPerfects && subGoalsMet
    }
}

/// Runs a single Skills Camp practice drill directly on top of SpikeCore's real `GameState` and
/// physics engine on an isolated practice court (just you and a Coach, plus 1–2 drill partners
/// where the skill calls for it) — zero 6v6 chaos, exact timing parity with real matches.
public struct DrillSession: Sendable {
    public let id: DrillID
    public let spec: DrillSpec
    public let human: HumanID
    public private(set) var state: GameState
    public private(set) var status: DrillStatus

    private var needsStart = true
    private var repContact: ContactID?
    private var repJudged = false
    private var repGrade: Grade?
    private var repError = false
    private var repKill = false
    private var repBlockTouch = false
    private var repShot: Shot?
    private var repAim: Vec2?
    private var repAction: InputAction?
    private var repReadMade = false
    private var repEvaluated = false
    private var resetAtStep: Int?
    private var feedbackSerial = 0
    private var seenSetHitters: Set<AthleteID> = []
    private var aimedSetsCount = 0
    private var dumpsCount = 0
    private var drillRng: SeededRNG
    /// For Club/Pro Blocking: the tick when Coach's self-toss peaks and Coach sets one of the 2 visible hitters.
    private var pendingCoachBlockSet: (tick: Int, hitter: AthleteID, call: PlayCall)?

    /// Target zones cycled in Pro Serving (Target Sniper).
    private static let serveTargets: [PadDirection] = [.upLeft, .upRight, .left, .right, .up, .down]

    public init(id: DrillID, gameType: GameType = .mens, human: HumanID = HumanID(raw: 1), seed: UInt64 = 101) {
        self.id = id
        let spec = DrillSpec.spec(for: id)
        self.spec = spec
        self.human = human
        self.drillRng = SeededRNG(seed: seed ^ UInt64(id.station.rawValue.hashValue & 0xFFFF) ^ UInt64(id.tier.rawValue << 16))

        var settings = MatchSettings()
        settings.gameType = gameType
        settings.tempo = spec.tempo
        settings.difficulty = spec.difficulty
        settings.humanSides = [.home]
        settings.bigPlays = (id.station == .hitting && id.tier == .pro) ? .pointsOnly : .off
        settings.pointsToWin = 99
        settings.seed = seed
        // Rotation 4 puts the 5-1 setter in the front row so setter dumps are always legal.
        settings.teams[TeamSide.home.rawValue] = TeamSettings(system: .fiveOne,
                                                              startingRotation: id.station == .setting ? 4 : 1)
        settings.teams[TeamSide.away.rawValue] = TeamSettings(system: .fiveOne, startingRotation: 1)

        var s = GameState(settings: settings, humans: [HumanSlot(id: human, team: .home, pick: .ball)])
        s.phase = .rally
        Choreographer.snapToFormation(&s)
        self.state = s
        self.status = DrillStatus(spec: spec)
    }

    /// Continue practicing endlessly after mastering the drill (resets `isComplete` only for
    /// dismissing the celebration card while keeping your streak & total reps alive).
    public mutating func continuePracticing() {
        status.isComplete = false
    }

    /// Advances the drill by one fixed 60 Hz real step, forwarding real player inputs through
    /// SpikeCore and handling clean rep resets, court isolation, and coaching feedback.
    public mutating func step(inputs: [PlayerInput]) -> [GameEvent] {
        // Track what the human sent for the current rep so coaching can praise/guide accurately.
        var forwarded = inputs
        for idx in forwarded.indices where forwarded[idx].human == human {
            let action = forwarded[idx].action
            switch action {
            case .read:
                repReadMade = true
            case .release(let c, let aim, let shot) where c == repContact:
                repShot = shot
                repAim = aim
                repAction = action
            case .setTo(let c, _) where c == repContact,
                 .dump(let c, _) where c == repContact,
                 .block(let c) where c == repContact:
                repAction = action
            case .tap(let c) where c == repContact:
                repAction = action
                // In isolated Setting drills, route plain taps to an active visible hitter
                // (never an invisible back-row player) while preserving `repAction = .tap` for coaching.
                if id.station == .setting, let firstVisible = defaultActiveHitter() {
                    forwarded[idx].action = .setTo(contact: c, hitter: firstVisible)
                }
            default:
                break
            }
        }

        // Launch the first rep on step 1 so `Ownership.claim` emits its `.window` event cleanly.
        if needsStart {
            needsStart = false
            startNextRep(initial: true)
            let events = SpikeCore.step(&state, inputs: [])
            if id.station != .blocking { repContact = state.pending?.id }
            isolateHiddenPlayers()
            observe(events)
            return filterDrillEvents(events)
        }

        // Wait out the brief inter-rep pause before launching the next ball.
        if let resetStep = resetAtStep {
            if state.step >= resetStep {
                resetAtStep = nil
                startNextRep(initial: false)
                let events = SpikeCore.step(&state, inputs: [])
                if id.station != .blocking { repContact = state.pending?.id }
                isolateHiddenPlayers()
                observe(events)
                return filterDrillEvents(events)
            }
        }

        // In Club/Pro Blocking, when Coach's brief self-toss reaches the set tick, launch Coach's
        // high set directly to one of the 2 visible away hitters so a real BlockWindow opens.
        if let coachSet = pendingCoachBlockSet, state.tick + 1 >= coachSet.tick {
            pendingCoachBlockSet = nil
            launchCoachBlockSet(hitter: coachSet.hitter, call: coachSet.call)
        }

        let rawEvents = SpikeCore.step(&state, inputs: forwarded)
        enforceDrillIsolation(events: rawEvents)
        observe(rawEvents)
        let events = filterDrillEvents(rawEvents)

        // Never enter huddle, dispute, or matchOver during a practice drill.
        switch state.phase {
        case .deadBall, .huddle, .dispute, .matchOver, .preServe:
            state.phase = .rally
            if !repEvaluated && repJudged {
                evaluateRep()
            }
            if resetAtStep == nil {
                resetAtStep = state.step + 35
            }
        case .rally:
            break
        }

        return events
    }

    // MARK: - Rep Setup

    private mutating func startNextRep(initial: Bool) {
        if !initial { status.repNumber += 1 }
        repContact = nil
        repJudged = false
        repGrade = nil
        repError = false
        repKill = false
        repBlockTouch = false
        repShot = nil
        repAim = nil
        repAction = nil
        repReadMade = false
        repEvaluated = false
        resetAtStep = nil
        pendingCoachBlockSet = nil

        state.phase = .rally
        state.ball = nil
        state.pending = nil
        state.inputBuffer = []
        // CRITICAL: keep `step ↔ tick` mapping exact (`realStep(ofTick: tick) == step`)!
        // Never wipe `state.slow = SlowTime()`, which zeroes `past` and desyncs every rep after Rep 1.
        state.slow.sync(tick: state.tick, step: state.step)
        state.bigPlays.newest = nil
        state.disputes.current = nil
        state.notes.afterBlock = nil
        state.notes.block = nil
        state.notes.play = nil
        state.notes.tool = nil
        state.notes.swing = nil
        state.notes.reads = [nil, nil]
        state.notes.humanReads = [nil, nil]
        state.notes.passQuality = 1
        state.touchesThisSide = 0
        status.targetZone = nil
        status.targetSpot = nil
        status.cast = DrillCast()

        switch id.station {
        case .passing:
            setupPassingRep()
        case .serving:
            setupServingRep()
        case .setting:
            setupSettingRep()
        case .hitting:
            setupHittingRep()
        case .blocking:
            setupBlockingRep()
        }

        isolateHiddenPlayers()
    }

    private mutating func assignHuman(_ athlete: AthleteID) {
        if state.humans.isEmpty {
            state.humans = [HumanSlot(id: human, team: .home, pick: .athlete(athlete))]
        } else {
            state.humans[0].pick = .athlete(athlete)
            state.humans[0].switched = nil
        }
    }

    private mutating func snapFormation(serving: TeamSide) {
        state.score.serving = serving
        _ = state.refreshPositions()
        Choreographer.snapToFormation(&state)
    }

    private mutating func place(_ id: AthleteID, at pos: Vec2) {
        if var m = state.motion[id] {
            m.pos = pos
            m.goal = pos
            m.vel = .zero
            m.gait = .stand
            m.jump = nil
            m.arriveByTick = nil
            state.motion[id] = m
        }
    }

    /// Keeps every non-cast athlete parked far off the court with zero velocity and no jump
    /// so they never block, dig, set, or interfere with the isolated drill.
    private mutating func isolateHiddenPlayers() {
        let visible = status.cast.visibleAthletes
        for id in state.motion.keys where !visible.contains(id) {
            let sideSign: Float = id.index % 2 == 0 ? -1 : 1
            let parked = LocalFrame.toWorld(LocalSpot(d: 11.5, l: sideSign * 7.2), team: id.team)
            if var m = state.motion[id] {
                m.pos = parked
                m.goal = parked
                m.vel = .zero
                m.gait = .stand
                m.jump = nil
                m.arriveByTick = nil
                state.motion[id] = m
            }
        }
    }

    /// After each `SpikeCore.step`, ensures hidden players never steal follow-through contacts
    /// and keeps post-rep ball flights crisp and isolated.
    private mutating func enforceDrillIsolation(events: [GameEvent]) {
        isolateHiddenPlayers()

        let visible = status.cast.visibleAthletes
        switch id.station {
        case .passing:
            // After your pass leaves your platform, let it arc cleanly to the target spot
            // without any invisible setter/hitters playing a full rally.
            if let p = state.pending, p.kind == .set, p.team == .home {
                state.pending = nil
            }
        case .serving:
            // If an invisible away player somehow got assigned a receive, convert to floor drop.
            if let p = state.pending, let a = p.athlete, !visible.contains(a) {
                convertPendingToFloorDrop(winner: .home, reason: .ace)
            }
        case .setting:
            // After your visible hitter swings (or you dump), let the ball land cleanly on the
            // open far court with zero invisible away blockers/diggers.
            if let p = state.pending, let a = p.athlete, !visible.contains(a) {
                convertPendingToFloorDrop(winner: .home, reason: .kill)
            }
        case .hitting:
            // In Basic/Club (no digger) or if a hidden away player was scheduled, drop cleanly.
            if let p = state.pending, p.kind == .block,
               !visible.contains(where: { $0.team == .away }) {
                if let after = state.notes.afterBlock {
                    state.notes.afterBlock = nil
                    state.pending = after
                }
            }
            if let p = state.pending, let a = p.athlete, !visible.contains(a) {
                convertPendingToFloorDrop(winner: .home, reason: .kill)
            }
            if let after = state.notes.afterBlock, let a = after.athlete, !visible.contains(a) {
                state.notes.afterBlock = PendingContact(kind: nil, team: .home, athlete: nil,
                                                        tick: after.tick, reason: .kill)
            }
        case .blocking:
            // After the away hitter attacks past or off your block, never let hidden home diggers
            // start a full counter-rally.
            if let p = state.pending, p.kind == .dig, let a = p.athlete, !visible.contains(a) {
                convertPendingToFloorDrop(winner: .away, reason: .kill)
            }
            if let after = state.notes.afterBlock, let a = after.athlete, !visible.contains(a) {
                state.notes.afterBlock = PendingContact(kind: nil, team: .away, athlete: nil,
                                                        tick: after.tick, reason: .kill)
            }
        }
    }

    private mutating func convertPendingToFloorDrop(winner: TeamSide, reason: PointReason) {
        if let f = state.ball {
            let end = f.position(at: f.endTime)
            if end.y > 0.2 {
                let clearance = state.settings.gameType.netHeight + Tuning.netClearanceMargin
                let from = f.p0
                let to = end.xz.atHeight(0)
                let crosses = from.x * to.x < 0
                let drop = crosses
                    ? Flight.makeClearing(from: from, to: to, duration: f.duration, startTime: f.startTime,
                                          netClearance: clearance, curve: f.curve, wobble: f.wobble)
                    : Flight.make(from: from, to: to, duration: f.duration, startTime: f.startTime)
                state.ball = drop
            }
        }
        let tick = state.pending?.tick ?? (state.tick + 30)
        state.pending = PendingContact(kind: nil, team: winner, athlete: nil, tick: tick, reason: reason)
    }

    private func defaultActiveHitter() -> AthleteID? {
        guard let active = status.cast.activeHitters, !active.isEmpty else { return nil }
        return active.sorted { $0.index < $1.index }.first
    }

    // MARK: - Station Setups

    /// Station 1: Passing — JUST YOU + COACH across the net.
    /// Basic: Coach tosses clean free balls from mid-court.
    /// Club: Coach serves from the baseline across receive lanes.
    /// Pro: Coach alternates hard jump serves and driven down-balls/spikes!
    private mutating func setupPassingRep() {
        snapFormation(serving: .away)

        let lineup = state.lineups[TeamSide.home.rawValue]
        // Same player (your libero/passer) every rep, shifting cleanly across lanes on Club/Pro.
        let passer = lineup.occupant(.z5, isServing: false)
        assignHuman(passer)

        let laneOffsets: [Float] = [0, -1.8, 1.8]
        let passerL: Float = id.tier == .basic ? 0 : laneOffsets[(status.repNumber - 1) % laneOffsets.count]
        let passerD: Float = id.tier == .basic ? 5.6 : 6.2
        let passerPos = LocalFrame.toWorld(LocalSpot(d: passerD, l: passerL), team: .home)
        place(passer, at: passerPos)

        let coachDepth: Float
        let coachLateral: Float
        let launchHeight: Float
        let coachAction: DrillCoach.Action
        switch id.tier {
        case .basic:
            coachDepth = 3.8
            coachLateral = 0
            launchHeight = 2.0
            coachAction = .toss
        case .club:
            coachDepth = 9.1
            coachLateral = status.repNumber % 2 == 0 ? 1.4 : -1.4
            launchHeight = Tuning.serveContactHeight(state.settings.gameType)
            coachAction = .serve
        case .pro:
            if status.repNumber % 2 == 1 {
                // Coach hits a driven down-ball/spike from the attack line!
                coachDepth = 3.2
                coachLateral = status.repNumber % 4 == 1 ? -1.4 : 1.4
                launchHeight = state.settings.gameType.netHeight + 0.45
                coachAction = .spike
            } else {
                coachDepth = 9.2
                coachLateral = 0
                launchHeight = Tuning.serveContactHeight(state.settings.gameType)
                coachAction = .serve
            }
        }
        let coachPos = LocalFrame.toWorld(LocalSpot(d: coachDepth, l: coachLateral), team: .away)
        let from = coachPos.atHeight(launchHeight)

        let baseDur: Double = switch id.tier {
        case .basic: 1.18
        case .club: 0.96
        case .pro: 0.80
        }
        let duration = baseDur * state.settings.gameType.paceScale
        let clearance = state.settings.gameType.netHeight + Tuning.netClearanceMargin
        var curve = Vec3(x: 0, y: 0, z: 0)
        var wobble: Float = 0
        if id.tier == .pro && coachAction == .serve {
            if status.repNumber % 4 == 0 {
                wobble = Tuning.floatServeWobble * (drillRng.chance(0.5) ? 1 : -1)
            } else {
                curve = Vec3(x: 0, y: Tuning.topspinServeCurve, z: 0)
            }
        }
        let flight = Flight.makeClearing(from: from, to: passerPos.atHeight(Tuning.passContactHeight),
                                         duration: duration, startTime: state.time,
                                         netClearance: clearance, curve: curve, wobble: wobble)
        state.ball = flight
        let contactTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
        let power: Float = id.tier == .basic ? 0.30 : id.tier == .club ? 0.60 : 0.84
        state.pending = PendingContact(kind: .receive, team: .home, athlete: passer, tick: contactTick,
                                       quality: 0.88, power: power, slack: 1.0)

        let setterTarget = Court.setterTarget(team: .home).xz
        status.cast = DrillCast(
            visibleAthletes: [passer],
            coach: DrillCoach(pos: coachPos, facing: passerPos - coachPos, action: coachAction, actionTime: state.time),
            homeTargetSpot: setterTarget
        )
    }

    /// Station 2: Serving — JUST YOU at the baseline + COACH watching from off the far sideline.
    /// Open far court so you see every serve land cleanly with topspin, curve, float, or Target Sniper.
    private mutating func setupServingRep() {
        snapFormation(serving: .home)
        let server = state.lineups[TeamSide.home.rawValue].server()
        assignHuman(server)

        if id.tier == .pro {
            let zone = Self.serveTargets[(status.repNumber - 1) % Self.serveTargets.count]
            status.targetZone = zone
            status.targetSpot = AimPad.aim(.serve, shot: .power, zone, side: .home, state)?.spot
        }

        state.pending = PendingContact(kind: .serve, team: .home, athlete: server,
                                       tick: state.tick + ticks(Tuning.serveClock))

        let coachPos = LocalFrame.toWorld(LocalSpot(d: 5.5, l: -5.4), team: .away)
        let courtCenter = LocalFrame.toWorld(LocalSpot(d: 4.5, l: 0), team: .away)
        status.cast = DrillCast(
            visibleAthletes: [server],
            coach: DrillCoach(pos: coachPos, facing: courtCenter - coachPos, action: .watch)
        )
    }

    /// Station 3: Setting — YOU (Setter) + COACH (tossing passes from back court) + 1 Hitter (Basic)
    /// or 2 Hitters (Club & Pro). Open far court so sets and dumps finish cleanly without 6v6 chaos.
    private mutating func setupSettingRep() {
        snapFormation(serving: .away)
        let lineup = state.lineups[TeamSide.home.rawValue]
        let setter = lineup.settingSetter(isServing: false)
        assignHuman(setter)

        let setterSpot = Court.setterTarget(team: .home).xz
        place(setter, at: setterSpot)

        // In Rotation 4 (5-1), `attackers(isServing: false)` are the 2 front-row hitters (z3 middle + z2 outside).
        let frontHitters = lineup.attackers(isServing: false)
        let activeHittersList: [AthleteID] = id.tier == .basic
            ? Array(frontHitters.prefix(1))
            : Array(frontHitters.prefix(2))
        let activeHitters = Set(activeHittersList)

        // Position Coach in home back-court tossing crisp passes straight to the setter's hands.
        let coachPos = LocalFrame.toWorld(LocalSpot(d: 6.2, l: id.tier == .basic ? -1.4 : 0), team: .home)
        let from = coachPos.atHeight(1.35)
        let setHeight = state.rosters[TeamSide.home.rawValue][setter].heightM + 0.5
        let duration: Double = id.tier == .basic ? 1.08 : 0.92
        let flight = Flight.make(from: from, to: setterSpot.atHeight(setHeight),
                                 duration: duration, startTime: state.time)
        state.ball = flight
        state.touchesThisSide = 1
        state.notes.passQuality = 0.94
        let contactTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
        state.pending = PendingContact(kind: .set, team: .home, athlete: setter, tick: contactTick,
                                       quality: 0.94, power: 0, slack: 1.0)

        var visible: Set<AthleteID> = [setter]
        visible.formUnion(activeHitters)
        status.cast = DrillCast(
            visibleAthletes: visible,
            activeHitters: activeHitters,
            coach: DrillCoach(pos: coachPos, facing: setterSpot - coachPos, action: .toss, actionTime: state.time)
        )
    }

    /// Station 4: Hitting Lines — YOU (Hitter) + COACH (tossing high sets at the net)
    /// Basic: Open net (Just YOU + COACH!).
    /// Club: + 1 Away Blocker across from your hitting lane.
    /// Pro: + 1 Away Blocker + 1 Away Digger so you aim around the defense for kills!
    private mutating func setupHittingRep() {
        snapFormation(serving: .away)

        let homeLineup = state.lineups[TeamSide.home.rawValue]
        let awayLineup = state.lineups[TeamSide.away.rawValue]
        // Keep the same Outside Hitter (z4) on Basic, alternate z4 & z2 on Club/Pro.
        let hitterZone: Zone = (id.tier == .basic || status.repNumber % 2 == 1) ? .z4 : .z2
        let hitter = homeLineup.occupant(hitterZone, isServing: false)
        let call: PlayCall = hitterZone == .z4 ? .four : .five
        assignHuman(hitter)

        let coachPos = Court.setterTarget(team: .home).xz
        let lane = PlayBook.spec(call).lane
        let attackPoint = BaseSpots.defaultSetPoint(lane, team: .home)
        let approach = LocalFrame.toWorld(BaseSpots.approachStart(lane), team: .home)
        if var hm = state.motion[hitter] {
            hm.pos = approach
            hm.goal = LocalFrame.toWorld(BaseSpots.takeoff(lane, setPoint: attackPoint, team: .home), team: .home)
            hm.vel = .zero
            hm.jump = nil
            state.motion[hitter] = hm
        }

        var visible: Set<AthleteID> = [hitter]
        if id.tier == .club || id.tier == .pro {
            // 1 live away blocker directly across from the hitter's lane!
            let blockZone: Zone = hitterZone == .z4 ? .z2 : .z4
            let blocker = awayLineup.occupant(blockZone, isServing: true)
            let blockSpot = BaseSpots.blockSpot(against: attackPoint, defending: .away)
            place(blocker, at: LocalFrame.toWorld(blockSpot, team: .away))
            visible.insert(blocker)
        }
        if id.tier == .pro {
            // 1 back-row digger on the away side so you aim into the open court for kills!
            let digger = awayLineup.occupant(.z5, isServing: true)
            let digL: Float = hitterZone == .z4 ? -2.2 : 2.2
            place(digger, at: LocalFrame.toWorld(LocalSpot(d: 6.2, l: digL), team: .away))
            visible.insert(digger)
        }

        let setHeight: Float = 2.35
        let baseDur: Double = id.tier == .basic ? 1.15 : 0.98
        let flight = Flight.make(from: coachPos.atHeight(setHeight), to: attackPoint,
                                 duration: baseDur * state.settings.gameType.paceScale, startTime: state.time)
        state.ball = flight
        state.touchesThisSide = 2
        state.notes.play = call
        state.notes.passQuality = 0.94
        let contactTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
        state.pending = PendingContact(kind: .attack, team: .home, athlete: hitter, tick: contactTick,
                                       quality: 0.94, power: 0, slack: 1.0)

        status.cast = DrillCast(
            visibleAthletes: visible,
            coach: DrillCoach(pos: coachPos, facing: attackPoint.xz - coachPos, action: .set, actionTime: state.time)
        )
    }

    /// Station 5: Blocking — YOU (Blocker at the net) + COACH (setting across the net)
    /// Basic: + 1 Away Hitter directly across from you (Coach tosses a crisp high set right away!).
    /// Club & Pro: + 2 Away Pin Hitters (Coach self-tosses briefly while you read with LEFT thumb,
    /// then sets a clean high ball to one of the 2 visible hitters!).
    private mutating func setupBlockingRep() {
        snapFormation(serving: .home)

        let homeLineup = state.lineups[TeamSide.home.rawValue]
        let blocker = homeLineup.occupant(.z3, isServing: true)
        assignHuman(blocker)

        let awayLineup = state.lineups[TeamSide.away.rawValue]
        let awayLeft = awayLineup.occupant(.z4, isServing: false)
        let awayRight = awayLineup.occupant(.z2, isServing: false)
        let coachPos = Court.setterTarget(team: .away).xz

        if id.tier == .basic {
            // Basic: Just YOU + COACH + 1 Away Hitter directly across from you!
            let call: PlayCall = .four
            let lane = PlayBook.spec(call).lane
            let attackPoint = BaseSpots.defaultSetPoint(lane, team: .away)
            let blockSpot = BaseSpots.blockSpot(against: attackPoint, defending: .home)
            place(blocker, at: LocalFrame.toWorld(blockSpot, team: .home))
            place(awayLeft, at: LocalFrame.toWorld(BaseSpots.approachStart(lane), team: .away))

            let dur = 1.12 * state.settings.gameType.paceScale
            let flight = Flight.make(from: coachPos.atHeight(2.35), to: attackPoint,
                                     duration: dur, startTime: state.time)
            state.ball = flight
            state.touchesThisSide = 2
            state.notes.play = call
            state.notes.passQuality = 0.92
            let attackTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
            state.pending = PendingContact(kind: .attack, team: .away, athlete: awayLeft, tick: attackTick,
                                           quality: 0.92, power: 0, slack: 1.0)

            status.cast = DrillCast(
                visibleAthletes: [blocker, awayLeft],
                activeReads: [awayLeft],
                coach: DrillCoach(pos: coachPos, facing: attackPoint.xz - coachPos, action: .set, actionTime: state.time)
            )
        } else {
            // Club & Pro: YOU in middle + COACH across net + 2 Away Pin Hitters (Left & Right).
            // Brief self-toss beat to Coach's hands so you can read with LEFT thumb, then Coach
            // sets a clean high ball to one of the 2 visible hitters!
            place(blocker, at: LocalFrame.toWorld(LocalSpot(d: 0.65, l: 0), team: .home))
            place(awayLeft, at: LocalFrame.toWorld(BaseSpots.approachStart(.left), team: .away))
            place(awayRight, at: LocalFrame.toWorld(BaseSpots.approachStart(.right), team: .away))

            let awaySetter = awayLineup.settingSetter(isServing: false)
            let tossDur: Double = id.tier == .club ? 0.92 : 0.76
            let from = coachPos.atHeight(1.1)
            let to = coachPos.atHeight(2.45)
            let flight = Flight.make(from: from, to: to, duration: tossDur, startTime: state.time)
            state.ball = flight
            state.touchesThisSide = 1
            state.notes.passQuality = 0.92
            let setTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
            state.pending = PendingContact(kind: .set, team: .away, athlete: awaySetter, tick: setTick,
                                           quality: 0.92, power: 0, slack: 1.0)

            // Pick which of the 2 visible pin hitters Coach will set once the toss peaks.
            let setLeft = (status.repNumber % 2 == 1) ? drillRng.chance(0.65) : drillRng.chance(0.35)
            let chosenHitter = setLeft ? awayLeft : awayRight
            let chosenCall: PlayCall = setLeft ? .four : .five
            pendingCoachBlockSet = (tick: setTick, hitter: chosenHitter, call: chosenCall)

            let homeMid = LocalFrame.toWorld(LocalSpot(d: 1.0, l: 0), team: .home)
            status.cast = DrillCast(
                visibleAthletes: [blocker, awayLeft, awayRight],
                activeReads: [awayLeft, awayRight],
                coach: DrillCoach(pos: coachPos, facing: homeMid - coachPos, action: .toss, actionTime: state.time)
            )
        }
    }

    /// Launches Coach's high set directly to the chosen visible away hitter in Club/Pro Blocking.
    private mutating func launchCoachBlockSet(hitter: AthleteID, call: PlayCall) {
        let coachPos = Court.setterTarget(team: .away).xz
        let lane = PlayBook.spec(call).lane
        let attackPoint = BaseSpots.defaultSetPoint(lane, team: .away)
        let baseDur: Double = id.tier == .club ? 1.06 : 0.92
        let dur = baseDur * state.settings.gameType.paceScale
        let flight = Flight.make(from: coachPos.atHeight(2.4), to: attackPoint,
                                 duration: dur, startTime: state.time)
        state.ball = flight
        state.touchesThisSide = 2
        state.notes.play = call
        state.notes.passQuality = 0.92
        let attackTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
        state.pending = PendingContact(kind: .attack, team: .away, athlete: hitter, tick: attackTick,
                                       quality: 0.92, power: 0, slack: 1.0)
        if var coach = status.cast.coach {
            coach.facing = attackPoint.xz - coach.pos
            coach.action = .set
            coach.actionTime = state.time
            status.cast.coach = coach
        }
    }

    // MARK: - Event Observation & Coaching

    private mutating func observe(_ events: [GameEvent]) {
        for e in events {
            switch e {
            case .window(let cid, .block, let owner, _) where id.station == .blocking && owner == human:
                repContact = cid
            case .judged(let cid, let grade) where cid == repContact:
                repJudged = true
                repGrade = grade
                // Release human ownership for the remainder of this rep's follow-through so
                // no stray dig/set/attack windows interrupt the post-rep rhythm.
                state.humans = []
                if state.pending?.owner == human {
                    state.pending?.owner = nil
                }
                if state.notes.afterBlock?.owner == human {
                    state.notes.afterBlock?.owner = nil
                }
                // Smoothly resume full speed without wiping `slow.past`!
                if state.bigPlays.newest == nil {
                    state.slow.stop(atTick: state.tick)
                }
                switch id.station {
                case .passing:
                    evaluateRep()
                    resetAtStep = state.step + 55
                case .setting, .serving, .hitting, .blocking:
                    break
                }
            case .erred(.serve, _, _) where id.station == .serving:
                repError = true
            case .erred(.set, _, _) where id.station == .setting:
                repError = true
            case .erred(.attack, _, _) where id.station == .hitting:
                repError = true
            case .point(.home, .kill) where id.station == .hitting:
                repKill = true
            case .touched(.block, let who, _) where id.station == .blocking && who.team == .home:
                repBlockTouch = true
            case .erred(.attack, _, .blockedStuff) where id.station == .blocking:
                repBlockTouch = true
            case .point where repJudged && !repEvaluated:
                evaluateRep()
                resetAtStep = state.step + 50
            default:
                break
            }
        }

        // Complete evaluation once all events from the touch step have been inspected.
        if repJudged && !repEvaluated {
            switch id.station {
            case .serving:
                evaluateRep()
                resetAtStep = state.step + 70
            case .setting:
                evaluateRep()
                resetAtStep = state.step + 72
            case .hitting where id.tier != .pro || repError:
                evaluateRep()
                resetAtStep = state.step + 68
            case .hitting where id.tier == .pro:
                // Wait until the ball either scores a kill, gets dug, or lands.
                if repKill || events.contains(where: {
                    if case .touched(.dig, _, _) = $0 { return true }
                    if case .point = $0 { return true }
                    return false
                }) {
                    evaluateRep()
                    resetAtStep = state.step + 60
                }
            case .blocking where id.tier != .pro:
                evaluateRep()
                resetAtStep = state.step + 65
            case .blocking where id.tier == .pro:
                if repBlockTouch || events.contains(where: {
                    if case .touched(.dig, _, _) = $0 { return true }
                    if case .point = $0 { return true }
                    return false
                }) {
                    evaluateRep()
                    resetAtStep = state.step + 60
                }
            default:
                break
            }
        }
    }

    private mutating func evaluateRep() {
        guard !repEvaluated, let grade = repGrade else { return }
        repEvaluated = true
        status.repsAttempted += 1

        let goodOrBetter = grade == .perfect || grade == .good
        let isPerfect = grade == .perfect
        var success = false
        var praiseHeadline = isPerfect ? "PERFECT!" : "NICE!"
        var detail = ""

        switch (id.station, id.tier) {
        // MARK: Passing
        case (.passing, .basic):
            success = goodOrBetter
            praiseHeadline = isPerfect ? "DIME!" : "CLEAN PASS!"
            detail = success ? "Right into the setter target!" : timingHint(grade)
        case (.passing, .club):
            success = goodOrBetter
            praiseHeadline = isPerfect ? "BUTTER DIME!" : "SOLID RECEIVE!"
            detail = success ? (isPerfect ? "Perfect platform!" : "Nice pass — aim for PERFECT on the next one!") : timingHint(grade)
        case (.passing, .pro):
            success = isPerfect
            praiseHeadline = "LIBERO DIME!"
            detail = success ? "Locked in at full speed!" : (grade == .good ? "So close — nail the GREEN ring for PERFECT!" : timingHint(grade))

        // MARK: Serving
        case (.serving, .basic):
            success = !repError && (goodOrBetter || grade == .early || grade == .late)
            praiseHeadline = isPerfect ? "LASER SERVE!" : "CLEAN SERVE!"
            detail = success ? "Right over the tape!" : (repError ? "Caught the net or out — release right on GREEN!" : timingHint(grade))
        case (.serving, .club):
            if !repError && goodOrBetter {
                let shot = repShot ?? .power
                let subKey = shot == .curveLeft || shot == .curveRight ? "curve" : (shot == .float || shot == .tip ? "float" : "topspin")
                let isNew = status.checkedSubs.insert(subKey).inserted
                success = true
                praiseHeadline = isNew ? "NEW SERVE UNLOCKED!" : "NASTY SPIN!"
                detail = isNew ? "\(serveShotLabel(shot)) checked off!" : missingServeHint()
            } else {
                detail = repError ? "Release closer to GREEN to keep it in!" : timingHint(grade)
            }
        case (.serving, .pro):
            if !repError && goodOrBetter, let target = status.targetSpot {
                let hit = repAim.map { ($0 - target).length <= 2.1 } ?? false
                if hit {
                    success = true
                    praiseHeadline = isPerfect ? "BULLSEYE!" : "TARGET HIT!"
                    detail = "Painted the exact zone!"
                } else {
                    detail = "Good strike, wrong zone — hold LEFT thumb toward the GOLD box!"
                }
            } else {
                detail = repError ? "Keep it in bounds — release on GREEN!" : timingHint(grade)
            }

        // MARK: Setting
        case (.setting, .basic):
            success = !repError && goodOrBetter
            praiseHeadline = isPerfect ? "SILKY HANDS!" : "NICE SET!"
            detail = success ? "Right in your hitter's wheelhouse!" : timingHint(grade)
        case (.setting, .club):
            if !repError && goodOrBetter, case .setTo(_, let hitter)? = repAction {
                seenSetHitters.insert(hitter)
                if seenSetHitters.count >= 1 { status.checkedSubs.insert("hitter1") }
                if seenSetHitters.count >= 2 { status.checkedSubs.insert("hitter2") }
                success = true
                praiseHeadline = isPerfect ? "BUTTER SET!" : "AIMED SET!"
                detail = seenSetHitters.count >= 2 ? "Spreading the offense like a pro!" : "Great! Now hold LEFT thumb toward your OTHER hitter!"
            } else if !repError && goodOrBetter {
                detail = "Good timing — hold LEFT thumb toward a hitter while tapping RIGHT!"
            } else {
                detail = timingHint(grade)
            }
        case (.setting, .pro):
            if !repError && goodOrBetter {
                if case .dump? = repAction {
                    dumpsCount += 1
                    if dumpsCount >= 2 { status.checkedSubs.insert("dumps") }
                    success = true
                    praiseHeadline = "SNEAKY DUMP!"
                    detail = dumpsCount >= 2 ? "Dumps mastered!" : "Nice dump! Get one more (\(dumpsCount)/2)."
                } else if case .setTo? = repAction {
                    aimedSetsCount += 1
                    if aimedSetsCount >= 4 { status.checkedSubs.insert("sets") }
                    success = true
                    praiseHeadline = isPerfect ? "DIME SET!" : "SHARP SET!"
                    detail = aimedSetsCount >= 4 ? "Sets done — hold RIGHT ↓ on green to DUMP!" : "Nice aimed set (\(aimedSetsCount)/4)!"
                } else {
                    detail = "Hold LEFT to aim a set, or hold RIGHT ↓ to dump!"
                }
            } else {
                detail = timingHint(grade)
            }

        // MARK: Hitting
        case (.hitting, .basic):
            success = !repError && goodOrBetter
            praiseHeadline = isPerfect ? "THUNDER SPIKE!" : "CRUSHED IT!"
            detail = success ? "Pure power!" : (repError ? "Clipped the tape — hit right on GREEN!" : timingHint(grade))
        case (.hitting, .club):
            if !repError && goodOrBetter {
                let shot = repShot ?? .power
                let subKey = attackSubKey(shot)
                let isNew = status.checkedSubs.insert(subKey).inserted
                success = true
                praiseHeadline = isNew ? "SHOT ADDED!" : "GREAT CRAFT!"
                detail = isNew ? "\(attackShotLabel(shot)) checked off!" : missingAttackHint()
            } else {
                detail = repError ? "Release closer to GREEN to clear the net!" : timingHint(grade)
            }
        case (.hitting, .pro):
            if repKill {
                success = true
                praiseHeadline = isPerfect ? "MONSTER KILL!" : "POINT SCORED!"
                detail = "Buried it past the block!"
            } else if !repError && goodOrBetter {
                detail = "Dug up! Hold LEFT thumb away from the defender or mix a tip!"
            } else {
                detail = repError ? "Blocked or out — aim around hands on GREEN!" : timingHint(grade)
            }

        // MARK: Blocking
        case (.blocking, .basic):
            success = goodOrBetter
            praiseHeadline = isPerfect ? "PEAK JUMP!" : "GOOD TIMING!"
            detail = success ? "Hands right at the apex!" : timingHint(grade)
        case (.blocking, .club):
            if goodOrBetter && repReadMade {
                success = true
                praiseHeadline = isPerfect ? "LOCKED ON!" : "GREAT READ!"
                detail = "Shifted right in front of the hitter!"
            } else if goodOrBetter {
                detail = "Good jump — hold LEFT thumb toward their hitter as Coach sets!"
            } else {
                detail = timingHint(grade)
            }
        case (.blocking, .pro):
            if goodOrBetter && repBlockTouch {
                success = true
                praiseHeadline = isPerfect ? "ROOFED!" : "BIG TOUCH!"
                detail = "Shut down their offense at the tape!"
            } else if goodOrBetter {
                detail = "Close! Hold LEFT thumb to read their hitter and close the seam!"
            } else {
                detail = timingHint(grade)
            }
        }

        if success {
            status.repsCompleted += 1
            if isPerfect { status.perfects += 1 }
            status.streak += 1
            status.bestStreak = max(status.bestStreak, status.streak)
            if status.streak >= 3 && !status.goalMet {
                praiseHeadline = "\(status.streak) IN A ROW!"
            }
            pushFeedback(headline: praiseHeadline, detail: detail, tone: isPerfect ? .perfect : .cheer)
            if status.goalMet && !status.hasMastered {
                status.hasMastered = true
                status.isComplete = true
            }
        } else {
            status.streak = 0
            pushFeedback(headline: missHeadline(grade), detail: detail, tone: .tip)
        }
    }

    private var expectedWindowKind: TouchKind {
        switch id.station {
        case .passing: .receive
        case .serving: .serve
        case .setting: .set
        case .hitting: .attack
        case .blocking: .block
        }
    }

    /// Suppresses stray off-station windows and empty-court ACE/KILL banners during isolated drills.
    private func filterDrillEvents(_ events: [GameEvent]) -> [GameEvent] {
        let target = expectedWindowKind
        return events.filter { e in
            switch e {
            case .window(_, let kind, let owner, _) where owner == human && kind != target:
                return false
            case .point(.home, .ace) where id.station == .serving:
                return false
            case .point(.home, .kill) where id.station == .setting || (id.station == .hitting && id.tier != .pro):
                return false
            case .point(.away, .kill) where id.station == .blocking:
                return false
            case .outOfReach:
                return false
            default:
                return true
            }
        }
    }

    private mutating func pushFeedback(headline: String, detail: String, tone: CoachFeedback.Tone) {
        feedbackSerial += 1
        status.feedback = CoachFeedback(id: feedbackSerial, headline: headline, detail: detail, tone: tone)
    }

    private func missHeadline(_ grade: Grade) -> String {
        switch grade {
        case .early, .wayEarly: "A HAIR EARLY"
        case .late, .wayLate: "A HAIR LATE"
        case .miss: "MISSED THE RING"
        default: "ALMOST!"
        }
    }

    private func timingHint(_ grade: Grade) -> String {
        switch grade {
        case .early, .wayEarly: "Wait a beat until the ring snaps GREEN!"
        case .late, .wayLate: "Go slightly sooner as the ring closes in!"
        case .miss: "Watch the closing ring and act right on GREEN!"
        default: "Nice rhythm — keep going!"
        }
    }

    private func serveShotLabel(_ shot: Shot) -> String {
        switch shot {
        case .power: "Topspin"
        case .curveLeft: "Curve Left"
        case .curveRight: "Curve Right"
        case .float, .tip: "Float"
        default: "Serve"
        }
    }

    private func missingServeHint() -> String {
        if !status.checkedSubs.contains("topspin") { return "Try ↑ TOPSPIN on right thumb next!" }
        if !status.checkedSubs.contains("curve") { return "Try ← or → CURVE on right thumb next!" }
        if !status.checkedSubs.contains("float") { return "Try ↓ FLOAT on right thumb next!" }
        return "All 3 serve types nailed!"
    }

    private func attackSubKey(_ shot: Shot) -> String {
        switch shot {
        case .powerTip: "powerTip"
        case .tip: "tip"
        case .downBall: "downBall"
        default: "spike"
        }
    }

    private func attackShotLabel(_ shot: Shot) -> String {
        switch shot {
        case .powerTip: "Power Tip"
        case .tip: "Soft Tip"
        case .downBall: "Down Ball"
        default: "Full Spike"
        }
    }

    private func missingAttackHint() -> String {
        if !status.checkedSubs.contains("spike") { return "Try a neutral SPIKE next!" }
        if !status.checkedSubs.contains("powerTip") { return "Try ↑ POWER TIP on right thumb!" }
        if !status.checkedSubs.contains("tip") { return "Try ↓ SOFT TIP on right thumb!" }
        if !status.checkedSubs.contains("downBall") { return "Try ←/→ DOWN BALL on right thumb!" }
        return "Full offensive arsenal unlocked!"
    }
}
