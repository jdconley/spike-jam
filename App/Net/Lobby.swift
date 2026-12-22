import Foundation
import SpikeCore
import SpikeNet

/// The room on the same Wi-Fi, before and around a match: who's in, on which side, and what the
/// host picked. It goes on the same UDP connection as SpikeNet's packets, under its own first
/// byte, which SpikeNet's loops ignore. It's small and repeated (every quarter second), so it
/// needs nothing reliable: the newest copy is the room.
enum LobbyMessage: Codable, Equatable, Sendable {
    /// Guest → host, repeated until the guest is playing: who this phone is (a generated
    /// nickname, and a private token so a rejoin finds its old slot) and the side it picked.
    case join(nickname: String, token: UInt64, team: TeamSide, version: Int)
    /// Host → guest, repeated: the room as that guest sees it.
    case room(Room)
    /// Guest → host: left the lobby.
    case leave

    /// The first byte of every lobby packet (SpikeNet's is `Wire.format`).
    static let format: UInt8 = 0x4C

    func encoded() -> Data {
        var d = Data([Self.format])
        d.append((try? JSONEncoder().encode(self)) ?? Data())
        return d
    }

    static func decode(_ d: Data) -> LobbyMessage? {
        guard d.first == format else { return nil }
        return try? JSONDecoder().decode(LobbyMessage.self, from: d.dropFirst())
    }
}

/// The room as one phone sees it. A phone on an older build sends rooms without the newest choices, and
/// has to be understood: it's how it says it can't play with this one.
struct Room: Codable, Equatable, Sendable {
    struct Player: Codable, Equatable, Sendable, Identifiable {
        var nickname: String
        var team: TeamSide
        var isHost: Bool
        /// The phone this room went to.
        var isYou: Bool
        /// Heard from lately (in a match: not dropped).
        var connected: Bool
        var id: String { "\(isHost ? "h" : "g") \(nickname) \(team.rawValue)" }
    }

    var host: String
    var gameType: GameType
    var tempo: Tempo
    var difficulty: Difficulty
    /// Which big plays slow the match.
    var bigPlays: BigPlayMode
    var players: [Player]
    /// The match has started (a guest that isn't in it can still join, mid-match).
    var started: Bool
    /// Why this phone can't join: another version of the game, or the room is full.
    var refused: String?

    /// The phone's own team, if it's in the room.
    var you: Player? { players.first { $0.isYou } }

    /// What the two phones are to each other, for the lobby: teammates or opponents.
    static func relation(_ a: TeamSide, _ b: TeamSide) -> String {
        a == b ? "TEAMMATES" : "OPPONENTS"
    }
}

/// What a guest reads when it and the host have different versions (`Wire.version`): whose is older, and
/// where to update it. Phones on the App Store and on TestFlight play together, so it names both.
enum VersionMismatch {
    /// Every build up to 1.0 sent this, whichever phone was behind.
    static let before1_1 = "That phone has another version of Spike Jam. Update both from TestFlight."

    /// For a guest on version `guest` of the host called `host`, which is on another version, `version`.
    static func message(guest: Int, host: String, version: Int) -> String {
        guest < version
            ? "Your Spike Jam is older than \(host)'s. Update yours in the App Store, or in TestFlight if you're a tester. Then join again."
            : "\(host)'s Spike Jam is older than yours. They can update it in the App Store, or in TestFlight if they're a tester. Then join again."
    }

    /// Why `host` refused this phone, in today's words. A host that still says `before1_1` is on an older
    /// build than this one, so it's the one behind.
    static func reworded(_ why: String, host: String) -> String {
        why == before1_1 ? message(guest: 1, host: host, version: 0) : why
    }
}

extension Room {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host)
        gameType = try c.decode(GameType.self, forKey: .gameType)
        tempo = try c.decode(Tempo.self, forKey: .tempo)
        difficulty = try c.decode(Difficulty.self, forKey: .difficulty)
        bigPlays = (try? c.decode(BigPlayMode.self, forKey: .bigPlays)) ?? .off
        players = try c.decode([Player].self, forKey: .players)
        started = try c.decode(Bool.self, forKey: .started)
        refused = try c.decodeIfPresent(String.self, forKey: .refused)
    }
}
