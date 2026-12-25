import SpikeCore

/// The story mode, "The Road to the Jam": eight chapters that teach the game one idea at a time.
/// The first three are Arcade (one tap), and beating the third unlocks Classic (two thumbs), which the
/// rest teach and then test. Each chapter hangs a banner in the gym.
struct Mission: Identifiable, Equatable, Sendable {
    enum ID: String, CaseIterable, Codable, Sendable {
        case walkOn, heatCheck, nightGame, theServe, theAim, theArsenal, firstStart, theJam

        /// 1...8.
        var number: Int { Self.allCases.firstIndex(of: self)! + 1 }
        var next: ID? { Self.allCases.dropFirst(number).first }
        var previous: ID? { number > 1 ? Self.allCases[number - 2] : nil }
    }

    enum Play: Equatable, Sendable {
        case arcade(points: Int, Difficulty, Tempo)
        case classic(points: Int, Difficulty, Tempo)
        case drill(DrillID)
    }

    /// Something to check off. A chapter is done when its `required` goals are; the rest are bragging
    /// rights, and stay open to come back for.
    struct Goal: Identifiable, Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case finish, win, cleanTouches, perfects, combo, points, kills, aimedSets, trickServes, drill
        }

        var id: String
        var text: String
        var kind: Kind
        var count = 1
        var required = false
    }

    var id: ID
    var title: String
    /// Where and when, as the opening shot's caption says it.
    var place: String
    /// One line in the clubhouse.
    var pitch: String
    /// What you get good at.
    var skill: String
    var play: Play
    var goals: [Goal]
    /// Sloane's team, Mint Condition, is across the net.
    var rival = false

    var isClassic: Bool { if case .arcade = play { false } else { true } }
    var isDrill: Bool { if case .drill = play { true } else { false } }

    static let all: [Mission] = ID.allCases.map(Mission.init)

    init(_ id: ID) {
        self.id = id
        switch id {
        case .walkOn:
            title = "WALK-ON"
            place = "TUESDAY PRACTICE"
            pitch = "One thumb. One job. Tap on green."
            skill = "TIMING"
            play = .arcade(points: 3, .easy, .fast)
            goals = [Goal(id: "play", text: "Finish the scrimmage", kind: .finish, required: true),
                     Goal(id: "clean", text: "Make 3 clean touches", kind: .cleanTouches, count: 3),
                     Goal(id: "point", text: "Win a rally", kind: .points)]
        case .heatCheck:
            title = "HEAT CHECK"
            place = "FRIDAY NIGHT · HOME GYM"
            pitch = "Anyone can hit one. Hit four in a row."
            skill = "RHYTHM"
            play = .arcade(points: 5, .easy, .fast)
            goals = [Goal(id: "win", text: "Win the match", kind: .win, required: true),
                     Goal(id: "combo", text: "Chain a ×4 combo", kind: .combo, count: 4),
                     Goal(id: "perfect", text: "Hit 3 PERFECTS", kind: .perfects, count: 3)]
        case .nightGame:
            title = "NIGHT GAME"
            place = "MINT CONDITION · UNDEFEATED"
            pitch = "Beat Sloane's team. Earn your second thumb."
            skill = "NERVE"
            play = .arcade(points: 5, .medium, .fast)
            rival = true
            goals = [Goal(id: "win", text: "Beat Mint Condition", kind: .win, required: true),
                     Goal(id: "kill", text: "Put away 2 kills", kind: .kills, count: 2),
                     Goal(id: "combo", text: "Chain a ×6 combo", kind: .combo, count: 6)]
        case .theServe:
            title = "THE SERVE"
            place = "6:02 AM · EMPTY GYM"
            pitch = "Right thumb. Hold to toss, let go on green."
            skill = "RELEASE"
            play = .drill(DrillID(.serving, .basic))
            goals = [Goal(id: "drill", text: "Land 5 clean serves", kind: .drill, required: true)]
        case .theAim:
            title = "THE AIM"
            place = "6:40 AM · STILL EMPTY"
            pitch = "Left thumb. Point the ball where you want it."
            skill = "VISION"
            play = .drill(DrillID(.setting, .club))
            goals = [Goal(id: "drill", text: "Set both hitters on purpose", kind: .drill, required: true)]
        case .theArsenal:
            title = "THE ARSENAL"
            place = "7:15 AM · SUN'S UP"
            pitch = "One windup. Four ways to end the point."
            skill = "SHOT-MAKING"
            play = .drill(DrillID(.hitting, .club))
            goals = [Goal(id: "drill", text: "Score with 3 different shots", kind: .drill, required: true)]
        case .firstStart:
            title = "FIRST START"
            place = "SEMIFINAL · FULL RULES"
            pitch = "A real Classic match. Everything you've learned."
            skill = "CONTROL"
            play = .classic(points: 7, .easy, .fast)
            goals = [Goal(id: "win", text: "Win the semifinal", kind: .win, required: true),
                     Goal(id: "set", text: "Aim 2 sets with your left thumb", kind: .aimedSets, count: 2),
                     Goal(id: "serve", text: "Serve a curve or a float", kind: .trickServes)]
        case .theJam:
            title = "THE JAM"
            place = "THE CHAMPIONSHIP"
            pitch = "Sloane. The lights. Ten points."
            skill = "EVERYTHING"
            play = .classic(points: 10, .medium, .fast)
            rival = true
            goals = [Goal(id: "win", text: "Win the Jam", kind: .win, required: true),
                     Goal(id: "kill", text: "Put away 4 kills", kind: .kills, count: 4),
                     Goal(id: "perfect", text: "Hit 6 PERFECTS", kind: .perfects, count: 6)]
        }
    }

    /// The match to play. Every loss takes some of the sting out of the next try.
    func mode(hero: Hero, losses: Int, bigPlays: BigPlayMode, seed: UInt64) -> MatchMode {
        var choices = StartChoices()
        choices.gameType = hero.gameType
        choices.bigPlays = bigPlays
        func settings(_ points: Int, _ level: Difficulty, _ tempo: Tempo) -> MatchSettings {
            choices.difficulty = losses > 0 ? .easy : level
            choices.tempo = losses > 0 ? .fast : tempo
            var s = choices.matchSettings(seed: seed)
            s.pointsToWin = points
            s.winBy = 1
            return s
        }
        switch play {
        case .arcade(let points, let level, let tempo):
            var s = settings(points, level, tempo)
            s.comboFire = Tuning.comboFire
            return .arcade(s)
        case .classic(let points, let level, let tempo): return .solo(settings(points, level, tempo))
        case .drill(let id): return .drill(id, hero.gameType)
        }
    }
}
