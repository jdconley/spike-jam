import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

/// The story: what's checked off, what unlocks, what comes next, and when the App Store question is asked.
@MainActor
struct StoryTests {
    private func fresh(_ prepare: (UserDefaults) -> Void = { _ in }, _ body: (UserDefaults) throws -> Void) rethrows {
        let name = "StoryTests.\(UUID())"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        prepare(d)
        try body(d)
    }

    private func win(_ id: Mission.ID, _ p: SeasonProgress) -> Outcome {
        for g in Mission(id).goals { p.check(id, g.id) }
        return Outcome(mission: id, won: true, home: 5, away: 2, touches: 20, clean: 15)
    }

    // MARK: Unlocks

    @Test func classicOpensAfterTheNightGameAndStaysOpen() {
        fresh { d in
            let p = SeasonProgress(defaults: d)
            #expect(!p.classicUnlocked)
            #expect(p.current == .walkOn)
            for id in [Mission.ID.walkOn, .heatCheck] {
                #expect(p.finish(win(id, p)))
                #expect(!p.classicUnlocked)
            }
            #expect(p.finish(win(.nightGame, p)))
            #expect(p.classicUnlocked)
            #expect(SeasonProgress(defaults: d).classicUnlocked)
            p.restart()
            #expect(p.classicUnlocked)
            #expect(p.current == .walkOn)
            #expect(p.hero == nil)
        }
    }

    @Test(arguments: ["camp.progress.v1", "hints.set", "start.tempo", "start.arcade"])
    func whoeverPlayedBeforeKeepsClassic(_ key: String) {
        fresh({ $0.set("x", forKey: key) }) { d in
            #expect(SeasonProgress(defaults: d).classicUnlocked)
        }
    }

    /// A new player's own settings, written later, don't make them an old player.
    @Test func newPlayersStayNew() {
        fresh { d in
            _ = SeasonProgress(defaults: d)
            d.set("mens", forKey: "start.tempo")
            #expect(!SeasonProgress(defaults: d).classicUnlocked)
        }
    }

    @Test func onlyTheNextChapterIsOpen() {
        fresh { d in
            let p = SeasonProgress(defaults: d)
            #expect(Mission.ID.allCases.filter(p.isOpen) == [.walkOn])
            p.finish(win(.walkOn, p))
            #expect(Mission.ID.allCases.filter(p.isOpen) == [.walkOn, .heatCheck])
        }
    }

    // MARK: Goals

    /// The first match counts whoever wins it; the others have to be won.
    @Test func losing() {
        fresh { d in
            let p = SeasonProgress(defaults: d)
            p.check(.walkOn, "play")
            #expect(p.finish(Outcome(mission: .walkOn, won: false)))
            p.check(.heatCheck, "combo")
            #expect(!p.finish(Outcome(mission: .heatCheck, won: false)))
            #expect(p.losses(.heatCheck) == 1)
            #expect(p.isChecked(.heatCheck, "combo"))
            let hard = Mission(.nightGame).mode(hero: Hero(), losses: 0, bigPlays: .all, seed: 1).settings
            let eased = Mission(.nightGame).mode(hero: Hero(), losses: 1, bigPlays: .all, seed: 1).settings
            #expect(hard.difficulty == .medium && eased.difficulty == .easy)
            #expect(hard.pointsToWin == 5 && eased.pointsToWin == 5)
            #expect(hard.comboFire == Tuning.comboFire && eased.comboFire == Tuning.comboFire)
        }
    }

    @Test func everyChapterHasAWayThrough() {
        let numbers = Mission.all.map(\.id.number)
        #expect(numbers == Array(1...8))
        for m in Mission.all {
            let required = m.goals.filter(\.required)
            #expect(!required.isEmpty)
            let ids = m.goals.map(\.id)
            #expect(Set(ids).count == ids.count)
            let scenes = [Script.intro(m.id), Script.outro(m.id)]
            #expect(scenes.allSatisfy { !$0.beats.isEmpty })
            #expect(m.isClassic == (m.id.number > 3))
        }
        #expect(Script.outro(.nightGame).beats.contains { $0.card == .unlocked })
    }

    /// A tracker fed a rally's events checks off what they say, and nothing else.
    @Test func trackerCountsYourTouches() {
        fresh { d in
            let p = SeasonProgress(defaults: d)
            let t = MissionTracker(mission: Mission(.nightGame), progress: p)
            let s = GameState(settings: Mission(.nightGame).mode(hero: Hero(), losses: 0, bigPlays: .off, seed: 3).settings, humans: [])
            let me = Hero.id, them = Hero.rivalID
            @MainActor func feed(_ events: [GameEvent]) {
                t.observe(events, in: s, kind: { $0.raw >= 100 ? nil : .attack }, owns: { $0 == me })
            }
            feed([.judged(ContactID(raw: 1), .perfect), .judged(ContactID(raw: 2), .good), .judged(ContactID(raw: 100), .perfect)])
            #expect(t.outcome.touches == 2 && t.outcome.clean == 2 && t.outcome.perfects == 1)
            feed([.touched(.attack, me, quality: 1), .point(.home, .kill)])
            #expect(t.counts["kill"] == 1)
            // Theirs, and a teammate's, aren't yours.
            feed([.served(them), .touched(.attack, them, quality: 1), .point(.away, .kill)])
            feed([.served(them), .touched(.attack, AthleteID(team: .home, index: 2), quality: 1), .point(.home, .kill)])
            #expect(t.counts["kill"] == 1)
            feed([.touched(.attack, me, quality: 1), .point(.home, .kill)])
            #expect(p.isChecked(.nightGame, "kill"))
            feed([.judged(ContactID(raw: 3), .miss), .judged(ContactID(raw: 4), .good), .judged(ContactID(raw: 5), .good)])
            #expect(t.outcome.bestCombo == 2)
            #expect(!p.isChecked(.nightGame, "combo"))
            let o = t.finish(won: true)
            #expect(o.fresh == ["kill", "win"])
            #expect(p.finish(o))
        }
    }

    @Test func trackerHearsTheThumbs() {
        fresh { d in
            let t = MissionTracker(mission: Mission(.firstStart), progress: SeasonProgress(defaults: d))
            t.sent(.release(contact: ContactID(raw: 1), aim: nil, shot: .power), serving: true)
            t.sent(.release(contact: ContactID(raw: 2), aim: nil, shot: .tip), serving: false)
            #expect(t.counts["serve"] == nil)
            t.sent(.setTo(contact: ContactID(raw: 3), hitter: Hero.id), serving: false)
            #expect(t.counts["set"] == 1)
        }
    }

    @Test func improvementNeedsTwoRealMatches() {
        fresh { d in
            let p = SeasonProgress(defaults: d)
            p.finish(Outcome(mission: .walkOn, won: false, touches: 3, clean: 0))
            #expect(p.improvement == nil)
            p.finish(Outcome(mission: .walkOn, won: true, touches: 10, clean: 4))
            #expect(p.improvement == nil)
            p.finish(Outcome(mission: .walkOn, won: true, touches: 10, clean: 7))
            #expect(p.improvement?.from == 40 && p.improvement?.to == 70)
        }
    }

    // MARK: The way through

    @Test func theWholeRoad() {
        fresh { d in
            let p = SeasonProgress(defaults: d)
            let j = Journey(progress: p)
            #expect(j.step == .scene(.prologue))
            j.sceneEnded()
            #expect(j.step == .locker)
            j.dressed(as: Hero(gameType: .womens, number: 12, style: 2))
            #expect(j.step == .scene(.intro(.walkOn)))
            for id in Mission.ID.allCases {
                if case .clubhouse = j.step { j.play(id) }
                #expect(j.step == .scene(.intro(id)))
                j.sceneEnded()
                #expect(j.step == .match(id))
                let o = win(id, p)
                j.finished(o)
                #expect(j.step == .debrief(o, first: true))
                j.debriefed()
                #expect(j.step == .scene(.outro(id)))
                j.sceneEnded()
                #expect(j.step == .clubhouse(arriving: id))
            }
            #expect(p.isChampion && p.rank == "JAM CHAMPION")
            #expect(Journey(progress: SeasonProgress(defaults: d)).step == .clubhouse())
            #expect(SeasonProgress(defaults: d).hero?.number == 12)
        }
    }

    /// A lost match goes straight again, without its scene.
    @Test func runItBack() {
        fresh { d in
            let p = SeasonProgress(defaults: d)
            p.hero = Hero()
            p.finish(win(.walkOn, p))
            let j = Journey(progress: p)
            j.play(.theJam)
            #expect(j.step == .clubhouse())
            j.play(.heatCheck)
            j.sceneEnded()
            let first = j.attempt
            j.finished(Outcome(mission: .heatCheck, won: false))
            j.tryAgain()
            #expect(j.step == .match(.heatCheck) && j.attempt == first + 1)
            j.goHome()
            j.play(.heatCheck)
            #expect(j.step == .match(.heatCheck))
        }
    }

    // MARK: The App Store question

    @Test func ratingIsAskedAfterTheBigWinsOnly() {
        fresh { d in
            let p = SeasonProgress(defaults: d)
            let day = 86_400.0, start = Date(timeIntervalSince1970: 1_800_000_000)
            p.finish(win(.walkOn, p))
            p.finish(win(.heatCheck, p))
            #expect(!p.takeReview(version: "1", now: start))
            p.finish(Outcome(mission: .nightGame, won: false))
            #expect(!p.takeReview(version: "1", now: start))
            p.finish(win(.nightGame, p))
            #expect(p.takeReview(version: "1", now: start))
            #expect(!p.takeReview(version: "1", now: start))
            for id in [Mission.ID.theServe, .theAim, .theArsenal, .firstStart, .theJam] { p.finish(win(id, p)) }
            // Won the same day: not twice in a row.
            #expect(!p.takeReview(version: "1", now: start + day))
            for _ in 0..<ReviewLog.winsToAsk { p.wonFreePlay() }
            #expect(p.takeReview(version: "1", now: start + 61 * day))
            #expect(!p.takeReview(version: "1", now: start + 200 * day))
        }
    }

    // MARK: You on the court

    @Test(arguments: GameType.allCases) func heroWearsTheirOwnNumber(_ g: GameType) {
        for number in Hero.numbers {
            let hero = Hero(gameType: g, number: number, style: 3)
            let s = hero.dressed(GameState(settings: Mission(.theJam).mode(hero: hero, losses: 0, bigPlays: .off, seed: 9).settings, humans: []), rival: true)
            #expect(s.rosters[0].athletes[Hero.id.index].number == number)
            #expect(s.rosters[1].athletes[Hero.rivalID.index].number == 1)
            for r in s.rosters {
                let numbers = r.athletes.map(\.number)
                #expect(Set(numbers).count == numbers.count)
            }
            #expect(hero.dressed(s, rival: true) == s)
        }
    }

    /// Nobody else on your side of a drill's court wears your face.
    @Test(arguments: [(DrillStation.serving, DrillTier.basic, 1), (.setting, .club, 1), (.hitting, .club, 2)])
    func drillsPlayYou(_ station: DrillStation, _ tier: DrillTier, _ count: Int) {
        let session = DrillSession(id: DrillID(station, tier), human: MatchHost.soloHuman)
        let played = MatchHost.played(in: session)
        #expect(played.count == count)
        var s = session
        for _ in 0..<1200 {
            _ = s.step(inputs: [])
            #expect(s.status.cast.visibleAthletes.intersection(played).count <= 1)
        }
    }

    @Test func theLockerGoesRound() {
        var h = Hero()
        h.number = 99
        h.nextNumber(1)
        #expect(h.number == 1)
        h.nextNumber(-1)
        #expect(h.number == 99)
        h.style = 0
        h.nextStyle(-1)
        #expect(h.style == Hero.styles - 1)
    }

    // MARK: The first swing

    @Test func theFirstSwingWaitsForYou() {
        var s = StoryHost.Swing(phase: .toss, waits: true)
        // However long nobody taps, it gets to the ball and stays there.
        for _ in 0..<1200 { s.t = min(s.t + s.rate / 60, StoryStage.tossSeconds) }
        #expect(s.t == StoryStage.tossSeconds)
        #expect(StoryHost.Swing.judge(s.t, waits: true) == .perfect)
        #expect(StoryHost.Swing.judge(1, waits: true) == nil)
        #expect(StoryHost.Swing.judge(StoryStage.tossSeconds - 0.2, waits: false) == .early)
        #expect(StoryHost.Swing.judge(StoryStage.tossSeconds + 0.1, waits: false) == .good)
        #expect(StoryHost.Swing.judge(StoryStage.tossSeconds + 0.2, waits: false) == .late)
        s.waits = false
        s.again()
        #expect(!s.waits)
        s.again()
        #expect(s.waits)
    }

    // MARK: The music

    /// Loops meet without a click, don't clip, and don't hiss.
    @Test(arguments: Soundtrack.Loop.allCases) func musicLoops(_ loop: Soundtrack.Loop) {
        let x = Score.render(loop)
        let loudest = x.map(abs).max() ?? 0
        #expect(loudest > 0.4 && loudest <= 0.65)
        let seam = abs(x[0] - x[x.count - 1])
        let usual = zip(x, x.dropFirst()).map { abs($0 - $1) }.max() ?? 0
        #expect(seam <= usual)
        #expect(Synth.hissiness(x) < 0.05)
    }
}

@MainActor
@Suite struct BenchLines {
    @Test func theBenchNoticesTheFireAndDoesntRepeatItself() {
        func said(_ grades: [Grade], fire: Bool? = nil, won: Bool = true, rally: Int = 1) -> String? {
            MissionLines.afterRally(won: won, reason: .kill, grades: grades, fire: fire, classic: false, rally: rally)?.text
        }
        #expect(said([.good], fire: true)?.contains("ON FIRE") == true)
        #expect(said([.late], fire: false, won: false)?.contains("\(Tuning.comboFire)") == true)
        for grades in [[Grade.perfect, .perfect], [.perfect, .good]] {
            for rally in 1...6 { #expect(said(grades, rally: rally) != said(grades, rally: rally + 1)) }
        }
        #expect(said([.early], won: false) == "Too early. Let the ring come to you.")
    }
}
