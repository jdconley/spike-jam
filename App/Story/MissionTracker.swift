import Observation
import SpikeCore

/// Watches a story match and checks its goals off as they happen. It also has your teammates say
/// something useful between rallies.
@MainActor
@Observable
final class MissionTracker {
    struct Callout: Equatable {
        var speaker: Speaker
        var text: String
        var serial: Int
        /// The real match time it goes away.
        var until: Double
    }

    let mission: Mission
    @ObservationIgnored private let progress: SeasonProgress

    private(set) var counts: [String: Int] = [:]
    /// The goal just checked off, for its stamp, until this match time.
    private(set) var stamped: (goal: Mission.Goal, serial: Int, until: Double)?
    private(set) var callout: Callout?
    /// Between rallies, when there's time to read the list.
    private(set) var isResting = true
    private(set) var outcome: Outcome

    @ObservationIgnored private var combo = ArcadeCombo()
    @ObservationIgnored private var attackIsMine = false
    @ObservationIgnored private var lastGrades: [Grade] = []
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var opened = false
    @ObservationIgnored private var saidPerfect = false
    @ObservationIgnored private var points = 0
    /// Your team caught fire this rally, or its fire went out.
    @ObservationIgnored private var fire: Bool?

    init(mission: Mission, progress: SeasonProgress) {
        self.mission = mission
        self.progress = progress
        outcome = Outcome(mission: mission.id, won: false)
    }

    func isChecked(_ goal: Mission.Goal) -> Bool { progress.isChecked(mission.id, goal.id) }

    /// "2/3" for a goal with more than one to do.
    func tally(_ goal: Mission.Goal) -> String? {
        guard goal.count > 1, !isChecked(goal) else { return nil }
        return "\(min(counts[goal.id] ?? 0, goal.count))/\(goal.count)"
    }

    /// An action your thumbs sent, for a serve if `serving`.
    func sent(_ action: InputAction, serving: Bool) {
        switch action {
        case .setTo: add(.aimedSets)
        case .release(_, _, let shot) where serving && shot != .power: add(.trickServes)
        default: break
        }
    }

    @ObservationIgnored private var now = 0.0

    /// A frame's events. `kind` says which of your touches a contact was.
    func observe(_ events: [GameEvent], in s: GameState, kind: (ContactID) -> TouchKind?, owns: (AthleteID) -> Bool) {
        now = s.realTime
        if !opened {
            opened = true
            say(MissionLines.opening(mission.id), for: 6)
        }
        for e in events {
            switch e {
            case .served:
                lastGrades = []
                fire = nil
                attackIsMine = false
            case .judged(let id, let grade):
                guard let kind = kind(id) else { continue }
                judged(grade, kind)
            case .fire(let id, let on) where id.team == .home && s.settings.comboFire != nil:
                fire = on
            case .touched(.attack, let id, _):
                attackIsMine = owns(id)
            case .point(let winner, let reason):
                points += 1
                if winner == .home {
                    add(.points)
                    if reason == .kill, attackIsMine { add(.kills) }
                }
                if let line = MissionLines.afterRally(won: winner == .home, reason: reason, grades: lastGrades, fire: fire,
                                                      classic: mission.isClassic, rally: points) {
                    say(line, for: 4)
                }
            default:
                break
            }
        }
        outcome.home = s.score.points(.home)
        outcome.away = s.score.points(.away)
        set(\.isResting, s.phase != .rally)
        if let c = callout, s.realTime > c.until { callout = nil }
        // Nothing to read while the ball's in the air.
        if callout != nil, s.phase == .rally, s.ball != nil { callout = nil }
        if let m = stamped, s.realTime > m.until { stamped = nil }
    }

    private func judged(_ grade: Grade, _ kind: TouchKind) {
        combo.record(grade)
        lastGrades.append(grade)
        outcome.touches += 1
        outcome.bestCombo = combo.best
        outcome.perfects = combo.perfects
        if grade == .perfect || grade == .good {
            outcome.clean += 1
            add(.cleanTouches)
        }
        if grade == .perfect { add(.perfects) }
        for g in mission.goals where g.kind == .combo { reach(g, combo.best) }
    }

    /// The match is over.
    func finish(won: Bool) -> Outcome {
        add(.finish)
        if won { add(.win) }
        outcome.won = won
        return outcome
    }

    /// The drill is mastered.
    func finishDrill(_ status: DrillStatus) -> Outcome {
        add(.drill)
        outcome.won = true
        outcome.touches = status.repsAttempted
        outcome.clean = status.repsCompleted
        outcome.perfects = status.perfects
        outcome.bestCombo = status.bestStreak
        return outcome
    }

    private func add(_ kind: Mission.Goal.Kind) {
        for g in mission.goals where g.kind == kind { reach(g, (counts[g.id] ?? 0) + 1) }
    }

    private func reach(_ goal: Mission.Goal, _ count: Int) {
        if counts[goal.id] != count { counts[goal.id] = count }
        guard count >= goal.count, progress.check(mission.id, goal.id) else { return }
        outcome.fresh.insert(goal.id)
        serial += 1
        stamped = (goal, serial, now + 2.4)
    }

    private func say(_ line: Line?, for seconds: Double) {
        guard let line else { return }
        serial += 1
        callout = Callout(speaker: line.speaker, text: line.text, serial: serial, until: now + seconds)
    }

    private func set<T: Equatable>(_ path: ReferenceWritableKeyPath<MissionTracker, T>, _ value: T) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}

/// What gets said on court. Short: there are a couple of seconds between rallies.
enum MissionLines {
    static func opening(_ id: Mission.ID) -> Line? {
        switch id {
        case .walkOn: Line(.coach, "Tap to toss. Tap again when the ring goes GREEN.")
        case .heatCheck: Line(.coach, "Clean touches stack up. \(Tuning.comboFire) in a row and you're ON FIRE.")
        case .nightGame: Line(.pip, "That's Sloane. Number 1. Don't make eye contact.")
        case .firstStart: Line(.coach, "Tap a teammate to call their play. Or just hit READY.")
        case .theJam: Line(.sloane, "Show me.")
        case .theServe, .theAim, .theArsenal: nil
        }
    }

    static let best = [Line(.coach, "THAT. Bottle that."), Line(.pip, "How are you DOING that?!"),
                       Line(.coach, "Same again. Don't get cute."), Line(.pip, "I'm telling everyone about that one.")]
    static let good = [Line(.pip, "PERFECT! Did you hear that sound?"), Line(.coach, "There it is. Find it again."),
                       Line(.pip, "Oh, that was CLEAN.")]

    /// About the touch that went worst, or the one that went best.
    /// `fire` is your team catching fire in the rally, or cooling off.
    static func afterRally(won: Bool, reason: PointReason, grades: [Grade], fire: Bool? = nil, classic: Bool, rally: Int) -> Line? {
        let early = grades.contains { $0 == .early || $0 == .wayEarly }
        let late = grades.contains { $0 == .late || $0 == .wayLate }
        if fire == true { return Line(.pip, "You're ON FIRE! Like, fire fire!") }
        if fire == false { return Line(.coach, "Fire's out. \(Tuning.comboFire) clean ones and it's back.") }
        if !won {
            if grades.contains(.miss) {
                return Line(.coach, classic ? "Stay with it. Every ring needs a thumb." : "Every ring is yours, rookie. Tap them all.")
            }
            if early { return Line(.coach, "Too early. Let the ring come to you.") }
            if late { return Line(.coach, "Too late. Go the instant it's green.") }
            return rally.isMultiple(of: 2) ? Line(.pip, "Shake it off! That one was the wind.") : nil
        }
        // A different one each rally, so the bench isn't stuck on a line when you're playing well.
        if grades.filter({ $0 == .perfect }).count >= 2 { return best[rally % best.count] }
        if grades.contains(.perfect) { return good[rally % good.count] }
        switch reason {
        case .ace: return Line(.pip, "ACE! They didn't even blink!")
        case .block: return Line(.pip, "REJECTED! Return to sender!")
        default: return rally.isMultiple(of: 3) ? Line(.pip, "Again! Do it again!") : nil
        }
    }
}
