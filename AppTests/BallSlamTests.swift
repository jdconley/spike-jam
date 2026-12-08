import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore
import SpikeNet
import Testing
@testable import SpikeJam

private let dt = Tuning.dt

@MainActor
@Suite struct BallSlamTests {
    /// Every way a ball can come down on either court.
    private func slams(_ each: (BallSlam, SIMD3<Float>, Bool) -> Void) {
        for side in [Float(1), -1] {
            for x in [Float(0.8), 2.8, 5, 8.9] {
                for z in [Float(-4.4), 0, 4.4] {
                    for speed in [Float(4), 14, 30, 44] {
                        for (down, across) in [(Float(0.3), Float(0)), (0.5, 0.5), (0.9, -0.4), (0.98, 0)] {
                            let flat = (1 - down * down).squareRoot()
                            let v = SIMD3<Float>(side * flat * cosf(across), -down, flat * sinf(across)) * speed
                            for high in [false, true] { each(BallSlam(spot: [side * x, 0, z], incoming: v, landTime: 20, high: high), v, high) }
                        }
                    }
                }
            }
        }
    }

    /// It squashes where it lands and nowhere else: flat at once, held, round as it goes.
    @Test func squashesOnlyAtTheLanding() {
        slams { b, _, _ in
            var flattest: Float = 1
            for k in 0...40 {
                let t = 20 + BallSlam.hold * Double(k) / 40
                guard t < 20 + BallSlam.hold, let d = b.drawn(at: t) else { continue }
                #expect(d.position.x == b.spot.x && d.position.z == b.spot.z)
                // It sits on the floor.
                #expect(abs(d.position.y - SceneMapping.ballRadius * d.scale.y) < 1e-4)
                flattest = min(flattest, d.scale.y)
                if (7...34).contains(k) { #expect((0.3...0.36).contains(d.scale.y) && (1.4...1.55).contains(d.scale.x)) }
                #expect(!b.isFlying(at: t))
            }
            #expect(flattest < 0.35 && flattest > 0.29)
            for k in 1...30 {
                guard let d = b.drawn(at: 20 + BallSlam.hold + Double(k) / 120) else { continue }
                #expect(d.scale.y >= 1 && d.scale.x <= 1, "never flat in the air")
                #expect(d.scale.y < 1.65 && d.scale.x > 0.7)
            }
        }
    }

    /// The path never jumps, goes the way the ball was going, up at once, fast, and out of the arena, and it's
    /// gone then.
    @Test func fliesOutOfTheArena() {
        slams { b, v, high in
            var last = b.drawn(at: 20)!, t = 20.0, top: Float = 0
            let fastest = simd_length(b.launch) + 10
            while let d = b.drawn(at: t) {
                #expect(simd_distance(d.position, last.position) <= fastest * Float(1.0 / 240) + 0.06, "a jump at \(t - 20)")
                #expect(d.position.y > 0)
                top = max(top, d.position.y)
                last = d
                t += 1.0 / 240
                if t > 30 { break }
            }
            #expect(t - 20 < 2 && b.drawn(at: t + 5) == nil, "gone by the huddle")
            #expect(abs(last.position.x) > BallSlam.out.x - 0.3 || abs(last.position.z) > BallSlam.out.y - 0.3, "\(last.position)")
            let across = SIMD2<Float>(b.launch.x, b.launch.z)
            #expect((9.9...20.1).contains(simd_length(across)) && b.launch.y >= (high ? 11 : 7))
            if hypot(v.x, v.z) > 0.6 { #expect(simd_dot(simd_normalize(across), simd_normalize(SIMD2<Float>(v.x, v.z))) > 0.999) }
            #expect(top > 2)
        }
        // A BOUNCE! goes higher than the same ball would, and a steeper ball higher than a flat one.
        func up(_ v: SIMD3<Float>, _ high: Bool) -> Float { BallSlam(spot: [5, 0, 0], incoming: v, landTime: 0, high: high).launch.y }
        #expect(up([12, -8, 0], true) > up([12, -8, 0], false))
        #expect(up([14, -20, 0], false) > up([14, -9, 0], false))
    }

    /// In a match: the drawn ball goes down its flight, squashes as slow as time gets, and leaves at full
    /// speed, without a jump; every effect has it, and the camera with it for a moment; nothing's left of it
    /// when the next serve has a ball.
    @Test(arguments: BigPlayEffects.effects(.power), [BigPlay.Kind.kill, .bounce])
    func inAMatch(id: EffectID, k: BigPlay.Kind) {
        let d = Drawing(Staged.play(k))
        d.plays.forced = id
        #expect(d.toPlay())
        guard let p = d.plays.play, p.slams else { Issue.record("\(k) doesn't slam"); return }
        var last: (at: SIMD3<Float>, t: Double)?
        var squashed = 0, seen = 0, flying = 0, landedStep: Int?, full: Int?
        var pulses: [Haptics.Pulse] = []
        let aspect = Float(874.0 / 402)
        func ball() -> Entity? { d.scene.root.children.first { $0.name == "ball" } }
        for _ in 0..<260 {
            if landedStep == nil, d.s.ball == nil { landedStep = d.s.step }
            if let at = d.scene.ballPosition {
                if let last {
                    let play = Float(d.scene.slam == nil ? dt : max(d.scene.slamTime - last.t, 0))
                    #expect(simd_distance(at, last.at) < 60 * play + 0.25, "a jump at step \(d.s.step)")
                }
                last = (at, d.scene.slam == nil ? 0 : d.scene.slamTime)
                let scale = ball()!.scale
                if scale.y < 0.5 {
                    squashed += 1
                    #expect(hypot(at.x - p.spot.x, at.z - p.spot.z) < 0.02 && at.y < 0.1)
                    #expect(d.s.slow.rate(atStep: d.client.realTime / dt) < 0.2)
                }
                if d.scene.isFlung {
                    flying += 1
                    if full == nil { full = d.s.step }
                    // The whole of the first frames, at least.
                    if let n = d.shot.project(at, aspect: aspect), abs(n.x) < 1, abs(n.y) < 1, d.plays.weight > 0.9 { seen += 1 }
                } else if d.scene.slam == nil {
                    #expect(scale == .one)
                }
            }
            pulses += d.plays.takePulses()
            if case .huddle = d.s.phase { break }
            if d.s.phase == .matchOver, d.scene.ballPosition == nil { break }
            d.frame()
        }
        #expect(squashed >= 8 && squashed <= 18, "\(squashed)")
        #expect(flying > 20 && d.scene.ballPosition == nil)
        #expect(seen >= 6, "in the picture as it leaves: \(seen) frames")
        if let landedStep, let full {
            #expect(abs(full - landedStep - Tuning.slamHoldSteps) <= 1)
            #expect(d.s.slow.rate(atStep: Double(landedStep + Tuning.slamHoldSteps + Tuning.slamBackSteps)) == 1)
        }
        // Yours is full strength.
        #expect(pulses == [.init(style: .heavy, intensity: 1), .init(style: .light, intensity: 0.6)])
        // On to the next serve's ball, whole.
        for _ in 0..<(20 * 60) where !CourtScene.isServeWaiting(d.s) && d.s.phase != .matchOver { d.frame() }
        if d.s.phase != .matchOver {
            #expect(d.scene.ballPosition != nil && d.scene.slam == nil && ball()!.scale == .one)
        }
    }

    /// A ball about to slam, whatever part of a tick it lands on: it goes down its flight, never back, never
    /// along the floor, and is on its spot at the drawn landing, not before.
    @Test func comesDown() {
        for part in stride(from: 0.02, through: 1, by: 0.07) {
            for (lead, down) in [(13, Float(3)), (13, 20), (6, 8), (3, 12)] {
                let tick = 300, end = (Double(tick) - 1 + part) * dt, seconds = 0.5
                let h = down * Float(seconds) - 4.9 * Float(seconds * seconds)
                let f = Flight.make(from: Vec3(x: 1, y: max(h, 0.5), z: 0), to: Vec3(x: 8, y: 0, z: 2), duration: seconds, startTime: end - seconds)
                let at = BallFall.landTime(tick: tick, f)
                #expect(abs(BallFall.landTime(tick: nil, f) - at) < 1e-9)
                let b = BallFall(flight: f, landTime: at, from: Double(tick - 1 - lead) * dt)
                let start = SceneMapping.ballPosition(f, at: b.from)!
                #expect(simd_distance(b.position(at: b.from), start) < 1e-3)
                var last = start
                for k in 1...200 {
                    let p = b.position(at: b.from + (at - b.from) * Double(k) / 200)
                    #expect(p.x >= last.x - 1e-4 && simd_distance(p, last) < 0.2)
                    if hypot(p.x - 8, p.z - 2) > 0.02 { #expect(p.y > SceneMapping.ballRadius, "along the floor, \(part) \(lead) \(down)") }
                    last = p
                }
                #expect(simd_distance(last, [8, SceneMapping.ballRadius, 2]) < 2e-3)
            }
        }
    }

    /// Frame by frame, at any frame rate: the smack, the thump, the dust and the "ooh" come with the first frame
    /// of the squash, the whoosh and the tap with the first in the air, and it's flat for a quarter of a second
    /// every time.
    @Test(arguments: [60.0, 120], [TeamSide.home, .away])
    func flatEveryTime(hz: Double, team: TeamSide) {
        for (k, watching) in [(BigPlay.Kind.kill, TeamSide.home), (.bounce, .home), (.kill, .away), (.bounce, .away)] {
            let d = Drawing(Staged.play(k, team: team, human: watching), side: watching, hz: hz)
            #expect(d.toPlay())
            guard let p = d.plays.play, p.slams else { Issue.record("\(k) \(team) doesn't slam"); continue }
            _ = d.plays.takeCues()
            _ = d.plays.takePulses()
            let ball = d.scene.root.children.first { $0.name == "ball" }!
            var frame = 0, flat = 0, at: [String: Int] = [:], thumps: [Haptics.Pulse] = [], cues: [Sounds.Cue] = []
            func first(_ what: String, _ now: Bool) { if now, at[what] == nil { at[what] = frame } }
            while d.s.bigPlay != nil {
                let heard = d.plays.takeCues(), felt = d.plays.takePulses()
                cues += heard
                thumps += felt
                first("squash", ball.isEnabled && ball.scale.y < 0.97)
                first("smack", heard.contains(.smack))
                first("ooh", heard.contains(.ooh))
                first("thump", felt.contains { $0.style == .heavy })
                first("dust", d.pool.dust.root.isEnabled)
                first("lands", d.s.ball == nil)
                first("air", d.scene.isFlung)
                first("whoosh", heard.contains(.fly))
                first("tap", felt.contains { $0.style == .light })
                if ball.isEnabled, ball.scale.y < 0.5 { flat += 1 }
                // Not along the floor first.
                if at["squash"] == nil, let b = d.scene.ballPosition, b.y < SceneMapping.ballRadius + 0.004 {
                    #expect(hypot(b.x - p.spot.x, b.z - p.spot.z) < 0.12)
                }
                d.frame()
                frame += 1
            }
            let name = "\(k) \(team) \(watching) \(hz): \(at) flat \(Double(flat) / hz)"
            guard let squash = at["squash"], let air = at["air"] else { Issue.record("\(name)"); continue }
            for what in ["smack", "ooh", "thump", "dust", "lands"] { #expect(at[what].map { abs($0 - squash) <= 1 } ?? false, "\(what) \(name)") }
            for what in ["whoosh", "tap"] { #expect(at[what] == air, "\(what) \(name)") }
            #expect((0.22...0.28).contains(Double(flat) / hz), "\(name)")
            #expect(thumps == [.init(style: .heavy, intensity: team == watching ? 1 : 0.7), .init(style: .light, intensity: 0.6)])
            #expect(cues.filter { $0 == .smack || $0 == .ooh || $0 == .fly } == [.smack, .ooh, .fly])
        }
    }

    /// A point's pulse makes way for the slam's, and only if that was felt; nobody to feel them, none.
    @Test func feltOnce() {
        let d = Drawing(Staged.play(.kill))
        #expect(d.toPlay())
        guard let p = d.plays.play else { return }
        let point = [FeltEvent(event: .point(p.athlete.team, .kill))]
        func feel() -> [Haptics.Pulse] { d.plays.feel(point, ownership: d.ownership, in: d.s) }
        // Not down yet, as drawn.
        #expect(feel() == [.init(style: .heavy, intensity: 1)])
        while !d.scene.isSlamDown { d.frame() }
        // The smack's, and the point's not again.
        #expect(feel() == [.init(style: .heavy, intensity: 1)])
        #expect(feel().isEmpty && d.plays.takePulses().isEmpty)
        while !d.scene.isFlung { d.frame() }
        #expect(feel() == [.init(style: .light, intensity: 0.6)])
        // A phone that comes back to it in the air heard and felt none of it: the point's own pulse.
        let late = BigPlayDirector(pool: d.pool)
        late.attach(to: d.scene.root)
        for _ in 0..<20 { d.frame() }
        _ = late.frame(d.s, realTime: d.client.realTime, scene: d.scene, base: d.base, localSide: .home, size: CGSize(width: 874, height: 402))
        let cues = late.takeCues()
        #expect(!cues.contains(.fly) && late.takePulses().isEmpty)
        if !cues.contains(.smack) { #expect(late.feel(point, ownership: d.ownership, in: d.s) == [.init(style: .heavy, intensity: 1)]) }
    }

    /// A correction that makes it another kind, in the squash or the air, is heard and felt no more.
    @Test(arguments: [4, 22])
    func correctedOnce(after: Int) {
        let d = Drawing(Staged.play(.kill))
        #expect(d.toPlay())
        _ = d.plays.takeCues()
        while !d.scene.isSlamDown { d.frame() }
        for _ in 0..<after { d.frame() }
        var cues = d.plays.takeCues(), pulses = d.plays.takePulses()
        func turned() -> GameState {
            var s = d.s
            s.bigPlays.newest?.kind = .bounce
            return s
        }
        for _ in 0..<60 {
            // What the client has, a frame on, corrected.
            _ = d.client.advance(to: { d.now += 1 / d.hz; return d.now }())
            d.draw(turned())
            cues += d.plays.takeCues()
            pulses += d.plays.takePulses()
        }
        #expect(cues.filter { $0 == .smack }.count == 1 && cues.filter { $0 == .ooh }.count == 1 && cues.filter { $0 == .fly }.count <= 1)
        #expect(pulses.filter { $0.style == .heavy }.count == 1 && pulses.filter { $0.style == .light }.count <= 1)
    }

    /// Taken back by a correction, in the squash or the air, it's where the state says, whole, at once; and a
    /// match that's left has none.
    @Test(arguments: [10, 40])
    func takenBack(after: Int) {
        let d = Drawing(Staged.play(.bounce))
        #expect(d.toPlay())
        while d.s.ball != nil { d.frame() }
        for _ in 0..<after { d.frame() }
        #expect(d.scene.slam != nil && d.scene.isFlung == (after == 40))
        let ball = d.scene.root.children.first { $0.name == "ball" }!
        let spot = d.scene.slam!.ball.spot
        // No play after all: it lies where it came down.
        var none = d.s
        none.bigPlays.newest = nil
        d.events = []
        d.draw(none)
        #expect(d.scene.slam == nil && ball.scale == .one && ball.isEnabled)
        #expect(hypot(ball.position.x - spot.x, ball.position.z - spot.z) < 0.01 && abs(ball.position.y - SceneMapping.ballRadius) < 1e-3)
        // Not down at all: it's in the air.
        var up = d.s
        up.bigPlays.newest = nil
        up.phase = .rally
        up.ball = Flight.make(from: Vec3(x: 3, y: 1, z: 0), to: Vec3(x: 1, y: 3, z: 1), duration: 1, startTime: up.time - 0.3)
        d.draw(up)
        #expect(d.scene.slam == nil && ball.scale == .one && ball.position.y > 1.2)
        // Another match.
        d.draw()
        d.draw(GameState(settings: { var m = MatchSettings(); m.seed = 77; return m }()))
        #expect(d.scene.slam == nil && ball.scale == .one)
    }

    /// Two phones on a lossy link draw the same one.
    @Test func twoPhones() {
        var settings = MatchSettings()
        settings.seed = 8
        settings.bigPlays = .all
        let net = SimNetwork(seed: 8)
        let host = net.endpoint()
        let server = ServerLoop(settings: settings, transport: host)
        var loops: [PredictingClientLoop] = []
        for k in 0..<2 {
            let end = net.endpoint()
            net.setLink(k == 0 ? .perfect : .init(oneWayDelay: 0.03, jitter: 0.01, loss: 0.01), between: end.id, and: host.id)
            let human = server.admit(end.id, team: k == 0 ? .home : .away)
            let sim = SimBox(SimHuman(id: human, team: k == 0 ? .home : .away, skill: 0.9, seed: UInt64(k + 1)))
            let loop = PredictingClientLoop(transport: end, server: host.id, human: human, settings: server.state.settings, startStep: server.state.step)
            loop.inputSource = { sim.sim.inputs(for: $0) }
            loops.append(loop)
        }
        var last: [Flight?] = [nil, nil], drawn: [[Int: BallSlam]] = [[:], [:]]
        var now = 0.0
        while now < 400 {
            now += 1.0 / 60
            net.advance(to: now)
            server.tick(now: now)
            net.advance(to: now)
            for k in 0..<2 {
                _ = loops[k].advance(to: now)
                let s = loops[k].current
                if let f = s.ball { last[k] = f }
                if s.ball == nil, let p = s.bigPlay, p.slams, let f = last[k] {
                    let v = f.velocity(at: f.endTime)
                    drawn[k][p.startStep] = BallSlam(spot: [p.spot.x, 0, p.spot.z], incoming: [v.x, v.y, v.z], landTime: f.endTime, high: p.kind == .bounce)
                }
            }
        }
        let both = Set(drawn[0].keys).intersection(drawn[1].keys)
        #expect(both.count >= 5 && both.count >= drawn[0].count - 1)
        for step in both {
            let a = drawn[0][step]!, b = drawn[1][step]!
            #expect(simd_distance(a.launch, b.launch) < 0.2 && simd_distance(a.spot, b.spot) < 0.02 && abs(a.landTime - b.landTime) < 1e-6)
        }
    }
}
