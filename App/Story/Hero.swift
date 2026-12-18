import SpikeArt
import SpikeCore

/// You: who you play as in the story, and in every match on this phone.
struct Hero: Codable, Equatable, Sendable {
    var gameType: GameType = .mens
    var number = 7
    /// Index into `looks`.
    var style = 0

    static let numbers = 1...99

    /// Where you are in a match's roster: the first outside hitter.
    static let id = AthleteID(team: .home, index: 1)
    /// Where Sloane is.
    static let rivalID = AthleteID(team: .away, index: 1)

    private struct Look {
        var skin: Int, hair: PlayerLook.HairStyle, color: Int, gear: PlayerLook.Gear, shoes: Int, build: PlayerLook.Build
    }

    private static let mens: [Look] = [
        Look(skin: 4, hair: .crop, color: 0, gear: [.headband, .kneePads], shoes: 2, build: .average),
        Look(skin: 8, hair: .locs, color: 0, gear: [.kneePads, .armSleeves], shoes: 0, build: .average),
        Look(skin: 1, hair: .crop, color: 3, gear: [.kneePads], shoes: 3, build: .lean),
        Look(skin: 6, hair: .afro, color: 1, gear: [.headband, .darkGear], shoes: 4, build: .average),
        Look(skin: 2, hair: .ponytail, color: 4, gear: [.kneePads, .darkGear], shoes: 2, build: .broad),
        Look(skin: 9, hair: .buzz, color: 0, gear: [.armSleeves, .kneePads], shoes: 2, build: .broad),
    ]
    private static let womens: [Look] = [
        Look(skin: 7, hair: .locs, color: 0, gear: [.headband, .kneePads], shoes: 2, build: .average),
        Look(skin: 3, hair: .ponytail, color: 1, gear: [.kneePads, .armSleeves], shoes: 0, build: .average),
        Look(skin: 1, hair: .bun, color: 3, gear: [.kneePads], shoes: 3, build: .lean),
        Look(skin: 8, hair: .afro, color: 0, gear: [.headband, .darkGear], shoes: 4, build: .average),
        Look(skin: 2, hair: .ponytail, color: 4, gear: [.kneePads, .darkGear], shoes: 2, build: .average),
        Look(skin: 5, hair: .crop, color: 2, gear: [.armSleeves, .kneePads], shoes: 2, build: .broad),
    ]

    private static func looks(_ g: GameType) -> [Look] { g == .mens ? mens : womens }
    static let styles = mens.count

    private static func wrap(_ i: Int, _ n: Int) -> Int { ((i % n) + n) % n }

    mutating func nextStyle(_ by: Int) { style = Self.wrap(style + by, Self.styles) }

    mutating func nextNumber(_ by: Int) {
        number = Self.wrap(number - 1 + by, Self.numbers.count) + 1
    }

    private var chosen: Look { Self.looks(gameType)[Self.wrap(style, Self.styles)] }

    var look: PlayerLook {
        let l = chosen
        return PlayerLook(skinTone: l.skin, number: number, team: .home, hair: l.hair, hairColor: l.color, gear: l.gear,
                          shoeColor: l.shoes, build: l.build)
    }

    var heightM: Float { gameType == .mens ? 1.93 : 1.82 }

    /// Your setter: small, loud, number 2.
    static func pip(_ g: GameType) -> PlayerLook {
        PlayerLook(skinTone: 5, number: 2, team: .home, hair: g == .mens ? .afro : .bun, hairColor: 4,
                   gear: [.kneePads, .headband], shoeColor: 3, build: .lean)
    }

    /// The rival: number 1, silver hair, dark sleeves.
    static func sloane(_ g: GameType) -> PlayerLook {
        PlayerLook(skinTone: 7, number: 1, team: .away, hair: g == .mens ? .locs : .ponytail, hairColor: 5,
                   gear: [.headband, .armSleeves, .darkGear], shoeColor: 1, build: .average)
    }

    /// `s` with you on the home side, and Sloane across the net if `rival`.
    func dressed(_ s: GameState, rival: Bool) -> GameState {
        var s = s
        Self.put(number, chosen.skin, heightM, at: Self.id, &s)
        if rival {
            let look = Self.sloane(gameType)
            Self.put(look.number, look.skinTone, gameType == .mens ? 1.98 : 1.87, at: Self.rivalID, &s)
        }
        return s
    }

    /// Two teammates never share a number: whoever had it takes the old one.
    private static func put(_ number: Int, _ skin: Int, _ height: Float, at id: AthleteID, _ s: inout GameState) {
        let team = id.team.rawValue
        if let other = s.rosters[team].athletes.firstIndex(where: { $0.number == number }), other != id.index {
            s.rosters[team].athletes[other].number = s.rosters[team].athletes[id.index].number
        }
        s.rosters[team].athletes[id.index].number = number
        s.rosters[team].athletes[id.index].skinTone = skin
        s.rosters[team].athletes[id.index].heightM = height
    }

    /// What the match's court draws in place of the roster's own looks.
    func looks(rival: Bool) -> [AthleteID: PlayerLook] {
        var out = [Self.id: look]
        if rival { out[Self.rivalID] = Self.sloane(gameType) }
        return out
    }
}
