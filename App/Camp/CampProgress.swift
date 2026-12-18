import Foundation
import Observation
import SpikeCore

/// Saved mastery record for a single Skills Camp drill.
struct DrillRecord: Codable, Equatable, Sendable {
    var mastered: Bool = false
    var bestStreak: Int = 0
    var totalReps: Int = 0
    var bestPerfects: Int = 0
}

/// Persisted Skills Camp mastery progression across play sessions.
@MainActor
@Observable
final class CampProgress {
    static let shared = CampProgress()
    static let storageKey = "camp.progress.v1"

    private let defaults: UserDefaults
    private(set) var records: [String: DrillRecord] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    /// Saved record for a drill, or empty defaults if unplayed.
    func record(for id: DrillID) -> DrillRecord {
        records[id.id] ?? DrillRecord()
    }

    func isMastered(_ id: DrillID) -> Bool {
        records[id.id]?.mastered == true
    }

    /// Basic is always open for every station; Club unlocks after mastering Basic; Pro after Club.
    func isUnlocked(_ id: DrillID) -> Bool {
        guard let prev = id.tier.previous else { return true }
        return isMastered(DrillID(id.station, prev))
    }

    var masteredCount: Int {
        DrillID.all.filter { isMastered($0) }.count
    }

    var totalCount: Int {
        DrillID.all.count
    }

    func masteredCount(for station: DrillStation) -> Int {
        DrillTier.allCases.filter { isMastered(DrillID(station, $0)) }.count
    }

    func bestStreak(for station: DrillStation) -> Int {
        DrillTier.allCases.map { record(for: DrillID(station, $0)).bestStreak }.max() ?? 0
    }

    var rankTitle: String {
        switch masteredCount {
        case 0...2: "ROOKIE"
        case 3...5: "JV"
        case 6...9: "VARSITY"
        case 10...14: "ALL-CONFERENCE"
        default: "CAMP PRO"
        }
    }

    /// Walks the recommended curriculum (all 5 Basic -> Club -> Pro) for the next unmastered unlocked drill.
    func nextRecommended() -> DrillID {
        if let next = DrillID.curriculumOrder.first(where: { isUnlocked($0) && !isMastered($0) }) {
            return next
        }
        return DrillID(.passing, .basic)
    }

    /// The logical next drill after finishing `current`: next unlocked unmastered in the same station
    /// or curriculum order, falling back to `nextInStation` or `passing.basic`.
    func nextDrill(after current: DrillID) -> DrillID {
        if let sameStationNext = current.tier.next {
            let candidate = DrillID(current.station, sameStationNext)
            if isUnlocked(candidate) && !isMastered(candidate) { return candidate }
        }
        if let next = DrillID.curriculumOrder.first(where: { $0 != current && isUnlocked($0) && !isMastered($0) }) {
            return next
        }
        return current.nextInStation ?? DrillID(.passing, .basic)
    }

    /// Records the latest drill session stats and mastery state. Returns the newly unlocked tier
    /// (`.club` or `.pro`) if this call just mastered `status.spec.id` for the first time.
    @discardableResult
    func record(status: DrillStatus, addedReps: Int = 0) -> DrillTier? {
        let id = status.spec.id
        let wasMastered = isMastered(id)
        var rec = record(for: id)
        rec.bestStreak = max(rec.bestStreak, status.bestStreak)
        rec.bestPerfects = max(rec.bestPerfects, status.perfects)
        rec.totalReps += max(addedReps, 0)
        if status.hasMastered || status.isComplete {
            rec.mastered = true
        }
        records[id.id] = rec
        save()

        if !wasMastered && rec.mastered {
            return id.tier.next
        }
        return nil
    }

    /// Marks the tiers under `id` mastered: the story goes straight to some drills, and whoever can do
    /// one can do the easier ones.
    func masterBelow(_ id: DrillID) {
        var tier = id.tier.previous
        while let t = tier {
            records[DrillID(id.station, t).id, default: DrillRecord()].mastered = true
            tier = t.previous
        }
        save()
    }

    /// Clears all saved Skills Camp mastery progress.
    func reset() {
        records = [:]
        defaults.removeObject(forKey: Self.storageKey)
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([String: DrillRecord].self, from: data) else {
            records = [:]
            return
        }
        records = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
