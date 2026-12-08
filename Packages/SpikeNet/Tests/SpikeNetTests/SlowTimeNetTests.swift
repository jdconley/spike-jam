import Dispatch
import Foundation
import SpikeCore
import Testing
@testable import SpikeNet

/// 80 ms round trip, 20 ms jitter, 2% loss.
let rough = SimNetwork.Link(oneWayDelay: 0.040, jitter: 0.020, loss: 0.02)

struct EasyReport: Sendable {
    var match = MatchReport()
    /// The match was played out, and the host and both guests ended on the same state, score and
    /// celebrations.
    var finished = false
    var inStep = false
    var sameCelebrations = false
    /// Both guests' clock jumps, and how far ahead of the host they ran, in steps: on average, and
    /// the share of frames outside 3 steps of that.
    var clockJumps = 0
    var lead: [Double] = []
    var leadOff: [Double] = []
    var slowSteps = 0
}

/// Easy matches between two humans, each across the `rough` network: played once, read by the tests.
let easyMatches: [EasyReport] = {
    let count = 30
    let out = LockedBox<[EasyReport]>(Array(repeating: EasyReport(), count: count))
    DispatchQueue.concurrentPerform(iterations: count) { i in
        var r = EasyReport()
        var confirmed: [[GameEvent]] = []
        var leads: [[Double]] = [[], []]
        let (match, rig) = playMatch(seed: 6000 + UInt64(i) * 7, link: rough, guestTeam: i % 2 == 0 ? .away : .home, pointsToWin: 7,
                                     level: .easy, homeLink: rough) { rig, a, b in
            for (k, g) in [a, b].enumerated() {
                g.onFrameDebug = { g in
                    if rig.now > 5, let loop = g.loop { leads[k].append(loop.clockStep(rig.now) - rig.server.clockStep(rig.now)) }
                }
            }
        }
        for l in leads {
            let mean = l.reduce(0, +) / Double(l.count)
            r.lead.append(mean)
            r.leadOff.append(Double(l.filter { abs($0 - mean) > 3 }.count) / Double(l.count))
        }
        let host = rig.server.state
        let loops = rig.guests.map { $0.loop! }
        for step in rig.hostEvents.keys.sorted() {
            let c = rig.hostEvents[step]!.filter(PredictingClientLoop.isCelebration)
            if !c.isEmpty { confirmed.append(c) }
        }
        r.match = match
        r.finished = host.phase == .matchOver && host.score.winner != nil
        r.inStep = loops.allSatisfy { $0.state(at: host.step) == host && $0.current.score == host.score }
        r.sameCelebrations = loops.allSatisfy { $0.confirmedEvents == confirmed.flatMap { $0 } }
        r.clockJumps = loops.map(\.clockJumps).reduce(0, +)
        r.slowSteps = host.step - host.tick
        out.withLock { $0[i] = r }
    }
    return out.withLock { $0 }
}()

/// Slow time (thumb controls spec §3) between a host and its guests: it's part of the match, so it
/// predicts, rewinds and recovers like the rest of it, all on real steps.
@Suite struct SlowTimeNetTests {
    static func settings(seed: UInt64, _ level: Difficulty = .easy) -> MatchSettings {
        var s = MatchSettings()
        s.seed = seed
        s.difficulty = level
        return s
    }

    /// Two humans finish Easy matches in step with the host: nobody drifts through slow time, sees a
    /// celebration that wasn't, or has a touch of their own overruled.
    @Test func twoHumansStayInStep() {
        #expect(easyMatches.allSatisfy { $0.finished })
        #expect(easyMatches.allSatisfy { $0.inStep && $0.match.converged })
        #expect(easyMatches.allSatisfy { $0.sameCelebrations })
        #expect(easyMatches.allSatisfy { $0.slowSteps > 600 })
        let judged = easyMatches.map(\.match.ownJudged).reduce(0, +)
        let overruled = easyMatches.map(\.match.overruled).reduce(0, +)
        let late = easyMatches.map(\.match.shownLate).reduce(0, +)
        let ball = easyMatches.map(\.match.maxBallJump).max()!
        print("easy: own touches \(judged), overruled \(overruled), shown late \(late), ball \(ball) m")
        #expect(judged > 30 * 15)
        #expect(Double(overruled) < 0.02 * Double(judged))
        #expect(late == 0)
        #expect(ball <= 0.5)
    }

    /// The guests' clocks keep to the host's real steps through slow time: they jump about as often
    /// as before it (7.2 times a minute a guest over 300 matches on main, as packets bunch up), and
    /// between jumps run as far ahead of the host as the network takes and no further. (A clock that
    /// never jumped would pass the first alone, however far off it ran.)
    @Test func clocksKeepToTheHosts() {
        let minutes = Double(easyMatches.map(\.match.ticks).reduce(0, +)) / 3600
        let jumps = Double(easyMatches.map(\.clockJumps).reduce(0, +)) / 2 / minutes
        print("clock jumps a minute: \(jumps)")
        let leads = easyMatches.flatMap(\.lead), off = easyMatches.flatMap(\.leadOff)
        print("lead \(leads.min()!) to \(leads.max()!) steps, off by 3 at most \(off.max()! * 100)% of the time")
        #expect(jumps < 8.5)
        // 40 ms there and up to 20 ms of jitter is 2.4 to 3.6 steps, and the host wants them 1.5 early.
        #expect(leads.allSatisfy { (4.0...6.5).contains($0) })
        #expect(off.allSatisfy { $0 < 0.05 })
    }

    /// A dig tapped as its window opens, or while it's still held behind the block, reaches the host
    /// a step or two before the host opens it: it's still played at the step it was made, not moved
    /// by the second the window is about to add.
    @Test func tapsAtAHeldDigStayPut() {
        var moved: [String] = []
        var held = 0, opening = 0
        for seed in UInt64(30)...39 {
            let rig = Rig(settings: Self.settings(seed: seed), seed: seed)
            let g = rig.join(team: .home, link: .init(oneWayDelay: 0.040), skill: nil)
            let box = SimBox(SimHuman(id: g.human, team: .home, skill: 0.95, seed: seed))
            var taps: [ContactID: (tick: Int, held: Bool)] = [:]
            var checked: Set<ContactID> = []
            rig.server.onStep = { _, _, _ in
                for i in rig.server.state.inputBuffer {
                    guard let id = i.contact, let sent = taps[id], checked.insert(id).inserted else { continue }
                    if i.tick != sent.tick { moved.append("seed \(seed) \(id.raw): \(sent.tick) to \(i.tick)") }
                    if sent.held { held += 1 } else { opening += 1 }
                }
            }
            for _ in 0..<(120 * 120) {
                rig.frame()
                guard let loop = g.loop, loop.inputSource == nil else { continue }
                loop.inputSource = { s in
                    let digs = [s.pending, s.notes.afterBlock].compactMap { $0 }.filter { $0.kind == .dig && $0.owner == g.human }
                    let mine = box.sim.inputs(for: s).filter { i in !digs.contains { $0.id == i.contact } && taps[i.contact ?? .none] == nil }
                    guard let c = digs.first, taps[c.id] == nil else { return mine }
                    let isHeld = c.id == s.notes.afterBlock?.id
                    // Some of them while it's held, some on the window's first step, some on the next.
                    guard isHeld ? c.id.raw % 3 == 0 : c.id.raw % 3 != 2 || s.tick > s.slow.spans.last?.from ?? 0 else { return mine }
                    taps[c.id] = (s.step, isHeld)
                    return mine + [PlayerInput(human: g.human, tick: s.step, offset: 0.004, action: .tap(contact: c.id))]
                }
            }
            #expect(rig.server.stats[g.human]?.rewound == 0)
            #expect(rig.server.stats[g.human]?.tooLate == 0)
        }
        print("dig taps while held \(held), at the opening \(opening)")
        #expect(moved == [])
        #expect(held > 5 && opening > 10)
    }

    /// What's drawn runs on smoothly between play ticks, however far apart they are: `alpha` of the
    /// way from the tick before to the newest is the play time the clock is at.
    @Test func drawsSmoothlyBetweenTicks() {
        let rig = Rig(settings: Self.settings(seed: 8), seed: 8)
        let g = rig.join(team: .home, link: .init(oneWayDelay: 0.030), skill: 0.9, seed: 8)
        var slow = 0, off = 0.0, ticksApart = 0, last: Double?
        var backwards = 0
        for _ in 0..<(120 * 60) {
            rig.frame()
            guard let loop = g.loop, loop.snapshotStep != nil, rig.now > 2 else { continue }
            let t = loop.previous.time + (loop.current.time - loop.previous.time) * loop.alpha
            off = max(off, abs(t - (loop.current.slow.playTime(atStep: loop.clockStep(rig.now)) - Tuning.dt)))
            if loop.current.tick - loop.previous.tick != 1 { ticksApart += 1 }
            if let last, t < last - 1e-9 { backwards += 1 }
            last = t
            if loop.current.slow.rate(atStep: loop.clockStep(rig.now)) < 0.5 { slow += 1 }
        }
        #expect(slow > 500)
        #expect(off < 1e-6)
        #expect(ticksApart == 0)
        #expect(backwards == 0)
    }

    /// A correction in slow time eases away in its usual 150 ms of real time (a little more for a big
    /// one), though play has all but stopped.
    @Test func correctionsEaseInRealTime() {
        var longest = 0.0, inSlow = 0
        for seed in UInt64(50)...53 {
            let rig = Rig(settings: Self.settings(seed: seed), seed: seed)
            rig.join(team: .home, link: rough, skill: 0.85, seed: seed)
            rig.join(team: .away, link: rough, skill: 0.85, seed: seed + 1000)
            for g in rig.guests {
                var corrections = 0, at = 0.0
                g.onFrame = { g in
                    let loop = g.loop!
                    if loop.corrections != corrections {
                        corrections = loop.corrections
                        at = rig.now
                    }
                    guard loop.smoother.isActive else { return }
                    if loop.current.slow.rate(atStep: loop.clockStep(rig.now)) < 0.5, rig.now == at { inSlow += 1 }
                    longest = max(longest, rig.now - at)
                }
            }
            rig.run(seconds: 60)
        }
        print("corrections in slow time \(inSlow), longest easing \(longest) s")
        #expect(inSlow > 10)
        #expect(longest < 0.35)
    }

    // MARK: Late touches and rewinds (Review Focus 5)

    /// Whether a rewind starts (`from`) and ends (`to`) inside slow time.
    struct Span: Hashable {
        var from: Bool
        var to: Bool
    }

    /// A human's match with no network: every input with the step it went into, every state, and
    /// the grades.
    struct Played {
        var log: [PlayerInput] = []
        var states: [GameState] = []
        var grades: [ContactID: Grade] = [:]

        init(_ settings: MatchSettings, skill: Float, steps: Int) {
            var sim = SimHuman(id: HumanID(raw: 1), team: .home, skill: skill, seed: settings.seed)
            var s = GameState(settings: settings, humans: [sim.slot])
            states = [s]
            var tapped: Set<ContactID> = []
            for _ in 0..<steps {
                var inputs = sim.inputs(for: s)
                // Now and then an eager tap, where the match is slowest.
                if let c = s.pending, c.owner == sim.id, c.kind == .receive || c.kind == .set, c.id.raw % 5 == 0,
                   s.slow.rate(atStep: Double(s.step)) < 0.5, tapped.insert(c.id).inserted {
                    inputs.append(PlayerInput(human: sim.id, tick: s.step, offset: 0.004, action: .tap(contact: c.id)))
                }
                log += inputs
                for e in step(&s, inputs: inputs) { if case .judged(let id, let g) = e { grades[id] = g } }
                states.append(s)
            }
        }

        func isSlow(_ step: Int) -> Bool { states[step].slow.rate(atStep: Double(step)) < 0.8 }
    }

    /// Plays `played`'s inputs to a host on time, except its `late`th, which gets there `by` seconds
    /// after it was made. Returns the host `after` steps past that.
    func playLate(_ played: Played, _ settings: MatchSettings, late: Int, by: Double, after: Int = 40) -> Scripted {
        let host = Scripted(settings: settings)
        let input = played.log[late]
        let arrives = input.time + by
        var next = 0, sent = false
        while Double(host.server.state.step) * Tuning.dt < arrives + Double(after) * Tuning.dt {
            let tick = Int((host.now + 1.0 / 120) / Tuning.dt)
            while next < played.log.count, played.log[next].tick <= tick {
                if next != late { host.send(played.log[next]) }
                next += 1
            }
            if !sent, host.now + 1.0 / 120 >= arrives {
                host.send(input, seen: played.states[input.tick].contactStep(of: input.contact!))
                sent = true
            }
            host.frame()
        }
        return host
    }

    /// A touch up to 150 ms late in real time is graded on time and the match goes on as if it had
    /// been, whichever touch it is, and whether the rewind starts or ends at full speed or in slow
    /// time.
    @Test func lateTouchesRewindThroughSlowTime() {
        var spans: [Span: Int] = [:], kinds: [String: Int] = [:], grades: [Grade: Int] = [:]
        for seed in UInt64(70)...79 {
            let settings = Self.settings(seed: seed)
            // Good hands and poor ones: the poor ones are early enough to be in slow time.
            let played = Played(settings, skill: seed % 2 == 0 ? 0.9 : 0, steps: 60 * 100)
            for (i, input) in played.log.enumerated() {
                let arrives = Int(((input.time + 0.140) / Tuning.dt).rounded(.up))
                guard let id = input.contact, let kind = Self.kind(input, played.states[input.tick]), kind != .serve,
                      let grade = played.grades[id], arrives + 180 < played.states.count,
                      // Nothing of the same contact before it.
                      !played.log.contains(where: { $0.contact == id && $0.tick < input.tick }) else { continue }
                let span = Span(from: played.isSlow(input.tick), to: played.isSlow(arrives))
                guard spans[span, default: 0] < 8 || kinds["\(kind)", default: 0] < 4 else { continue }
                // On until it's judged, however slow.
                let after = max(40, played.states[input.tick].contactStep(of: id)! + 12 - arrives)
                let host = playLate(played, settings, late: i, by: 0.140, after: after)
                #expect(host.server.stats[host.human]?.rewound == 1, "seed \(seed) \(kind) at \(input.tick)")
                #expect(host.grades[id] == grade, "seed \(seed) \(kind) at \(input.tick)")
                let at = host.server.state.step
                #expect(host.server.state == played.states[at], "seed \(seed) \(kind) at \(input.tick) \(span)")
                spans[span, default: 0] += 1
                kinds["\(kind)", default: 0] += 1
                grades[grade, default: 0] += 1
            }
        }
        print("late touches: \(kinds) \(spans.map { "\($0.key.from ? "slow" : "full") to \($0.key.to ? "slow" : "full"): \($0.value)" }) \(grades)")
        for from in [false, true] { for to in [false, true] { #expect(spans[Span(from: from, to: to), default: 0] >= 4) } }
        for kind in [TouchKind.receive, .set, .attack, .block] { #expect(kinds["\(kind)", default: 0] >= 4) }
    }

    static func kind(_ i: PlayerInput, _ s: GameState) -> TouchKind? {
        if let w = s.notes.block, w.id == i.contact { return .block }
        return s.pending?.id == i.contact ? s.pending?.kind : nil
    }

    /// Later than that a touch at its contact is a miss.
    @Test func beyondTheCapIsAMiss() throws {
        let settings = Self.settings(seed: 71)
        let played = Played(settings, skill: 0.95, steps: 60 * 60)
        let i = try #require(played.log.firstIndex { i in
            i.contact.map { id in [.receive, .dig, .set].contains(Self.kind(i, played.states[i.tick])) && [.perfect, .good].contains(played.grades[id]) } ?? false
        })
        let host = playLate(played, settings, late: i, by: 0.200)
        #expect(host.grades[played.log[i].contact!] == .miss)
        #expect(host.server.stats[host.human]?.rewound == 0)
    }

    /// The cap is in real time: a touch made and arriving where the match has all but stopped, 200 ms
    /// late but hardly a tick of play, isn't rewound for. (Its contact is still to come, so it's
    /// judged by when it was made.)
    @Test func beyondTheCapIsTooLateInSlowTime() throws {
        var late = 0
        for seed in UInt64(70)...79 {
            let settings = Self.settings(seed: seed)
            let played = Played(settings, skill: 0.9, steps: 60 * 100)
            for (i, input) in played.log.enumerated() {
                let arrives = Int(((input.time + 0.200) / Tuning.dt).rounded(.up))
                guard let id = input.contact, let kind = Self.kind(input, played.states[input.tick]), [.receive, .set].contains(kind),
                      let grade = played.grades[id], arrives + 200 < played.states.count, late < 8,
                      !played.log.contains(where: { $0.contact == id && $0.tick < input.tick }),
                      (input.tick...arrives).allSatisfy({ played.isSlow($0) }),
                      played.states[arrives].tick - played.states[input.tick].tick < ServerLoop.capSteps else { continue }
                late += 1
                let after = max(40, played.states[input.tick].contactStep(of: id)! + 12 - arrives)
                let host = playLate(played, settings, late: i, by: 0.200, after: after)
                #expect(host.server.stats[host.human]?.rewound == 0 && host.server.stats[host.human]?.tooLate == 1, "seed \(seed) \(kind)")
                #expect(host.grades[id] == grade, "seed \(seed) \(kind)")
            }
        }
        print("late in slow time: \(late)")
        #expect(late >= 4)
    }

    // MARK: Pauses, drops and rejoins in the middle of slow time (Review Focus 5)

    /// A rig of two humans on Easy, run until the middle of a home touch's slow time, where
    /// the host and every guest are slow.
    static func inSlowTime(seed: UInt64, after: Double = 8, settings change: (inout MatchSettings) -> Void = { _ in }) throws -> Rig {
        var settings = Self.settings(seed: seed)
        settings.pointsToWin = 5
        change(&settings)
        let rig = Rig(settings: settings, seed: seed)
        let link = SimNetwork.Link(oneWayDelay: 0.020, jitter: 0.004)
        rig.join(team: .home, link: link, skill: 0.85, seed: seed)
        rig.join(team: .away, link: link, skill: 0.85, seed: seed + 1000)
        rig.run(seconds: after)
        try Self.runToSlowTime(rig)
        return rig
    }

    static func runToSlowTime(_ rig: Rig) throws {
        func slow(_ s: GameState, _ at: Double) -> Bool { s.phase == .rally && s.slow.rate(atStep: at) < 0.5 }
        var found = false
        for _ in 0..<(120 * 60) where !found {
            rig.frame()
            let h = rig.server.state
            // Plenty of it left.
            guard slow(h, Double(h.step)), let span = h.slow.spans.last, span.to - h.tick > 4, let owner = h.pending?.owner,
                  owner == rig.guests[0].human else { continue }
            found = rig.guests.allSatisfy { g in g.loop.map { slow($0.predicted, $0.clockStep(rig.now)) } ?? false }
        }
        try #require(found)
    }

    static func drawn(_ loop: PredictingClientLoop) -> Double {
        loop.previous.time + (loop.current.time - loop.previous.time) * loop.alpha
    }

    /// Runs `seconds` and returns the most the play time a guest draws moved in a frame, forward and
    /// back, at any time the guest's clock didn't jump.
    static func drawnMoves(_ rig: Rig, _ g: Rig.Guest, seconds: Double) -> (forward: Double, back: Double) {
        var last = drawn(g.loop!), jumps = g.loop!.clockJumps
        var forward = 0.0, back = 0.0
        for _ in 0..<Int(seconds / Rig.frame) {
            rig.frame()
            let t = drawn(g.loop!)
            if g.loop!.clockJumps == jumps {
                forward = max(forward, t - last)
                back = max(back, last - t)
            }
            last = t
            jumps = g.loop!.clockJumps
        }
        return (forward, back)
    }

    static func expectInStep(_ rig: Rig, _ what: String) {
        rig.runMatch()
        let host = rig.server.state
        #expect(host.phase == .matchOver, "\(what)")
        for g in rig.guests where !g.silent {
            #expect(g.loop?.state(at: host.step) == host, "\(what)")
            #expect(g.loop?.current.score == host.score, "\(what)")
        }
    }

    /// The host pauses in slow time for five seconds: it comes back where it was, as slow as it was.
    @Test func pausedInSlowTime() throws {
        for seed in UInt64(80)...83 {
            let rig = try Self.inSlowTime(seed: seed)
            let g = rig.guests[0]
            let loop = try #require(g.loop)
            let rate = loop.current.slow.rate(atStep: loop.clockStep(rig.now))
            rig.server.pause()
            let paused = rig.server.state
            rig.run(seconds: 0.2)
            #expect(loop.hostPaused)
            let frozen = Self.drawn(loop), step = loop.predicted.step
            let during = Self.drawnMoves(rig, g, seconds: 5)
            #expect(during.forward == 0 && during.back == 0)
            #expect(Self.drawn(loop) == frozen && loop.predicted.step == step)
            #expect(rig.server.state == paused)
            rig.server.resume(now: rig.now)
            let h = rig.server.state
            rig.frame()
            rig.frame()
            #expect(rig.server.state.slow == h.slow && rig.server.state.step - h.step <= 1)
            for _ in 0..<60 where loop.hostPaused { rig.frame() }
            // Back at the rate it left: a step or two on, the ease has moved it a little.
            #expect(!loop.hostPaused)
            let now = loop.current.slow.rate(atStep: loop.clockStep(rig.now))
            #expect(rate < 0.5 && now < 0.6 && abs(now - rate) < 0.15, "seed \(seed): \(rate) to \(now)")
            // The host and the guest both run at what slow time says: so many steps, so many ticks.
            let from = rig.server.state, drawn = Self.drawn(loop), at = loop.clockStep(rig.now), jumps = loop.clockJumps
            rig.run(seconds: 0.15)
            let to = rig.server.state
            #expect(to.step > from.step && to.tick - from.tick == to.slow.tick(atStep: to.step) - from.slow.tick(atStep: from.step))
            #expect(to.tick - from.tick <= (to.step - from.step) * 2 / 3, "seed \(seed)")
            if loop.clockJumps == jumps {
                let want = loop.current.slow.playTime(atStep: loop.clockStep(rig.now)) - loop.current.slow.playTime(atStep: at)
                #expect(abs(Self.drawn(loop) - drawn - want) < 1e-6)
            }
            // And on from where it stopped.
            let moves = Self.drawnMoves(rig, g, seconds: 0.35)
            #expect(moves.forward < 1.5 * Tuning.dt / 2 && moves.back < 1e-3, "seed \(seed): \(moves)")
            Self.expectInStep(rig, "seed \(seed)")
        }
    }

    /// A guest's app leaves the screen for half a second in slow time and comes back.
    @Test func guestAwayInSlowTime() throws {
        for seed in UInt64(84)...87 {
            let rig = try Self.inSlowTime(seed: seed)
            let g = rig.guests[0]
            let loop = try #require(g.loop)
            var dropped: [HumanID] = []
            rig.server.onDrop = { dropped.append($0) }
            loop.pause()
            let at = Self.drawn(loop)
            rig.run(seconds: 0.5)
            #expect(Self.drawn(loop) == at)
            loop.resume(at: rig.now)
            rig.run(seconds: 1.5)
            #expect(dropped.isEmpty)
            #expect(abs(loop.predicted.step - rig.server.state.step) <= 8)
            Self.expectInStep(rig, "seed \(seed)")
        }
    }

    /// A guest goes quiet as their slow time starts and is dropped in the middle of it: the match
    /// carries on as slow as it was, for the host and the other guest, and out of it. Then they
    /// rejoin in the middle of the other's slow time, and are as slow as everyone at once.
    @Test func droppedAndRejoinedInSlowTime() throws {
        var droppedInSlow = 0, rejoinedInSlow = 0
        for seed in UInt64(90)...97 {
            let rig = try Self.inSlowTime(seed: seed) { $0.pointsToWin = 7 }
            let gone = rig.guests[0], stays = rig.guests[1]
            let human = gone.human
            var dropped: [HumanID] = []
            rig.server.onDrop = { dropped.append($0) }
            // It leaves (or its phone sleeps: the host hears nothing for a second).
            if seed % 2 == 0 { gone.loop!.leave() }
            gone.silent = true
            var before = rig.server.state
            for _ in 0..<240 where dropped.isEmpty {
                before = rig.server.state
                rig.frame()
            }
            #expect(dropped == [human])
            let after = rig.server.state
            if after.slow.rate(atStep: Double(after.step)) < 0.8 { droppedInSlow += 1 }
            #expect(after.slow == before.slow && after.step - before.step <= 1)
            #expect(checkInvariants(after).isEmpty)
            // Out of it again as it would have been.
            if let span = after.slow.spans.last, after.slow.realStep(ofTick: span.end) > after.step {
                let end = after.slow.realStep(ofTick: span.end)
                var h = after
                for _ in 0..<(120 * 30) where rig.server.state.step < end && rig.server.state.phase == .rally {
                    rig.frame()
                    h = rig.server.state
                    #expect(checkInvariants(h).isEmpty)
                }
                #expect(h.phase != .rally || h.slow.tick(atStep: h.step) == h.tick)
            }
            let moves = Self.drawnMoves(rig, stays, seconds: 1)
            #expect(moves.forward < 1.5 * Tuning.dt / 2 && moves.back < 1e-3, "seed \(seed): \(moves)")

            // Back, on a new address, with a new client, while the other plays a slow touch.
            let found = (0..<(120 * 60)).contains { _ in
                rig.frame()
                let h = rig.server.state
                return h.phase == .rally && h.slow.rate(atStep: Double(h.step)) < 0.4
            }
            guard found else { continue }
            let back = rig.rejoin(gone, link: .init(oneWayDelay: 0.020, jitter: 0.004))
            for _ in 0..<(120 * 5) where back.loop?.snapshotStep == nil { rig.frame() }
            let loop = try #require(back.loop), h = rig.server.state
            if h.slow.rate(atStep: Double(h.step)) < 0.8 { rejoinedInSlow += 1 }
            try #require(loop.snapshotStep != nil)
            #expect(loop.current.slow == h.slow && loop.current.settings == h.settings)
            // It draws the match where the host is, and as slow.
            #expect(abs(Self.drawn(loop) - h.time) < 8 * Tuning.dt, "seed \(seed)")
            let comesBack = Self.drawnMoves(rig, back, seconds: 1)
            #expect(comesBack.forward < 1.5 * Tuning.dt / 2 && comesBack.back < 1e-3, "seed \(seed): \(comesBack)")
            #expect(abs(loop.predicted.step - rig.server.state.step) <= 8)
            #expect(rig.server.state.human(human) != nil)
            Self.expectInStep(rig, "seed \(seed)")
        }
        print("dropped in slow time \(droppedInSlow), rejoined in it \(rejoinedInSlow)")
        #expect(droppedInSlow >= 4 && rejoinedInSlow >= 4)
    }
}
