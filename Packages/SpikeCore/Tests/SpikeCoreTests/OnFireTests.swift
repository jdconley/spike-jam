import Foundation
import Testing
@testable import SpikeCore

/// Feeds `e` to the streaks and returns the fire events it made.
private func record(_ e: GameEvent, _ s: inout GameState) -> [GameEvent] {
    var events: [GameEvent] = []
    OnFire.record(e, &s, &events)
    return events
}

/// A kill by `hitter`: their attack, then the point.
private func kill(_ hitter: AthleteID, _ s: inout GameState) -> [GameEvent] {
    record(.touched(.attack, hitter, quality: 0.8), &s) + record(.point(hitter.team, .kill), &s)
}

@Test func threeKillsIgnites() {
    var s = GameState(settings: MatchSettings())
    let roster = s.rosters[TeamSide.home.rawValue]
    let oh1 = roster.ids(.outside)[0], oh2 = roster.ids(.outside)[1]
    #expect(kill(oh1, &s).isEmpty && kill(oh1, &s).isEmpty)
    #expect(kill(oh1, &s) == [.fire(oh1, on: true)])
    #expect(OnFire.isOnFire(oh1, s))
    // Still on fire with the next kill; nothing new to say.
    #expect(kill(oh1, &s).isEmpty)

    // A kill by someone else in between resets the streak.
    var t = GameState(settings: MatchSettings())
    _ = kill(oh1, &t)
    _ = kill(oh1, &t)
    _ = kill(oh2, &t)
    #expect(kill(oh1, &t).isEmpty && kill(oh1, &t).isEmpty)
    #expect(t.fire[oh1]?.killStreak == 2 && !OnFire.isOnFire(oh1, t))
    // A point to the other team doesn't (that only puts a fire out), but
    // OH1's own attack error does; a kill without this side's attack (a
    // free ball dropping) credits nobody.
    _ = record(.point(.away, .ace), &t)
    #expect(t.fire[oh1]?.killStreak == 2)
    _ = record(.touched(.attack, oh1, quality: 0.3), &t)
    _ = record(.point(.away, .attackError), &t)
    #expect(t.fire[oh1] == nil)
    _ = record(.touched(.attack, AthleteID(team: .away, index: 0), quality: 0.5), &t)
    _ = record(.point(.home, .kill), &t)
    #expect(t.fire.isEmpty)
}

@Test func liberoPerfects() {
    var s = GameState(settings: MatchSettings())
    let libero = s.lineups[TeamSide.home.rawValue].libero
    let oh = s.rosters[TeamSide.home.rawValue].ids(.outside)[0]
    // Not perfect breaks it; anyone else's perfect passes don't count.
    _ = record(.touched(.receive, libero, quality: 1), &s)
    _ = record(.touched(.dig, libero, quality: 0.97), &s)
    for _ in 0..<5 { _ = record(.touched(.receive, oh, quality: 1), &s) }
    #expect(s.fire[libero] == nil && s.fire[oh] == nil)
    #expect(record(.touched(.receive, libero, quality: 1), &s).isEmpty)
    #expect(record(.touched(.dig, libero, quality: 0.995), &s).isEmpty)
    #expect(record(.touched(.receive, libero, quality: 0.99), &s) == [.fire(libero, on: true)])
}

@Test func opponentPointEndsFire() {
    var s = GameState(settings: MatchSettings())
    let home = s.rosters[TeamSide.home.rawValue]
    let oh1 = home.ids(.outside)[0], libero = s.lineups[0].libero
    let away = s.rosters[TeamSide.away.rawValue].ids(.outside)[0]
    s.fire = [oh1: FireState(killStreak: 3, onFire: true), libero: FireState(perfectStreak: 4, onFire: true),
              away: FireState(killStreak: 3, onFire: true)]
    // Home scoring leaves its own fire alone and puts out away's.
    #expect(record(.point(.home, .serviceError), &s) == [.fire(away, on: false)])
    let out = record(.point(.away, .ace), &s)
    #expect(Set(out.map { "\($0)" }) == Set([GameEvent.fire(oh1, on: false), .fire(libero, on: false)].map { "\($0)" }))
    #expect(out.count == 2 && s.fire.isEmpty)
}

@Test func fireEffects() {
    let s = GameState(settings: MatchSettings())
    let roster = s.rosters[TeamSide.home.rawValue]
    let libero = roster[s.lineups[0].libero], hitter = roster[roster.ids(.outside)[0]]
    var passCold: Float = 0, passHot: Float = 0, powerCold: Float = 0, powerHot: Float = 0
    var a = SeededRNG(seed: 3), b = SeededRNG(seed: 3)
    for _ in 0..<300 {
        for (fire, pass) in [(false, false), (true, true)] {
            var rng = fire ? b : a
            let c = TouchContext(kind: .receive, toucher: libero, incomingQuality: 0.4, incomingPower: 0.9, reachSlack: 0.1,
                                 blockersAligned: 0, catchUp: 0, onFire: fire)
            let r = TouchModel.resolve(c, rng: &rng, settings: s.settings)
            if r.error == nil {
                if pass { #expect(r.quality >= 0.9); passHot += r.quality } else { passCold += r.quality }
            }
            let h = TouchContext(kind: .attack, toucher: hitter, incomingQuality: 0.8, incomingPower: 0, reachSlack: 1,
                                 blockersAligned: 1, catchUp: 0, onFire: fire)
            let ra = TouchModel.resolve(h, rng: &rng, settings: s.settings)
            if !ra.tip { if fire { powerHot += ra.power } else { powerCold += ra.power } }
            if fire { b = rng } else { a = rng }
        }
    }
    #expect(passHot > passCold && powerHot > powerCold)
}

@Test func botsCatchFire() {
    // Bots catch fire too (the plan's 200 matches cut to 8 for CI time;
    // hitters ignite many times a match).
    var settings = MatchSettings()
    settings.seed = 300
    let stats = runMatches(settings, count: 8)
    print("bot fires in 8 matches: \(stats.fires)")
    #expect(stats.fires >= 1)
    #expect(stats.unfinished == 0 && stats.invariantFailures == 0)
}

// MARK: Arcade's combo fire

/// An Arcade match with a human on home, `n` clean touches in.
private func arcade(_ n: Int = 0, fireAt: Int? = 3) -> GameState {
    var settings = MatchSettings()
    settings.comboFire = fireAt
    var s = GameState(settings: settings, humans: [HumanSlot(id: HumanID(raw: 1), team: .home, pick: .ball)])
    s.lastTouch = s.rosters[0].ids(.outside)[0]
    for _ in 0..<n { _ = record(.judged(ContactID(raw: 1), .good), &s) }
    return s
}

@Test func cleanTouchesSetYourSideOnFire() {
    var s = arcade(2)
    let oh = s.rosters[0].ids(.outside)[0], setter = s.rosters[0].ids(.setter)[0]
    let them = s.rosters[1].ids(.outside)[0]
    #expect(!OnFire.comboIsHot(s) && OnFire.burning(s).isEmpty)
    #expect(record(.judged(ContactID(raw: 2), .perfect), &s) == [.fire(oh, on: true)])
    // All of your side, one of them in flames, and nobody of theirs.
    #expect(OnFire.isOnFire(oh, s) && OnFire.isOnFire(setter, s) && !OnFire.isOnFire(them, s))
    #expect(OnFire.burning(s) == [oh])
    // The next clean touch has nothing new to say, and their point doesn't put it out.
    #expect(record(.judged(ContactID(raw: 3), .good), &s).isEmpty)
    #expect(record(.point(.away, .kill), &s).isEmpty && OnFire.comboIsHot(s))
    // A touch that isn't clean does, and the run starts again.
    #expect(record(.judged(ContactID(raw: 4), .late), &s) == [.fire(oh, on: false)])
    #expect(s.combo == 0 && !OnFire.isOnFire(oh, s) && OnFire.burning(s).isEmpty)
}

@Test func comboFireReplacesOnlyYourKillStreak() {
    var s = arcade()
    let ours = s.rosters[0].ids(.outside)[0], theirs = s.rosters[1].ids(.outside)[0]
    for _ in 0..<3 { #expect(kill(ours, &s).isEmpty) }
    #expect(kill(theirs, &s).isEmpty && kill(theirs, &s).isEmpty)
    #expect(kill(theirs, &s) == [.fire(theirs, on: true)])
    #expect(OnFire.burning(s) == [theirs])
    // Without it, a human's touches light nobody.
    let classic = arcade(9, fireAt: nil)
    #expect(classic.combo == 0 && OnFire.burning(classic).isEmpty)
}

/// Phones on 1.0 and 1.1 play together: nothing about it goes between them.
@Test func comboFireIsntCoded() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    var plain = arcade(5)
    let bytes = try encoder.encode(plain)
    plain.settings.comboFire = nil
    plain.combo = 0
    plain.comboToucher = nil
    #expect(try encoder.encode(plain) == bytes)
}

@Test func timingLightsTheFireAndMashingDoesnt() {
    var settings = MatchSettings()
    settings.pointsToWin = 5
    settings.winBy = 1
    settings.tempo = .fast
    settings.difficulty = .easy
    settings.comboFire = Tuning.comboFire
    settings.seed = 40
    func play(_ style: SimHuman.Style) -> MatchStats {
        runMatches(settings, count: 12, humans: [SimHuman(id: HumanID(raw: 1), team: .home, skill: 0.7, style: style)])
    }
    let timed = play(.oneTap), mashed = play(.masher)
    print("matches on fire of 12: timed \(timed.matchesWithFire[0]), mashed \(mashed.matchesWithFire[0])")
    #expect(timed.matchesWithFire[0] >= 6 && mashed.matchesWithFire[0] <= 2)
    #expect(timed.invariantFailures == 0 && mashed.invariantFailures == 0)
}
