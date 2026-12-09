import Dispatch
import Foundation
import SpikeCore
import Testing
@testable import SpikeNet

/// One of the host's big plays, as the match ended up, with the human touch it came off, if it did.
private struct HostPlay {
    var play: BigPlay
    /// Its contact (nil for one known otherwise), and whose it was.
    var touch: ContactID?
    var maker: HumanID?
}

struct BigReport: Sendable {
    var match = MatchReport()
    var finished = false
    var inStep = false
    var slowest = 1.0
    var hostPlays: [BigPlay.Kind: Int] = [:]
    /// Each guest's, against the host's: missed, shown though the host never had it, shown before
    /// the host's word on another human's touch, and the most steps after its start its own maker's
    /// phone first showed it.
    var missed = 0
    var extra = 0
    var early: [String] = []
    var ownShown = 0
    var ownLate = 0
    var othersShown = 0
    /// The host's dimes, and the guests'.
    var dimes = 0
    var guestDimes: [Int] = []
    /// The host's plays, for each guest; those a guest said were confirmed; and those the host took
    /// back.
    var plays = 0
    var confirmed = 0
    var takenBack = 0
    /// Touches made before the toucher's phone knew of a big play on the ball's way to them, and
    /// those not judged as they were made.
    var unaware = 0
    var lost: [String] = []
    /// Those whose grade was shown more than once.
    var judgedAgain = 0
}

/// A match with big plays between two humans across `link`, watched.
func playBig(seed: UInt64, link: SimNetwork.Link, level: Difficulty, guestTeam: TeamSide, tempo: Tempo = .faster) -> BigReport {
    final class Watch {
        var shown: [(play: BigPlay, step: Int, snapshot: Int)] = []
        var read = 0
        var confirmed: [BigPlay] = []
        var sent: [ContactID: (time: Double, seen: Int)] = [:]
        var listening = false
    }
    let watches = [Watch(), Watch()]
    // The host's step as each contact's touch got to it.
    var heard: [ContactID: Int] = [:]
    var r = BigReport()
    // Where the host had each contact in the end, and whether a big play was on the way to it.
    var contacts: [ContactID: (step: Int, stall: Int, block: Bool)] = [:]
    let (match, rig) = playMatch(seed: seed, link: link, guestTeam: guestTeam, pointsToWin: 7, level: level, homeLink: link,
                                 bigPlays: .all, tempo: tempo) { rig, a, b in
        let record = rig.server.onStep
        rig.server.onStep = { step, events, again in
            record?(step, events, again)
            let s = rig.server.state
            for case .judged(let id, _) in events where heard[id] == nil { heard[id] = step }
            r.slowest = min(r.slowest, s.slow.rate(atStep: Double(s.step)))
            for id in [s.pending?.id, s.notes.block?.id].compactMap({ $0 }) {
                if let at = s.contactStep(of: id) { contacts[id] = (at, s.bigPlayStall(to: id), s.notes.block?.id == id) }
            }
        }
        for (w, g) in zip(watches, [a, b]) {
            g.onFrameDebug = { g in
                for i in rig.server.snapshot().pending.map(\.input) + rig.server.state.inputBuffer {
                    if let id = i.contact, heard[id] == nil { heard[id] = rig.server.state.step }
                }
                guard let loop = g.loop else { return }
                if !w.listening {
                    w.listening = true
                    let was = loop.onInputSent
                    loop.onInputSent = { i in
                        was?(i)
                        if let id = i.contact, let seen = loop.predicted.contactStep(of: id) { w.sent[id] = (i.time, seen) }
                    }
                }
                for e in g.events[w.read...] {
                    if case .bigPlay(let p) = e.event { w.shown.append((p, e.from, loop.snapshotStep ?? -1)) }
                }
                w.read = g.events.count
                if let p = loop.predicted.bigPlay, loop.isConfirmed(p), w.confirmed.last != p { w.confirmed.append(p) }
            }
        }
    }
    let host = rig.server.state
    let loops = rig.guests.map { $0.loop! }
    r.match = match
    r.finished = host.phase == .matchOver
    r.inStep = loops.allSatisfy { $0.state(at: host.step) == host && $0.current.score == host.score }
    // The host's plays, and who made them.
    var plays: [HostPlay] = [], owners: [ContactID: HumanID] = [:]
    var struck: ContactID?, jump: ContactID?
    for step in rig.hostEvents.keys.sorted() {
        let events = rig.hostEvents[step]!
        var judged: ContactID?
        for e in events {
            switch e {
            case .window(let id, let kind, let owner, _):
                owners[id] = owner
                if kind == .block { jump = id }
            case .judged(let id, _): judged = id
            case .served, .touched(.attack, _, _): struck = judged
            case .bigPlay(let p):
                let touch = p.kind == .blockTouch ? jump : p.kind == .stuff ? nil : p.kind.endsPoint ? struck : judged
                plays.append(HostPlay(play: p, touch: touch, maker: touch.flatMap { owners[$0] }))
                r.hostPlays[p.kind, default: 0] += 1
            case .dime: r.dimes += 1
            default: break
            }
        }
    }
    for (w, g) in zip(watches, rig.guests) {
        for h in plays {
            guard let first = w.shown.first(where: { $0.play.bits == h.play.bits && $0.play.kind == h.play.kind }) else {
                r.missed += 1
                continue
            }
            if h.maker == g.human {
                r.ownShown += 1
                r.ownLate = max(r.ownLate, first.step - h.play.startStep)
            } else if h.maker != nil {
                r.othersShown += 1
                // Its maker's touch must have got here by way of the host.
                let at = heard[h.touch!] ?? .max
                if first.snapshot < at { r.early.append("seed \(seed) \(h.play.kind) heard at \(at): shown at \(first.step) on snapshot \(first.snapshot)") }
            }
        }
        r.extra += w.shown.filter { s in !plays.contains { $0.play.bits == s.play.bits && $0.play.kind == s.play.kind } }.count
        r.plays += plays.count
        r.confirmed += w.confirmed.count
        r.takenBack += w.confirmed.filter { c in !plays.contains { $0.play == c } }.count
        r.guestDimes.append(g.events.filter { if case .dime = $0.event { true } else { false } }.count)
        for (id, sent) in w.sent {
            guard let at = contacts[id], at.stall > 0, at.step - sent.seen > ServerLoop.capSteps, let grade = rig.hostGrades[id] else { continue }
            // (A set that went to another hitter than the guess's moves more than the play does.)
            guard at.step - sent.seen <= at.stall + ServerLoop.capSteps else { continue }
            r.unaware += 1
            let lead = at.block ? Double(Tuning.blockJumpTicks / 2) * Tuning.dt : 0
            let made = TimingJudge.grade(inputTime: sent.time + lead, contactTime: Double(sent.seen) * Tuning.dt)
            if g.events.filter({ $0.event == .judged(id, grade) }).count > 1 { r.judgedAgain += 1 }
            if made != grade { r.lost.append("seed \(seed) \(id.raw): made \(made), judged \(grade)") }
        }
    }
    return r
}

private func playBigs(_ count: Int, seed: UInt64, link: SimNetwork.Link, levels: [Difficulty] = Difficulty.allCases,
                      tempo: Tempo = .faster) -> [BigReport] {
    let out = LockedBox<[BigReport]>(Array(repeating: BigReport(), count: count))
    DispatchQueue.concurrentPerform(iterations: count) { i in
        let r = playBig(seed: seed + UInt64(i) * 7, link: link, level: levels[i % levels.count], guestTeam: i % 2 == 0 ? .away : .home, tempo: tempo)
        out.withLock { $0[i] = r }
    }
    return out.withLock { $0 }
}

/// Played once, read by the tests.
private let bigMatches = playBigs(24, seed: 7000, link: rough)
/// A quarter of a second there and back, where a phone hears of another's play late.
private let farMatches = playBigs(24, seed: 8000, link: .init(oneWayDelay: 0.120, jitter: 0.005), levels: [.hard], tempo: .stupidFast)

/// Big plays (thumb controls spec §3) between a host and its guests.
@Suite struct BigPlayNetTests {
    @Test func everyoneStaysInStep() {
        for matches in [bigMatches, farMatches] {
            #expect(matches.allSatisfy { $0.finished && $0.inStep && $0.match.converged })
        }
        #expect(bigMatches.allSatisfy { $0.slowest < 0.12 })
        let judged = bigMatches.map(\.match.ownJudged).reduce(0, +)
        let overruled = bigMatches.map(\.match.overruled).reduce(0, +)
        let late = bigMatches.map(\.match.shownLate).reduce(0, +)
        let ball = bigMatches.map(\.match.maxBallJump).max()!
        print("big: own touches \(judged), overruled \(overruled), shown late \(late), ball \(ball) m; "
              + "\(bigMatches.reduce(into: [:]) { $0.merge($1.hostPlays, uniquingKeysWith: +) })")
        #expect(judged > 24 * 15)
        #expect(Double(overruled) < 0.02 * Double(judged))
        #expect(late == 0)
        #expect(ball <= 0.5)
    }

    /// A phone starts its own player's big play at once, and another's only on the host's word.
    @Test func startsAtOnceOrOnTheRealTouch() {
        let own = bigMatches.map(\.ownShown).reduce(0, +), others = bigMatches.map(\.othersShown).reduce(0, +)
        let late = bigMatches.map(\.ownLate).max()!
        let early = bigMatches.flatMap(\.early)
        let missed = bigMatches.map(\.missed).reduce(0, +), extra = bigMatches.map(\.extra).reduce(0, +)
        print("big plays: own \(own) at most \(late) steps late, others' \(others), too early \(early.count), missed \(missed), taken back \(extra)")
        let grace = Int((Tuning.graceWindow * Double(Tuning.stepsPerSecond)).rounded())
        #expect(own > 200 && others > 200)
        #expect(late <= grace)
        #expect(early == [])
        #expect(missed == 0)
        #expect(Double(extra) < 0.02 * Double(own + others))
    }

    /// What a guest says is confirmed, the host never takes back, and nearly all are while they last.
    @Test func confirmedPlaysStand() {
        let confirmed = bigMatches.map(\.confirmed).reduce(0, +), plays = bigMatches.map(\.plays).reduce(0, +)
        print("confirmed \(confirmed) of \(plays)")
        #expect(bigMatches.allSatisfy { $0.takenBack == 0 })
        #expect(Double(confirmed) > 0.95 * Double(plays))
    }

    /// DIME! is on both phones, however the other's pass was guessed.
    @Test func dimesAreOnBothPhones() {
        let host = bigMatches.map(\.dimes).reduce(0, +), guests = bigMatches.flatMap(\.guestDimes).reduce(0, +)
        print("dimes: host \(host), guests \(guests)")
        #expect(host > 100)
        #expect(abs(guests - 2 * host) <= host / 25)
    }

    /// A touch made before its toucher's phone heard of the big play that slowed the ball to it keeps
    /// the timing it was made with.
    @Test func touchesMadeUnawareKeepTheirTiming() {
        for matches in [bigMatches, farMatches] {
            let unaware = matches.map(\.unaware).reduce(0, +), lost = matches.flatMap(\.lost)
            print("touches made unaware of a big play: \(unaware), lost \(lost.count)")
            #expect(lost == [])
            #expect(matches.allSatisfy { $0.judgedAgain == 0 })
        }
        #expect(farMatches.map(\.unaware).reduce(0, +) > 5)
    }

    /// The same, at its plainest: an input for a contact a big play put off waits with it.
    @Test func inputsWaitForAPlay() {
        var s = busyState()
        s.slow = SlowTime()
        s.step = s.tick
        let c = ContactID(raw: 900)
        s.pending = PendingContact(kind: .attack, team: .home, athlete: AthleteID(team: .home, index: 1), tick: s.tick + 70, id: c, owner: HumanID(raw: 1))
        let input = PlayerInput(human: HumanID(raw: 1), tick: s.step - 2, offset: 0.004, action: .release(contact: c, aim: nil, shot: .power))
        let at = s.step + 70
        // Without one, the cap.
        #expect(Placement.placed(NetInput(input, seen: at - 70), s)?.tick == input.tick + ServerLoop.capSteps)
        #expect(Placement.placed(NetInput(input, seen: at + 70), s)?.tick == input.tick - ServerLoop.capSteps)
        // With one, as far as it put the contact off, and the cap.
        s.bigPlays.contact = c
        s.bigPlays.newest = BigPlay(kind: .butter, athlete: AthleteID(team: .home, index: 0), spot: .zero, bits: 1, startStep: s.step - 1,
                                    steps: 42, returnSteps: 30)
        #expect(Placement.placed(NetInput(input, seen: at - 70), s)?.tick == input.tick + 70)
        #expect(Placement.placed(NetInput(input, seen: at - 200), s)?.tick == input.tick + 72 + ServerLoop.capSteps)
        // A phone that knew of it.
        #expect(Placement.placed(NetInput(input, seen: at), s)?.tick == input.tick)
        #expect(Placement.placed(NetInput(input, seen: at + 70), s)?.tick == input.tick - ServerLoop.capSteps)
        // A block's contact is the attack's.
        s.notes.block = BlockWindow(id: ContactID(raw: 901), owner: HumanID(raw: 1), athlete: AthleteID(team: .home, index: 1), attack: c,
                                    attackTick: s.tick + 70)
        let jump = PlayerInput(human: HumanID(raw: 1), tick: s.step - 2, action: .block(contact: ContactID(raw: 901)))
        #expect(Placement.placed(NetInput(jump, seen: at - 70), s)?.tick == jump.tick + 70)
    }

    /// A touch that has been heard of isn't guessed at, even on the step it's played; a jump that
    /// hasn't is, as the ball gets to the block.
    @Test func whatIsAGuess() throws {
        let rig = Rig(settings: SlowTimeNetTests.settings(seed: 3, .hard), seed: 3)
        rig.join(team: .home, link: .init(oneWayDelay: 0.040), skill: 0.95, seed: 3)
        rig.join(team: .away, link: .init(oneWayDelay: 0.040), skill: 0.95, seed: 1003)
        let g = rig.guests[0], other = rig.guests[1].human
        var touches = 0, blocks = 0
        for _ in 0..<(120 * 90) {
            rig.frame()
            guard let loop = g.loop, let c = rig.server.state.pending else { continue }
            let s = rig.server.state
            if c.kind == .block, let w = s.notes.block, w.owner == other, w.id == c.id {
                var t = s
                t.notes.block!.grade = nil
                while t.contactStep(c) > t.step + 1 {
                    #expect(!loop.guessesNoJump(t, due: []))
                    _ = step(&t, inputs: [])
                }
                blocks += 1
                let jump = PlayerInput(human: other, tick: t.step, action: .block(contact: c.id))
                #expect(loop.guessesNoJump(t, due: []) && !loop.guessesNoJump(t, due: [jump]))
                t.notes.block!.grade = .late
                #expect(!loop.guessesNoJump(t, due: []))
                // One's own is never a guess.
                #expect(!rig.guests[1].loop!.guessesNoJump(t, due: []))
                t.notes.block!.grade = nil
                #expect(!rig.guests[1].loop!.guessesNoJump(t, due: []))
                // It marks the prediction, and nothing that comes of it starts a big play there.
                var waiting: [NetInput] = []
                _ = loop.stepOnce(&t, &waiting)
                #expect(t.bigPlays.isGuess)
            } else if c.owner == other, c.kind == .receive || c.kind == .set || c.kind == .dig, s.contactStep(c) == s.step + 1 {
                var t = s
                t.inputBuffer = []
                touches += 1
                let tap = PlayerInput(human: other, tick: t.step, action: .tap(contact: c.id))
                #expect(loop.guesses(t, due: [], []).count == 1)
                #expect(loop.guesses(t, due: [tap], []).isEmpty && loop.guesses(t, due: [], [NetInput(tap)]).isEmpty)
                var waiting = [NetInput(tap)], blind: [NetInput] = [], u = t
                _ = loop.stepOnce(&t, &waiting)
                _ = loop.stepOnce(&u, &blind)
                #expect(!t.bigPlays.isGuess && u.bigPlays.isGuess)
            }
        }
        #expect(touches > 10 && blocks > 2)
    }

    /// A guest's own butter set whose touch never gets to the host in time is taken back: the slow
    /// motion goes with it, and it was never confirmed.
    @Test func aCorrectionTakesItBack() throws {
        var started = 0
        for seed in UInt64(40)...47 {
            var settings = SlowTimeNetTests.settings(seed: seed, .hard)
            settings.pointsToWin = 5
            settings.bigPlays = .all
            let rig = Rig(settings: settings, seed: seed)
            let link = SimNetwork.Link(oneWayDelay: 0.040)
            rig.join(team: .home, link: link, skill: 1, seed: seed)
            let g = rig.guests[0]
            let setting = (0..<(120 * 60)).contains { _ in
                rig.frame()
                guard let s = g.loop?.predicted, let c = s.pending else { return false }
                return c.kind == .set && c.owner == g.human && s.contactStep(c) - s.step == 12
            }
            try #require(setting)
            let loop = try #require(g.loop)
            rig.net.setLink(SimNetwork.Link(oneWayDelay: 0.040, loss: 1), from: g.end.id, to: rig.serverEnd.id)
            var seen: BigPlay?, confirmed = false, gone = false, slow = false
            for _ in 0..<(120 * 4 / 5) {
                rig.frame()
                if let p = loop.predicted.bigPlay, p.kind == .butter {
                    seen = p
                    confirmed = confirmed || loop.isConfirmed(p)
                    if loop.predicted.slow.rate(atStep: loop.clockStep(rig.now)) < 0.12 { slow = true }
                } else if seen != nil {
                    gone = true
                }
            }
            rig.net.setLink(link, from: g.end.id, to: rig.serverEnd.id)
            if let seen {
                started += 1
                #expect(slow && gone && !confirmed, "seed \(seed)")
                #expect(rig.server.state.bigPlays.newest != seen && loop.predicted.bigPlay != seen)
                #expect(loop.predicted.slow == rig.server.state.slow)
            }
            SlowTimeNetTests.expectInStep(rig, "seed \(seed)")
        }
        print("taken back: \(started)")
        #expect(started >= 4)
    }

    /// A grade shown once isn't shown again when its touch comes, held off by a play, even if the touch
    /// makes the next play: what counts is what held it as it was waited for.
    @Test func aHeldGradeShowsOnce() throws {
        let rig = Rig(settings: SlowTimeNetTests.settings(seed: 3, .hard), seed: 3)
        let g = rig.join(team: .home, link: .init(oneWayDelay: 0.040), skill: 0.95, seed: 3)
        rig.run(seconds: 3)
        let loop = try #require(g.loop)
        let c = ContactID(raw: 900), judged = GameEvent.judged(c, .perfect)
        var before = loop.predicted
        before.step = 5000
        #expect(loop.show([judged], before: before) == [judged])
        // Held for 70 steps by a play on the ball's way to it; on that step the ball goes on to another.
        before.step = 5070
        before.bigPlays.contact = c
        before.bigPlays.newest = BigPlay(kind: .blockTouch, athlete: AthleteID(team: .home, index: 2), spot: .zero, bits: 1, startStep: 4990,
                                         steps: 42, returnSteps: 30)
        #expect(loop.show([judged], before: before) == [])
        // Without one it's another touch.
        before.step = 5300
        before.bigPlays.newest = nil
        #expect(loop.show([judged], before: before) == [judged])
    }

    /// A snapshot that disagrees takes the prediction's big play back, its slow motion and all: the
    /// late block the guest knew of was really PERFECT, and the kill is a stuff; the guest's own dig
    /// was late, and no great one.
    @Test(arguments: [TouchKind.block, .dig]) func aSnapshotTakesItBack(kind: TouchKind) throws {
        let me = HumanID(raw: 1), other = HumanID(raw: 2)
        /// `s` sent to a new phone, and then, `later` steps on, `real` sent as the host's.
        func correct(_ s: GameState, with real: GameState, later: Int) throws -> (before: GameState, after: GameState, events: [GameEvent]) {
            let net = SimNetwork(seed: 1), host = net.endpoint(), end = net.endpoint()
            let loop = PredictingClientLoop(transport: end, server: host.id, human: me, settings: s.settings, startStep: s.step)
            var now = 0.0, events: [GameEvent] = []
            func send(_ s: GameState) throws {
                host.send(try Wire.encode(.snapshot(Snapshot(step: s.step, dynamic: s.dynamic(), confirmedThrough: [], confirmed: Confirmed(
                    step: s.step - 9, points: s.score.points, winner: nil, celebrations: [])))), to: end.id)
                net.advance(to: now)
            }
            try send(s)
            events += loop.advance(to: now)
            while loop.predicted.step < s.step + later {
                now += Tuning.dt
                net.advance(to: now)
                events += loop.advance(to: now)
            }
            let before = loop.predicted
            try send(real)
            events += loop.advance(to: now)
            #expect(loop.predicted.step == before.step && loop.corrections == 1)
            return (before, loop.predicted, events)
        }
        var taken = 0
        for seed in UInt64(1)...60 where taken < 4 {
            var settings = SlowTimeNetTests.settings(seed: seed, .medium)
            settings.bigPlays = .all
            var sims = [SimHuman(id: me, team: .home, skill: 0.95, seed: seed), SimHuman(id: other, team: .away, skill: 0.95, seed: seed + 9)]
            var s = GameState(settings: settings, humans: sims.map(\.slot))
            for _ in 0..<(60 * 120) where s.phase != .matchOver && taken < 4 {
                // The step that plays the block, or the guest's dig, two ways.
                var guessed = s, real = s, inputs: [PlayerInput] = []
                var due = false
                if kind == .block, let c = s.pending, c.kind == .block, let w = s.notes.block, w.owner == other, s.contactStep(c) == s.step + 1 {
                    due = true
                    guessed.notes.block!.grade = .late
                    real.notes.block!.grade = .perfect
                } else if kind == .dig, let c = s.pending, c.kind == .dig, c.owner == me, s.contactStep(c) == s.step + 1 {
                    due = true
                    let tap = PlayerInput(human: me, tick: s.step, offset: 0.008, action: .tap(contact: c.id))
                    guessed.inputBuffer = [tap]
                    real.inputBuffer = [PlayerInput(human: me, tick: s.step - 20, offset: 0, action: .tap(contact: c.id))]
                    guessed.pending!.power = 0.8
                    real.pending!.power = 0.8
                }
                for roll in UInt64(0)..<(due ? 40 : 0) where taken < 4 {
                    guessed.rng = SeededRNG(seed: roll)
                    real.rng = guessed.rng
                    var a = guessed, b = real
                    for _ in 0..<(kind == .block ? 6 : 3) {
                        _ = step(&a, inputs: [])
                        _ = step(&b, inputs: [])
                    }
                    guard let p = a.bigPlays.newest, kind == .block ? p.kind.pool == .power || p.kind.pool == .tool : p.kind.pool == .dig,
                          kind == .block ? b.bigPlays.newest?.kind == .stuff : b.bigPlays.newest == nil else { continue }
                    let later = max(kind == .block ? p.startStep - s.step + 2 : 6, 5)
                    guard later < 40 else { continue }
                    // What the guest should come to: the real state, played on as long.
                    let r = try correct(guessed, with: b, later: later)
                    taken += 1
                    #expect(r.before.bigPlay == p && r.events.contains(.bigPlay(p)))
                    #expect(r.after.bigPlays.newest == b.bigPlays.newest && r.after.bigPlay != p)
                    #expect((b.tick...(b.tick + 90)).allSatisfy { r.after.slow.realStep(ofTick: $0) == b.slow.realStep(ofTick: $0) })
                    #expect(r.after.slow.realStep(ofTick: r.after.tick) <= r.after.step && r.after.slow.realStep(ofTick: r.after.tick + 1) > r.after.step)
                    if kind == .block { #expect(b.slow != a.slow) } else { #expect(r.before.slow.rate(atStep: Double(r.before.step)) < 0.12) }
                }
                for i in sims.indices { inputs += sims[i].inputs(for: s) }
                _ = step(&s, inputs: inputs)
            }
        }
        #expect(taken == 4)
    }

    /// The host pauses in the middle of a big play, in the rally and around a landing: it comes back
    /// where it was, as slow as it was, and the play goes on.
    @Test(arguments: [false, true]) func pausedInABigPlay(landing: Bool) throws {
        for seed in UInt64(80)...82 {
            let rig = Rig(settings: { var s = SlowTimeNetTests.settings(seed: seed); s.pointsToWin = 5; s.bigPlays = .all; return s }(), seed: seed)
            let link = SimNetwork.Link(oneWayDelay: 0.020, jitter: 0.004)
            rig.join(team: .home, link: link, skill: 0.95, seed: seed)
            rig.join(team: .away, link: link, skill: 0.95, seed: seed + 1000)
            let g = rig.guests[0]
            let found = (0..<(120 * 120)).contains { _ in
                rig.frame()
                let s = rig.server.state
                guard let p = s.bigPlay, p.kind.endsPoint == landing, (20...40).contains(s.step - p.startStep) else { return false }
                return rig.guests.allSatisfy { $0.loop?.predicted.bigPlay == p }
            }
            try #require(found)
            let loop = try #require(g.loop)
            let p = try #require(rig.server.state.bigPlay)
            rig.server.pause()
            rig.run(seconds: 0.2)
            let frozen = SlowTimeNetTests.drawn(loop), h = rig.server.state
            rig.run(seconds: 3)
            #expect(SlowTimeNetTests.drawn(loop) == frozen && rig.server.state == h)
            rig.server.resume(now: rig.now)
            rig.frame()
            rig.frame()
            #expect(rig.server.state.bigPlay == p && rig.server.state.slow == h.slow)
            let moves = SlowTimeNetTests.drawnMoves(rig, g, seconds: 0.2)
            #expect(loop.predicted.bigPlay == p)
            #expect(moves.forward < 0.5 * Tuning.dt / 2 && moves.back < 1e-3, "seed \(seed): \(moves)")
            SlowTimeNetTests.expectInStep(rig, "seed \(seed)")
        }
    }

    /// A phone that rejoins in the middle of a big play is in it too.
    @Test func rejoinedInABigPlay() throws {
        let rig = Rig(settings: { var s = SlowTimeNetTests.settings(seed: 5); s.pointsToWin = 6; s.bigPlays = .all; return s }(), seed: 5)
        let link = SimNetwork.Link(oneWayDelay: 0.020, jitter: 0.004)
        let gone = rig.join(team: .home, link: link, skill: 0.95, seed: 5)
        rig.join(team: .away, link: link, skill: 0.95, seed: 1005)
        rig.run(seconds: 10)
        gone.loop!.leave()
        gone.silent = true
        rig.run(seconds: 0.5)
        let found = (0..<(120 * 120)).contains { _ in
            rig.frame()
            let s = rig.server.state
            return s.bigPlay.map { s.step == $0.startStep + 10 } ?? false
        }
        try #require(found)
        let p = rig.server.state.bigPlay
        let back = rig.rejoin(gone, link: link)
        for _ in 0..<60 { rig.frame() }
        let loop = try #require(back.loop)
        #expect(loop.predicted.bigPlay == p)
        #expect(back.events.contains { $0.event == .bigPlay(p!) })
        SlowTimeNetTests.expectInStep(rig, "rejoined")
    }
}

