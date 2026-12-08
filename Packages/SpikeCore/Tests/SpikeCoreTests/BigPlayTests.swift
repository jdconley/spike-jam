import Foundation
import Testing
@testable import SpikeCore



private func bigMatch(_ mode: BigPlayMode = .all, _ level: Difficulty = .easy, tempo: Tempo = .faster, seed: UInt64,
                      both: Bool = false, game: GameType = .mens) -> GameState {
    var settings = MatchSettings()
    settings.bigPlays = mode
    settings.difficulty = level
    settings.tempo = tempo
    settings.seed = seed
    settings.gameType = game
    var humans = [HumanSlot(id: h1, team: .home)]
    if both { humans.append(HumanSlot(id: h2, team: .away)) }
    return GameState(settings: settings, humans: humans)
}

/// `perfectInputs`, with every set pushed to a hitter.
private func aimed(_ h: HumanID, _ s: GameState) -> [PlayerInput] {
    perfectInputs(h, s).map { i in
        guard let c = s.pending, c.kind == .set, i.contact == c.id, case .tap = i.action, let setter = c.athlete else { return i }
        let options = SetterAI.options(s, team: c.team, passQuality: s.notes.passQuality, setter: setter).filter { $0.call != .dump }
        var i = i
        i.action = .setTo(contact: c.id, hitter: options[Int(c.id.raw) % options.count].hitter)
        return i
    }
}

/// Plays a match, handing over each step: the state before, the state after and its events.
private func playOut(_ start: GameState, _ inputs: (GameState) -> [PlayerInput], _ each: (GameState, GameState, [GameEvent]) -> Void) {
    var s = start
    for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
        let before = s
        let events = step(&s, inputs: inputs(s))
        each(before, s, events)
    }
    #expect(s.phase == .matchOver)
}

private func started(_ events: [GameEvent]) -> [BigPlay] {
    events.compactMap { if case .bigPlay(let p) = $0 { p } else { nil } }
}

// MARK: - Shapes

@Test func slowTimeShapes() {
    for (ticks, extra) in [(13, 39), (14, 42), (5, 49), (8, 22), (6, 6), (1, 3), (1, 60), (40, 60)] {
        for shape in [SlowTime.Shape.ease, .hold, .into, .outOf] {
            var slow = SlowTime()
            slow.slow(fromTick: 100, toTick: 100 + ticks, extraSteps: extra, shape: shape)
            let end = 100 + ticks + extra
            #expect(slow.realStep(ofTick: 100) == 100 && slow.realStep(ofTick: 100 + ticks) == end)
            #expect(slow.rate(atStep: 99) == 1 && slow.rate(atStep: Double(end)) == 1)
            let rates = (0..<(ticks + extra)).map { slow.rate(atStep: 100.5 + Double($0)) }
            let steepest = 1 / (1 + 3 * Double(extra) / Double(ticks)), even = Double(ticks) / Double(ticks + extra)
            for (a, b) in zip(rates, rates.dropFirst()) {
                switch shape {
                case .ease: break
                case .hold: #expect(abs(a - even) < 1e-9 && abs(b - even) < 1e-9)
                case .into: #expect(b <= a + 1e-9)
                case .outOf: #expect(b >= a - 1e-9)
                }
            }
            #expect(rates.min()! > (shape == .hold ? even : steepest) - 1e-9)
            // Play time runs on smoothly and agrees with the ticks taken.
            for k in 0...(end - 90) * 4 {
                let x = 90 + Double(k) / 4, t = slow.playTime(atStep: x) / Tuning.dt
                #expect(slow.playTime(atStep: x + 0.25) > slow.playTime(atStep: x))
                if x == x.rounded() {
                    let tick = Double(slow.tick(atStep: Int(x)))
                    #expect(t >= tick - 1e-6 && t < tick + 1, "\(shape) \(ticks)+\(extra) at \(x)")
                }
            }
        }
    }
}

@Test func aLandingIsSlowestAsItLands() {
    for lead in [1, 3, 8, 13] {
        var slow = SlowTime()
        slow.slowLanding(at: 100 + lead, from: 100)
        #expect(slow.realStep(ofTick: 100) == 100 && slow.realStep(ofTick: 127) == 208)
        let rates = (0..<108).map { (at: 100 + $0, rate: slow.rate(atStep: 100.5 + Double($0))) }
        let slowest = rates.min { $0.rate < $1.rate }!
        #expect(abs(slowest.rate - 0.1) < 0.01)
        #expect(abs(slowest.at - slow.realStep(ofTick: 100 + lead)) <= 2, "\(lead): \(slowest.at)")
        #expect(slow.rate(atStep: 208) == 1)
    }
}

@Test func aSlamIsHeldAndThenOver() {
    for lead in [1, 3, 8, 13] {
        var slow = SlowTime(), other = SlowTime()
        slow.slowLanding(at: 100 + lead, from: 100, slams: true)
        other.slowLanding(at: 100 + lead, from: 100)
        let landed = slow.realStep(ofTick: 100 + lead)
        // Down to the floor as any other.
        for step in 100..<landed { #expect(slow.rate(atStep: Double(step) + 0.5) == other.rate(atStep: Double(step) + 0.5)) }
        // Squashed for 0.2 to 0.3 s, as slow as it gets.
        let held = Tuning.slamHoldSteps, back = Tuning.slamBackSteps
        #expect((12...18).contains(held))
        for step in landed..<(landed + held) { #expect(slow.rate(atStep: Double(step) + 0.5) < 0.13) }
        #expect(slow.realStep(ofTick: 100 + lead + Tuning.slamHoldTicks) == landed + held)
        // And then full speed within a tenth of a second.
        #expect(back <= 6)
        for step in (landed + held + back)..<(landed + 120) { #expect(slow.rate(atStep: Double(step) + 0.5) == 1) }
    }
}

@Test func aTouchsPlayFitsOrIsSkipped() {
    for steps in [Tuning.bigPlayDigSteps, Tuning.bigPlayTouchSteps] {
        for extra in [0, 30, 60] {
            var last: PlayPlan?
            for room in 0...80 {
                guard let p = PlayPlan.fit(steps: steps, extra: extra, room: room) else {
                    // The shortest play, the return and half the time to decide, at 16 steps a tick.
                    #expect(last == nil && room < (extra == 0 ? 4 : 6), "\(steps) \(extra) \(room)")
                    continue
                }
                var slow = SlowTime()
                slow.slowTouch(at: 500, p)
                let back = p.steps + p.backSteps
                // The play, then the return, each as long as it says; as long as it should be, unless the
                // ball hasn't the time.
                #expect((32...steps).contains(p.steps))
                #expect(p.backSteps == 30 || extra == 60 && room == 6 && p.backSteps == 18)
                #expect(p.steps == steps || p.extra < max(extra, 1) || extra == 0 && room < 6)
                #expect(slow.realStep(ofTick: 500 + p.play) == 500 + p.steps && slow.realStep(ofTick: 500 + p.play + p.back) == 500 + back)
                // Then all the time to decide, if that fits, or no less than half.
                let decided = p.play + p.back + p.hold + p.ease
                #expect(decided <= room && slow.realStep(ofTick: 500 + room) == 500 + room + back - p.play - p.back + p.extra)
                if extra > 0 {
                    #expect(decided == room && (extra / 2...extra).contains(p.extra))
                    #expect(p.extra == extra || room < 10 + (steps == 54 ? 1 : 0))
                    #expect(p.hold >= 1 && p.easeExtra >= 1 && p.ease <= 8)
                    #expect(p.ease == max(1, min((p.hold + p.ease) / 3, 8)) || room < 12, "\(steps) \(extra) \(room)")
                } else {
                    #expect(p.hold == 0 && p.extra <= min(8, p.play + p.back))
                }
                // Nothing is slower than 0.0625, at any step, and no tick waits longer than 16 steps.
                // (But the quickest return, whose one tick waits 18.)
                let quick = p.backSteps < 30
                for k in 0..<(room + back + 80) * 2 {
                    let at = 499 + Double(k) / 2
                    #expect(slow.rate(atStep: at) >= (quick && at < Double(500 + back) ? 1.0 / 18 : 0.0625) - 1e-9, "\(steps) \(extra) \(room)")
                }
                for t in 500..<(500 + room) { #expect(slow.realStep(ofTick: t + 1) - slow.realStep(ofTick: t) <= (quick ? 18 : 16)) }
                for k in 0..<p.steps { #expect(slow.rate(atStep: 500.5 + Double(k)) <= 0.12) }
                for k in p.steps..<back { #expect(slow.rate(atStep: 500.5 + Double(k)) <= 0.3) }
                // Full speed after it, as it eased out, never much faster from one frame to the next but
                // off the touch and between its parts.
                #expect(slow.rate(atStep: 500 + Double(back + p.hold + p.holdExtra + p.ease + p.easeExtra)) == 1)
                if p.ease > 1 {
                    let from = back + p.hold + p.holdExtra
                    let rates = (0..<(p.ease + p.easeExtra)).map { slow.rate(atStep: 500.5 + Double(from + $0)) }
                    for (a, b) in zip(rates, rates.dropFirst()) { #expect(b >= a - 1e-9) }
                    // It starts at the rate it was held at.
                    if p.hold > 0 { #expect((0.8...1.8).contains(rates[0] / slow.rate(atStep: 499.5 + Double(from))), "\(steps) \(extra) \(room)") }
                }
                // More room never makes a part shorter, for the same parts before it.
                if let l = last {
                    #expect(p.steps >= l.steps && p.backSteps >= l.backSteps, "\(steps) \(extra) \(room)")
                    if extra > 0, p.steps == l.steps && p.backSteps == l.backSteps { #expect(p.extra >= l.extra, "\(steps) \(extra) \(room)") }
                }
                last = p
            }
            #expect(last?.steps == steps && (last?.extra ?? 0) == (extra > 0 ? extra : 8))
        }
    }
}

@Test func tailsAreLeftToTheWindows() {
    // A play, the camera and the time to decide end where the slow part always does, and before a
    // block's jump however quick the set.
    for left in 1...120 {
        for kind in [TouchKind.set, .attack, .dig] {
            #expect(SlowTime.playEnd(kind, contact: 500 + left, now: 500) == SlowTime.slowEnd(kind, contact: 500 + left, now: 500))
        }
        let end = SlowTime.playEnd(.block, contact: 500 + left, now: 500) - 500
        let toJump = max(left - 18, 0)
        #expect(end == (toJump >= 36 ? toJump - 18 : toJump / 2))
        #expect(end <= SlowTime.slowEnd(.block, contact: 500 + left, now: 500) - 500)
    }
}

// MARK: - What counts

/// A rally state to put plays in: home's athletes are 0...6, away's passers stand at their spots.
private func stage(_ game: GameType = .mens) -> GameState {
    var s = bigMatch(seed: 3, both: true, game: game)
    s.phase = .rally
    s.ball = Flight.make(from: Vec3(x: -1, y: 3, z: 0), to: Vec3(x: 5, y: 0, z: 1), duration: 0.5, startTime: s.time)
    return s
}

private let hitter = AthleteID(team: .home, index: 1)

/// What a ball coming down at `spot` makes, home winning the point for `reason`.
private func landing(_ reason: PointReason, at spot: LocalSpot = LocalSpot(d: 6, l: 1), swing: Swing? = nil, events: [GameEvent] = [],
                     was: TouchKind? = nil, game: GameType = .mens, _ change: (inout GameState) -> Void = { _ in }) -> BigPlays.Made? {
    var s = stage(game)
    s.ball = Flight.make(from: Vec3(x: -1, y: 3, z: 0), to: LocalFrame.toWorld(spot, team: .away).atHeight(0), duration: 0.5,
                         startTime: s.time)
    s.pending = PendingContact(kind: nil, team: .home, athlete: nil, tick: s.tick + 30, reason: reason, id: ContactID(raw: 8))
    s.notes.swing = swing
    change(&s)
    let before = was.map { PendingContact(kind: $0, team: .away, athlete: AthleteID(team: .away, index: 6), tick: s.tick, id: ContactID(raw: 7)) }
    return BigPlays.made(s, events, was: before)
}

@Test func pointKinds() {
    let dug = GameEvent.touched(.dig, AthleteID(team: .away, index: 6), quality: 0)
    let blocked = GameEvent.touched(.block, AthleteID(team: .away, index: 2), quality: 0.4)
    func swing(_ shot: Shot, dump: Bool = false) -> Swing { Swing(hitter: hitter, shot: shot, isDump: dump) }
    let deep = LocalSpot(d: 6, l: 1), steep = LocalSpot(d: 2.9, l: 1), justOver = LocalSpot(d: 3.05, l: 1)
    let table: [(String, PointReason, LocalSpot, Swing?, [GameEvent], TouchKind?, BigPlay.Kind?)] = [
        ("a hard kill", .kill, deep, swing(.power), [], .attack, .kill),
        ("past the block", .kill, deep, swing(.power), [], .block, .kill),
        ("off a digger", .kill, deep, swing(.power), [dug], .dig, .kill),
        ("steep", .kill, steep, swing(.power), [], .block, .bounce),
        ("just past 3 m", .kill, justOver, swing(.power), [], .block, .kill),
        ("off a digger and short", .kill, steep, swing(.power), [dug], .dig, .kill),
        ("a tip", .kill, steep, swing(.tip), [], .attack, .tipKill),
        ("a shanked tip", .kill, deep, swing(.tip), [dug], .dig, .tipKill),
        ("a roll", .kill, deep, swing(.roll), [], .attack, .rollKill),
        ("a short roll", .kill, steep, swing(.roll), [], .attack, .rollKill),
        ("a dump", .kill, steep, swing(.tip, dump: true), [], .set, .dumpKill),
        ("a tool", .kill, deep, swing(.tool), [blocked], .block, .toolKill),
        ("a chance tool", .kill, deep, swing(.power), [blocked], .block, .toolKill),
        ("a tip off the hands", .kill, steep, swing(.tip), [blocked], .block, .toolKill),
        ("a tool with nobody's hands there", .kill, steep, swing(.tool), [], .block, .kill),
        ("a free ball that fell", .kill, deep, nil, [], .dig, nil),
        ("another team's swing", .kill, deep, Swing(hitter: AthleteID(team: .away, index: 1), shot: .power, isDump: false), [], .dig, nil),
        ("a hitting error", .attackError, deep, swing(.power), [], .attack, nil),
        ("a service error", .serviceError, deep, nil, [.served(AthleteID(team: .away, index: 0))], nil, nil),
        ("a mishandled set", .handlingError, deep, swing(.power), [], .set, nil),
        ("a shanked serve", .ace, deep, nil, [.touched(.receive, AthleteID(team: .away, index: 6), quality: 0)], .receive, .ace),
    ]
    for (name, reason, spot, swing, events, was, want) in table {
        let made = landing(reason, at: spot, swing: swing, events: events, was: was)
        #expect(made?.kind == want, "\(name)")
        if let made, reason == .kill {
            #expect(made.athlete == hitter, "\(name)")
            #expect((made.spot - LocalFrame.toWorld(spot, team: .away)).length < 1e-3, "\(name)")
        }
    }
    // What slams: a hard swing nobody has touched, and any BOUNCE!.
    func slam(_ spot: LocalSpot, _ swing: Swing?, _ events: [GameEvent], _ was: TouchKind?, duration: Double, by toucher: AthleteID = hitter) -> Bool? {
        landing(.kill, at: spot, swing: swing, events: events, was: was) { s in
            s.lastTouch = toucher
            s.ball = Flight.make(from: Vec3(x: -1, y: 3, z: 0), to: LocalFrame.toWorld(spot, team: .away).atHeight(0), duration: duration,
                                 startTime: s.time)
        }?.slams
    }
    let digger = AthleteID(team: .away, index: 6)
    let slams: [(String, Bool?, Bool)] = [
        ("a hard kill", slam(deep, swing(.power), [], .attack, duration: 0.35), true),
        ("past the block", slam(deep, swing(.power), [], .block, duration: 0.35), true),
        ("not so hard", slam(deep, swing(.power), [], .attack, duration: 0.7), false),
        ("a bounce", slam(steep, swing(.power), [], .block, duration: 0.6), true),
        ("off a digger", slam(deep, swing(.power), [dug], .dig, duration: 0.35), false),
        ("off a digger before", slam(deep, swing(.power), [], .set, duration: 0.35, by: digger), false),
        ("off the hands", slam(deep, swing(.power), [blocked], .block, duration: 0.35), false),
        ("a tip", slam(steep, swing(.tip), [], .attack, duration: 0.35), false),
        ("a roll", slam(deep, swing(.roll), [], .attack, duration: 0.35), false),
        ("a dump", slam(steep, swing(.tip, dump: true), [], .set, duration: 0.35), false),
        ("a tool", slam(deep, swing(.tool), [blocked], .block, duration: 0.35), false),
        ("a tool with nobody's hands there", slam(deep, swing(.tool), [], .block, duration: 0.35), false),
    ]
    for (name, got, want) in slams { #expect(got == want, "\(name)") }
    #expect(landing(.ace, events: [.served(hitter)], was: .serve)?.slams == false)
    let stuff = landing(.block) { $0.lastTouch = AthleteID(team: .home, index: 2) }
    #expect(stuff?.kind == .stuff && stuff?.athlete == AthleteID(team: .home, index: 2))
    // A pass over the net isn't the last attack's any more.
    var over = stage(), events: [GameEvent] = []
    over.notes.swing = swing(.power)
    Rally.overpass(&over, from: Vec3(x: 5, y: 1, z: 0), team: .away, &events)
    #expect(over.notes.swing == nil)
    // The landing only counts as it becomes the next thing to happen.
    var s = stage()
    s.pending = PendingContact(kind: nil, team: .home, athlete: nil, tick: 30, reason: .kill, id: ContactID(raw: 8))
    s.notes.swing = swing(.power)
    #expect(BigPlays.made(s, [], was: s.pending) == nil)
    #expect(BigPlays.made(s, [], was: nil)?.kind == .kill)
}

@Test func acesBetweenTwoPassersAreCampfires() {
    func ace(_ spot: LocalSpot, touched: Bool = false) -> BigPlay.Kind? {
        let events: [GameEvent] = touched ? [.touched(.receive, AthleteID(team: .away, index: 6), quality: 0)] : [.served(AthleteID(team: .home, index: 0))]
        let made = landing(.ace, at: spot, events: events, was: touched ? .receive : .serve) { s in
            let passers = Formations.passers(s.lineups[1], roster: s.rosters[1])
            for (id, l) in zip(passers, [Float(-3), 0, 3]) { s.motion[id]!.pos = LocalFrame.toWorld(LocalSpot(d: 6, l: l), team: .away) }
        }
        #expect(made?.athlete == stage().lineups[0].server())
        return made?.kind
    }
    for l in [Float(-1.5), 1.5] {
        for d in [Float(5.2), 6, 6.8] { #expect(ace(LocalSpot(d: d, l: l)) == .campfireAce) }
        #expect(ace(LocalSpot(d: 6, l: l), touched: true) == .ace)
    }
    // The corners, short, long, and down the line.
    for spot in [LocalSpot(d: 8.5, l: -4), LocalSpot(d: 2.4, l: 1.5), LocalSpot(d: 8.5, l: 1.5), LocalSpot(d: 6, l: 4.2)] {
        #expect(ace(spot) == .ace, "\(spot)")
    }
}

/// What playing contact `c` makes as the ball goes on to `next`.
private func touch(_ c: PendingContact, next: TouchKind, by team: TeamSide? = nil, to athlete: AthleteID? = nil, _ events: [GameEvent],
                   inputs: [PlayerInput] = [], block: BlockWindow? = nil) -> BigPlay.Kind? {
    var s = stage()
    s.pending = PendingContact(kind: next, team: team ?? c.team, athlete: athlete ?? AthleteID(team: team ?? c.team, index: 0), tick: s.tick + 50)
    s.inputBuffer = inputs
    s.notes.block = block
    let made = BigPlays.made(s, events, was: c)
    if let made { #expect((made.spot - s.ball!.p0.xz).length < 1e-5) }
    return made?.kind
}

@Test func greatDigs() {
    let digger = AthleteID(team: .away, index: 6)
    func dig(_ q: Float, power: Float = 0.8, slack: Double = 0.5, next: TouchKind = .set, by: TeamSide? = nil, kind: TouchKind = .dig,
             owner: HumanID? = h2) -> BigPlay.Kind? {
        touch(PendingContact(kind: kind, team: .away, athlete: digger, tick: 0, power: power, slack: slack, id: ContactID(raw: 7), owner: owner),
              next: next, by: by, [.touched(kind, digger, quality: q)])
    }
    #expect(dig(0.75) == .dig && dig(1) == .dig && dig(0.95, power: Tuning.hardHit) == .dig)
    #expect(dig(0.74) == nil)
    // The AI's own digs never have a person's timing behind them: nearly perfect is less.
    #expect(dig(0.55, owner: nil) == .dig && dig(0.6, slack: 0, owner: nil) == .pancake)
    #expect(dig(0.54, owner: nil) == nil)
    // Off a tip, a roll, the block or a free ball it isn't hard-driven.
    for power in [Tuning.tipPower, Tuning.rollPower, 0.15, 0.1, Tuning.toolPower * Tuning.attackPower(.mens), Tuning.hardHit - 0.01] {
        #expect(dig(1, power: power) == nil)
    }
    #expect(Tuning.attackPower(.womens) * 0.75 < Tuning.hardHit && Tuning.hardHit < Tuning.attackPower(.womens))
    #expect(dig(0.95, slack: Tuning.pancakeSlack) == .pancake && dig(0.95, slack: -0.1) == .pancake)
    #expect(dig(0.95, slack: Tuning.pancakeSlack + 0.02) == .dig)
    // Over the net, or a serve.
    #expect(dig(0.95, next: .dig, by: .home) == nil)
    #expect(dig(0.95, kind: .receive) == nil)
}

@Test func butterSets() {
    let setter = AthleteID(team: .home, index: 0), c = ContactID(raw: 7)
    func set(_ grade: Grade, _ action: InputAction?, owner: HumanID? = h1, hitter: AthleteID = hitter, next: TouchKind = .attack,
             by: TeamSide? = nil) -> BigPlay.Kind? {
        touch(PendingContact(kind: .set, team: .home, athlete: setter, tick: 0, id: c, owner: owner), next: next, by: by, to: hitter,
              [.judged(c, grade), .touched(.set, setter, quality: 0.9)],
              inputs: action.map { [PlayerInput(human: h1, tick: 0, action: $0)] } ?? [])
    }
    #expect(set(.perfect, .setTo(contact: c, hitter: hitter)) == .butter)
    #expect(set(.good, .setTo(contact: c, hitter: hitter)) == nil)
    // Not aimed, or not where they aimed: that hitter wasn't live.
    #expect(set(.perfect, .tap(contact: c)) == nil)
    #expect(set(.perfect, .setTo(contact: c, hitter: AthleteID(team: .home, index: 4))) == nil)
    #expect(set(.perfect, nil, owner: nil) == nil)
    // A dump.
    #expect(set(.perfect, .dump(contact: c, aim: nil), next: .block, by: .away) == nil)
}

@Test func blockTouches() {
    let blocker = AthleteID(team: .away, index: 2), c = ContactID(raw: 7)
    func block(_ grade: Grade?, by id: AthleteID? = nil, next: TouchKind = .dig, team: TeamSide = .away, touched: Bool = true) -> BigPlay.Kind? {
        touch(PendingContact(kind: .block, team: .away, athlete: blocker, tick: 0, id: c, owner: h2), next: next, by: team,
              touched ? [.touched(.block, id ?? blocker, quality: 0.4)] : [],
              block: BlockWindow(id: c, owner: h2, athlete: blocker, attack: ContactID(raw: 6), attackTick: 0, grade: grade))
    }
    #expect(block(.perfect) == .blockTouch && block(.good) == .blockTouch)
    for grade in [Grade.early, .late, .wayEarly, .wayLate, .miss] { #expect(block(grade) == nil) }
    #expect(block(nil) == nil)
    // A teammate's hands, or nobody's.
    #expect(block(.perfect, by: AthleteID(team: .away, index: 5)) == nil)
    #expect(block(.perfect, touched: false) == nil)
    // No human block.
    #expect(touch(PendingContact(kind: .block, team: .away, athlete: blocker, tick: 0, id: c), next: .dig,
                  [.touched(.block, blocker, quality: 0.4)]) == nil)
}

/// What the rally so far says the point should be called, kept as a commentator would.
private struct Commentator {
    var dump = false
    var shot = Shot.power
    var hitter: AthleteID?
    var touched: TouchKind?
    var overpass = false
    var blockers: [AthleteID] = []
    var server: AthleteID?

    mutating func hear(_ e: GameEvent) {
        switch e {
        case .served(let id): self = Commentator(server: id)
        case .setCall(_, let call): dump = call == .dump
        case .touched(let kind, let id, _):
            touched = kind
            if kind == .attack {
                shot = dump ? .tip : .power
                hitter = id
                overpass = false
                if !dump { dump = false }
            }
            if kind == .block { blockers = [id] }
        case .shot(_, let how): shot = how
        case .erred(_, _, .overpass): overpass = true
        default: break
        }
    }

    init(server: AthleteID? = nil) { self.server = server }

    /// The kinds it could be, and who made it.
    func call(_ reason: PointReason, _ spot: Vec2, winner: TeamSide) -> (kinds: [BigPlay.Kind], by: AthleteID?) {
        switch reason {
        case .ace: return (touched == nil ? [.ace, .campfireAce] : [.ace], server)
        case .block: return ([.stuff], blockers.last)
        case .kill where !overpass:
            if touched == .block { return ([.toolKill], hitter) }
            switch shot {
            case .tip: return ([dump ? .dumpKill : .tipKill], hitter)
            case .powerTip, .roll: return ([.rollKill], hitter)
            case .tool, .downBall, .curveLeft, .curveRight, .float: return ([.kill], hitter)
            case .power:
                let steep = touched == .attack && LocalFrame.toLocal(spot, team: winner.other).d < 3
                return ([steep ? .bounce : .kill], hitter)
            }
        default: return ([], nil)
        }
    }
}

@Test(arguments: [GameType.mens, .womens]) func everyPointsPlayIsCalledRight(game: GameType) {
    var kinds: [BigPlay.Kind: Int] = [:]
    for seed in UInt64(1)...40 {
        var sims = [SimHuman(id: h1, team: .home, skill: 0.8, seed: seed), SimHuman(id: h2, team: .away, skill: 0.8, seed: seed + 50)]
        let both = seed % 2 == 0
        var c = Commentator(), plays: [BigPlay] = [], spot = Vec2.zero
        playOut(bigMatch(.pointsOnly, .medium, tempo: Tempo.allCases[Int(seed) % 3], seed: seed, both: both, game: game),
                { s in (0..<(both ? 2 : 1)).flatMap { sims[$0].inputs(for: s) } }) { before, s, events in
            for e in events { c.hear(e) }
            if let b = s.ball { spot = b.position(at: b.endTime).xz }
            plays += started(events)
            for case .point(let winner, let reason) in events {
                let want = c.call(reason, spot, winner: winner)
                #expect(plays.count == (want.kinds.isEmpty ? 0 : 1), "seed \(seed) \(reason) \(plays)")
                if let p = plays.first {
                    #expect(want.kinds.contains(p.kind), "seed \(seed) \(reason): \(p.kind), not \(want.kinds)")
                    #expect(p.athlete == want.by && (p.spot - spot).length < 1e-3)
                    #expect(p.steps == 108 && p.returnSteps == 0)
                    kinds[p.kind, default: 0] += 1
                }
                plays = []
            }
        }
    }
    print("points \(game): \(kinds)")
    // (Dumps are few, and fewer fall in the women's game.)
    for kind in BigPlay.Kind.allCases where kind.endsPoint && kind != .campfireAce && (kind != .dumpKill || game == .mens) {
        #expect(kinds[kind, default: 0] > 0, "\(kind)")
    }
}

@Test(arguments: [GameType.mens, .womens]) func aHumansSharpSwingBounces(game: GameType) {
    // PERFECT at the sharp zones, a kill is a BOUNCE! more often than not.
    var bounces = 0, others = 0
    for state in setsInTheAir(game, count: 30) {
        for (k, d) in [PadDirection.left, .right].enumerated() {
            for seed in UInt64(0)..<10 {
                var s = state
                s.settings.bigPlays = .pointsOnly
                s.rng = SeededRNG(seed: UInt64(k) * 1000 + seed)
                let c = s.pending!, aim = AimPad.aim(.attack, shot: .power, d, side: .home, s)!
                var done = false
                for _ in 0..<400 where !done {
                    let swing = s.step == s.contactStep(c)
                        ? [PlayerInput(human: h1, tick: s.step, action: .release(contact: c.id, aim: aim.spot, shot: aim.shot))] : []
                    for e in step(&s, inputs: swing) {
                        switch e {
                        case .bigPlay(let p) where p.kind == .bounce: bounces += 1
                        // Untouched, landed past the line.
                        case .bigPlay(let p) where p.kind == .kill && s.lastTouch == p.athlete: others += 1
                        case .point, .touched(.dig, _, _): done = true
                        default: break
                        }
                    }
                }
            }
        }
    }
    print("bounce \(game): \(bounces), past the line \(others)")
    #expect(bounces > others && bounces > 40)
}

// MARK: - In the match

@Test func endingsAreSlowAroundTheLanding() {
    var seen = 0, full = 0, slams = 0
    for tempo in Tempo.allCases {
        for seed in UInt64(1)...3 {
            var play: BigPlay?, landed: (step: Int, tick: Int, until: Int)?
            playOut(bigMatch(.pointsOnly, tempo: tempo, seed: seed, both: true), { aimed(h1, $0) + aimed(h2, $0) }) { before, s, events in
                #expect(checkInvariants(s).isEmpty)
                if let p = started(events).first {
                    #expect(play == nil && p.kind.endsPoint && p.startStep == s.step && s.bigPlay == p && s.phase == .rally)
                    // Before the landing, and not much before.
                    #expect(s.pending?.kind == nil && s.pending!.tick > s.tick && s.pending!.tick - s.tick <= 13)
                    play = p
                }
                if events.contains(where: { if case .point = $0 { true } else { false } }) {
                    if case .deadBall(let until) = s.phase { landed = (s.step, s.tick, until) } else { play = nil }
                    if let p = play {
                        seen += 1
                        #expect(s.slow.rate(atStep: Double(s.step)) < 0.2)
                        if p.slams {
                            slams += 1
                            let over = s.step + Tuning.slamHoldSteps + Tuning.slamBackSteps
                            #expect(s.slow.rate(atStep: Double(s.step + Tuning.slamHoldSteps - 1)) < 0.2)
                            #expect(s.slow.rate(atStep: Double(over)) == 1 && over < p.endStep)
                        } else {
                            #expect(s.slow.rate(atStep: Double(s.step + Tuning.slamHoldSteps + Tuning.slamBackSteps)) < 1)
                        }
                        #expect(p.startStep < s.step && s.step < p.startStep + p.steps)
                        // Steps left for the after.
                        #expect(p.endStep - s.step >= 50)
                    } else if s.phase != .matchOver {
                        #expect(s.slow.rate(atStep: Double(s.step + 1)) == 1)
                        #expect(landed!.until == s.tick + 90)
                    }
                }
                guard let l = landed, case .deadBall = before.phase, case .deadBall = s.phase else {
                    if landed != nil, case .deadBall = before.phase {
                        // The dead ball's own length, at full speed.
                        let start = play?.endStep ?? landed!.step
                        #expect(s.step - start == 90, "\(s.step - start)")
                        full += 1
                        landed = nil
                        play = nil
                    }
                    return
                }
                let on = play.map { s.step <= $0.endStep } ?? false
                if !on && s.step > l.step { #expect(s.tick == before.tick + 1) }
                #expect(s.bigPlay == (play.map { s.step < $0.endStep } ?? false ? play : nil))
            }
        }
    }
    print("endings \(seen), slams \(slams)")
    #expect(seen > 60 && full > 60 && slams > 20 && slams < seen)
}

/// A window opened in the middle of a rally, right after a big play.
@Test(arguments: [Difficulty.easy, .medium, .hard]) func playThenReturnThenDecisionThenTail(level: Difficulty) {
    let extra = nearestTicks(level.decisionSeconds)
    var checked: [BigPlay.Kind: Int] = [:], alone = 0, tightest = 99, starts: [Double] = []
    for tempo in Tempo.allCases {
        for seed in UInt64(1)...5 {
            playOut(bigMatch(.all, level, tempo: tempo, seed: seed, both: seed % 2 == 0, game: seed % 3 == 0 ? .womens : .mens),
                    { aimed(h1, $0) + (seed % 2 == 0 ? aimed(h2, $0) : []) }) { before, s, events in
                guard let p = started(events).first, !p.kind.endsPoint else { return }
                #expect(p.startStep == s.step && s.slow.realStep(ofTick: s.tick) == s.step && s.bigPlay == p)
                let at = events.firstIndex(of: .bigPlay(p))!
                let opened = windows(events).filter { $0.kind != .serve }
                // After the touch that made it, before the windows it opens.
                #expect(events[..<at].contains { if case .touched = $0 { true } else { false } })
                #expect(!events[..<at].contains { if case .window = $0 { true } else { false } })
                #expect((32...p.kind.steps).contains(p.steps) && p.kind.steps == (p.kind.pool == .dig ? 54 : 42))
                #expect(p.returnSteps == 30 || level == .easy && p.returnSteps == 18)
                // The play, and the return: time is slow all through.
                for k in 0..<p.steps { #expect((0.0625...0.12).contains(s.slow.rate(atStep: Double(s.step) + 0.5 + Double(k)))) }
                let back = p.startStep + p.steps + p.returnSteps
                for k in (p.startStep + p.steps)..<back { #expect(((p.returnSteps == 18 ? 0.055 : 0.0625)...0.3).contains(s.slow.rate(atStep: Double(k) + 0.5))) }
                let backTick = s.slow.tick(atStep: back)
                #expect(s.slow.realStep(ofTick: backTick) == back)
                // Then time to decide, its whole length, easing out of it; then the tail.
                let c = s.pending!, left = c.tick - s.tick
                let stall = s.contactStep(c) - s.step - left
                #expect(stall <= p.steps + p.returnSteps + (opened.isEmpty ? 0 : extra))
                let end = s.slow.spans.last!.end
                for t in end..<c.tick { #expect(s.slow.realStep(ofTick: t + 1) - s.slow.realStep(ofTick: t) == 1) }
                tightest = min(tightest, left)
                guard !opened.isEmpty else {
                    alone += 1
                    #expect(c.tick - end >= left / 2)
                    return
                }
                checked[p.kind, default: 0] += 1
                for w in opened { #expect(w.step == (w.kind == .block ? s.contactStep(of: w.id)! : s.contactStep(c))) }
                if extra > 0 {
                    let given = s.contactStep(c) - back - (c.tick - backTick)
                    #expect((extra / 2...extra).contains(given))
                    if left >= 36 && !opened.contains(where: { $0.kind == .block }) { #expect(given == extra, "\(left)") }
                    #expect(end > backTick)
                    // Slow, but never a freeze, and back to full speed without a jump.
                    let slow = (back * 2..<s.contactStep(c) * 2).map { s.slow.rate(atStep: Double($0) / 2) }
                    #expect(slow.min()! >= 0.0625 - 1e-9 && slow[0] < 0.7, "\(slow.min()!) \(slow[0])")
                    starts.append(slow[0])
                    // No tick of it waits longer than without a play.
                    for t in s.tick..<c.tick { #expect(s.slow.realStep(ofTick: t + 1) - s.slow.realStep(ofTick: t) <= max(16, p.returnSteps == 18 ? 18 : 0)) }
                    let out = s.slow.spans.last!
                    #expect(out.shape == .outOf && out.end == end && out.end - out.from >= 1, "\(left) \(p) \(out) back \(backTick)")
                } else {
                    #expect(s.contactStep(c) - back >= c.tick - backTick)
                }
                let actTick = opened.contains { $0.kind == .block } ? c.tick - 18 : c.tick
                #expect(actTick > end || opened.contains { $0.kind == .block } && actTick > backTick, "\(left)")
                #expect(c.tick - end >= min(18, left / 2))
            }
        }
    }
    starts.sort()
    print("mid-rally \(level): starting rate \(starts.first ?? 0) to \(starts.last ?? 0), median \(starts.isEmpty ? 0 : starts[starts.count / 2]); \(checked), nobody's next \(alone), shortest flight \(tightest)")
    for kind in [BigPlay.Kind.butter, .blockTouch] { #expect(checked[kind, default: 0] > 0, "\(kind)") }
}

@Test func noFlightStallsLongerThanItsParts() {
    for (level, extra) in [(Difficulty.easy, 60), (.medium, 30), (.hard, 0)] {
        var most = 0, spans = 0
        for seed in UInt64(1)...4 {
            var flight: (start: Double, tick: Int, step: Int)?
            playOut(bigMatch(.all, level, tempo: .stupidFast, seed: seed, both: true), { aimed(h1, $0) + aimed(h2, $0) }) { _, s, _ in
                if s.ball?.startTime != flight?.start { flight = s.ball.map { ($0.startTime, s.tick, s.step) } }
                spans = max(spans, s.slow.spans.count)
                if let f = flight, s.phase == .rally { most = max(most, (s.step - f.step) - (s.tick - f.tick)) }
            }
        }
        #expect(most <= 54 + 30 + extra)
        #expect(spans <= 14)
    }
}

@Test func limits() {
    var possessions = 0, rallies = 0, blocked = 0, most = 0
    for seed in UInt64(1)...30 {
        var inRally = 0, sides: [TeamSide] = [], points = 0
        playOut(bigMatch(.all, .hard, tempo: .fast, seed: seed, both: true, game: .womens), { aimed(h1, $0) + aimed(h2, $0) }) { before, s, events in
            for e in events {
                switch e {
                case .served:
                    inRally = 0
                    sides = []
                    points = 0
                    rallies += 1
                case .touched(.attack, _, _), .erred(_, _, .overpass):
                    sides = []
                    possessions += 1
                case .bigPlay(let p) where p.kind.endsPoint:
                    points += 1
                case .bigPlay(let p):
                    inRally += 1
                    most = max(most, inRally)
                    #expect(!sides.contains(p.athlete.team))
                    sides.append(p.athlete.team)
                case .point: #expect(points <= 1)
                default: break
                }
            }
            // One there's no room for under the limits.
            if let m = BigPlays.made(s, events, was: before.pending), !m.kind.endsPoint, started(events).isEmpty,
               inRally >= 3 || sides.contains(m.athlete.team) { blocked += 1 }
            #expect(inRally <= 3)
        }
    }
    print("limits: \(rallies) rallies, \(possessions) possessions, most in one \(most), held back \(blocked)")
    #expect(most == 3 && blocked > 5)
    // Held back by the limits alone: the same play is booked without them.
    var s = stage()
    s.pending = PendingContact(kind: .set, team: .away, athlete: hitter, tick: s.tick + 60, id: ContactID(raw: 8))
    let made = BigPlays.Made(kind: .dig, athlete: AthleteID(team: .away, index: 6), spot: .zero)
    for (used, count, booked) in [(false, 0, true), (false, 2, true), (true, 0, false), (false, 3, false)] {
        var t = s
        t.bigPlays.inPossession = used
        t.bigPlays.inRally = count
        #expect(BigPlays.book(made, &t, then: []) == booked)
        #expect((t.bigPlays.newest != nil) == booked && (t.slow != SlowTime()) == booked)
        // The point always plays.
        t.pending = PendingContact(kind: nil, team: .home, athlete: nil, tick: t.tick + 20, reason: .kill, id: ContactID(raw: 9))
        _ = BigPlays.book(BigPlays.Made(kind: .kill, athlete: hitter, spot: .zero), &t, then: [])
        #expect(t.bigPlays.newest?.kind == .kill)
    }
}

@Test func modes() {
    for mode in BigPlayMode.allCases {
        var points = 0, rallies = 0
        playOut(bigMatch(mode, seed: 5, both: true), { aimed(h1, $0) + aimed(h2, $0) }) { before, s, events in
            for p in started(events) { if p.kind.endsPoint { points += 1 } else { rallies += 1 } }
            if mode == .off {
                #expect(s.bigPlays.newest == nil && s.bigPlay == nil)
                if s.phase != .rally { #expect(s.tick == before.tick + 1) }
            }
        }
        #expect((points > 0) == (mode != .off) && (rallies > 0) == (mode == .all), "\(mode)")
    }
    #expect(MatchSettings().bigPlays == .off)
}

@Test func theGameIsTheSame() {
    // Big plays only take time: from the same state a step plays the same with or without them, and
    // rolls the same dice.
    var plays = 0
    for seed in UInt64(1)...4 {
        playOut(bigMatch(.all, seed: seed, both: true), { aimed(h1, $0) + aimed(h2, $0) }) { before, s, events in
            guard !started(events).isEmpty else { return }
            plays += 1
            var off = before
            off.settings.bigPlays = .off
            let same = step(&off, inputs: aimed(h1, before) + aimed(h2, before))
            #expect(off.rng == s.rng && off.ball == s.ball && off.pending == s.pending && off.motion == s.motion)
            func plain(_ e: [GameEvent]) -> [GameEvent] {
                e.filter { switch $0 { case .bigPlay, .window, .dime: false; default: true } }
            }
            #expect(plain(same) == plain(events))
        }
    }
    #expect(plays > 40)
}

// MARK: - Bits

@Test func bitsAreTheMatchsOwn() {
    // From the seed and the contact alone, and no pool takes the same effect twice running, however
    // many it has.
    for seed in UInt64(1)...50 {
        var a = BigPlays(seed: seed), b = BigPlays(seed: seed)
        var last: [BigPlay.Kind.Pool: UInt32] = [:]
        var words = Set<Int>()
        for c in UInt32(1)...200 {
            let pool = BigPlay.Kind.Pool.allCases[Int(c * 7 % 8)]
            let bits = a.bits(pool, ContactID(raw: c), seed: seed)
            #expect(bits == b.bits(pool, ContactID(raw: c), seed: seed))
            let p = BigPlay(kind: .kill, athlete: hitter, spot: .zero, bits: bits, startStep: 0, steps: 1, returnSteps: 0)
            #expect(UInt32(p.wordRoll) << 16 | UInt32(p.effectRoll) == bits)
            if let was = last[pool] {
                for n in 2...10 { #expect(Int(was & 0xFFFF) % n != p.effectRoll % n, "\(n)") }
            }
            last[pool] = bits
            words.insert(p.wordRoll % 4)
        }
        #expect(words.count == 4)
        #expect(a == b)
    }
    // Every effect of a pool comes up about as often.
    var counts = [Int](repeating: 0, count: 5), all = BigPlays(seed: 9)
    for c in UInt32(1)...5000 { counts[Int(all.bits(.power, ContactID(raw: c), seed: 9) & 0xFFFF) % 5] += 1 }
    #expect(counts.allSatisfy { (850...1150).contains($0) }, "\(counts)")
    // Another match draws others.
    var x = BigPlays(seed: 1), y = BigPlays(seed: 2)
    #expect(x.bits(.power, ContactID(raw: 1), seed: 1) != y.bits(.power, ContactID(raw: 1), seed: 2))
}

// MARK: - Guesses

@Test func aGuessNeverStartsOne() throws {
    var plays = 0, dimes = 0, guesses: [GameState] = []
    for seed in UInt64(1)...4 {
        playOut(bigMatch(.all, seed: seed, both: true), { aimed(h1, $0) + aimed(h2, $0) }) { before, s, events in
            let dime = events.contains { if case .dime = $0 { true } else { false } }
            guard s.bigPlays.newest != before.bigPlays.newest && s.bigPlays.newest != nil || dime else { return }
            var guess = before
            guess.bigPlays.guess()
            let seen = step(&guess, inputs: aimed(h1, before) + aimed(h2, before))
            #expect(guess.bigPlays.newest == before.bigPlays.newest || guess.bigPlays.newest == nil)
            #expect(started(seen).isEmpty && guess.bigPlays.isGuess)
            #expect(!seen.contains { if case .dime = $0 { true } else { false } })
            if dime { dimes += 1 } else { plays += 1 }
            // The host's state comes over what was guessed, and it isn't sent.
            guesses.append(guess)
        }
    }
    #expect(plays > 40 && dimes > 10)
    for g in guesses.prefix(20) {
        #expect(try !JSONDecoder().decode(GameState.self, from: try JSONEncoder().encode(g)).bigPlays.isGuess)
    }
}

@Test func aGuessLeavesAnEarlierOneAlone() {
    // One already started, or on its way, still plays.
    var s = bigMatch(.all, seed: 2, both: true)
    play(&s, inputs: { aimed(h1, $0) + aimed(h2, $0) }) { s, _ in s.bigPlays.newest?.kind.endsPoint == true && s.bigPlay == nil }
    let coming = s.bigPlays.newest!
    s.bigPlays.guess()
    var events: [GameEvent] = []
    for _ in 0..<30 { events += step(&s, inputs: []) }
    #expect(started(events) == [coming])
}

@Test func simHumansWaitForAPutOffContact() {
    // As a person would: hearing late that a play put the ball off, they don't swing at where it was.
    for kind in [TouchKind.set, .attack, .block] {
        var s = bigMatch(.off, .hard, seed: 6)
        var sim = SimHuman(id: h1, team: .home, skill: 1, seed: 6)
        func contact(_ s: GameState) -> ContactID? { kind == .block ? s.notes.block?.id : s.pending?.kind == kind && s.pending?.owner == h1 ? s.pending?.id : nil }
        while contact(s) == nil || s.contactStep(of: contact(s)!)! - s.step < 26 { _ = step(&s, inputs: sim.inputs(for: s)) }
        let id = contact(s)!, was = s.contactStep(of: id)!
        // Planned for, then put off a second.
        _ = sim.inputs(for: s)
        s.slow.slow(fromTick: s.tick, toTick: s.tick + 5, extraSteps: 60, shape: .hold)
        let lead = kind == .block ? 18 : 0
        var made: PlayerInput?
        for _ in 0..<200 where made == nil {
            let inputs = sim.inputs(for: s)
            made = inputs.first { $0.contact == id }
            _ = step(&s, inputs: inputs)
        }
        #expect(abs((made?.tick ?? 0) + lead - (was + 60)) <= 7, "\(kind)")
    }
}

// MARK: - Dimes

@Test func dimes() {
    let passer = AthleteID(team: .home, index: 6), c = ContactID(raw: 7)
    func pass(_ q: Float, _ grade: Grade? = nil, team: TeamSide = .home, kind: TouchKind = .receive, next: TouchKind = .set,
              by: TeamSide? = nil, humans: [TeamSide] = [.home]) -> AthleteID? {
        var s = stage()
        s.humans = humans.enumerated().map { HumanSlot(id: HumanID(raw: UInt8($0.offset + 1)), team: $0.element) }
        s.pending = PendingContact(kind: next, team: by ?? team, athlete: hitter, tick: 50)
        let was = PendingContact(kind: kind, team: team, athlete: AthleteID(team: team, index: 6), tick: 0, id: c, owner: grade.map { _ in h1 })
        return BigPlays.perfectPass(s, [.touched(kind, AthleteID(team: team, index: 6), quality: q)] + (grade.map { [.judged(c, $0)] } ?? []), was: was)
    }
    #expect(pass(0.99) == passer && pass(0.4, .perfect) == passer && pass(1, .early) == passer)
    #expect(pass(0.995, kind: .dig) == passer)
    #expect(pass(0.98) == nil && pass(0.98, .good) == nil)
    // Only a human's team's, and only a pass that gets to a setter.
    #expect(pass(1, team: .away) == nil && pass(1, humans: []) == nil)
    #expect(pass(1, team: .away, humans: [.home, .away]) != nil)
    #expect(pass(0, .perfect, next: .dig, by: .away) == nil)
    #expect(pass(1, kind: .set, next: .attack) == nil)
    // Whatever the slow-motion setting; a great dig is one or the other.
    for mode in [BigPlayMode.off, .all] {
        var count = 0
        playOut(bigMatch(mode, seed: 4), { aimed(h1, $0) }) { _, s, events in
            for case .dime(let id) in events {
                count += 1
                #expect(id.team == .home && s.bigPlays.dime?.athlete == id && s.bigPlays.dime?.step == s.step)
                #expect(started(events).isEmpty)
            }
        }
        #expect(count > 5)
    }
}

// MARK: - Keeping and sending

@Test func badBigPlaysAreRefused() throws {
    var s = bigMatch(.all, seed: 2, both: true)
    play(&s, inputs: { aimed(h1, $0) + aimed(h2, $0) }) { s, _ in s.bigPlay?.kind == .butter && s.bigPlays.dime != nil }
    let good = try JSONEncoder().encode(s.bigPlays)
    #expect(try JSONDecoder().decode(BigPlays.self, from: good) == s.bigPlays)
    typealias Fields = [String: Any]
    func refused(_ change: (inout Fields, inout Fields, inout Fields) -> Void) throws -> Bool {
        var all = try JSONSerialization.jsonObject(with: good) as! Fields
        var play = all["newest"] as! Fields, dime = all["dime"] as! Fields
        change(&all, &play, &dime)
        if all["newest"] != nil { all["newest"] = play }
        if all["dime"] != nil { all["dime"] = dime }
        let data = try JSONSerialization.data(withJSONObject: all)
        return (try? JSONDecoder().decode(BigPlays.self, from: data)) == nil
    }
    #expect(try !refused { _, _, _ in })
    #expect(try !refused { all, _, _ in all["newest"] = nil; all["dime"] = nil })
    for n in [-1, Int.max, Int.min] {
        #expect(try refused { _, p, _ in p["startStep"] = n })
        #expect(try refused { _, p, _ in p["steps"] = n })
        #expect(try refused { _, p, _ in p["returnSteps"] = n })
        #expect(try refused { _, _, d in d["step"] = n })
        #expect(try refused { all, _, _ in all["inRally"] = n })
    }
    #expect(try refused { _, p, _ in p["steps"] = 0 })
    #expect(try refused { _, p, _ in p["kind"] = "facial" })
    #expect(try refused { _, p, _ in p["spot"] = ["x": 1e30, "z": 0] })
    #expect(try refused { _, p, _ in p["spot"] = ["x": 0, "z": -200] })
    #expect(try refused { _, p, _ in p["athlete"] = ["team": 0, "index": 7] })
    #expect(try refused { _, _, d in d["athlete"] = ["team": 0, "index": -1] })
    #expect(try refused { all, _, _ in all["rolls"] = [1, 2, 3] })
    #expect(try refused { all, _, _ in all["rolls"] = [Int](repeating: 65535, count: 8) })
    #expect(try refused { all, _, _ in all["inRally"] = 4 })
    // An infinite spot, as the wire could have it.
    struct Raw: Encodable { var kind = "kill"; var athlete = AthleteID(team: .home, index: 0); var spot = Vec2(x: .infinity, z: 0)
        var bits: UInt32 = 1; var startStep = 1; var steps = 1; var returnSteps = 0 }
    let encoder = JSONEncoder(), decoder = JSONDecoder()
    encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
    decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
    #expect(throws: (any Error).self) { try decoder.decode(BigPlay.self, from: try encoder.encode(Raw())) }
    // A swing by nobody on the roster.
    for index in [-1, 7, Int.max] {
        let swing = Swing(hitter: AthleteID(team: .home, index: index), shot: .power, isDump: false)
        #expect(throws: (any Error).self) { try decoder.decode(Swing.self, from: try encoder.encode(swing)) }
    }
    let swing = Swing(hitter: AthleteID(team: .away, index: 6), shot: .roll, isDump: false)
    #expect(try decoder.decode(Swing.self, from: try encoder.encode(swing)) == swing)
    // A shape of slow time there isn't.
    #expect(throws: (any Error).self) {
        try decoder.decode(SlowTime.self, from: Data(#"{"past":0,"spans":[{"from":0,"to":10,"end":10,"extra":60,"shape":4}]}"#.utf8))
    }
}

@Test func bigPlaysResumeAndReplay() throws {
    var settings = MatchSettings()
    settings.difficulty = .easy
    settings.seed = 11
    settings.pointsToWin = 5
    settings.bigPlays = .all
    let humans = [HumanSlot(id: h1, team: .home), HumanSlot(id: h2, team: .away)]
    var s = GameState(settings: settings, humans: humans)
    var log = InputLog(), events: [GameEvent] = []
    var kept: [(state: GameState, entries: Int, events: Int)] = []
    for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver {
        let inputs = aimed(h1, s) + aimed(h2, s)
        log.record(inputs, before: s)
        events += step(&s, inputs: inputs)
        // In the middle of one, or with one to come.
        if s.bigPlay != nil && s.step % 30 == 0 || s.bigPlays.newest.map({ $0.startStep == s.step + 3 }) ?? false {
            kept.append((s, log.entries.count, events.count))
        }
    }
    #expect(s.phase == .matchOver && kept.count > 20)
    for k in kept {
        var t = try JSONDecoder().decode(GameState.self, from: try JSONEncoder().encode(k.state))
        #expect(t == k.state)
        var rest = Array(log.entries[k.entries...]), after: [GameEvent] = []
        while t.phase != .matchOver && t.step <= s.step {
            let due = rest.prefix { $0.step == t.step }
            rest.removeFirst(due.count)
            after += step(&t, inputs: due.map(\.input))
        }
        #expect(t == s && after == Array(events[k.events...]))
    }
    let again = replay(settings, humans: humans, log: log)
    #expect(again.state == s && again.events == events)
}

@Test func bigPlaysDrawSmoothly() {
    // Drawn at 120 Hz, play time never skips or goes back, through the landings and out of them.
    var plays = 0
    for seed in UInt64(5)...7 {
        var previous = bigMatch(.all, tempo: .stupidFast, seed: seed, both: true)
        var last: Double?
        playOut(previous, { aimed(h1, $0) + aimed(h2, $0) }) { was, s, events in
            if s.tick > was.tick { previous = was }
            plays += started(events).count
            for half in [0.0, 0.5] {
                let a = s.drawAlpha(from: previous, atStep: Double(s.step) + half)
                let t = previous.time + (s.time - previous.time) * a
                if let last { #expect((-1e-9...Tuning.dt / 2 + 1e-9).contains(t - last), "\(s.phase) \(t - last)") }
                last = t
            }
        }
    }
    #expect(plays > 50)
}
