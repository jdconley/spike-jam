import Foundation
import SpikeArt
import SpikeCore
import Testing
@testable import SpikeJam

@MainActor
@Suite struct ArgumentTests {
    static func dispute(_ call: Dispute.Call = .line, _ ending: Dispute.Ending = .holdsFirm, number: Int = 0,
                        roll: UInt32 = 12345, joiner: Bool = false) -> Dispute {
        Dispute(arguer: AthleteID(team: .home, index: 2), joiner: joiner ? AthleteID(team: .home, index: 3) : nil,
                call: call, ending: ending, number: number, roll: roll, startTick: 600)
    }

    /// About 20 seconds: each bubble 2–3 s, after the walk over, inside SpikeCore's scene.
    @Test func timing() {
        for call in [Dispute.Call.line, .touched, .net] {
            for ending in [Dispute.Ending.holdsFirm, .yellowCard, .stormsOff] {
                for number in 0..<Argument.scripts.count {
                    let beats = Argument.beats(for: Self.dispute(call, ending, number: number), jersey: 7, seed: 3)
                    #expect(beats.first!.start == Argument.walkOver)
                    #expect(beats.last!.end <= Tuning.disputeSeconds)
                    #expect(beats.last!.end > Tuning.disputeSeconds - 1)
                    for b in beats {
                        #expect(b.end - b.start >= 2 && b.end - b.start <= 3)
                        #expect(!b.text.isEmpty && !b.text.contains("{n}"))
                    }
                    for (a, b) in zip(beats, beats.dropFirst()) { #expect(abs(a.end - b.start) < 1e-9) }
                    // The player opens; the referee and the player go back and forth.
                    #expect(beats[0].speaker == .player)
                    #expect(beats.contains { $0.speaker == .referee })
                }
            }
        }
    }

    /// Each dispute of a match gets a different script; the same dispute plays the same.
    @Test func noRepeatsAndDeterministic() {
        for seed: UInt64 in 0..<20 {
            let picks = (0..<Disputes.maxPerMatch).map { Argument.scriptIndex(number: $0, seed: seed) }
            #expect(Set(picks).count == picks.count)
        }
        let a = Argument.beats(for: Self.dispute(roll: 99), jersey: 12, seed: 8)
        let b = Argument.beats(for: Self.dispute(roll: 99), jersey: 12, seed: 8)
        #expect(a == b)
        // Line variants change with the dispute's random bits.
        let texts = Set((0..<40).map { Argument.beats(for: Self.dispute(roll: UInt32($0) &* 2_654_435_761), jersey: 7, seed: 8)
            .map(\.text).joined() })
        #expect(texts.count > 3)
    }

    /// Endings: the yellow card comes with the whistle, the crowd's "ooooh" and the card held up;
    /// storming off kicks the floor.
    @Test func endings() {
        let card = Argument.beats(for: Self.dispute(.touched, .yellowCard), jersey: 7, seed: 1)
        let shown = card.first { $0.refPose == .yellowCard }
        #expect(shown?.whistle == true && shown?.ooh == true && shown?.speaker == .referee)
        #expect(shown?.text.contains("7") == true || shown?.text.contains("Yellow") == true)
        let storm = Argument.beats(for: Self.dispute(.net, .stormsOff), jersey: 7, seed: 1)
        #expect(storm.last?.kick == true && storm.last?.playerPose == .kick)
        let firm = Argument.beats(for: Self.dispute(.line, .holdsFirm), jersey: 7, seed: 1)
        #expect(!firm.contains { $0.whistle || $0.kick || $0.refPose == .yellowCard })
    }

    /// Kid-safe: grawlix only, nothing that spells a real swear.
    @Test func kidSafe() {
        var all: [String] = []
        for call in [Dispute.Call.line, .touched, .net] { all += Argument.openers(call) }
        for script in Argument.scripts { for line in script { all += line.variants } }
        for e in [Dispute.Ending.holdsFirm, .yellowCard, .stormsOff] { for line in Argument.ending(e) { all += line.variants } }
        let banned = ["damn", "hell", "crap", "suck", "stupid", "idiot", "dumb", "fat", "ugly", "shut up", "loser", "hate"]
        for text in all {
            let lower = text.lowercased()
            for word in banned { #expect(!lower.contains(word), "\"\(text)\" has \"\(word)\"") }
        }
        // And there is fake cursing, bleeped.
        #expect(all.contains { Argument.Beat(speaker: .player, text: $0, start: 0, end: 1, playerPose: .stand, refPose: .stand).isGrawlix })
        #expect(!Argument.Beat(speaker: .referee, text: "Rules are rules, #7.", start: 0, end: 1, playerPose: .stand,
                               refPose: .stand).isGrawlix)
    }

    /// The player plays the scene from the drawn state: a babble per bubble, once; the referee
    /// faces off with the player; nothing outside a dispute.
    @Test func playsFromTheState() {
        var s = GameState(settings: MatchSettings())
        var player = ArgumentPlayer()
        #expect(player.frame(s, at: 10).0 == nil)
        let d = Self.dispute(.line, .yellowCard, joiner: true)
        s.disputes.current = d
        s.phase = .dispute(untilTick: d.startTick + Int(Tuning.disputeSeconds * 60))
        let start = Double(d.startTick) * Tuning.dt
        // Walking over: no bubble yet.
        let (walk, quiet) = player.frame(s, at: start + 0.5)
        #expect(walk?.beat == nil && quiet.isEmpty)
        var babbles = 0
        var sawCard = false
        for k in 0..<400 {
            let t = start + Double(k) * 0.05
            let (f, cues) = player.frame(s, at: t)
            babbles += cues.filter { if case .babble = $0 { true } else { false } }.count
            if f?.officials[.first]?.pose == .yellowCard { sawCard = true }
            // At the stand (not yet walking back), the arguer acts out their lines.
            if let b = f?.beat, b.speaker == .player, t - start < Tuning.disputeSeconds - Tuning.disputeWalkBack {
                #expect(f?.players[d.arguer]?.pose == b.playerPose)
            }
        }
        let beats = Argument.beats(for: d, jersey: s.rosters[0][d.arguer].number, seed: s.settings.seed)
        #expect(babbles == beats.count)
        #expect(sawCard)
        // Its sounds are the argument group's (bar the whistle, the ooh and the kick).
        #expect(Sounds.Cue.babble(.referee).group == .argument && Sounds.Cue.bleep.group == .argument)
        #expect(Sounds.filter([.babble(.player), .bleep, .ooh], enabled: Set(SoundGroup.allCases).subtracting([.argument])) == [.ooh])
    }

    @Test func babbleIsWarmAndVaried() {
        let sounds = Synth.all()
        for v in Sounds.Voice.allCases {
            for k in 0..<Synth.babbleVariants {
                let x = try! #require(sounds["babble-\(v.rawValue)-\(k)"])
                #expect(x.count > Int(Synth.rate))
                #expect(Synth.hissiness(x) < 0.2)
            }
        }
        #expect(sounds["babble-player-0"] != sounds["babble-player-1"])
        #expect(Synth.hissiness(sounds["ooh"]!) < 0.05)
    }

    @Test func cardsOnTheScoreboard() {
        let line = ScoreLine(home: 3, away: 5, serving: .away, homeCards: [7], awayCards: [])
        #expect(line.cards(.home) == [7] && line.cards(.away).isEmpty)
    }
}
