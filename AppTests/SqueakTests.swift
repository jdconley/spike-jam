import Foundation
import simd
import SpikeCore
import Testing
@testable import SpikeJam

/// Sneaker squeaks: only your own player's feet, at most two a possession.
@MainActor
@Suite struct SqueakTests {
    /// A rally state at `tick` with `id` moving at `vel`.
    static func moving(_ base: GameState, tick: Int, _ id: AthleteID, vel: Vec2) -> GameState {
        var s = base
        s.phase = .rally
        s.tick = tick
        s.motion[id]!.vel = vel
        return s
    }

    /// Only the athlete this phone's human plays as squeaks: nobody else's feet, and nothing in
    /// a match nobody plays.
    @Test func onlyYourOwnFeet() {
        let base = GameState(settings: MatchSettings())
        let mine = base.lineups[0].server(), theirs = base.lineups[1].server()
        // Both brake hard from a sprint.
        var a = Self.moving(base, tick: 100, mine, vel: Vec2(x: 5, z: 0))
        a.motion[theirs]!.vel = Vec2(x: -5, z: 0)
        var b = Self.moving(a, tick: 101, mine, vel: Vec2(x: 4.6, z: 0))
        b.motion[theirs]!.vel = Vec2(x: -4.6, z: 0)
        var squeaks = Squeaks()
        #expect(squeaks.detect(prev: a, cur: b, events: [], local: mine).map(\.athlete) == [mine])
        var other = Squeaks()
        #expect(other.detect(prev: a, cur: b, events: [], local: theirs).map(\.athlete) == [theirs])
        var nobody = Squeaks()
        #expect(nobody.detect(prev: a, cur: b, events: [], local: nil).isEmpty)
        // A steady run: nothing.
        var steady = Squeaks()
        let c = Self.moving(b, tick: 102, mine, vel: Vec2(x: 4.6, z: 0))
        #expect(steady.detect(prev: b, cur: c, events: [], local: mine).isEmpty)
        // Quieter far away.
        #expect(Squeaks.volume(strength: 1, distance: 3) > 3 * Squeaks.volume(strength: 1, distance: 22))
    }

    /// At most two a possession, the cooldown between them; the ball going over the net starts
    /// a new possession.
    @Test func twoAPossessionAtMost() {
        let mine = GameState(settings: MatchSettings()).lineups[0].server()
        var s = GameState(settings: MatchSettings())
        s.phase = .rally
        // The ball on the home side the whole time.
        s.ball = Flight.make(from: Vec3(x: -3, y: 3, z: 0), to: Vec3(x: -4, y: 0, z: 0), duration: 100, startTime: 0)
        var squeaks = Squeaks()
        var heard: [Int] = []
        // A hard stop every half second for ten seconds.
        for k in 0..<20 {
            let t = 60 + k * 30
            let a = Self.moving(s, tick: t - 1, mine, vel: Vec2(x: 5, z: 0))
            let b = Self.moving(s, tick: t, mine, vel: Vec2(x: 4.6, z: 0))
            if !squeaks.detect(prev: a, cur: b, events: [], local: mine).isEmpty { heard.append(t) }
        }
        #expect(heard.count == Squeaks.perPossession)
        #expect(Double(heard[1] - heard[0]) * Tuning.dt >= Squeaks.cooldown)
        // The ball goes over: a new possession.
        let a = Self.moving(s, tick: 2000, mine, vel: Vec2(x: 5, z: 0))
        var b = Self.moving(s, tick: 2001, mine, vel: Vec2(x: 4.6, z: 0))
        b.ball = Flight.make(from: Vec3(x: 3, y: 3, z: 0), to: Vec3(x: 4, y: 0, z: 0), duration: 100, startTime: 0)
        #expect(squeaks.detect(prev: a, cur: b, events: [], local: mine).count == 1)
    }

    /// The plant into a jump, a dive and a hard landing squeak; a little hop's landing doesn't.
    @Test func plantsDivesAndHardLandings() {
        let p = Motion(pos: Vec2(x: -5, z: 0))
        var jump = p
        jump.jump = Jump(startTick: 10, durationTicks: 40, height: 0.8)
        #expect(Squeaks.footwork(p, jump, from: 9, to: 10, inRally: true) == 1)
        #expect(Squeaks.footwork(jump, jump, from: 49, to: 50, inRally: true) == 0.6)
        var hop = p
        hop.jump = Jump(startTick: 10, durationTicks: 20, height: 0.2)
        #expect(Squeaks.footwork(hop, hop, from: 29, to: 30, inRally: true) == nil)
        var dive = p
        dive.gait = .dive
        #expect(Squeaks.footwork(p, dive, from: 9, to: 10, inRally: true) == 0.9)
    }

    /// Over a solo match the local player squeaks now and then: never more than two a rally on
    /// average, most possessions none or one.
    @Test func fewOverAMatch() {
        var squeaks = Squeaks()
        var count = 0, rallies = 0, possessions = 0
        var prev: GameState?
        var side: Bool?
        playSolo(local: .home, seed: 4, seconds: 240) { s, events, ownership in
            defer { prev = s }
            guard let p = prev else { return }
            rallies += events.filter { if case .point = $0 { true } else { false } }.count
            if let f = s.ball {
                let home = f.position(at: s.time).x < 0
                if home != side { possessions += 1 }
                side = home
            } else {
                side = nil
            }
            let felt = events.map { FeltEvent(event: $0) }
            count += squeaks.detect(prev: p, cur: s, events: felt, local: ownership.controlled(in: s)).count
        }
        #expect(rallies > 10)
        // About one a possession at most, on average: most have none or one.
        #expect(count > 0 && Double(count) <= Double(possessions), "\(count) squeaks in \(possessions) possessions")
    }
}
