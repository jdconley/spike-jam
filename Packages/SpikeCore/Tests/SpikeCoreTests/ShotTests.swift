import Foundation
import Testing
@testable import SpikeCore

/// Sets in the air for a human front-row hitter, shared by the rate tests: against the AI's block,
/// and against a human's.
private let sets: [GameType: [GameState]] = Dictionary(uniqueKeysWithValues: GameType.allCases.map { ($0, setsInTheAir($0, count: 250)) })
private let humanBlocks: [GameType: [GameState]] = Dictionary(uniqueKeysWithValues: GameType.allCases.map {
    ($0, setsInTheAir($0, count: 150, blockedByHuman: true))
})

@Test(arguments: GameType.allCases) func toolBeatsTheBlockNotTheCourt(game: GameType) {
    let two = setsInTheAir(game, count: 40) { linedUp($0) >= 2 }
    let tool = scoreRate(two, toolAim), power = scoreRate(two, overTheBlock), open = scoreRate(two) { openZones($0)[0] }
    print("\(game) two blockers: PERFECT tool \(tool), power into them \(power), power to the open court \(open)")
    #expect(tool > power + 0.04)
    #expect(tool <= open)
    // And on average, whatever the block.
    let all = sets[game]!
    let toolAll = scoreRate(all, rolls: 10, toolAim), openAll = scoreRate(all, rolls: 10) { openZones($0)[0] }
    print("\(game) every set: PERFECT tool \(toolAll), power to the open court \(openAll)")
    #expect(toolAll <= openAll)
}

@Test(arguments: GameType.allCases) func toolIsDecidedByTiming(game: GameType) {
    let all = sets[game]!
    let perfect = scoreRate(all, rolls: 10, toolAim), good = scoreRate(all, rolls: 10, late: -0.1, toolAim)
    let early = scoreRate(all, rolls: 10, late: -0.2, toolAim), way = scoreRate(all, rolls: 10, late: -0.3, toolAim)
    print("\(game) tool PERFECT \(perfect), GOOD \(good), EARLY \(early), WAY EARLY \(way)")
    #expect(perfect > good + 0.04 && good > early + 0.04 && early > way + 0.04)
    // Off a block that is up and lined up it can come off the hands, be dug, or be stuffed.
    for late in [0, -0.1, -0.2] {
        var ends: [BlockOutcome: Int] = [:]
        for (k, s) in all.enumerated() {
            for i in 0..<4 {
                let o = playAttack(s, .tool, at: toolAim(s).spot, late: late, seed: UInt64(k * 4 + i) &* 0xD6E8_FEB8_6659_FD93)
                if let b = o.block { ends[b, default: 0] += 1 }
                if o.block == .tool { #expect(o.scored) }
                if o.block == .stuff { #expect(o.lost) }
            }
        }
        for b in [BlockOutcome.tool, .soft, .stuff] { #expect(ends[b, default: 0] > 10, "\(late): \(ends)") }
    }
}

@Test(arguments: GameType.allCases) func humanBlockAgainstATool(game: GameType) {
    let states = humanBlocks[game]!
    // PERFECT against PERFECT is about a coin flip.
    let perfect = scoreRate(states, jump: 0, toolAim)
    print("\(game) PERFECT jump against a PERFECT tool: \(perfect)")
    #expect((0.4...0.6).contains(perfect))
    // A worse jump, still up, is easier to tool.
    #expect(scoreRate(states, rolls: 10, jump: 0.1, toolAim) > perfect + 0.05)
    // No jump, or a badly timed one, and nobody beside them is no block up.
    let alone = states.filter { teammatesAtTheBall($0, within: 1.5).isEmpty }
    #expect(alone.count > 20)
    for jump in [nil, -0.3, 0.3] as [Double?] {
        let rate = scoreRate(alone, rolls: 10, jump: jump, toolAim)
        print("\(game) jump \(jump.map { "\($0)" } ?? "none"), alone: \(rate)")
        #expect(rate < 0.25)
        for (k, s) in alone.enumerated() {
            #expect(playAttack(s, .tool, at: toolAim(s).spot, jump: jump, seed: UInt64(k)).block == nil)
        }
    }
    // Nobody at all leaves the floor.
    print("\(game) never jumped, teammates wherever they are: \(scoreRate(states, rolls: 10, toolAim))")
    let grounded = scoreRate(sets[game]!, rolls: 10, grounded: true, toolAim)
    print("\(game) nobody up: \(grounded)")
    #expect(grounded < 0.25)
}

@Test(arguments: GameType.allCases) func aTeammateUpIsStillABlock(game: GameType) {
    // The human's blocker misses, but the teammate closing beside them is up and lined up: the tool
    // still has hands to hit.
    let double = setsInTheAir(game, count: 40, blockedByHuman: true) { !teammatesAtTheBall($0, within: 0.85).isEmpty }
    #expect(double.count >= 20)
    for jump in [nil, -0.3, 0.3] as [Double?] {
        var touched = 0
        for (k, s) in double.enumerated() {
            let o = playAttack(s, .tool, at: toolAim(s).spot, jump: jump, seed: UInt64(k) &* 0xD6E8_FEB8_6659_FD93)
            if let b = o.blocker {
                touched += 1
                // Theirs, not the hands that weren't there.
                #expect(teammatesAtTheBall(s, within: 1.2).contains(b))
            }
        }
        #expect(Double(touched) > 0.7 * Double(double.count), "\(touched) of \(double.count)")
    }
    let rate = scoreRate(double, toolAim)
    print("\(game) human MISS with a teammate up beside them: \(rate)")
    #expect((0.4...0.75).contains(rate))
}

// MARK: - Soft shots

@Test(arguments: GameType.allCases) func softShotsAreWorthAThumb(game: GameType) {
    // Against the medium AI, with nothing nudging it. PERFECT to the more open zone is a good play
    // (40-55%), clearly better than to the covered one, and better than GOOD, which beats EARLY.
    let states = setsInTheAir(game, count: 400, catchUp: false)
    for shot in [Shot.tip, .powerTip] {
        func rate(_ late: Double, open: Bool = true) -> Double {
            scoreRate(states, rolls: 6, late: late) { let z = openZones($0, shot); return open ? z[0] : z.last! }
        }
        let open = rate(0), covered = rate(0, open: false), good = rate(-0.1), early = rate(-0.2)
        print("\(game) \(shot): PERFECT open \(open), covered \(covered), GOOD open \(good), EARLY open \(early)")
        #expect((0.35...0.60).contains(open))
        #expect(covered < open - 0.12)
        #expect(good < open - 0.05 && early < good - 0.08)
    }
    // No push is decent, not the best.
    let auto = scoreRate(states, rolls: 6) { AutoAim.aim($0.pending!.id, .attack, shot: .tip, $0)! }
    print("\(game) soft with no push: \(auto)")
    #expect(auto > 0.2 && auto < scoreRate(states, rolls: 6) { openZones($0, .tip)[0] })
}

@Test func softShotsStillLookSoft() {
    // A PERFECT one is quicker than a bot's, but it goes up off the hand and is slower than any swing.
    for game in GameType.allCases {
        var seen = 0
        for (k, state) in sets[game]!.prefix(40).enumerated() {
            for (shot, d) in [(Shot.tip, PadDirection.left), (.powerTip, .upLeft)] {
                var s = atContact(state)
                s.rng = SeededRNG(seed: UInt64(k))
                let c = s.pending!
                let aim = AimPad.aim(.attack, shot: shot, d, side: .home, s)!
                var events: [GameEvent] = []
                for _ in 0..<3 where s.pending?.id == c.id {
                    events += step(&s, inputs: s.step == s.contactStep(c) ? [PlayerInput(human: h1, tick: s.contactStep(c), action:
                        .release(contact: c.id, aim: aim.spot, shot: shot))] : [])
                }
                guard events.contains(.shot(c.athlete!, shot)), let f = s.ball else { continue }
                seen += 1
                #expect(f.v0.y > 0.5, "\(game) \(shot) \(f.v0.y)")
                #expect(f.duration > 0.6)
            }
        }
        #expect(seen > 50)
    }
}

@Test func missedToolSailsOut() {
    // With no block up it often sails out, and says so.
    var out = 0, n = 0
    for (k, state) in sets[.mens]!.enumerated() {
        var s = state
        s.rng = SeededRNG(seed: UInt64(k))
        let c = s.pending!
        var events: [GameEvent] = []
        for _ in 0..<200 where !events.contains(where: { if case .point = $0 { true } else { false } }) {
            for id in s.motion.keys where id.team == .away { s.motion[id]!.jump = nil }
            let hit = PlayerInput(human: h1, tick: s.contactStep(c), action: .release(contact: c.id, aim: toolAim(state).spot, shot: .tool))
            events += step(&s, inputs: s.step == s.contactStep(c) ? [hit] : [])
        }
        guard events.contains(.shot(c.athlete!, .tool)) else { continue }
        n += 1
        if events.contains(.erred(.attack, c.athlete!, .out)) {
            out += 1
            #expect(events.contains(.point(.away, .attackError)))
        }
        #expect(s.notes.tool == nil)
    }
    #expect(n > 150)
    #expect((0.45...0.75).contains(Double(out) / Double(n)))
}

// MARK: - Dumps

/// A human's set off a pass, with `canDump` as wanted, two steps before its contact.
private func setComing(canDump: Bool, seed first: UInt64 = 1) -> GameState {
    for seed in first..<(first + 40) {
        var s = homeHuman(seed: seed)
        for _ in 0..<(60 * 60 * 10) where s.phase != .matchOver {
            _ = step(&s, inputs: perfectInputs(h1, s))
            if let c = s.pending, c.kind == .set, c.owner == h1, s.tick == c.tick - 2, AimPad.canDump(s, contact: c.id) == canDump {
                return s
            }
        }
    }
    fatalError("no such set")
}

private func dump(_ s: GameState, aim: Vec2?, late: Double = 0, seed: UInt64) -> (events: [GameEvent], landing: Vec2?, hitter: AthleteID?) {
    var s = s
    s.rng = SeededRNG(seed: seed)
    let c = s.pending!
    let offset = Float(late)
    var events: [GameEvent] = []
    for _ in 0..<12 where s.pending?.id == c.id {
        let input = PlayerInput(human: h1, tick: s.contactStep(c), offset: offset, action: .dump(contact: c.id, aim: aim))
        events += step(&s, inputs: s.step == s.contactStep(c) ? [input] : [])
    }
    return (events, s.ball.map { $0.position(at: $0.endTime).xz }, s.pending?.kind == .attack ? s.pending?.athlete : nil)
}

@Test func humanDumpGoesToItsAim() {
    let s = setComing(canDump: true)
    let c = s.pending!
    for d in [PadDirection.left, .up, .right, .upLeft, .upRight] {
        let aim = AimPad.aim(.set, shot: .tip, d, side: .home, s)!.spot
        var landed = 0
        for seed in UInt64(0)..<20 {
            let r = dump(s, aim: aim, seed: seed)
            // Graded like any touch, and an attack, not a set.
            #expect(r.events.contains(.judged(c.id, .perfect)))
            #expect(r.events.contains(.setCall(c.athlete!, .dump)))
            #expect(r.events.contains { if case .touched(.attack, c.athlete!, _) = $0 { true } else { false } })
            #expect(!r.events.contains { if case .touched(.set, _, _) = $0 { true } else { false } })
            guard !r.events.contains(where: { if case .erred = $0 { true } else { false } }), let spot = r.landing else { continue }
            landed += 1
            #expect((spot - aim).length < 1.2, "\(d)")
        }
        #expect(landed > 14)
    }
    // Without an aim it's the AI's short spot; a late one is judged late.
    #expect(dump(s, aim: nil, seed: 3).events.contains(.setCall(c.athlete!, .dump)))
    #expect(dump(s, aim: nil, seed: 3).landing.map { LocalFrame.toLocal($0, team: .away).d > 0 } == true)
}

@Test func badlyTimedDumpErrsMore() {
    let s = setComing(canDump: true)
    func errors(_ early: Int) -> Int {
        (UInt64(0)..<200).filter { seed in
            var t = s
            t.rng = SeededRNG(seed: seed)
            let c = t.pending!
            // Stamped before the set was close enough to see, as a press long held would be.
            t.inputBuffer = [PlayerInput(human: h1, tick: t.contactStep(c) - early, action: .dump(contact: c.id, aim: Vec2(x: 2, z: 0)))]
            var erred = false
            for _ in 0..<6 {
                for e in step(&t, inputs: []) { if case .erred(.attack, _, _) = e { erred = true } }
            }
            return erred
        }.count
    }
    #expect(errors(20) > errors(0))
}

@Test func aLateDumpIsStruckWhereTheBallIsDrawn() {
    // Struck in the grace window, after the pass's flight is over, it isn't played from where the
    // ball would have fallen to (under the tape, over the net), and never hangs in the air.
    var checked = 0
    for seed in stride(from: UInt64(1), through: 200, by: 40) {
        let s = setComing(canDump: true, seed: seed)
        let c = s.pending!, end = s.ball!.position(at: s.ball!.endTime)
        for late in 1...5 {
            var t = s
            while t.tick < c.tick + late { _ = step(&t, inputs: []) }
            guard t.pending?.id == c.id else { continue }
            let events = step(&t, inputs: [PlayerInput(human: h1, tick: t.step, action: .dump(contact: c.id, aim: Vec2(x: 2, z: 0)))])
            guard events.contains(.setCall(c.athlete!, .dump)),
                  !events.contains(where: { if case .erred = $0 { true } else { false } }) else { continue }
            checked += 1
            #expect((t.ball!.p0 - end).length < 0.01)
            #expect(t.ball!.duration < 1.6)
        }
    }
    #expect(checked > 8)
}

// MARK: - A hostile client

private let badAims = [Vec2(x: .nan, z: 1), Vec2(x: 4, z: .nan), Vec2(x: .infinity, z: 0), Vec2(x: 3, z: -.infinity)]

private func finite(_ f: Flight?) -> Bool {
    f.map { [$0.p0.x, $0.p0.y, $0.p0.z, $0.v0.x, $0.v0.y, $0.v0.z].allSatisfy(\.isFinite) && $0.duration.isFinite } ?? true
}

@Test func aNonFiniteAimIsNoAim() {
    for aim in badAims {
        // A serve.
        var settings = MatchSettings()
        settings.firstServer = .home
        for shot in [Shot.power, .tip] {
            var s = GameState(settings: settings, humans: [HumanSlot(id: h1, team: .home)])
            var served = false
            for _ in 0..<3000 where !served {
                var inputs: [PlayerInput] = []
                if let c = s.pending, c.kind == .serve, c.owner == h1 {
                    if s.serveToss == nil {
                        inputs = [PlayerInput(human: h1, tick: s.step, action: .press(contact: c.id))]
                    } else if s.step >= s.contactStep(c) {
                        inputs = [PlayerInput(human: h1, tick: s.step, action: .release(contact: c.id, aim: aim, shot: shot))]
                    }
                }
                served = step(&s, inputs: inputs).contains { if case .served = $0 { true } else { false } }
                // Nor does it sit in the state, where NaN is never equal to itself.
                #expect(s == s)
            }
            #expect(served && s.ball != nil && finite(s.ball))
        }
        // An attack.
        for shot in [Shot.power, .tip, .roll, .tool] {
            for (k, state) in sets[.mens]!.prefix(6).enumerated() {
                var s = atContact(state)
                s.rng = SeededRNG(seed: UInt64(k))
                let c = s.pending!
                for _ in 0..<3 {
                    _ = step(&s, inputs: s.step == s.contactStep(c) ? [PlayerInput(human: h1, tick: s.contactStep(c), action:
                        .release(contact: c.id, aim: aim, shot: shot))] : [])
                    #expect(s == s)
                }
                #expect(s.lastTouch == c.athlete && finite(s.ball))
            }
        }
        // A dump: still a dump.
        let s = setComing(canDump: true)
        let r = dump(s, aim: aim, seed: 3)
        #expect(r.events.contains(.setCall(s.pending!.athlete!, .dump)))
        #expect(r.landing.map { $0.x.isFinite && $0.z.isFinite } == true)
        // And wherever a play is made of it.
        #expect(HumanPlay(grade: .perfect, aim: aim).aim == nil)
    }
}

@Test func aBadOffsetCannotCrash() throws {
    for offset in [Float.nan, .infinity, -.infinity, 1e30, -1e30, .greatestFiniteMagnitude, -0.5, 0.5] {
        var settings = MatchSettings()
        settings.firstServer = .home
        var s = GameState(settings: settings, humans: [HumanSlot(id: h1, team: .home)])
        while s.pending?.kind != .serve { _ = step(&s, inputs: []) }
        let c = s.pending!, tick = s.step
        let press = PlayerInput(human: h1, tick: tick, offset: offset, action: .press(contact: c.id))
        _ = step(&s, inputs: [press])
        // It's within the step it says it happened in, so the toss takes what a toss takes.
        #expect(s.pending?.id == c.id && s.serveToss != nil)
        #expect((tick + 59...tick + 62).contains(s.contactStep(s.pending!)), "\(offset): \(s.contactStep(s.pending!) - tick)")
        #expect(s == s && s.inputBuffer.allSatisfy { $0.offset >= 0 && Double($0.offset) < Tuning.dt })
        // Through the coder too.
        let coder = JSONEncoder(), decoder = JSONDecoder()
        coder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        let back = try decoder.decode(PlayerInput.self, from: try coder.encode(press))
        #expect(back.offset >= 0 && Double(back.offset) < Tuning.dt && back.tick == press.tick && back.action == press.action)
    }
    // A block jump at a bad time.
    var s = humanBlocks[.mens]![0]
    let w = s.notes.block!
    _ = step(&s, inputs: [PlayerInput(human: w.owner, tick: s.step, offset: .nan, action: .block(contact: w.id))])
    #expect(s.notes.block?.grade != nil && s == s)
}

@Test func shotsStayWithinTheirReach() {
    // A custom client can't send a tip or a roll to the deep corner; a dump, a swing or a tool may.
    let s = homeHuman()
    var rng = SeededRNG(seed: 11)
    let corner = LocalFrame.toWorld(LocalSpot(d: 8.4, l: 4), team: .away)
    let hitter = s.rosters[0].ids(.outside)[0]
    let context = Rally.context(.attack, hitter, s, timing: 1, quality: 0.8, power: 0, slack: 1, blockers: 0)
    func depth(_ shot: Shot, dump: Bool = false) -> [Float] {
        (0..<60).compactMap { _ in
            let play = HumanPlay(grade: .perfect, aim: corner, shot: shot, dump: dump)
            return HumanTouch.result(play, context, rng: &rng, settings: s.settings).target.map { LocalFrame.toLocal($0.xz, team: .away).d }
        }
    }
    #expect(depth(.tip).allSatisfy { $0 <= Tuning.tipDepth })
    #expect(depth(.roll).allSatisfy { $0 <= Tuning.rollDepth } && depth(.roll).allSatisfy { $0 > 4 })
    #expect(depth(.power).allSatisfy { $0 > 7 } && depth(.tool).allSatisfy { $0 > 7 } && depth(.tip, dump: true).allSatisfy { $0 > 7 })
    // Every zone the pad gives is within it.
    for shot in [Shot.tip, .powerTip] {
        for (_, aim) in AimPad.zones(.attack, shot: shot, side: .home, s) {
            let d = LocalFrame.toLocal(aim.spot, team: .away).d
            #expect(aim.shot != .tip || d < Tuning.tipDepth)
            #expect(aim.shot != .powerTip || d < Tuning.powerTipDepth)
        }
    }
}

@Test func publicResolveCountsBlockersAtTheFlightsEnd() {
    // Asked late, after the flight is over, it's the blockers where the ball was met.
    var late = 0
    for state in sets[.mens]!.prefix(40) {
        let s = atContact(state)
        let c = s.pending!
        let inputs = [PlayerInput(human: h1, tick: s.contactStep(c), action: .release(contact: c.id, aim: Vec2(x: 6, z: 1), shot: .power))]
        var onTime = s, after = s
        onTime.tick = c.tick
        after.tick = c.tick + 30
        if HumanTouch.resolve(c, inputs: inputs, &onTime) == HumanTouch.resolve(c, inputs: inputs, &after) { late += 1 }
    }
    #expect(late == 40)
}

@Test func aPerfectJumpCountsBesideTheBlockToo() {
    // The human's hands are there with the teammate's: whichever is nearer, their PERFECT jump makes
    // a tool harder. Only the teammate's cover is the bigger one here.
    let states = setsInTheAir(.mens, count: 40, blockedByHuman: true) { !teammatesAtTheBall($0, within: 0.85).isEmpty }
    var beside = 0, perfect = 0, good = 0, n = 0
    for (k, state) in states.enumerated() {
        // Swap the two: the teammate right at the ball and the human's blocker beside them.
        var s = atContact(state)
        let w = s.notes.block!, mate = teammatesAtTheBall(state, within: 0.85)[0]
        let a = s.motion[w.athlete]!.pos
        s.motion[w.athlete]!.pos = s.motion[mate]!.pos
        s.motion[mate]!.pos = a
        for i in 0..<40 {
            let seed = UInt64(k * 40 + i) &* 0xD6E8_FEB8_6659_FD93
            s.notes.block!.grade = .perfect
            s.motion[w.athlete]!.jump = Jump(startTick: w.attackTick - 18, durationTicks: 36, height: Tuning.blockJumpHeight)
            let p = playAttack(s, .tool, at: toolAim(state).spot, seed: seed)
            s.notes.block!.grade = .good
            let g = playAttack(s, .tool, at: toolAim(state).spot, seed: seed)
            guard p.blocker == mate, g.blocker == mate else { continue }
            beside += 1
            n += 1
            if p.scored { perfect += 1 }
            if g.scored { good += 1 }
        }
    }
    print("teammate nearer: tool scores \(Double(perfect) / Double(n)) past a PERFECT jump, \(Double(good) / Double(n)) past a GOOD one")
    #expect(beside > 100)
    #expect(Double(perfect) < Double(good) - 0.03 * Double(n))
}

@Test func aDumpThatIsNotAllowedIsASet() {
    let s = setComing(canDump: false)
    let c = s.pending!
    let lit = AutoAim.hitter(c.id, s)
    for seed in UInt64(0)..<20 {
        let r = dump(s, aim: Vec2(x: 2, z: 0), seed: seed)
        #expect(r.events.contains(.judged(c.id, .perfect)))
        #expect(!r.events.contains { if case .setCall(_, .dump) = $0 { true } else { false } })
        // The hitter who was lit for no push.
        if let hitter = r.hitter { #expect(hitter == lit) }
    }
}

@Test func aTapNeverDumps() {
    // Nobody pushed: the set goes to the lit hitter, whatever the dice.
    let s = setComing(canDump: true)
    let c = s.pending!
    let lit = AutoAim.hitter(c.id, s)!
    for action in [InputAction.tap(contact: c.id), .setTo(contact: c.id, hitter: c.athlete!)] {
        for seed in UInt64(0)..<30 {
            var t = s
            t.rng = SeededRNG(seed: seed)
            var events: [GameEvent] = []
            for _ in 0..<6 { events += step(&t, inputs: t.step == t.contactStep(c) ? [PlayerInput(human: h1, tick: t.contactStep(c), action: action)] : []) }
            let calls = events.compactMap { if case .setCall(let h, let call) = $0 { (h, call) } else { nil } }
            #expect(calls.allSatisfy { $0.0 == lit && $0.1 != .dump })
        }
    }
}

// MARK: - In matches

@Test func simHumansUseEverything() {
    // Every shot, the dump and both serves come up, count in the stats and roll up.
    var settings = MatchSettings()
    settings.seed = 90
    let humans = [SimHuman(id: h1, team: .home, skill: 0.7)]
    let stats = runParallel(settings, count: 40, humans: humans)
    #expect(stats.unfinished == 0 && stats.invariantFailures == 0 && stats.overlapViolations == 0)
    for shot in [Shot.power, .tip, .powerTip, .downBall] {
        #expect((stats.shots[shot] ?? 0) > 20, "\(shot) \(stats.shots)")
        #expect((stats.shotKills[shot] ?? 0) > 0)
    }
    #expect(stats.shots.values.reduce(0, +) == stats.attacks)
    #expect(stats.shotKills.values.reduce(0, +) == stats.kills)
    #expect(stats.tips == (stats.shots[.tip] ?? 0) + (stats.shots[.roll] ?? 0) + (stats.shots[.powerTip] ?? 0))
    #expect((stats.setCalls[.dump] ?? 0) > 5)

    var sim = SimHuman(id: h1, team: .home, skill: 0.7, seed: 4)
    var s = GameState(settings: settings, humans: [sim.slot])
    var serves = Set<Shot>(), attacks = Set<Shot>()
    var dumps = 0
    // (Few passes can be dumped off, and it dumps one in twenty of them.)
    for match in UInt64(0)..<12 {
        settings.seed = 200 + match
        s = GameState(settings: settings, humans: [sim.slot])
        for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
            let inputs = sim.inputs(for: s)
            for i in inputs {
                switch i.action {
                case .release(let c, let aim, let shot):
                    #expect(aim.map { LocalFrame.toLocal($0, team: .away).d > 0 } == true)
                    if s.pending?.id == c, s.pending?.kind == .serve { serves.insert(shot) } else { attacks.insert(shot) }
                case .dump: dumps += 1
                default: break
                }
            }
            _ = step(&s, inputs: inputs)
        }
    }
    #expect(serves == [.power, .curveLeft, .curveRight, .float])
    #expect(attacks == [.power, .tip, .powerTip, .downBall])
    #expect(dumps > 0)
}
