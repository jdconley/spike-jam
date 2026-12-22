import Foundation
import simd
import SpikeArt
import SpikeCore
import Testing
@testable import SpikeJam

/// The hands meet the ball: on the frame a touch is made, in real matches.
@MainActor
@Suite(.serialized) struct ReachTests {
    @Test(arguments: [(GameType.mens, Tempo.fast, BigPlayMode.off), (.mens, .faster, .off), (.mens, .stupidFast, .off),
                      (.womens, .fast, .off), (.womens, .faster, .off), (.womens, .stupidFast, .off), (.womens, .faster, .all)])
    func handsMeetTheBall(game: GameType, tempo: Tempo, bigPlays: BigPlayMode) {
        var settings = MatchSettings()
        settings.gameType = game
        settings.tempo = tempo
        settings.bigPlays = bigPlays
        settings.seed = 3
        let m = DrawnMatch(settings)
        m.play(seconds: 150)
        for kind in [Reach.Kind.serve, .pass, .set, .attack, .block] {
            for side in TeamSide.allCases where kind != .block {
                #expect(m.contacts.count { $0.kind == kind && $0.side == side } > 3, "\(kind) \(side)")
            }
            for c in m.contacts where c.kind == kind {
                // On the ball's skin: neither short of it nor through it. A block, or a dig at full stretch, gets
                // one hand there before the other.
                #expect(c.gaps.min()! > -0.08 && c.gaps.min()! < 0.08, "\(c)")
                #expect(c.gaps.max()! < (kind == .block || c.step > 2 ? 0.2 : 0.1), "\(c)")
                #expect(c.lowest >= 0, "\(c)")
                #expect(c.step <= Reach.longest + 0.01, "\(c)")
            }
        }
        // And nobody jumps there. A frame here is 1/120 s.
        #expect(m.fastest <= Reach.fastest / 120 + 0.001)
    }

    /// A pass is played from behind the ball, facing it; the rest facing the net.
    @Test func facesTheBall() {
        let pass = Reach(kind: .pass, ball: [-5, 0.8, 1], time: 0, incoming: [-12, 3])
        #expect(pass.facing(.home).x > 0 && pass.facing(.home).z < 0)
        #expect(Reach(kind: .pass, ball: .zero, time: 0).facing(.home).x > 0)
        for kind in [Reach.Kind.set, .attack, .serve, .block] {
            #expect(Reach(kind: kind, ball: .zero, time: 0, incoming: [9, 9]).facing(.away).x < 0)
        }
    }

    @Test func easesInAndOut() {
        var r = Reach(kind: .attack, ball: .zero, time: 10)
        #expect(r.weight(at: 9, r.kind.step) == 0 && r.weight(at: 10, r.kind.step) == 1 && r.weight(at: 11, r.kind.step) == 0)
        #expect(!r.isOver(at: 10.2) && r.isOver(at: 10.4))
        // News that's late starts from nothing all the same.
        r.known = 9.9
        #expect(r.weight(at: 9.9, r.kind.step) == 0)
    }

    /// Steps stay on the player's own side, and a pass's on the floor.
    @Test func stepsStayOnTheirSide() {
        for side in TeamSide.allCases {
            let own = -side.dir
            for kind in [Reach.Kind.pass, .set, .attack, .block] {
                let r = Reach(kind: kind, ball: [-own, 2, 0], time: 0)
                let at = SIMD3<Float>(own * 0.6, 0, 0)
                let d = r.step(from: at + [0, 2, 0], to: r.ball, at: at, lift: 0.3, side: side)
                #expect((at.x + d.x) * own >= 0.17, "\(kind) \(side)")
                #expect(kind != .pass || d.y == 0)
            }
        }
    }

    /// A bot's serve is tossed: the ball goes up from the hand, and it's struck where it comes to.
    @Test func botsToss() {
        var settings = MatchSettings()
        settings.seed = 3
        let m = DrawnMatch(settings)
        m.play(seconds: 60)
        #expect(m.tosses.count > 3)
        for t in m.tosses { #expect(t.rise > 0.8 && t.jump < 0.35, "\(t)") }
    }
}
