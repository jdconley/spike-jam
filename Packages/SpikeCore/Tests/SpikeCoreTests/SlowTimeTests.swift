import Foundation
import Testing
@testable import SpikeCore

// MARK: - The mapping

@Test func slowTimeTakesTicksLate() {
    var slow = SlowTime()
    #expect((0...50).allSatisfy { slow.realStep(ofTick: $0) == $0 })
    slow.slow(fromTick: 100, toTick: 140, extraSteps: 60)
    #expect(slow.realStep(ofTick: 100) == 100)
    #expect(slow.realStep(ofTick: 140) == 200)
    #expect(slow.realStep(ofTick: 170) == 230)
    for t in 90..<170 {
        #expect(slow.realStep(ofTick: t + 1) > slow.realStep(ofTick: t))
        // The tick a step is in, and back.
        let at = slow.realStep(ofTick: t), next = slow.realStep(ofTick: t + 1)
        for step in at..<next { #expect(slow.tick(atStep: step) == t) }
    }
    #expect(slow.firstTick(atOrAfterStep: 200) == 140)
    #expect(slow.firstTick(atOrAfterStep: 100) == 100)
}

@Test func slowTimeEasesInAndOut() {
    for (ticks, extra) in [(40, 60), (40, 30), (20, 60), (9, 60), (3, 60), (1, 60)] {
        var slow = SlowTime()
        slow.slow(fromTick: 100, toTick: 100 + ticks, extraSteps: extra)
        let end = Double(100 + ticks + extra)
        // Full speed outside, slowest in the middle, the same on the way in and out.
        #expect(slow.rate(atStep: 99) == 1 && slow.rate(atStep: end) == 1)
        let rates = (0..<(ticks + extra)).map { slow.rate(atStep: 100.5 + Double($0)) }
        let middle = rates.count / 2
        for i in 1..<rates.count {
            #expect(i <= middle ? rates[i] <= rates[i - 1] + 1e-9 : rates[i] >= rates[i - 1] - 1e-9)
        }
        #expect(slow.rate(atStep: 100) > 0.9)
        // Play time runs on smoothly, agreeing with the ticks taken, by as much as the rate says.
        #expect(abs(slow.playTime(atStep: 100) - 100 * Tuning.dt) < 1e-9)
        #expect(abs(slow.playTime(atStep: end) - Double(100 + ticks) * Tuning.dt) < 1e-9)
        for k in 0..<Int(end - 90) * 4 {
            let x = 90 + Double(k) / 4
            let t = slow.playTime(atStep: x) / Tuning.dt
            #expect(slow.playTime(atStep: x + 0.25) > slow.playTime(atStep: x))
            if x == x.rounded() {
                let tick = Double(slow.tick(atStep: Int(x)))
                #expect(t >= tick - 1e-6 && t < tick + 1, "\(ticks)+\(extra) at \(x): \(t), tick \(tick)")
            }
        }
    }
}

@Test func slowTimeReplacesTheRemainder() {
    // A span cut short keeps what's already gone by, and the new one adds its own from there.
    var slow = SlowTime()
    slow.slow(fromTick: 100, toTick: 140, extraSteps: 60)
    let before = (90...115).map { slow.realStep(ofTick: $0) }
    let cut = slow.realStep(ofTick: 115)
    slow.slow(fromTick: 115, toTick: 150, extraSteps: 30)
    #expect((90...115).map { slow.realStep(ofTick: $0) } == before)
    #expect(slow.realStep(ofTick: 150) == cut + 35 + 30)
    #expect(slow.realStep(ofTick: 190) == cut + 75 + 30)
    // The same span again changes nothing.
    var twice = SlowTime()
    twice.slow(fromTick: 100, toTick: 140, extraSteps: 60)
    let once = twice
    twice.slow(fromTick: 100, toTick: 140, extraSteps: 60)
    #expect(twice == once)
    // Spans that don't overlap stand, whichever is told first: a big play, then decision time.
    var a = SlowTime(), b = SlowTime()
    a.slow(fromTick: 200, toTick: 205, extraSteps: 40)
    a.slow(fromTick: 205, toTick: 240, extraSteps: 60)
    b.slow(fromTick: 205, toTick: 240, extraSteps: 60)
    b.slow(fromTick: 200, toTick: 205, extraSteps: 40)
    #expect(a == b && a.realStep(ofTick: 240) == 340)
    // Stopping runs at full speed from there.
    a.stop(atTick: 220)
    #expect(a.realStep(ofTick: 221) == a.realStep(ofTick: 220) + 1 && a.realStep(ofTick: 205) == 245)
    // Nothing to add, or nowhere to add it, changes nothing.
    let same = a
    a.slow(fromTick: 300, toTick: 300, extraSteps: 60)
    a.slow(fromTick: 300, toTick: 320, extraSteps: 0)
    #expect(a == same)
}

@Test func aSpanToComeLeavesTheRunningOneAlone() {
    // A big play books its span ahead: the span running now still takes its ticks when it would.
    var slow = SlowTime()
    slow.slow(fromTick: 100, toTick: 140, extraSteps: 60)
    let at = (90...140).map { slow.realStep(ofTick: $0) }
    slow.slow(fromTick: 210, toTick: 240, extraSteps: 30)
    #expect((90...140).map { slow.realStep(ofTick: $0) } == at)
    #expect(slow.realStep(ofTick: 240) == 240 + 90)
    // Nor is it forgotten until it's long past.
    slow.forget(now: 110)
    slow.forget(now: 200)
    #expect((90...140).map { slow.realStep(ofTick: $0) } == at && slow.spans.count == 2)
    slow.forget(now: 201)
    #expect(slow.spans.count == 1 && slow.past == 60 && slow.realStep(ofTick: 240) == 240 + 90)
}

/// `SlowTime` as a peer or a file could have it.
private struct RawSlow: Codable {
    var spans: [SlowTime.Span]
    var past = 0
}

@Test func badSlowTimeIsRefused() throws {
    func decode(_ spans: [(from: Int, to: Int, extra: Int, end: Int)], past: Int = 0) throws -> SlowTime {
        let raw = RawSlow(spans: spans.map { SlowTime.Span(from: $0.from, to: $0.to, extra: $0.extra, end: $0.end) }, past: past)
        return try JSONDecoder().decode(SlowTime.self, from: try JSONEncoder().encode(raw))
    }
    let fine = try decode([(100, 140, 60, 115), (115, 150, 30, 150)], past: 600)
    var same = SlowTime()
    same.slow(fromTick: 100, toTick: 140, extraSteps: 60)
    same.slow(fromTick: 115, toTick: 150, extraSteps: 30)
    #expect(fine.spans == same.spans && fine.past == 600)
    #expect(try JSONDecoder().decode(SlowTime.self, from: try JSONEncoder().encode(same)) == same)
    let bad: [[(from: Int, to: Int, extra: Int, end: Int)]] = [
        [(0, 10, .max, 10)], [(0, 10, 0, 10)], [(0, 10, -5, 10)], [(0, 10, .min, 10)],
        [(0, .max, 60, 10)], [(.min, 10, 60, 10)], [(-1, 10, 60, 10)], [(.max - 10, .max, 60, .max)],
        [(10, 10, 60, 10)], [(10, 5, 60, 10)], [(0, 10, 60, 0)], [(0, 10, 60, 11)], [(0, 10, 60, -3)],
        // Overlapping, out of order, too many.
        [(0, 40, 60, 40), (30, 50, 60, 50)], [(60, 70, 60, 70), (0, 10, 60, 10)],
        (0..<17).map { ($0 * 10, $0 * 10 + 5, 60, $0 * 10 + 5) },
    ]
    for spans in bad { #expect(throws: DecodingError.self, "\(spans)") { try decode(spans) } }
    for past in [-1, Int.min, Int.max] { #expect(throws: DecodingError.self) { try decode([], past: past) } }
    // What it wouldn't take back it doesn't make.
    var slow = SlowTime()
    slow.slow(fromTick: 0, toTick: 100_000, extraSteps: 60)
    slow.slow(fromTick: 0, toTick: 10, extraSteps: .max)
    #expect(slow == SlowTime())
}

@Test func slowTimeForgetsOldSpans() {
    var slow = SlowTime()
    for i in 0..<200 {
        let t = 100 + i * 50
        slow.forget(now: t)
        slow.slow(fromTick: t, toTick: t + 25, extraSteps: 30)
        #expect(slow.realStep(ofTick: t) == t + 30 * i)
        #expect(slow.realStep(ofTick: t - 20) == t - 20 + 30 * i)
        #expect(slow.spans.count <= 4)
    }
}

@Test func slowPartLeavesTheTail() {
    // (ticks to the contact, ticks slow)
    for (left, slow) in [(90, 72), (36, 18), (35, 17), (20, 10), (3, 1), (1, 1)] {
        for kind in [TouchKind.receive, .set, .attack, .dig] {
            #expect(SlowTime.slowEnd(kind, contact: 500 + left, now: 500) == 500 + slow, "\(left)")
        }
    }
    // A block's tail is before its jump, 18 ticks sooner; a quick too short for that keeps enough
    // to ease over, and never more than half the flight.
    for (left, slow) in [(90, 54), (54, 18), (53, 17), (40, 11), (34, 8), (23, 8), (19, 8), (12, 6), (1, 1)] {
        #expect(SlowTime.slowEnd(.block, contact: 500 + left, now: 500) == 500 + slow, "\(left)")
    }
}

// MARK: - In a match

/// A match a "ball" human plays on home (and one on away) at `level`.
private func slowMatch(_ level: Difficulty, tempo: Tempo = .faster, seed: UInt64, both: Bool = false, game: GameType = .mens) -> GameState {
    var settings = MatchSettings()
    settings.difficulty = level
    settings.tempo = tempo
    settings.seed = seed
    settings.gameType = game
    var humans = [HumanSlot(id: h1, team: .home)]
    if both { humans.append(HumanSlot(id: h2, team: .away)) }
    return GameState(settings: settings, humans: humans)
}

/// A human's window as it opened: the state then, and its contact.
private struct Opened {
    var kind: TouchKind
    var state: GameState
    var contactTick: Int
    var contactStep: Int
    /// Opened by a soft block.
    var softBlock = false
}

/// Every window opened in matches at `level`, with perfect humans.
private func windowsOpened(_ level: Difficulty, tempo: Tempo, seeds: ClosedRange<UInt64>, both: Bool = false) -> [Opened] {
    var out: [Opened] = []
    for seed in seeds {
        var s = slowMatch(level, tempo: tempo, seed: seed, both: both, game: seed % 2 == 0 ? .womens : .mens)
        for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
            let events = step(&s, inputs: perfectInputs(h1, s) + (both ? perfectInputs(h2, s) : []))
            let soft = events.contains { if case .touched(.block, _, _) = $0 { true } else { false } }
            for case .window(let id, let kind, _, let at) in events {
                let tick = s.notes.block?.id == id ? s.notes.block!.attackTick : s.pending!.tick
                out.append(Opened(kind: kind, state: s, contactTick: tick, contactStep: at, softBlock: soft && kind == .dig))
            }
        }
    }
    return out
}

@Test(arguments: [Tempo.fast, .faster, .stupidFast]) func everyTouchGetsTheLevelsExtra(tempo: Tempo) {
    for (level, extra) in [(Difficulty.easy, 60), (.medium, 30), (.hard, 0)] {
        #expect(Int((level.decisionSeconds * 60).rounded()) == extra)
        let all = windowsOpened(level, tempo: tempo, seeds: 1...3)
        var kinds: [TouchKind: Int] = [:], soft = 0
        for w in all {
            let s = w.state, left = w.contactTick - s.tick
            kinds[w.kind, default: 0] += 1
            if w.softBlock { soft += 1 }
            let real = w.contactStep - s.step
            if w.kind == .serve {
                #expect(real == left)
                continue
            }
            // As long as in play, plus the extra, whatever the touch and however quick the flight.
            #expect(real == left + extra, "\(level) \(w.kind): \(left) ticks took \(real)")
            // The last 0.3 s before the contact at full speed, or the last half of the flight if it's
            // under 0.6 s. A block's is before its jump, but a quick's keeps at least 8 ticks (or half
            // the flight) of slow to ease over.
            let half = max(1, left / 2), toJump = left - 18
            let slowTicks = switch w.kind {
            case .block: toJump >= 36 ? toJump - 18 : max(toJump / 2, min(half, 8))
            default: left >= 36 ? left - 18 : half
            }
            if extra > 0 { #expect(s.slow.spans.last.map { $0.end - s.tick } == slowTicks, "\(w.kind) \(left)") }
            for t in (s.tick + slowTicks)..<w.contactTick {
                #expect(s.slow.realStep(ofTick: t + 1) - s.slow.realStep(ofTick: t) == 1, "\(w.kind) \(left): tick \(t)")
            }
            #expect(s.slow.spans.count <= 8)
            // And before that it's slow.
            if extra > 0 { #expect((0..<real).contains { s.slow.rate(atStep: Double(s.step + $0)) < 0.7 }) }
        }
        for kind in [TouchKind.serve, .receive, .set, .attack, .dig, .block] { #expect(kinds[kind, default: 0] > 3, "\(kind)") }
        #expect(soft > 0)
    }
}

@Test(arguments: [Difficulty.easy, .hard]) func aDigHeldBehindTheBlockKnowsItsStep(level: Difficulty) {
    // From the attack on, a held dig's contact is at the step its window will give it, extra included.
    var checked = 0, extra = 0
    for seed in UInt64(1)...4 {
        var s = slowMatch(level, tempo: .stupidFast, seed: seed, both: true)
        var held: [ContactID: (step: Int, plain: Int)] = [:]
        for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
            let events = step(&s, inputs: perfectInputs(h1, s) + perfectInputs(h2, s))
            for case .window(let id, .dig, _, let at) in events {
                guard let was = held[id] else { continue }
                #expect(at == was.step)
                checked += 1
                extra += was.step - was.plain
            }
            guard let c = s.notes.afterBlock, let at = s.contactStep(of: c.id) else { continue }
            #expect(held[c.id].map { $0.step == at } ?? true)
            held[c.id] = (at, s.slow.realStep(ofTick: c.tick))
        }
    }
    #expect(checked > 10)
    #expect(extra == checked * (level == .easy ? 60 : 0))
}

@Test func sharedFlightLeavesTheBlockersTail() {
    // Both humans' windows over one set end at the same step, and full speed is back in time for
    // the jump, which comes before the swing.
    var long = 0
    for w in windowsOpened(.easy, tempo: .fast, seeds: 1...3, both: true) where w.kind == .block {
        let s = w.state, left = w.contactTick - s.tick
        guard s.pending?.owner != nil, left >= 54 else { continue }
        long += 1
        #expect(w.contactStep - s.step == left + 60)
        for t in (w.contactTick - 36)..<w.contactTick {
            #expect(s.slow.realStep(ofTick: t + 1) - s.slow.realStep(ofTick: t) == 1)
        }
    }
    #expect(long > 3)
}

@Test func oneExtraPerFlight() {
    // Two humans: one's attack and the other's block are open over the same set.
    var shared = 0
    for seed in UInt64(1)...4 {
        var s = slowMatch(.easy, tempo: .stupidFast, seed: seed, both: true)
        var flight: (start: Double, tick: Int, step: Int)?
        for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
            let events = step(&s, inputs: perfectInputs(h1, s) + perfectInputs(h2, s))
            let opened = windows(events).map(\.kind)
            if opened.contains(.attack) && opened.contains(.block) { shared += 1 }
            #expect(checkInvariants(s).isEmpty)
            // A flight's stretch is never more than one extra.
            if s.ball?.startTime != flight?.start {
                flight = s.ball.map { ($0.startTime, s.tick, s.step) }
            }
            if let f = flight, s.phase == .rally {
                #expect((s.step - f.step) - (s.tick - f.tick) <= 60)
            }
        }
    }
    #expect(shared > 10)
}

@Test func onlyHumanTouchesSlowTime() {
    // A human who plays one hitter: the others' touches, and the bots', run at full speed.
    var s = slowMatch(.easy, seed: 4)
    s.humans[0].pick = .athlete(s.rosters[0].ids(.outside)[0])
    var slowed = 0, full = 0
    for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
        let before = s
        let events = step(&s, inputs: perfectInputs(h1, s))
        let opened = windows(events).filter { $0.kind != .serve }
        if opened.isEmpty {
            // Nobody else starts slow time.
            #expect(s.slow.spans.last == before.slow.spans.last || s.slow.spans.isEmpty || s.phase != .rally)
            if s.pending?.id != before.pending?.id { full += 1 }
        } else {
            slowed += 1
            #expect(s.slow != before.slow)
        }
        // Outside rallies, always full speed.
        if s.phase != .rally { #expect(s.tick == before.tick + 1) }
    }
    #expect(slowed > 8 && full > 20)
}

@Test func thePointEndsSlowTime() {
    // Whatever slow time is left as the ball lands, the dead ball runs at full speed.
    var s = slowMatch(.easy, seed: 6)
    play(&s, inputs: { perfectInputs(h1, $0) }) { s, _ in s.pending.map { $0.kind == nil && $0.tick > s.tick + 5 } ?? false }
    s.slow.slow(fromTick: s.tick, toTick: s.tick + 200, extraSteps: 400)
    #expect(s.slow.rate(atStep: Double(s.step + 300)) < 0.5)
    play(&s) { _, e in e.contains { if case .point = $0 { true } else { false } } }
    let tick = s.tick, at = s.step
    for _ in 0..<60 { _ = step(&s, inputs: []) }
    #expect(s.tick == tick + 60 && s.step == at + 60 && checkInvariants(s).isEmpty)
}

@Test func botsNeverSlow() {
    var settings = MatchSettings()
    settings.difficulty = .easy
    var s = GameState(settings: settings)
    for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
        _ = step(&s, inputs: [])
        guard s.step == s.tick && s.slow == SlowTime() else {
            Issue.record("slow at \(s.tick)")
            return
        }
    }
}

// MARK: - Timing

/// `state` (a window open for `h1`) played with one input `late` real seconds off; its grade.
private func grade(_ state: GameState, _ id: ContactID, late: Double) -> Grade? {
    var s = state
    let w = s.notes.block?.id == id ? s.notes.block : nil
    let contact = Double(s.contactStep(of: id)!) * Tuning.dt
    let action: InputAction, at: Double
    if w != nil {
        (action, at) = (.block(contact: id), contact + late - Double(Tuning.blockJumpTicks / 2) * Tuning.dt)
    } else {
        at = contact + late
        action = s.pending!.kind == .attack ? .release(contact: id, aim: nil, shot: .power) : .tap(contact: id)
    }
    let stamp = Int((at / Tuning.dt + 1e-6).rounded(.down))
    let input = PlayerInput(human: h1, tick: stamp, offset: Float(max(0, at - Double(stamp) * Tuning.dt)), action: action)
    for _ in 0..<400 {
        for case .judged(id, let g) in step(&s, inputs: s.step == stamp ? [input] : []) { return g }
    }
    return nil
}

@Test func gradesAreRealTime() {
    // The same press is worth the same at every level, however slow the match around it.
    for tempo in [Tempo.faster, .stupidFast] {
        for level in Difficulty.allCases {
            let all = windowsOpened(level, tempo: tempo, seeds: 1...2)
            for kind in [TouchKind.receive, .set, .attack, .dig, .block] {
                var judged = 0
                for w in all.filter({ $0.kind == kind }).prefix(6) {
                    let id = kind == .block ? w.state.notes.block!.id : w.state.pending!.id
                    for (late, want) in [(-0.100, Grade.good), (-0.060, .perfect), (0.050, .perfect), (0.090, .good), (-0.200, .early)] {
                        // Only those there's time for.
                        let lead = kind == .block ? Tuning.blockJumpTicks / 2 : 0
                        guard Double(w.contactStep - lead - w.state.step) * Tuning.dt + late >= 0 else { continue }
                        #expect(grade(w.state, id, late: late) == want, "\(level) \(tempo) \(kind) \(late)")
                        judged += 1
                    }
                }
                #expect(judged > 6, "\(level) \(tempo) \(kind)")
            }
        }
    }
}

/// The fastest set there is, as it goes up: `count` a human swings at, and as many a human blocks.
private func fastestQuicks(_ level: Difficulty, count: Int) -> (swings: [GameState], blocks: [GameState]) {
    var swings: [GameState] = [], blocks: [GameState] = []
    var seed: UInt64 = 1
    while min(swings.count, blocks.count) < count && seed < 60 {
        var s = slowMatch(level, tempo: .stupidFast, seed: seed)
        seed += 1
        for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
            let opened = windows(step(&s, inputs: perfectInputs(h1, s))).map(\.kind)
            guard s.notes.play == .one else { continue }
            if opened.contains(.attack) { swings.append(s) }
            if opened.contains(.block) { blocks.append(s) }
        }
    }
    return (Array(swings.prefix(count)), Array(blocks.prefix(count)))
}

@Test func fastestQuickStillNeedsTiming() {                         // Review Focus 4
    let quicks = fastestQuicks(.easy, count: 8)
    #expect(quicks.swings.count == 8 && quicks.blocks.count == 8)
    var jumpsSeen = 0
    for s in quicks.swings + quicks.blocks {
        let c = s.pending!
        // It stalls for the extra second, and no longer.
        #expect(s.contactStep(c) - s.step == c.tick - s.tick + 60)
        #expect(c.tick - s.tick <= 20)
        let id = s.notes.block?.id ?? c.id
        for (late, want) in [(-0.100, Grade.good), (0, .perfect), (-0.150, .early), (-0.300, .wayEarly), (0.090, .good)] {
            #expect(grade(s, id, late: late) == want, "\(late)")
        }
        #expect(grade(s, id, late: 3) == .miss)
        // The jump is on its way up in the picture too: high as the ball crosses.
        if let w = s.notes.block {
            var t = s
            let act = s.contactStep(of: w.id)! - Tuning.blockJumpTicks / 2
            for _ in 0..<400 where t.pending?.id == c.id {
                _ = step(&t, inputs: t.step == act ? [PlayerInput(human: h1, tick: act, action: .block(contact: w.id))] : [])
            }
            if t.pending?.kind == .block {
                jumpsSeen += 1
                while let p = t.pending, p.kind == .block, t.tick < p.tick - 1 { _ = step(&t, inputs: []) }
                #expect(t.motion[w.athlete]!.height(atTick: t.tick) > 0.6 * Tuning.blockJumpHeight)
            }
        }
    }
    #expect(jumpsSeen > 3)
}

@Test func coverMatchesTheGradeAtEveryLevel() {
    // A jump so many steps off has its hands as high as the ball crosses as at full speed, however
    // slow the match was around it, on the quickest set and on a high one; and it's drawn as a jump.
    var seed: UInt64 = 1
    var sets: [PlayCall: [GameState]] = [:]
    while sets[.one, default: []].count < 4 || sets[.four, default: []].count < 4 {
        var s = slowMatch(.hard, tempo: .stupidFast, seed: seed)
        seed += 1
        for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
            let opened = windows(step(&s, inputs: perfectInputs(h1, s))).map(\.kind)
            if opened.contains(.block), let call = s.notes.play, sets[call, default: []].count < 4 { sets[call, default: []].append(s) }
        }
    }
    var early = 0, slowJumps = 0
    for call in [PlayCall.one, .four] {
        for (k, hard) in sets[call]!.enumerated() {
            let w = hard.notes.block!
            for level in Difficulty.allCases {
                var state = hard
                state.slow.decide(from: hard.tick, to: SlowTime.slowEnd(.block, contact: w.attackTick, now: hard.tick), level)
                for off in stride(from: -15, through: 15, by: 3) {
                    var s = state
                    let contact = s.contactStep(of: w.id)!, at = contact + off - Tuning.blockJumpTicks / 2
                    guard at >= s.step else { continue }
                    let jump = PlayerInput(human: h1, tick: at, action: .block(contact: w.id))
                    var last: Float = 0
                    while s.tick < w.attackTick + 8 {
                        let before = s.tick
                        for case .judged(w.id, let g) in step(&s, inputs: s.step == at ? [jump] : []) where g != .miss {
                            let want: Grade = abs(off) <= 3 ? .perfect : abs(off) <= 7 ? .good : off < 0 ? .early : .late
                            #expect(g == want, "\(call) \(level) \(off): \(g)")
                        }
                        guard s.notes.block?.grade != nil || s.step > at, let m = s.motion[w.athlete], m.jump != nil else { continue }
                        let height = m.height(atTick: s.tick)
                        // Off the floor and back without a pop.
                        if s.tick > before { #expect(abs(height - last) <= 0.1, "\(call) \(level) \(off): \(last) to \(height)") }
                        last = height
                        guard s.tick >= w.attackTick else { continue }
                        let u = Float(s.tick - (w.attackTick + off - 18)) / 36
                        #expect(abs(height - max(0, 4 * Tuning.blockJumpHeight * u * (1 - u))) < 1e-4, "\(call) \(k) \(level) \(off) at +\(s.tick - w.attackTick): \(height)")
                    }
                    if level == .easy && off <= -9 { early += 1 }
                    if s.slow != SlowTime() { slowJumps += 1 }
                }
            }
        }
    }
    #expect(early > 10 && slowJumps > 60)
}

@Test func aJumpWayOffBlocksNothing() {
    // However near its peak slow time leaves the blocker as the ball crosses, a jump timed way off
    // has no hands there. A good one has.
    func touches(_ peak: Double) -> Int {
        var n = 0
        for (k, state) in fastestQuicks(.easy, count: 8).blocks.enumerated() {
            let w = state.notes.block!
            let at = Double(state.contactStep(of: w.id)!) * Tuning.dt + peak - Double(Tuning.blockJumpTicks / 2) * Tuning.dt
            let stamp = Int((at / Tuning.dt + 1e-6).rounded(.down))
            let jump = PlayerInput(human: h1, tick: stamp, offset: Float(max(0, at - Double(stamp) * Tuning.dt)), action: .block(contact: w.id))
            var s = state
            for _ in 0..<400 where s.notes.block != nil && s.pending?.kind != .block {
                _ = step(&s, inputs: s.step == stamp ? [jump] : [])
            }
            // A jump as late as the window allows comes as the ball crosses.
            for _ in 0..<60 where s.pending?.kind == .block && s.tick < s.pending!.tick - 1 {
                _ = step(&s, inputs: s.step == stamp ? [jump] : [])
            }
            guard s.pending?.kind == .block, let grade = s.notes.block?.grade else { continue }
            #expect(grade == (abs(peak) > Tuning.earlyLateWindow ? (peak < 0 ? .wayEarly : .wayLate) : .perfect))
            for seed in UInt64(0)..<60 {
                var t = s
                t.rng = SeededRNG(seed: UInt64(k) * 60 + seed)
                for case .touched(.block, w.athlete, _) in step(&t, inputs: []) { n += 1 }
            }
        }
        return n
    }
    #expect(touches(0) > 20)
    #expect(touches(-0.300) == 0 && touches(-0.260) == 0 && touches(0.270) == 0)
}

@Test func inputsBetweenTicksCount() {
    // A block jump on a real step that takes no play tick starts at once, on the tick play is at.
    let s = fastestQuicks(.easy, count: 1).blocks[0]
    let w = s.notes.block!
    var t = s
    while t.slow.realStep(ofTick: t.tick + 1) <= t.step + 1 { _ = step(&t, inputs: []) }
    let before = t
    let events = step(&t, inputs: [PlayerInput(human: h1, tick: t.step, offset: 0.004, action: .block(contact: w.id))])
    #expect(t.tick == before.tick && t.step == before.step + 1)
    #expect(events.contains { if case .judged(w.id, _) = $0 { true } else { false } })
    #expect(t.motion[w.athlete]?.jump?.startTick == before.tick)
    // Nothing else moved.
    #expect(t.positions == before.positions && t.ball == before.ball && t.rng == before.rng)
    // From the future it doesn't count.
    var f = before
    let none = step(&f, inputs: [PlayerInput(human: h1, tick: f.step + 1, action: .block(contact: w.id))])
    #expect(none.isEmpty && f.notes.block?.grade == nil)
}

@Test func missComesAfterRealGrace() {
    for level in Difficulty.allCases {
        let all = windowsOpened(level, tempo: .stupidFast, seeds: 1...1)
        for kind in [TouchKind.receive, .set, .attack, .dig] {
            guard let w = all.first(where: { $0.kind == kind }) else { Issue.record("no \(kind)"); continue }
            var s = w.state
            let id = s.pending!.id
            var at: Int?
            for _ in 0..<600 where at == nil {
                if step(&s, inputs: []).contains(.judged(id, .miss)) { at = s.step }
            }
            #expect(at == w.contactStep + nearestTicks(Tuning.graceWindow), "\(level) \(kind)")
        }
    }
}

@Test func serveIsTimedInRealSteps() {
    // After rallies in slow time, the toss still takes its real second.
    var s = slowMatch(.easy, seed: 3)
    var serves = 0
    for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver && serves < 4 {
        let before = s
        let events = step(&s, inputs: perfectInputs(h1, s))
        if let toss = s.serveToss, before.serveToss == nil, s.step > s.tick {
            serves += 1
            let top = Int((toss.toss.contactTime * 60 - 1e-9).rounded(.up))
            #expect(top - s.step <= 60 && top - s.step >= 59)
            #expect(s.contactStep(s.pending!) == top)
            #expect(windows(events).contains { $0.kind == .serve && $0.step == top })
        }
    }
    #expect(serves >= 3)
}

// MARK: - Coming back

@Test func resumesFromMidSlow() throws {                            // Review Focus 5
    var settings = MatchSettings()
    settings.difficulty = .easy
    settings.seed = 8
    settings.pointsToWin = 6
    let humans = [HumanSlot(id: h1, team: .home), HumanSlot(id: h2, team: .away)]
    var s = GameState(settings: settings, humans: humans)
    var log = InputLog()
    var events: [GameEvent] = []
    var kept: [(state: GameState, entries: Int, events: Int)] = []
    for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
        let inputs = perfectInputs(h1, s) + perfectInputs(h2, s)
        log.record(inputs, before: s)
        events += step(&s, inputs: inputs)
        // Half way through a slow tick.
        if s.slow.rate(atStep: Double(s.step)) < 0.5, s.slow.realStep(ofTick: s.tick) < s.step, s.step % 40 == 0 {
            kept.append((s, log.entries.count, events.count))
        }
    }
    #expect(s.phase == .matchOver && s.step > s.tick + 600 && kept.count > 5)
    for k in kept {
        // Through JSON, then on with the rest of the log.
        var t = try JSONDecoder().decode(GameState.self, from: try JSONEncoder().encode(k.state))
        #expect(t == k.state)
        var rest = Array(log.entries[k.entries...])
        var after: [GameEvent] = []
        while t.phase != .matchOver && t.step <= s.step {
            let due = rest.prefix { $0.step == t.step }
            rest.removeFirst(due.count)
            after += step(&t, inputs: due.map(\.input))
        }
        #expect(t == s)
        #expect(after == Array(events[k.events...]))
    }
    let again = replay(settings, humans: humans, log: log)
    #expect(again.state == s && again.events == events)
}

@Test func drawsEveryFrameSmoothly() {
    // Drawn at 120 Hz, `drawAlpha` of the way from the tick before: play time never skips or goes
    // back within a flight, and never strays far past the newest tick.
    var s = slowMatch(.easy, tempo: .stupidFast, seed: 5, both: true)
    var previous = s, last: Double?, most = 0.0, over = 0
    for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
        let was = s
        _ = step(&s, inputs: perfectInputs(h1, s) + perfectInputs(h2, s))
        if s.tick > was.tick { previous = was }
        for half in [0.0, 0.5] {
            let a = s.drawAlpha(from: previous, atStep: Double(s.step) + half)
            let t = previous.time + (s.time - previous.time) * a
            most = max(most, a)
            if a > 1 { over += 1 }
            if s.step > 2 { #expect(abs(t - (s.slow.playTime(atStep: Double(s.step) + half) - Tuning.dt)) < 1e-9) }
            if let last, was.phase == .rally, s.phase == .rally { #expect((-1e-9...Tuning.dt / 2 + 1e-9).contains(t - last)) }
            last = t
        }
    }
    #expect(over > 100 && most < 1.9)
}
