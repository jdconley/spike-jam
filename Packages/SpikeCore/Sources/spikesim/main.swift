// spikesim: plays headless matches and prints their stats. Bot against bot
// by default. --humans home|both puts a simulated human ("ball", so every
// touch on their side) of skill --skill (0...1, default 0.7) on those sides,
// playing through real inputs; it prints their timing grades. --human T is
// the older stand-in: timing grade T on every home touch, without inputs.
//   spikesim [--matches N] [--seed S] [--game mens|womens] [--system 51|62]
//            [--tempo fast|faster|stupidfast] [--difficulty easy|medium|hard]
//            [--humans home|both] [--skill K] [--human T] [--catchup on|off]
//            [--bigplays all|pointsOnly|off] [--points N] [--winby N]
//            [--style twoThumbs|oneTap|masher] [--combofire N]
import SpikeCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

func fail(_ message: String) -> Never {
    print("spikesim: \(message)")
    print("usage: spikesim [--matches N] [--seed S] [--game mens|womens] [--system 51|62] [--tempo fast|faster|stupidfast]"
          + " [--difficulty easy|medium|hard] [--humans home|both] [--skill K] [--human T] [--catchup on|off]"
          + " [--bigplays all|pointsOnly|off] [--points N] [--winby N] [--style twoThumbs|oneTap|masher] [--combofire N]")
    exit(2)
}

/// A simulated human playing every touch on one side with the same timing.
struct FixedTiming: TouchSource {
    let side: TeamSide
    let timing: Float

    func quality(for c: PendingContact, _ s: GameState, rng: inout SeededRNG) -> Float? {
        c.team == side ? timing : nil
    }
}

var count = 100
var settings = MatchSettings()
var human: FixedTiming?
var humanSides: [TeamSide] = []
var skill: Float = 0.7
var style = SimHuman.Style.twoThumbs
var args = CommandLine.arguments.dropFirst()
while let flag = args.popFirst() {
    guard let value = args.popFirst() else { fail("\(flag) needs a value") }
    switch flag {
    case "--matches":
        guard let n = Int(value), n > 0 else { fail("bad --matches \(value)") }
        count = n
    case "--seed":
        guard let n = UInt64(value) else { fail("bad --seed \(value)") }
        settings.seed = n
    case "--game":
        guard let g = GameType(rawValue: value) else { fail("bad --game \(value)") }
        settings.gameType = g
    case "--system":
        let system: OffenseSystem
        switch value {
        case "51": system = .fiveOne
        case "62": system = .sixTwo
        default: fail("bad --system \(value)")
        }
        settings.teams = settings.teams.map { TeamSettings(system: system, startingRotation: $0.startingRotation) }
    case "--tempo":
        switch value {
        case "fast": settings.tempo = .fast
        case "faster": settings.tempo = .faster
        case "stupidfast": settings.tempo = .stupidFast
        default: fail("bad --tempo \(value)")
        }
    case "--difficulty":
        guard let d = Difficulty(rawValue: value) else { fail("bad --difficulty \(value)") }
        settings.difficulty = d
    case "--human":
        guard let t = Float(value), (0...1).contains(t) else { fail("bad --human \(value)") }
        human = FixedTiming(side: .home, timing: t)
        settings.humanSides = [.home]
    case "--humans":
        switch value {
        case "home": humanSides = [.home]
        case "both": humanSides = [.home, .away]
        default: fail("bad --humans \(value)")
        }
    case "--skill":
        guard let k = Float(value), (0...1).contains(k) else { fail("bad --skill \(value)") }
        skill = k
    case "--catchup":
        guard value == "on" || value == "off" else { fail("bad --catchup \(value)") }
        settings.catchUp = value == "on"
    case "--bigplays":
        guard let m = BigPlayMode(rawValue: value) else { fail("bad --bigplays \(value)") }
        settings.bigPlays = m
    case "--points", "--winby":
        guard let n = Int(value), n > 0 else { fail("bad \(flag) \(value)") }
        if flag == "--points" { settings.pointsToWin = n } else { settings.winBy = n }
    case "--combofire":
        guard let n = Int(value), n > 0 else { fail("bad --combofire \(value)") }
        settings.comboFire = n
    case "--style":
        guard let s = SimHuman.Style(rawValue: value) else { fail("bad --style \(value)") }
        style = s
    default:
        fail("unknown flag \(flag)")
    }
}

let sims = humanSides.enumerated().map { i, side in
    SimHuman(id: HumanID(raw: UInt8(i + 1)), team: side, skill: skill, style: style)
}
let stats = runMatches(settings, count: count, touches: human, humans: sims)
func fmt(_ x: Double) -> String {
    let scaled = (x * 1000).rounded() / 1000
    return "\(scaled)"
}
print("game: \(settings.gameType.rawValue)")
print("system: \(settings.team(.home).system.rawValue)")
print("tempo: \(settings.tempo.rawValue)")
print("seed: \(settings.seed)")
print("difficulty: \(settings.difficulty.rawValue)")
if let human {
    print("human: home, timing \(human.timing), catch-up \(settings.catchUp ? "on" : "off")")
}
if !sims.isEmpty {
    let sides = humanSides.map { $0 == .home ? "home" : "away" }.joined(separator: " and ")
    print("humans: \(sides), \(style.rawValue), skill \(skill), through inputs, catch-up \(settings.catchUp ? "on" : "off")")
}
print("matches: \(stats.matches)")
print("rallies: \(stats.rallies)")
print("touches: \(stats.touches)")
print("sideOuts: \(stats.sideOuts)")
print("aces: \(stats.aces)")
print("serviceErrors: \(stats.serviceErrors)")
print("kills: \(stats.kills)")
print("attackErrors: \(stats.attackErrors)")
print("handlingErrors: \(stats.handlingErrors)")
print("blocks: \(stats.blocks)")
print("serves: \(stats.serves)")
print("attacks: \(stats.attacks)")
print("digs: \(stats.digs)")
print("blockTouches: \(stats.blockTouches)")
print("tips: \(stats.tips)")
print("shots: " + [Shot.power, .tip, .roll, .tool].map { "\($0) \(stats.shots[$0] ?? 0) (\(fmt(stats.killRate($0))) kills)" }.joined(separator: ", "))
print("unfinished: \(stats.unfinished)")
print("invariantFailures: \(stats.invariantFailures)")
print("overlapViolations: \(stats.overlapViolations)")
print("lateSetters: \(stats.lateSetters)")
print("droppedForReach: \(stats.droppedForReach)")
print("sets: " + stats.setCalls.sorted { $0.value > $1.value }.map { "\($0.key.display) \($0.value)" }.joined(separator: ", "))
print("drops: " + stats.drops.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) \($0.value)" }.joined(separator: ", "))
print("errors: " + stats.errors.sorted { $0.key.rawValue < $1.key.rawValue }.map { kind, byError in
    "\(kind.rawValue) " + byError.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) \($0.value)" }.joined(separator: "/")
}.joined(separator: ", "))
if !sims.isEmpty {
    let total = stats.grades.values.reduce(0, +)
    print("grades (\(total)): " + Grade.allCases.map { "\($0.rawValue) \(fmt(stats.gradeRate($0) * 100))%" }.joined(separator: ", "))
}
print("fires: \(stats.fires)")
for side in TeamSide.allCases {
    let i = side.rawValue, n = stats.matchesWithFire[i], r = stats.ralliesOnFire[i]
    print("fire, \(side == .home ? "home" : "away"): in \(fmt(Double(n) / Double(stats.matches) * 100))% of matches, \(fmt(Double(stats.firesBySide[i]) / Double(stats.matches))) a match, first after "
        + "\(n == 0 ? "-" : fmt(Double(stats.ralliesToFire[i]) / Double(n))) rallies; rallies won on fire \(r == 0 ? "-" : fmt(Double(stats.ralliesWonOnFire[i]) / Double(r))) of \(r)")
}
print("rallies a match: \(fmt(Double(stats.rallies) / Double(stats.matches)))")
if settings.bigPlays != .off {
    print("bigPlays a match: " + BigPlay.Kind.allCases.map { "\($0.rawValue) \(fmt(Double(stats.bigPlays[$0] ?? 0) / Double(stats.matches)))" }.joined(separator: ", "))
    print("bigPlays a rally: " + BigPlay.Kind.allCases.map { "\($0.rawValue) \(fmt(Double(stats.bigPlays[$0] ?? 0) / Double(stats.rallies)))" }.joined(separator: ", "))
    print("midRallyBigPlays a rally: \(fmt(stats.midRallyBigPlays))")
    print("ralliesWithGreatDig: \(fmt(Double(stats.ralliesWithGreatDig) / Double(stats.rallies)))")
    print("hardDigs: \(stats.hardDigs), great \(stats.greatDigSlack.values.reduce(0, +))")
    for (human, name) in [(true, "human's team"), (false, "AI")] {
        let byQuality = stats.hardDigQuality[human] ?? [:]
        func share(_ q: Int) -> String { fmt(Double(byQuality.filter { $0.key >= q }.values.reduce(0, +)) / Double(stats.matches)) }
        print("hard digs a match, \(name), by quality: " + [50, 55, 60, 65, 70, 75, 80, 90].map { "\($0)+ \(share($0))" }.joined(separator: ", ")
            + "; great \(fmt(Double(stats.greatDigs[human] ?? 0) / Double(stats.matches)))")
    }
    print("greatDigSlack: " + stats.greatDigSlack.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: " "))
    print("dimes a match: \(fmt(Double(stats.dimes) / Double(stats.matches)))")
}
print("avgTouchesPerRally: \(fmt(stats.avgTouchesPerRally))")
print("serveErrorRate: \(fmt(stats.serveErrorRate))")
print("aceRate: \(fmt(stats.aceRate))")
print("killRate: \(fmt(stats.killRate))")
print("attackErrorRate: \(fmt(stats.attackErrorRate))")
print("tipRate: \(fmt(stats.tipRate))")
print("sideOutRate: \(fmt(stats.sideOutRate))")
print("avgMargin: \(fmt(stats.avgMargin))")
print("homeWinRate: \(fmt(stats.homeWinRate))")
print("bigLeads: home \(stats.bigLeads[0]) (lost \(stats.bigLeadsLost[0])), away \(stats.bigLeads[1]) (lost \(stats.bigLeadsLost[1]))")
exit(stats.invariantFailures > 0 || stats.unfinished > 0 || stats.overlapViolations > 0 ? 1 : 0)
