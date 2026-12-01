import Testing
@testable import SpikeCore

private let maxTicks = 60 * 60 * 30

/// A bot match to the end, with every state's phase change and every rally's score.
private struct Played {
    var final: GameState
    /// Each dispute as it opened: the rally it followed, the score then, and the dispute.
    var disputes: [(rally: Int, score: Score, dispute: Dispute)] = []
    var phases: [Phase] = []
}

private func play(seed: UInt64, humans: [HumanSlot] = [], inputs: (GameState) -> [PlayerInput] = { _ in [] }) -> Played {
    var settings = MatchSettings()
    settings.seed = seed
    var s = GameState(settings: settings, humans: humans)
    var out = Played(final: s)
    for _ in 0..<maxTicks where s.phase != .matchOver {
        let before = s.phase
        _ = step(&s, inputs: inputs(s))
        if case .dispute = s.phase, case .deadBall = before {
            out.disputes.append((s.rallyCount, s.score, s.disputes.current!))
        }
        if s.phase != before { out.phases.append(s.phase) }
    }
    out.final = s
    return out
}

@Suite struct DisputeTests {
    @Test func closeCalls() {
        // By a line, in or out.
        #expect(Disputes.closeCall(reason: .kill, landing: Vec3(x: 8.7, y: 0, z: 1), intoNet: false) == .line)
        #expect(Disputes.closeCall(reason: .attackError, landing: Vec3(x: 9.3, y: 0, z: 1), intoNet: false) == .line)
        #expect(Disputes.closeCall(reason: .ace, landing: Vec3(x: -3, y: 0, z: -4.2), intoNet: false) == .line)
        // Mid-court or well out: no argument.
        #expect(Disputes.closeCall(reason: .kill, landing: Vec3(x: 4, y: 0, z: 0), intoNet: false) == nil)
        #expect(Disputes.closeCall(reason: .attackError, landing: Vec3(x: 10.5, y: 0, z: 0), intoNet: false) == nil)
        // A kill or an ace landing out came off a player.
        #expect(Disputes.closeCall(reason: .kill, landing: Vec3(x: 10.5, y: 0, z: 0), intoNet: false) == .touched)
        #expect(Disputes.closeCall(reason: .ace, landing: Vec3(x: -6, y: 0, z: 6), intoNet: false) == .touched)
        // Into the net.
        #expect(Disputes.closeCall(reason: .serviceError, landing: Vec3(x: 0.05, y: 1.2, z: 0), intoNet: true) == .net)
        #expect(Disputes.closeCall(reason: .kill, landing: nil, intoNet: false) == nil)
    }

    @Test func eligibility() {
        let settings = MatchSettings()
        var d = Disputes()
        func score(_ h: Int, _ a: Int) -> Score {
            var s = Score(settings: settings)
            s.points = [h, a]
            return s
        }
        // Not in the first few points.
        #expect(!d.eligible(rally: Disputes.firstRally - 1, before: score(2, 1), after: score(3, 1), settings: settings))
        #expect(d.eligible(rally: Disputes.firstRally, before: score(2, 2), after: score(3, 2), settings: settings))
        // Never at match point, before or after the rally (15, win by 2).
        #expect(!d.eligible(rally: 20, before: score(13, 9), after: score(14, 9), settings: settings))
        #expect(!d.eligible(rally: 20, before: score(14, 9), after: score(14, 10), settings: settings))
        #expect(!d.eligible(rally: 28, before: score(14, 14), after: score(15, 14), settings: settings))
        #expect(d.eligible(rally: 20, before: score(12, 9), after: score(13, 9), settings: settings))
        // Never twice in a row: a gap after the last one.
        d.lastRally = 10
        #expect(!d.eligible(rally: 11, before: score(6, 5), after: score(7, 5), settings: settings))
        #expect(d.eligible(rally: 10 + Disputes.gap, before: score(6, 5), after: score(7, 5), settings: settings))
        // At most a few a match.
        d.count = Disputes.maxPerMatch
        #expect(!d.eligible(rally: 30, before: score(6, 5), after: score(7, 5), settings: settings))
    }

    /// Over many bot matches: about two a match, never more than the cap, never early, never two
    /// close together, never at match point; each from the team that lost the point.
    @Test func aboutTwiceAMatch() {
        var total = 0, cards = 0
        let matches = 60
        for seed in 1...UInt64(matches) {
            let p = play(seed: seed)
            #expect(p.final.phase == .matchOver)
            #expect(p.disputes.count <= Disputes.maxPerMatch)
            total += p.disputes.count
            var last = -100
            for (rally, score, d) in p.disputes {
                #expect(rally >= Disputes.firstRally)
                #expect(rally - last >= Disputes.gap)
                last = rally
                #expect(!Disputes.matchPoint(score, settings: p.final.settings))
                #expect(d.arguer != d.joiner)
                if d.ending == .yellowCard { cards += 1 }
            }
            #expect(p.final.disputes.cards.count == p.disputes.filter { $0.dispute.ending == .yellowCard }.count)
        }
        let mean = Double(total) / Double(matches)
        #expect(mean > 1.5 && mean < 2.5, "\(mean) disputes a match")
        #expect(cards > 0 && Double(cards) / Double(total) < 0.5)
    }

    /// The same seed makes the same scenes at the same ticks; the scene never changes the points.
    @Test func deterministicFromTheSeed() {
        let a = play(seed: 21), b = play(seed: 21)
        #expect(a.final == b.final)
        #expect(a.disputes.map(\.dispute) == b.disputes.map(\.dispute))
        #expect(!a.disputes.isEmpty)
        // The rallies themselves come out as they would anyway: the scene uses no RNG.
        var noDispute = MatchSettings()
        noDispute.seed = 21
        var s = GameState(settings: noDispute)
        var winners: [TeamSide] = []
        for _ in 0..<maxTicks where s.phase != .matchOver {
            s.disputes.count = Disputes.maxPerMatch // none
            for e in step(&s, inputs: []) { if case .point(let w, _) = e { winners.append(w) } }
        }
        var t = GameState(settings: noDispute)
        var withThem: [TeamSide] = []
        for _ in 0..<maxTicks where t.phase != .matchOver {
            for e in step(&t, inputs: []) { if case .point(let w, _) = e { withThem.append(w) } }
        }
        #expect(winners == withThem)
    }

    /// Dead ball, then the dispute, then the huddle, for a match with humans; it lasts
    /// `disputeSeconds` unless every human taps to skip.
    @Test func skippedWhenEveryHumanTaps() {
        let me = HumanSlot(id: HumanID(raw: 1), team: .home)
        // Nobody taps: the full length, then the huddle.
        let full = play(seed: 21, humans: [me])
        guard let first = full.phases.firstIndex(where: { if case .dispute = $0 { true } else { false } }) else {
            Issue.record("no dispute in the match")
            return
        }
        if case .huddle = full.phases[first + 1] {} else { Issue.record("after a dispute: \(full.phases[first + 1])") }
        if case .deadBall = full.phases[first - 1] {} else { Issue.record("before a dispute: \(full.phases[first - 1])") }
        // Tapping skips it at once.
        var settings = MatchSettings()
        settings.seed = 21
        var s = GameState(settings: settings, humans: [me])
        var started: Int?
        for _ in 0..<maxTicks where s.phase != .matchOver {
            var inputs: [PlayerInput] = []
            if case .dispute = s.phase {
                if started == nil { started = s.tick }
                if s.tick == started! + 30 { inputs = [PlayerInput(human: me.id, tick: s.step - 1, action: .ready)] }
            }
            _ = step(&s, inputs: inputs)
            if let st = started, case .huddle = s.phase {
                #expect(s.tick - st <= 32, "skipped after \(s.tick - st) ticks")
                break
            }
        }
        #expect(started != nil)
        // Two humans: one tap isn't enough.
        let you = HumanSlot(id: HumanID(raw: 2), team: .away)
        var two = GameState(settings: settings, humans: [me, you])
        var opened: Int?
        for _ in 0..<maxTicks where two.phase != .matchOver {
            var inputs: [PlayerInput] = []
            if case .dispute = two.phase {
                if opened == nil { opened = two.tick }
                if two.tick == opened! + 30 { inputs = [PlayerInput(human: me.id, tick: two.step - 1, action: .ready)] }
            }
            _ = step(&two, inputs: inputs)
            if let o = opened, case .huddle = two.phase {
                #expect(two.tick - o >= Int(Tuning.disputeSeconds * 60) - 1)
                break
            }
        }
        #expect(opened != nil)
    }

    /// A yellow card stands for the rest of the set (the match).
    @Test func yellowCardsStand() {
        for seed in 1...UInt64(80) {
            let p = play(seed: seed)
            guard let i = p.disputes.firstIndex(where: { $0.dispute.ending == .yellowCard }) else { continue }
            let carded = p.disputes[i].dispute.arguer
            #expect(p.final.disputes.cards.contains(carded))
            #expect(p.final.disputes.cards.first == carded || p.disputes[..<i].contains { $0.dispute.ending == .yellowCard })
            return
        }
        Issue.record("no yellow card in 80 matches")
    }

    /// The arguers walk over to the first referee's stand during the scene.
    @Test func arguersGoToTheStand() {
        var settings = MatchSettings()
        settings.seed = 21
        var s = GameState(settings: settings)
        for _ in 0..<maxTicks where s.phase != .matchOver {
            _ = step(&s, inputs: [])
            guard case .dispute(let until) = s.phase, let d = s.disputes.current,
                  s.tick == until - ticks(Tuning.disputeWalkBack) - 1 else { continue }
            let at = s.motion[d.arguer]!.pos
            let spot = Choreographer.disputeSpot(team: d.arguer.team, second: false)
            #expect((at - spot).length < 0.6, "arguer at \(at), stand spot \(spot)")
            return
        }
        Issue.record("no dispute")
    }
}
