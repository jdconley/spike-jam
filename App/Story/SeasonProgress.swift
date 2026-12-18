import Foundation
import Observation
import SpikeCore

/// How a chapter's match came out.
struct Outcome: Equatable, Sendable {
    var mission: Mission.ID
    var won: Bool
    var home = 0
    var away = 0
    /// Timed touches, and how many were GOOD or better.
    var touches = 0
    var clean = 0
    var perfects = 0
    var bestCombo = 0
    /// Goals checked off for the first time in this match.
    var fresh: Set<String> = []

    var cleanRate: Double? { touches > 0 ? Double(clean) / Double(touches) : nil }
}

/// The story so far, saved on this phone.
@MainActor
@Observable
final class SeasonProgress {
    static let shared = SeasonProgress()
    static let storageKey = "season.progress.v1"

    struct Save: Codable, Equatable {
        var hero: Hero?
        var completed: [Mission.ID] = []
        /// "walkOn.clean", ...
        var checked: [String] = []
        var losses: [String: Int] = [:]
        /// Classic was here before the story was, or was unlocked from the settings.
        var classicOpen = false
        /// The share of clean touches in the first match that had enough of them, and the latest and best.
        var firstClean: Double?
        var lastClean: Double?
        var bestClean: Double?
        var bestCombo = 0
        var perfects = 0
        var review = ReviewLog()

        init() {}

        /// A field an older save doesn't have keeps its default, so an update never loses a season.
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            hero = try c.decodeIfPresent(Hero.self, forKey: .hero)
            completed = try c.decodeIfPresent([Mission.ID].self, forKey: .completed) ?? []
            checked = try c.decodeIfPresent([String].self, forKey: .checked) ?? []
            losses = try c.decodeIfPresent([String: Int].self, forKey: .losses) ?? [:]
            classicOpen = try c.decodeIfPresent(Bool.self, forKey: .classicOpen) ?? false
            firstClean = try c.decodeIfPresent(Double.self, forKey: .firstClean)
            lastClean = try c.decodeIfPresent(Double.self, forKey: .lastClean)
            bestClean = try c.decodeIfPresent(Double.self, forKey: .bestClean)
            bestCombo = try c.decodeIfPresent(Int.self, forKey: .bestCombo) ?? 0
            perfects = try c.decodeIfPresent(Int.self, forKey: .perfects) ?? 0
            review = try c.decodeIfPresent(ReviewLog.self, forKey: .review) ?? ReviewLog()
        }
    }

    private let defaults: UserDefaults
    private(set) var save = Save()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey), let s = try? JSONDecoder().decode(Save.self, from: data) {
            save = s
        } else {
            save.classicOpen = Self.hasPlayedBefore(defaults)
            // Decided once: later on, this player's own settings would look like an old player's.
            write()
        }
    }

    /// Traces of a player from before the story. They've earned Classic already: it's never taken away.
    static func hasPlayedBefore(_ d: UserDefaults) -> Bool {
        let keys = [CampProgress.storageKey, "start.arcade", "start.tempo", "start.difficulty", "start.system", "start.rotation"]
            + [TouchKind.serve, .receive, .dig, .set, .attack, .block].map { "hints.\($0.rawValue)" }
        return keys.contains { d.object(forKey: $0) != nil }
    }

    private func edit(_ change: (inout Save) -> Void) {
        var s = save
        change(&s)
        guard s != save else { return }
        save = s
        write()
    }

    private func write() {
        if let data = try? JSONEncoder().encode(save) { defaults.set(data, forKey: Self.storageKey) }
    }

    // MARK: Who you are and where you've got to

    /// Nil until you've picked a jersey.
    var hero: Hero? {
        get { save.hero }
        set { edit { $0.hero = newValue } }
    }

    /// The next chapter; nil once the Jam is won.
    var current: Mission.ID? { Mission.ID.allCases.first { !isComplete($0) } }
    var isChampion: Bool { current == nil }
    var completedCount: Int { save.completed.count }

    func isComplete(_ id: Mission.ID) -> Bool { save.completed.contains(id) }

    /// Open to play: done already, or next.
    func isOpen(_ id: Mission.ID) -> Bool { isComplete(id) || id == current }

    func isChecked(_ id: Mission.ID, _ goal: String) -> Bool { save.checked.contains("\(id.rawValue).\(goal)") }

    func losses(_ id: Mission.ID) -> Int { save.losses[id.rawValue] ?? 0 }

    var checkedCount: Int { save.checked.count }
    static let goalCount = Mission.all.reduce(0) { $0 + $1.goals.count }

    var classicUnlocked: Bool { save.classicOpen || isComplete(.nightGame) }

    func unlockClassic() { edit { $0.classicOpen = true } }

    var rank: String {
        if isChampion { return "JAM CHAMPION" }
        return switch completedCount {
        case 0: "ROOKIE"
        case 1...2: "FLAMINGO"
        case 3...5: "STARTER"
        case 6: "PLAYMAKER"
        default: "CAPTAIN"
        }
    }

    /// Skips ahead, as if every chapter before `id` had been won (`-story`).
    func complete(before id: Mission.ID) {
        edit { s in
            for m in Mission.all where m.id.number < id.number && !s.completed.contains(m.id) {
                s.completed.append(m.id)
                s.checked += m.goals.filter(\.required).map { "\(m.id.rawValue).\($0.id)" }
            }
        }
    }

    // MARK: What happened

    /// Checks a goal off. True the first time.
    @discardableResult
    func check(_ id: Mission.ID, _ goal: String) -> Bool {
        guard !isChecked(id, goal) else { return false }
        edit { $0.checked.append("\(id.rawValue).\(goal)") }
        return true
    }

    /// Fewer timed touches than this say nothing about your timing.
    static let enoughTouches = 6

    /// Takes a finished match. True when it finished the chapter for the first time.
    @discardableResult
    func finish(_ o: Outcome) -> Bool {
        let mission = Mission(o.mission)
        let done = mission.goals.filter(\.required).allSatisfy { isChecked(o.mission, $0.id) }
        let first = done && !isComplete(o.mission)
        edit { s in
            if first { s.completed.append(o.mission) }
            if !o.won, !mission.isDrill { s.losses[o.mission.rawValue, default: 0] += 1 }
            s.bestCombo = max(s.bestCombo, o.bestCombo)
            s.perfects += o.perfects
            if let rate = o.cleanRate, o.touches >= Self.enoughTouches, !mission.isDrill {
                if s.firstClean == nil { s.firstClean = rate }
                s.lastClean = rate
                s.bestClean = max(s.bestClean ?? 0, rate)
            }
            // The two moments that feel like the top of the world.
            if first, o.mission == .nightGame || o.mission == .theJam { s.review.isDue = true }
        }
        return first
    }

    /// How far your timing has come since your first match, when it's worth saying.
    var improvement: (from: Int, to: Int)? {
        guard let a = save.firstClean, let b = save.lastClean, b >= a + 0.05 else { return nil }
        return (Int((a * 100).rounded()), Int((b * 100).rounded()))
    }

    /// A win outside the story.
    func wonFreePlay() { edit { $0.review.freeWin() } }

    /// Whether to ask for an App Store rating now. Saying yes counts as asking.
    func takeReview(version: String, now: Date = Date()) -> Bool {
        var log = save.review
        let ask = log.take(version: version, now: now)
        edit { $0.review = log }
        return ask
    }

    /// Goes up when the story starts over.
    private(set) var restarts = 0

    /// Back to the dark gym. Classic stays open if it was.
    func restart() {
        defer { restarts += 1 }
        let open = classicUnlocked
        var review = save.review
        review.isDue = false
        edit {
            $0 = Save()
            $0.classicOpen = open
            $0.review = review
        }
    }
}

/// When to ask for an App Store rating: after a win that matters, never after a loss, and rarely.
/// The system shows its own sheet, and shows it at most three times a year whatever we ask.
struct ReviewLog: Codable, Equatable, Sendable {
    /// A moment worth asking at has come, and waits for the clubhouse.
    var isDue = false
    var lastAsked: Date?
    var lastVersion: String?
    var freeWins = 0

    /// Wins in free play between asks.
    static let winsToAsk = 8
    static let daysBetween = 60.0

    mutating func freeWin() {
        freeWins += 1
        if freeWins >= Self.winsToAsk { isDue = true }
    }

    mutating func take(version: String, now: Date) -> Bool {
        guard isDue else { return false }
        isDue = false
        freeWins = 0
        // The Jam can be won soon after Classic is unlocked: not twice in the same breath.
        if let lastAsked, now.timeIntervalSince(lastAsked) < Self.daysBetween * 86_400 { return false }
        lastAsked = now
        lastVersion = version
        return true
    }
}
