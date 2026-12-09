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
        case .passing: "Read incoming serves and nail the green timing ring."
        case .serving: "Toss, aim corners, and master topspin, curve, and float."
        case .setting: "Feed every hitter on the court and mix in setter dumps."
        case .hitting: "Crush open-net spikes, tips, power tips, and down balls."
        case .blocking: "Read their setter and shut down attacks at the net."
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
        // MARK: Passing
        case (.passing, .basic):
            DrillSpec(id: id, name: "First Touch",
                      goalLine: "5 GOOD-or-better passes",
                      coachCue: "Tap anywhere right as the ring hits GREEN!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .fast, difficulty: .easy)
        case (.passing, .club):
            DrillSpec(id: id, name: "Serve Receive",
                      goalLine: "6 passes (at least 3 PERFECT)",
                      coachCue: "Faster serves incoming — lock onto the green ring!",
                      goalCount: 6, minPerfects: 3, subGoals: [],
                      tempo: .faster, difficulty: .medium)
        case (.passing, .pro):
            DrillSpec(id: id, name: "Libero Lock-In",
                      goalLine: "5 PERFECT passes",
                      coachCue: "Full speed! Drop 5 PERFECT dimes to your setter.",
                      goalCount: 5, minPerfects: 5, subGoals: [],
                      tempo: .stupidFast, difficulty: .hard)

        // MARK: Serving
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
                      coachCue: "Aim LEFT thumb into the GOLD target zone and fire!",
                      goalCount: 5, minPerfects: 2, subGoals: [],
                      tempo: .faster, difficulty: .hard)

        // MARK: Setting
        case (.setting, .basic):
            DrillSpec(id: id, name: "Quick Hands",
                      goalLine: "5 GOOD-or-better sets",
                      coachCue: "Tap anywhere on GREEN to feed your hitters!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .fast, difficulty: .easy)
        case (.setting, .club):
            DrillSpec(id: id, name: "Run the Offense",
                      goalLine: "5 aimed sets to at least 2 hitters",
                      coachCue: "Push LEFT thumb toward a hitter, tap RIGHT on GREEN!",
                      goalCount: 5, minPerfects: 0,
                      subGoals: [
                          DrillSubGoal(id: "hitter1", label: "1ST HITTER"),
                          DrillSubGoal(id: "hitter2", label: "2ND HITTER"),
                      ],
                      tempo: .faster, difficulty: .medium)
        case (.setting, .pro):
            DrillSpec(id: id, name: "Setter IQ & Dump",
                      goalLine: "4 aimed sets + 2 sneaky Setter Dumps",
                      coachCue: "Aim LEFT for sets — or hold RIGHT ↓ on GREEN to DUMP!",
                      goalCount: 6, minPerfects: 0,
                      subGoals: [
                          DrillSubGoal(id: "sets", label: "4 AIMED SETS"),
                          DrillSubGoal(id: "dumps", label: "2 DUMPS"),
                      ],
                      tempo: .faster, difficulty: .hard)

        // MARK: Hitting
        case (.hitting, .basic):
            DrillSpec(id: id, name: "Rip the Spike",
                      goalLine: "5 clean open-net spikes",
                      coachCue: "Open net! Tap anywhere (or hold R & release) on GREEN!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .fast, difficulty: .easy)
        case (.hitting, .club):
            DrillSpec(id: id, name: "Place & Craft",
                      goalLine: "6 hits using at least 3 shot types",
                      coachCue: "Hold RIGHT: neutral Spike, ↑ Power Tip, ↓ Tip, ←/→ Down Ball!",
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
                      coachCue: "Aim LEFT thumb for the open court and crush 5 kills!",
                      goalCount: 5, minPerfects: 2, subGoals: [],
                      tempo: .faster, difficulty: .hard)

        // MARK: Blocking
        case (.blocking, .basic):
            DrillSpec(id: id, name: "Time the Roof",
                      goalLine: "5 GOOD-or-better block jumps",
                      coachCue: "Watch their set — tap RIGHT on GREEN to jump at peak!",
                      goalCount: 5, minPerfects: 0, subGoals: [],
                      tempo: .fast, difficulty: .easy)
        case (.blocking, .club):
            DrillSpec(id: id, name: "Read the Hitter",
                      goalLine: "5 reads + timed block jumps",
                      coachCue: "Push LEFT thumb toward their hitter while they set, then jump!",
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
/// physics engine — giving players clean, repeatable reps without full-match chaos.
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
    /// SpikeCore and handling clean rep resets & coaching feedback.
    public mutating func step(inputs: [PlayerInput]) -> [GameEvent] {
        // Track what the human sent for the current rep so coaching can praise/guide accurately.
        for input in inputs where input.human == human {
            switch input.action {
            case .read:
                repReadMade = true
            case .release(let c, let aim, let shot) where c == repContact:
                repShot = shot
                repAim = aim
                repAction = input.action
            case .setTo(let c, _) where c == repContact,
                 .dump(let c, _) where c == repContact,
                 .tap(let c) where c == repContact,
                 .block(let c) where c == repContact:
                repAction = input.action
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
            observe(events)
            return events
        }

        // Wait out the brief inter-rep pause before launching the next ball.
        if let resetStep = resetAtStep {
            if state.step >= resetStep {
                resetAtStep = nil
                startNextRep(initial: false)
                let events = SpikeCore.step(&state, inputs: [])
                if id.station != .blocking { repContact = state.pending?.id }
                observe(events)
                return events
            }
        }

        let rawEvents = SpikeCore.step(&state, inputs: inputs)
        observe(rawEvents)
        let events = filterDrillEvents(rawEvents)

        // Keep away blockers off the net in Basic Hitting so it's a true open-net hitting line.
        if id == DrillID(.hitting, .basic) {
            keepAwayBackOffNet()
        }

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

        state.phase = .rally
        state.ball = nil
        state.pending = nil
        state.inputBuffer = []
        state.slow = SlowTime()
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

    private mutating func setupPassingRep() {
        snapFormation(serving: .away)

        // Pick one of home's primary passers (libero or back-row outside) so the player gets
        // authentic serve-receive reps across lanes.
        let lineup = state.lineups[TeamSide.home.rawValue]
        let passers = [Zone.z5, .z6, .z1].map { lineup.occupant($0, isServing: false) }
        let passer = passers[(status.repNumber - 1) % passers.count]
        assignHuman(passer)

        let server = state.lineups[TeamSide.away.rawValue].server()
        let from = (state.motion[server]?.pos ?? LocalFrame.toWorld(Formations.serverSpot, team: .away))
            .atHeight(Tuning.serveContactHeight(state.settings.gameType))
        let target = state.motion[passer]?.pos ?? LocalFrame.toWorld(LocalSpot(d: 6.2, l: 0), team: .home)

        let baseDur: Double = switch id.tier {
        case .basic: 1.18
        case .club: 0.96
        case .pro: 0.78
        }
        let duration = baseDur * state.settings.gameType.paceScale
        let clearance = state.settings.gameType.netHeight + Tuning.netClearanceMargin
        var curve = Vec3(x: 0, y: 0, z: 0)
        var wobble: Float = 0
        if id.tier == .pro {
            if status.repNumber % 2 == 0 {
                wobble = Tuning.floatServeWobble * (drillRng.chance(0.5) ? 1 : -1)
            } else {
                curve = Vec3(x: 0, y: Tuning.topspinServeCurve, z: 0)
            }
        }
        let flight = Flight.makeClearing(from: from, to: target.atHeight(Tuning.passContactHeight),
                                         duration: duration, startTime: state.time,
                                         netClearance: clearance, curve: curve, wobble: wobble)
        state.ball = flight
        let contactTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
        let power: Float = id.tier == .basic ? 0.35 : id.tier == .club ? 0.62 : 0.85
        state.pending = PendingContact(kind: .receive, team: .home, athlete: passer, tick: contactTick,
                                       quality: 0.85, power: power, slack: 1.0)
    }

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
    }

    private mutating func setupSettingRep() {
        snapFormation(serving: .away)
        let lineup = state.lineups[TeamSide.home.rawValue]
        let setter = lineup.settingSetter(isServing: false)
        assignHuman(setter)

        let setterSpot = Court.setterTarget(team: .home).xz
        if var m = state.motion[setter] {
            m.pos = setterSpot
            m.goal = setterSpot
            state.motion[setter] = m
        }

        // Launch a clean pass from back court straight to the setter's hands.
        let passer = lineup.occupant(.z5, isServing: false)
        let from = (state.motion[passer]?.pos ?? LocalFrame.toWorld(LocalSpot(d: 6.4, l: -2.5), team: .home))
            .atHeight(Tuning.passContactHeight)
        let setHeight = state.rosters[TeamSide.home.rawValue][setter].heightM + 0.5
        let duration: Double = id.tier == .basic ? 1.05 : 0.88
        let flight = Flight.make(from: from, to: setterSpot.atHeight(setHeight),
                                 duration: duration, startTime: state.time)
        state.ball = flight
        state.touchesThisSide = 1
        state.notes.passQuality = 0.92
        let contactTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
        state.pending = PendingContact(kind: .set, team: .home, athlete: setter, tick: contactTick,
                                       quality: 0.92, power: 0, slack: 1.0)
    }

    private mutating func setupHittingRep() {
        snapFormation(serving: .away)

        let homeLineup = state.lineups[TeamSide.home.rawValue]
        let setter = homeLineup.settingSetter(isServing: false)
        // Alternate outside (z4) and right-side (z2) in Club/Pro for authentic hitting lines.
        let hitterZone: Zone = (id.tier == .basic || status.repNumber % 2 == 1) ? .z4 : .z2
        let hitter = homeLineup.occupant(hitterZone, isServing: false)
        let call: PlayCall = hitterZone == .z4 ? .four : .five
        assignHuman(hitter)

        let setterPos = Court.setterTarget(team: .home).xz
        if var sm = state.motion[setter] {
            sm.pos = setterPos
            sm.goal = setterPos
            state.motion[setter] = sm
        }

        let lane = PlayBook.spec(call).lane
        let attackPoint = BaseSpots.defaultSetPoint(lane, team: .home)
        let approach = LocalFrame.toWorld(BaseSpots.approachStart(lane), team: .home)
        if var hm = state.motion[hitter] {
            hm.pos = approach
            hm.goal = LocalFrame.toWorld(BaseSpots.takeoff(lane, setPoint: attackPoint, team: .home), team: .home)
            hm.jump = nil
            state.motion[hitter] = hm
        }

        if id.tier == .basic {
            keepAwayBackOffNet()
        } else if id.tier == .club {
            // Pull one away blocker back so Club has a single blocker.
            let awayLineup = state.lineups[TeamSide.away.rawValue]
            let middle = awayLineup.occupant(.z3, isServing: true)
            if var mm = state.motion[middle] {
                let back = LocalFrame.toWorld(LocalSpot(d: 5.5, l: 0), team: .away)
                mm.pos = back
                mm.goal = back
                state.motion[middle] = mm
            }
        }

        let setHeight = state.rosters[TeamSide.home.rawValue][setter].heightM + 0.5
        let baseDur: Double = id.tier == .basic ? 1.15 : 0.96
        let flight = Flight.make(from: setterPos.atHeight(setHeight), to: attackPoint,
                                 duration: baseDur * state.settings.gameType.paceScale, startTime: state.time)
        state.ball = flight
        state.touchesThisSide = 2
        state.notes.play = call
        state.notes.passQuality = 0.92
        let contactTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
        state.pending = PendingContact(kind: .attack, team: .home, athlete: hitter, tick: contactTick,
                                       quality: 0.92, power: 0, slack: 1.0)
    }

    private mutating func setupBlockingRep() {
        snapFormation(serving: .home)

        // Put the human on home's middle blocker (z3) so they read the setter and close the block.
        let homeLineup = state.lineups[TeamSide.home.rawValue]
        let blocker = homeLineup.occupant(.z3, isServing: true)
        assignHuman(blocker)

        let awayLineup = state.lineups[TeamSide.away.rawValue]
        let awaySetter = awayLineup.settingSetter(isServing: false)
        let setterSpot = Court.setterTarget(team: .away).xz
        if var sm = state.motion[awaySetter] {
            sm.pos = setterSpot
            sm.goal = setterSpot
            state.motion[awaySetter] = sm
        }

        // Launch a crisp pass on away's side straight to away's setter. During this flight the
        // human can read away's hitters with the left thumb; then away sets and opens a real
        // BlockWindow owned by `human`!
        let awayPasser = awayLineup.occupant(.z5, isServing: false)
        let from = (state.motion[awayPasser]?.pos ?? LocalFrame.toWorld(LocalSpot(d: 6.2, l: -2.5), team: .away))
            .atHeight(Tuning.passContactHeight)
        let setHeight = state.rosters[TeamSide.away.rawValue][awaySetter].heightM + 0.5
        let passDur: Double = id.tier == .basic ? 0.95 : 0.78
        let flight = Flight.make(from: from, to: setterSpot.atHeight(setHeight),
                                 duration: passDur, startTime: state.time)
        state.ball = flight
        state.touchesThisSide = 1
        state.notes.passQuality = 0.9
        let contactTick = state.tick + max(1, Int((flight.duration / Tuning.dt).rounded(.up)))
        state.pending = PendingContact(kind: .set, team: .away, athlete: awaySetter, tick: contactTick,
                                       quality: 0.9, power: 0, slack: 1.0)
    }

    private mutating func keepAwayBackOffNet() {
        let awayLineup = state.lineups[TeamSide.away.rawValue]
        for z in [Zone.z4, .z3, .z2] {
            let player = awayLineup.occupant(z, isServing: true)
            if var m = state.motion[player] {
                let local = LocalFrame.toLocal(m.pos, team: .away)
                if local.d < 4.5 {
                    let pushed = LocalFrame.toWorld(LocalSpot(d: 5.2, l: local.l), team: .away)
                    m.pos = pushed
                    m.goal = pushed
                    m.jump = nil
                    state.motion[player] = m
                }
            }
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
                // no stray dig/set/attack windows or slow-mo interrupt the post-rep rhythm.
                state.humans = []
                if state.pending?.owner == human {
                    state.pending?.owner = nil
                }
                if state.notes.afterBlock?.owner == human {
                    state.notes.afterBlock?.owner = nil
                }
                if state.bigPlays.newest == nil {
                    state.slow = SlowTime()
                }
                // Passing, serving (if error), setting, and Basic/Club hitting can evaluate quickly.
                switch id.station {
                case .passing:
                    evaluateRep()
                    resetAtStep = state.step + 55
                case .setting:
                    // Give a tick for erred(.set) to appear in this same step's events; evaluate after loop.
                    break
                case .serving:
                    break
                case .hitting:
                    break
                case .blocking:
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
            detail = success ? "Right to your setter's hands." : timingHint(grade)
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
                    detail = "Good strike, wrong zone — push LEFT thumb toward the GOLD box!"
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
                detail = seenSetHitters.count >= 2 ? "Spreading the offense like a pro!" : "Great! Now push LEFT thumb to a DIFFERENT hitter!"
            } else if !repError && goodOrBetter {
                detail = "Good timing — push LEFT thumb toward a hitter before tapping!"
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
                    detail = "Push LEFT to aim a set, or hold RIGHT ↓ to dump!"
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
                detail = "Dug up! Aim LEFT thumb away from defenders or mix a tip!"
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
                detail = "Good jump — push LEFT thumb toward their hitter while they set!"
            } else {
                detail = timingHint(grade)
            }
        case (.blocking, .pro):
            if goodOrBetter && repBlockTouch {
                success = true
                praiseHeadline = isPerfect ? "ROOFED!" : "BIG TOUCH!"
                detail = "Shut down their offense at the tape!"
            } else if goodOrBetter {
                detail = "Close! Push LEFT thumb to read their hitter and close the seam!"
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

    /// Suppresses any stray off-station `.window` or `.judged` events emitted during follow-through.
    private func filterDrillEvents(_ events: [GameEvent]) -> [GameEvent] {
        let target = expectedWindowKind
        return events.filter { e in
            switch e {
            case .window(_, let kind, let owner, _) where owner == human && kind != target:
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
