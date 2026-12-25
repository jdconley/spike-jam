import Foundation
import simd
import SpikeArt
import SpikeCore
import Testing
@testable import SpikeJam

private typealias O = Officiating

/// A flight that comes down at `to` (x, z), ending at `end` seconds.
private func landing(_ x: Float, _ z: Float, end: Double = 10) -> Flight {
    Flight.make(from: Vec3(x: 0, y: 3, z: 0), to: Vec3(x: x, y: 0, z: z), duration: 1, startTime: end - 1)
}

@MainActor
@Suite struct OfficialsTests {
    // MARK: Calls

    @Test func faultsMapToTheRealSignals() {
        let home = TeamSide.home, away = TeamSide.away
        // A kill lands in the away court: ball in, pointed at that court.
        #expect(O.call(winner: home, reason: .kill, error: nil, landing: Vec2(x: 5, z: 1))
            == O.Call(winner: home, fault: .ballIn(.away), bySecond: false, verdict: .in))
        // An ace drops in the home court.
        #expect(O.call(winner: away, reason: .ace, error: nil, landing: Vec2(x: -7, z: 2)).fault == .ballIn(.home))
        // Long or wide: ball out.
        let out = O.call(winner: away, reason: .attackError, error: (.attack, home, .out), landing: Vec2(x: 9.8, z: 0))
        #expect(out.fault == .ballOut && out.verdict == .out)
        #expect(O.call(winner: home, reason: .serviceError, error: (.serve, away, .out), landing: nil).fault == .ballOut)
        // Off the block and out, or a shanked pass: ball touched.
        #expect(O.call(winner: home, reason: .kill, error: (.block, away, .tooled), landing: Vec2(x: 10, z: 1))
            == O.Call(winner: home, fault: .ballTouched, bySecond: false, verdict: .touched))
        #expect(O.call(winner: away, reason: .ace, error: (.receive, home, .shank), landing: Vec2(x: -5, z: 5.5)).fault
            == .ballTouched)
        // A serve into the net: the net, on the server's side.
        #expect(O.call(winner: home, reason: .serviceError, error: (.serve, away, .net), landing: Vec2(x: 0.05, z: 1))
            == O.Call(winner: home, fault: .net(.away), bySecond: false, verdict: nil))
        // An attack into the net drops on the hitter's side.
        #expect(O.call(winner: away, reason: .attackError, error: (.attack, home, .net), landing: Vec2(x: -0.05, z: 1)).fault
            == .ballIn(.home))
        // A lifted or double-touched set: double contact, nothing for the line judges.
        #expect(O.call(winner: away, reason: .handlingError, error: (.set, home, .doubleContact), landing: Vec2(x: -1, z: 1))
            == O.Call(winner: away, fault: .doubleContact, bySecond: false, verdict: nil))
        // A stuff block lands in the hitter's court.
        #expect(O.call(winner: home, reason: .block, error: (.attack, away, .blockedStuff), landing: Vec2(x: 1.5, z: 0)).fault
            == .ballIn(.away))
        // An overpass that drops untouched is just a ball in.
        #expect(O.call(winner: away, reason: .kill, error: (.dig, home, .overpass), landing: Vec2(x: -4, z: 0)).fault
            == .ballIn(.home))
    }

    /// Each line judge flags only balls by their own lines: A has the home end line and the
    /// z = −4.5 sideline, B the away end line and the z = +4.5 sideline.
    @Test func lineJudgesWatchTheirOwnLines() {
        // In, near A's end line; near B's sideline; in the middle (nobody).
        #expect(O.lineSignal(.lineA, verdict: .in, landing: Vec2(x: -8.6, z: 0)) == .flagIn)
        #expect(O.lineSignal(.lineB, verdict: .in, landing: Vec2(x: -8.6, z: 0)) == nil)
        #expect(O.lineSignal(.lineB, verdict: .in, landing: Vec2(x: -3, z: 4.2)) == .flagIn)
        #expect(O.lineSignal(.lineA, verdict: .in, landing: Vec2(x: -3, z: 4.2)) == nil)
        #expect(O.lineSignal(.lineA, verdict: .in, landing: Vec2(x: 4, z: 0)) == nil)
        #expect(O.lineSignal(.lineB, verdict: .in, landing: Vec2(x: 4, z: 0)) == nil)
        // Out long of the away end: B. Wide of the far sideline: A.
        #expect(O.lineSignal(.lineB, verdict: .out, landing: Vec2(x: 9.9, z: -2)) == .flagOut)
        #expect(O.lineSignal(.lineA, verdict: .out, landing: Vec2(x: 9.9, z: -2)) == nil)
        #expect(O.lineSignal(.lineA, verdict: .out, landing: Vec2(x: 3, z: -5.4)) == .flagOut)
        // Out at a corner: both lines crossed are the same judge's.
        #expect(O.lineSignal(.lineA, verdict: .out, landing: Vec2(x: -9.5, z: -5)) == .flagOut)
        #expect(O.lineSignal(.lineB, verdict: .out, landing: Vec2(x: -9.5, z: -5)) == nil)
        // Touched and out.
        #expect(O.lineSignal(.lineB, verdict: .touched, landing: Vec2(x: -6, z: 5.8)) == .flagTouched)
        // Referees have no flags.
        #expect(O.lineSignal(.first, verdict: .out, landing: Vec2(x: 9.9, z: 0)) == nil)
    }

    /// The first referee faces the court from the far side, home on their right; the second
    /// faces them across it, home on their left.
    @Test func armsPointAtTheRightTeam() {
        #expect(!O.usesLeftArm(.first, toward: .home))
        #expect(O.usesLeftArm(.first, toward: .away))
        #expect(O.usesLeftArm(.second, toward: .home))
        #expect(!O.usesLeftArm(.second, toward: .away))
        let a = O.action(.teamToServe(.away), by: .first, progress: 0)
        #expect(a == O.Action(pose: .teamToServe, phase: 0, mirrored: true))
        #expect(O.action(.ballIn(.home), by: .first, progress: 0.5).mirrored == false)
        #expect(O.action(.flagOut, by: .lineA, progress: 0).pose == .flagOut)
    }

    // MARK: Timeline

    /// A match between rallies (no serve to wave in).
    static func deadBall() -> GameState {
        var s = GameState(settings: MatchSettings())
        s.phase = .deadBall(untilTick: 1_000_000)
        return s
    }

    @Test func pointThenTeamToServeThenFault() {
        var logic = O()
        let s = Self.deadBall()
        let t = 10.0
        let events = [FeltEvent(event: .touched(.attack, s.lineups[0].server(), quality: 0.9)),
                      FeltEvent(event: .erred(.attack, s.lineups[0].server(), .out))]
        _ = logic.observe(events, in: s, at: t - 0.6)
        _ = logic.observe([FeltEvent(event: .point(.away, .attackError), incoming: landing(9.7, -1, end: t))], in: s, at: t)
        // The first referee: team to serve (away, on their left), then ball out.
        #expect(logic.action(.first, in: s, at: t + 0.05).pose == .stand)
        #expect(logic.action(.first, in: s, at: t + 0.5) == O.Action(pose: .teamToServe, phase: logic.action(.first, in: s, at: t + 0.5).phase, mirrored: true))
        #expect(logic.action(.first, in: s, at: t + 0.2 + O.hold + 0.3).pose == .ballOut)
        #expect(logic.action(.first, in: s, at: t + 0.2 + 2 * O.hold + 0.1).pose == .stand)
        // The second referee mirrors the team to serve, with their right arm.
        let second = logic.action(.second, in: s, at: t + 0.6)
        #expect(second.pose == .teamToServe && !second.mirrored)
        // The ball went long of the away end: line judge B flags it out at once, A doesn't.
        #expect(logic.action(.lineB, in: s, at: t + 0.1).pose == .flagOut)
        #expect(logic.action(.lineA, in: s, at: t + 0.1).pose == .stand)
        #expect(logic.action(.lineB, in: s, at: t + O.flagHold + 0.1).pose == .stand)
    }

    @Test func faultForTheSecondRefereeIsTheirsToShow() {
        var logic = O()
        logic.schedule(O.Call(winner: .home, fault: .netTouch(.away), bySecond: true, verdict: nil), landing: nil,
                       matchOver: false, at: 0)
        let s = Self.deadBall()
        #expect(logic.action(.second, in: s, at: 0.5).pose == .netSide)
        #expect(logic.action(.second, in: s, at: 0.3 + O.hold).pose == .teamToServe)
        // The first referee shows only the team to serve.
        let firstPoses = stride(from: 0.0, to: 4, by: 0.1).map { logic.action(.first, in: s, at: $0).pose }
        #expect(Set(firstPoses) == [.stand, .teamToServe])
    }

    @Test func matchPointEndsOnEndOfMatch() {
        var logic = O()
        let s = Self.deadBall()
        _ = logic.observe([FeltEvent(event: .point(.home, .kill), incoming: landing(4, 0, end: 3)),
                           FeltEvent(event: .matchWon(.home))], in: s, at: 3)
        #expect(logic.action(.first, in: s, at: 3.5).pose == .ballIn)
        #expect(logic.action(.first, in: s, at: 3.3 + O.hold).pose == .endOfSet)
        #expect(logic.action(.second, in: s, at: 3.5).pose == .handsBehind)
    }

    /// The serve is whistled in once the line-ups form, after the last signal and before the
    /// serve can go (bots serve the moment the line-ups' time is up).
    @Test func serveIsWhistledInBeforeTheServe() {
        var s = GameState(settings: MatchSettings())
        guard case .preServe(let until) = s.phase else {
            Issue.record("a bot match opens on the line-ups")
            return
        }
        var logic = O()
        var whistles: [Double] = []
        var served = false
        while !served && s.tick < 600 {
            let events = step(&s, inputs: [])
            served = events.contains { if case .served = $0 { true } else { false } }
            if logic.observe(events.map { FeltEvent(event: $0) }, in: s, at: s.time) { whistles.append(s.time) }
        }
        #expect(served)
        #expect(whistles.count == 1)
        #expect(whistles[0] <= Double(until) * Tuning.dt - O.serveLead + 1e-9)
        let wave = logic.action(.first, in: s, at: whistles[0] + 0.3)
        #expect(wave.pose == .authorizeServe && wave.mirrored == O.usesLeftArm(.first, toward: s.score.serving))
    }

    /// A whole bot match: every rally ends in a call, every serve is whistled in exactly once,
    /// and the officials' signals never overlap the next serve's wave.
    @Test func everyRallyAndServeOfAMatch() {
        var settings = MatchSettings()
        settings.seed = 3
        var s = GameState(settings: settings)
        var logic = O()
        var serves = 0, whistles = 0, points = 0
        var pending = false
        for _ in 0..<(60 * 60 * 12) {
            let prev = s
            let events = step(&s, inputs: [])
            let felt = events.map { FeltEvent(event: $0, incoming: prev.ball, outgoing: s.ball) }
            for e in events {
                if case .served = e { serves += 1; #expect(pending, "served before the whistle"); pending = false }
                if case .point = e { points += 1 }
            }
            if logic.observe(felt, in: s, at: s.time) { whistles += 1; pending = true }
            if s.phase == .matchOver { break }
        }
        #expect(points > 20)
        #expect(serves == whistles && (0...1).contains(serves - points))
    }

    // MARK: Out of the way

    /// The ball, the players and the court are never behind an official from any gameplay camera:
    /// two solo matches (one per side) and a bot match, every shot the director picks, plus a high
    /// three-quarter huddle view over each half from either sideline.
    @Test func officialsNeverBlockTheAction() {
        let net = CourtModel.menNetHeight
        var blocked: [String] = []
        func check(_ shot: CameraShot, _ points: [SIMD3<Float>], _ what: String) {
            for p in points {
                for o in Officiating.Official.allCases {
                    for (a, b, r) in Self.bodies(o, net: net) where Self.distance(shot.position, p, a, b) < r {
                        blocked.append("\(o) blocks \(p) from \(shot.position) (\(what))")
                    }
                }
            }
        }
        var floor: [SIMD3<Float>] = []
        for x in stride(from: Float(-8.9), through: 8.9, by: 0.6) {
            for z in stride(from: Float(-4.4), through: 4.4, by: 0.55) { floor.append([x, 0, z]) }
        }
        for local in [TeamSide.home, .away] {
            let director = CameraDirector()
            playSolo(local: local, seed: 11, seconds: 120) { s, events, ownership in
                director.ownership = ownership
                if !Self.arguing(s) { check(director.shot(for: s, events: events), Self.action(s), "\(local) solo") }
            }
            for side in [Float(-1), 1] {
                // A high three-quarter view over `local`'s half from either sideline.
                let shot = CameraShot(position: [-local.dir * 15, 10, side * 9], target: [-local.dir * 4.5, 0, 0], fov: 40)
                check(shot, floor.filter { $0.x * local.dir <= 0 }, "huddle \(local) \(side)")
            }
        }
        let director = CameraDirector()
        var settings = MatchSettings()
        settings.seed = 5
        var s = GameState(settings: settings)
        for _ in 0..<(60 * 120) {
            let events = step(&s, inputs: [])
            if !Self.arguing(s) { check(director.shot(for: s, events: events), Self.action(s), "autoplay") }
        }
        check(CameraDirector.wideSideline, floor, "wide")
        #expect(blocked.isEmpty, "\(blocked.count) blocked, e.g. \(blocked.prefix(3))")
        // And nobody stands in the court.
        for o in Officiating.Official.allCases {
            let p = Officiating.post(o, netHeight: net).position
            #expect(abs(p.x) > Court.halfLength + 1 || abs(p.z) > Court.halfWidth + 1, "\(o) is on the court")
        }
    }

    /// A player arguing a call with the first referee: the referee is the subject of that shot.
    static func arguing(_ s: GameState) -> Bool {
        if case .dispute = s.phase { return true }
        return false
    }

    /// The ball and every player, at the knees and the chest, on the court and the first metre
    /// around it (beyond that is the officials' own free zone: a shank flying at the second
    /// referee may pass them).
    static func action(_ s: GameState) -> [SIMD3<Float>] {
        var out: [SIMD3<Float>] = []
        if let f = s.ball {
            let p = f.position(at: s.time)
            out.append([p.x, p.y, p.z])
        }
        for m in s.motion.values {
            out.append([m.pos.x, 0.5, m.pos.z])
            out.append([m.pos.x, 1.4, m.pos.z])
        }
        return out.filter { abs($0.x) <= Court.halfLength + 1 && abs($0.z) <= Court.halfWidth + 1 }
    }

    /// Each official as capsules: a segment and a radius. The first referee comes with the stand;
    /// a line judge's raised flag reaches 2.3 m.
    static func bodies(_ o: Officiating.Official, net: Float) -> [(SIMD3<Float>, SIMD3<Float>, Float)] {
        let p = Officiating.post(o, netHeight: net).position
        let base = SIMD3<Float>(p.x, 0, p.z)
        switch o {
        case .first:
            return [(base, base + [0, p.y + 1.85, 0], 0.35)]
        case .second:
            return [(base, base + [0, 1.8, 0], 0.35)]
        case .lineA, .lineB:
            return [(base, base + [0, 2.3, 0], 0.35)]
        }
    }

    /// The distance between segments p0–p1 and q0–q1.
    static func distance(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ q0: SIMD3<Float>, _ q1: SIMD3<Float>) -> Float {
        let d1 = p1 - p0, d2 = q1 - q0, r = p0 - q0
        let a = simd_dot(d1, d1), e = simd_dot(d2, d2), f = simd_dot(d2, r)
        let c = simd_dot(d1, r), b = simd_dot(d1, d2)
        let denom = a * e - b * b
        var s: Float = denom > 1e-8 ? min(max((b * f - c * e) / denom, 0), 1) : 0
        var t = (b * s + f) / e
        if t < 0 {
            t = 0
            s = min(max(-c / a, 0), 1)
        } else if t > 1 {
            t = 1
            s = min(max((b - c) / a, 0), 1)
        }
        return simd_distance(p0 + d1 * s, q0 + d2 * t)
    }
}

@MainActor
@Suite struct SoundAndSqueakTests {
    @Test func whistlesEndRalliesAndTheMatch() {
        let cues = Sounds.cues(for: [FeltEvent(event: .point(.home, .kill))])
        #expect(cues == [.floor, .whistle(.rallyEnd), .crowd(level: 1)])
        let last = Sounds.cues(for: [FeltEvent(event: .point(.away, .attackError)), FeltEvent(event: .matchWon(.away))])
        #expect(last == [.floor, .whistle(.matchEnd), .crowd(level: 0.45)])
        // Touches don't whistle.
        let s = GameState(settings: MatchSettings())
        #expect(!Sounds.cues(for: [FeltEvent(event: .touched(.receive, s.lineups[0].server(), quality: 1))])
            .contains { if case .whistle = $0 { true } else { false } })
    }

    /// Nothing ambient hisses: the crowd, its hum, the floor and the net stay well below the old
    /// 4-sample-averaged white noise (0.5 on this measure; white noise is 2).
    @Test func noScratching() {
        let sounds = Synth.all()
        for name in ["bed", "crowd", "floor", "net", "ignite"] {
            let x = try! #require(sounds[name])
            #expect(Synth.hissiness(x) < 0.05, "\(name): \(Synth.hissiness(x))")
            #expect(x.allSatisfy { $0.isFinite && abs($0) <= 1 })
        }
        // The bed loops without a click: its end runs into its start.
        let bed = sounds["bed"]!
        #expect(abs(bed.last! - bed.first!) < 0.02)
        // Ball sounds unchanged in length.
        #expect(sounds["hitSoft"]!.count == Int(0.14 * Synth.rate))
    }

    @Test func whistleAndSqueaksAreInTheirBands() {
        let sounds = Synth.all()
        for name in ["whistleShort", "whistleServe", "whistleLong"] {
            let x = sounds[name]!
            // A tone near 3 kHz: (2π·3000/44100)² ≈ 0.18, with the harmonics a bit above.
            let h = Synth.hissiness(x)
            #expect(h > 0.12 && h < 0.4, "\(name): \(h)")
        }
        #expect(sounds["whistleLong"]!.count > sounds["whistleServe"]!.count)
        #expect(sounds["whistleServe"]!.count > sounds["whistleShort"]!.count)
        // The gym recordings ship in the app and load in the engine's format.
        for name in Sounds.squeakFiles {
            let b = try! #require(Sounds.recording(name), "\(name).caf")
            let seconds = Double(b.frameLength) / Sounds.sampleRate
            #expect(seconds > 0.1 && seconds < 0.4)
        }
    }
}

