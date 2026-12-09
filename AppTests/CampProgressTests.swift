import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

@MainActor
@Suite("Skills Camp Progress")
struct CampProgressTests {
    private func freshDefaults(_ name: String) -> UserDefaults {
        let suite = "camp.tests.\(name).\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suite)!
        ud.removePersistentDomain(forName: suite)
        return ud
    }

    @Test("Fresh progress unlocks all Basic drills and locks Club/Pro")
    func freshDefaultsState() {
        let ud = freshDefaults("fresh")
        let p = CampProgress(defaults: ud)
        #expect(p.masteredCount == 0)
        #expect(p.rankTitle == "ROOKIE")
        #expect(p.nextRecommended() == DrillID(.passing, .basic))

        for station in DrillStation.allCases {
            #expect(p.isUnlocked(DrillID(station, .basic)))
            #expect(!p.isUnlocked(DrillID(station, .club)))
            #expect(!p.isUnlocked(DrillID(station, .pro)))
            #expect(!p.isMastered(DrillID(station, .basic)))
        }
    }

    @Test("Mastering a drill unlocks the next tier and persists across sessions")
    func masteryUnlocksAndPersists() {
        let ud = freshDefaults("persist")
        let p1 = CampProgress(defaults: ud)

        var status = DrillStatus(spec: DrillSpec.spec(for: DrillID(.passing, .basic)))
        status.repsCompleted = 5
        status.perfects = 3
        status.bestStreak = 5
        status.hasMastered = true
        status.isComplete = true

        let unlocked = p1.record(status: status, addedReps: 5)
        #expect(unlocked == .club)
        #expect(p1.isMastered(DrillID(.passing, .basic)))
        #expect(p1.isUnlocked(DrillID(.passing, .club)))
        #expect(!p1.isUnlocked(DrillID(.passing, .pro)))
        #expect(p1.masteredCount == 1)
        #expect(p1.nextRecommended() == DrillID(.serving, .basic))

        // Re-recording an already mastered drill does not re-announce unlock, and updates best streak.
        status.bestStreak = 9
        let second = p1.record(status: status, addedReps: 4)
        #expect(second == nil)

        // New CampProgress instance reading the same UserDefaults restores everything.
        let p2 = CampProgress(defaults: ud)
        #expect(p2.isMastered(DrillID(.passing, .basic)))
        #expect(p2.isUnlocked(DrillID(.passing, .club)))
        #expect(p2.record(for: DrillID(.passing, .basic)).bestStreak == 9)
        #expect(p2.record(for: DrillID(.passing, .basic)).totalReps == 9)
        #expect(p2.masteredCount == 1)

        // Reset clears persisted state.
        p2.reset()
        let p3 = CampProgress(defaults: ud)
        #expect(p3.masteredCount == 0)
        #expect(!p3.isUnlocked(DrillID(.passing, .club)))
    }

    @Test("Rank progresses from ROOKIE to CAMP PRO across all 15 drills")
    func rankProgression() {
        let ud = freshDefaults("ranks")
        let p = CampProgress(defaults: ud)
        #expect(p.rankTitle == "ROOKIE")

        for (i, id) in DrillID.curriculumOrder.enumerated() {
            var status = DrillStatus(spec: DrillSpec.spec(for: id))
            status.hasMastered = true
            status.isComplete = true
            p.record(status: status)
            let count = i + 1
            if count == 3 { #expect(p.rankTitle == "JV") }
            if count == 6 { #expect(p.rankTitle == "VARSITY") }
            if count == 10 { #expect(p.rankTitle == "ALL-CONFERENCE") }
            if count == 15 { #expect(p.rankTitle == "CAMP PRO") }
        }
        #expect(p.masteredCount == 15)
        for id in DrillID.all {
            #expect(p.isUnlocked(id))
            #expect(p.isMastered(id))
        }
    }
}
