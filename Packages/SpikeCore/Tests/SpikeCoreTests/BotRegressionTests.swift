import Testing
@testable import SpikeCore

/// Match `i` of the fixed set: both games, every tempo, both systems and every rotation.
private func botSettings(_ i: Int) -> MatchSettings {
    var s = MatchSettings()
    s.seed = UInt64(3000 + i)
    s.gameType = i % 2 == 0 ? .mens : .womens
    s.tempo = Tempo.allCases[i % 3]
    s.teams = [TeamSettings(system: (i / 2) % 2 == 0 ? .fiveOne : .sixTwo, startingRotation: i % 6 + 1),
               TeamSettings(system: (i / 3) % 2 == 0 ? .fiveOne : .sixTwo, startingRotation: (i / 6) % 6 + 1)]
    s.firstServer = (i / 4) % 2 == 0 ? .home : .away
    return s
}

/// With no humans the same seed plays the same plays and scores as on `main` (commit c0562bb):
/// who won each point and how, and how many times the game rolled its dice. Big plays only take
/// time, the longer dead ball included: they change nothing.
@Test(arguments: BigPlayMode.allCases) func botMatchesUnchanged(bigPlays: BigPlayMode) {
    for i in 0..<20 {
        var settings = botSettings(i)
        settings.bigPlays = bigPlays
        var s = GameState(settings: settings)
        var points = ""
        for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
            for case .point(let w, let reason) in step(&s, inputs: []) {
                let letter = switch reason {
                case .ace: "a"
                case .serviceError: "s"
                case .kill: "k"
                case .attackError: "e"
                case .handlingError: "h"
                case .block: "b"
                }
                points += w == .home ? letter.uppercased() : letter
            }
            // Nobody to slow down for.
            if bigPlays == .off, s.step != s.tick { Issue.record("match \(i): step \(s.step), tick \(s.tick)") }
        }
        #expect((s.step > s.tick) == (bigPlays != .off))
        let played = "\(s.score.points(.home))-\(s.score.points(.away)) \(points) \(s.rng.state)"
        #expect(played == recorded[i], "match \(i)")
    }
}

/// Each match's score, its points in order (upper case home's, lower case away's: ace, service
/// error, kill, attack error, handling error, block) and where its dice ended, on c0562bb.
private let recorded = [
    "14-16 kKkKkKbekaSKAkSskKEKkKKkaEkKsa 8092720774819178502",
    "12-15 bkeKBkaKKEkKkEekSBkaBkKkeKk 225961727429005425",
    "13-15 AsSBkSKsKkSkKkaaKkSBkKkKkeee 8899926569172881833",
    "7-15 kKKkaKKeekkkKkeekabKEk 3195390014096492059",
    "15-13 SkKkkSkkBsKKHkKkeKsKAKsKKkkK 12804661804063212382",
    "15-9 KEkhEAKkBKkKkSEkkkSAKkKE 6729345786029517468",
    "15-10 KkSBkKAbbbKEkKkKKkaKKKKkS 2881899128748698906",
    "13-15 eKkKhkHkKkbSkKeKkKkKsKkKBAka 15253327184424555608",
    "15-10 HHkKKkSKeKkKkKkKkKKsSsKsS 16338617575996237793",
    "11-15 kKKskeKkkKkkkKkKEkeKKkbEHk 6222106878373490681",
    "17-19 EbkKkSEKkSkkbKkbKeKkSsaKkKBBKkbKkEke 10276825556612659498",
    "5-15 KkSkakekkKkeKkehKkek 7108483539816403679",
    "11-15 KsKkkKkEkakbaSEsaKkkKkKEKb 15010648875336391059",
    "20-18 kKkKkSAkKkkKAKkeKsSkKkkKBEkkKkSsSsKkEE 1117504096692453986",
    "15-9 BAsSKeSkKsKKkSKEkKkKkKsK 14732564278118412206",
    "11-15 ebKAKEkakKAkbkKAkKKkkbkbKs 2895423127398815533",
    "15-12 kKKebkKsKkKkEKsSAkKkKsKkEBB 11962049721579694764",
    "15-12 kkkKekkKkakKKKKEBhKEeKkKEEK 3958831229490800036",
    "9-15 sKEkKkSskKebaSseKkhKkSbk 40571995950352872",
    "5-15 ebaKskKkkkKkKkkSkkke 247844016908703126",
]
