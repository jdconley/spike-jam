import CoreGraphics
import Foundation
import RealityKit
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
        // A great dig's effect lays them out, and not before they've played it.
        #expect(bigPlays == .off || (m.contacts.contains { $0.isBig } && m.dives > 30))
        // Nor does the ball skip ahead as it's played.
        #expect(m.leap < 0.15, "\(m.leap)")
        // And nobody jumps there. A frame here is 1/120 s.
        #expect(m.fastest <= Reach.fastest / 120 + 0.001)
    }

    /// A human's touch that comes late: the ball waits on their hands, and leaves from there.
    @Test(arguments: [Tempo.fast, .stupidFast]) func waitsForALateTouch(tempo: Tempo) {
        var settings = MatchSettings()
        settings.tempo = tempo
        settings.seed = 5
        settings.bigPlays = .off
        let m = DrawnMatch(settings, skill: 0.4)
        m.play(seconds: 150)
        #expect(m.waits.count > 40)
        for gap in m.waits { #expect(gap > -0.1 && gap < 0.1) }
        #expect(m.leap < 0.15, "\(m.leap)")
        #expect(m.back < 0.05, "\(m.back)")
        // Nor does their serve jump as it's struck, early or late.
        #expect(m.struck.count > 3)
        for d in m.struck { #expect(d < 0.02, "\(d)") }
        #expect(m.fastest <= Reach.fastest / 120 + 0.001)
    }

    /// The Coach's serve isn't the passer's, though they had the ball last.
    @Test func coachServesTheirOwn() {
        var session = DrillSession(id: DrillID(.passing, .club), human: soloHuman, seed: 42)
        let client = LocalClientLoop(state: session.state) { s, _ in
            var inputs: [PlayerInput] = []
            if let p = s.pending, p.kind == .receive, p.owner != nil, s.step == s.contactStep(p) {
                inputs = [PlayerInput(human: soloHuman, tick: s.step, action: .tap(contact: p.id))]
            }
            let events = session.step(inputs: inputs)
            s = session.state
            return events
        }
        let scene = CourtScene(arView: ARView(frame: CGRect(x: 0, y: 0, width: 400, height: 200), cameraMode: .nonAR, automaticallyConfigureSession: false))
        var now = 1000.0, after = 0
        _ = client.advance(to: now)
        for _ in 0..<(120 * 40) {
            now += 1.0 / 120
            _ = client.advance(to: now)
            let s = client.current
            scene.drillCast = session.status.cast
            scene.update(prev: client.previous, cur: s, alpha: client.alpha, realTime: client.realTime)
            guard let f = s.ball, f.p0.x > Court.halfLength - 0.5, let last = s.lastTouch, last.team == .home, let b = scene.ballPosition else { continue }
            after += 1
            let t = SceneMapping.renderTime(prev: client.previous, cur: s, alpha: client.alpha)
            let place = SceneMapping.ballPosition(f, at: min(t, f.endTime))!
            #expect(simd_distance(b, place) < 0.3)
            #expect(scene.reaches[last]?.kind != .serve)
        }
        #expect(after > 60)
    }

    /// A phone that had the wrong player down for a ball, and is put right: they don't go on reaching for it.
    @Test func correctedReachIsOff() {
        var settings = MatchSettings()
        settings.seed = 3
        var s = GameState(settings: settings)
        while !(s.pending?.kind == .set && s.pending!.tick - s.tick < 8) { _ = step(&s, inputs: []) }
        let right = s.pending!.athlete!
        let wrong = s.motion.keys.first { $0.team == right.team && $0 != right }!
        var mistaken = s
        mistaken.pending!.athlete = wrong
        let scene = CourtScene(arView: ARView(frame: CGRect(x: 0, y: 0, width: 400, height: 200), cameraMode: .nonAR, automaticallyConfigureSession: false))
        scene.update(prev: mistaken, cur: mistaken, alpha: 1)
        #expect(scene.reaches[wrong] != nil && scene.reaches[right] == nil)
        scene.update(prev: s, cur: s, alpha: 1)
        #expect(scene.reaches[wrong] == nil && scene.reaches[right] != nil)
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
