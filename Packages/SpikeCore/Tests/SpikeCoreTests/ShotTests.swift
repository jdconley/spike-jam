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
    // No jump, or a badly timed one, is no block up.
    for jump in [nil, -0.3, 0.3] as [Double?] {
        let rate = scoreRate(states, rolls: 10, jump: jump, toolAim)
        print("\(game) jump \(jump.map { "\($0)" } ?? "none"): \(rate)")
        #expect(rate < 0.25)
        // Even with a teammate up beside them, when it's their hands it was swung at.
        for (k, s) in states.enumerated() where humanLinedUp(s) {
            #expect(playAttack(s, .tool, at: toolAim(s).spot, jump: jump, seed: UInt64(k)).block == nil)
        }
    }
    // Nobody at all leaves the floor.
    let grounded = scoreRate(sets[game]!, rolls: 10, grounded: true, toolAim)
    print("\(game) nobody up: \(grounded)")
    #expect(grounded < 0.25)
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
            let hit = PlayerInput(human: h1, tick: c.tick, action: .release(contact: c.id, aim: toolAim(state).spot, shot: .tool))
            events += step(&s, inputs: s.tick == c.tick ? [hit] : [])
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
        let input = PlayerInput(human: h1, tick: c.tick, offset: offset, action: .dump(contact: c.id, aim: aim))
        events += step(&s, inputs: s.tick == c.tick ? [input] : [])
    }
    return (events, s.ball.map { $0.position(at: $0.endTime).xz }, s.pending?.kind == .attack ? s.pending?.athlete : nil)
}

@Test func humanDumpGoesToItsAim() {
    let s = setComing(canDump: true)
    let c = s.pending!
    for d in [PadDirection.left, .up, .right, .upLeft, .upRight] {
        let aim = AimPad.aim(.set, .soft, d, side: .home, s)!.spot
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
            t.inputBuffer = [PlayerInput(human: h1, tick: c.tick - early, action: .dump(contact: c.id, aim: Vec2(x: 2, z: 0)))]
            var erred = false
            for _ in 0..<6 {
                for e in step(&t, inputs: []) { if case .erred(.attack, _, _) = e { erred = true } }
            }
            return erred
        }.count
    }
    #expect(errors(20) > errors(0))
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
            for _ in 0..<6 { events += step(&t, inputs: t.tick == c.tick ? [PlayerInput(human: h1, tick: c.tick, action: action)] : []) }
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
    for shot in [Shot.power, .tip, .roll, .tool] {
        #expect((stats.shots[shot] ?? 0) > 20, "\(shot) \(stats.shots)")
        #expect((stats.shotKills[shot] ?? 0) > 0)
    }
    #expect(stats.shots.values.reduce(0, +) == stats.attacks)
    #expect(stats.shotKills.values.reduce(0, +) == stats.kills)
    #expect(stats.tips == (stats.shots[.tip] ?? 0) + (stats.shots[.roll] ?? 0))
    #expect((stats.setCalls[.dump] ?? 0) > 5)

    var sim = SimHuman(id: h1, team: .home, skill: 0.7, seed: 4)
    var s = GameState(settings: settings, humans: [sim.slot])
    var serves = Set<Shot>(), attacks = Set<Shot>()
    var dumps = 0
    for match in UInt64(0)..<4 {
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
    #expect(serves.contains(.power) && serves.count > 1)
    #expect(attacks == [.power, .tip, .roll, .tool])
    #expect(dumps > 0)
}
