import Testing
@testable import SpikeCore

let h1 = HumanID(raw: 1)
let h2 = HumanID(raw: 2)

/// Steps until `stop` holds after a step (or `limit` steps), giving each step
/// the inputs `inputs` returns for the state before it.
@discardableResult
func play(_ s: inout GameState, limit: Int = 60 * 60 * 30, inputs: (GameState) -> [PlayerInput] = { _ in [] },
          until stop: (GameState, [GameEvent]) -> Bool) -> [GameEvent] {
    var all: [GameEvent] = []
    for _ in 0..<limit {
        let events = step(&s, inputs: inputs(s))
        all += events
        if stop(s, events) || s.phase == .matchOver { break }
    }
    return all
}

/// The windows in `events`.
func windows(_ events: [GameEvent]) -> [(id: ContactID, kind: TouchKind, owner: HumanID, step: Int)] {
    events.compactMap { if case .window(let id, let k, let o, let t) = $0 { (id, k, o, t) } else { nil } }
}

/// A match with one "ball" human on home; away serves first.
func homeHuman(seed: UInt64 = 1, pick: Pick = .ball) -> GameState {
    var settings = MatchSettings()
    settings.seed = seed
    settings.firstServer = .away
    return GameState(settings: settings, humans: [HumanSlot(id: h1, team: .home, pick: pick)])
}

@Test func gradeBoundaries() {
    let contact = 600.0 * Tuning.dt
    func at(_ ms: Double) -> Grade {
        // Stamped the way the app stamps them: a tick and an offset into it.
        let t = contact + ms / 1000
        let tick = Int((t / Tuning.dt).rounded(.down))
        let input = PlayerInput(human: h1, tick: tick, offset: Float(t - Double(tick) * Tuning.dt), action: .tap(contact: .none))
        return TimingJudge.grade(inputTime: input.time, contactTime: contact)
    }
    #expect(at(0) == .perfect)
    for sign in [-1.0, 1.0] {
        let early = sign < 0
        #expect(at(sign * 80) == .perfect)
        #expect(at(sign * 81) == .good)
        #expect(at(sign * 145) == .good)
        #expect(at(sign * 146) == (early ? .early : .late))
        #expect(at(sign * 250) == (early ? .early : .late))
        #expect(at(sign * 251) == (early ? .wayEarly : .wayLate))
    }
    #expect(TimingJudge.grade(inputTime: nil, contactTime: contact) == .miss)
    #expect(Grade.perfect.quality == 1 && Grade.good.quality == 0.75 && Grade.early.quality == 0.45)
    #expect(Grade.wayLate.quality == 0.2 && Grade.miss.quality == 0.2)
}

@Test func missErrs() {
    var s = homeHuman()
    var found = false
    for _ in 0..<8 where !found {
        let events = play(&s) { _, e in e.contains { if case .point = $0 { true } else { false } } }
        guard let w = windows(events).first(where: { $0.kind == .receive }) else { continue }
        found = true
        #expect(events.contains(.judged(w.id, .miss)))
        let receiver = events.compactMap { if case .erred(.receive, let a, let e) = $0 { (a, e) } else { nil } }.first
        #expect(receiver?.1 == .shank && receiver?.0.team == .home)
        #expect(events.last == .point(.away, .ace) || events.contains(.point(.away, .ace)))
    }
    #expect(found)
}

@Test func inputKeyedByContact() {                                 // Review Focus 1
    // Home passes the serve on time; then, with the set's window open, a
    // stale tap for the pass arrives. It counts for nothing.
    var s = homeHuman(seed: 3)
    var receive: (id: ContactID, step: Int)?
    var setWindow: ContactID?
    play(&s, inputs: { s in
        guard let r = receive, s.step == r.step else { return [] }
        return [PlayerInput(human: h1, tick: s.step, offset: 0.004, action: .tap(contact: r.id))]
    }, until: { _, events in
        for w in windows(events) {
            if w.kind == .receive { receive = (w.id, w.step) }
            if w.kind == .set { setWindow = w.id }
        }
        return setWindow != nil
    })
    guard let r = receive, let set = setWindow else { Issue.record("no pass and set"); return }
    #expect(set > r.id)
    #expect(s.pending?.id == set)
    var stale = s, clean = s
    let late = PlayerInput(human: h1, tick: s.step, offset: 0, action: .tap(contact: r.id))
    let a = step(&stale, inputs: [late]), b = step(&clean, inputs: [])
    #expect(a == b && stale == clean)
    #expect(stale.inputBuffer.isEmpty)
    // The set still waits for its own input and is a miss without one.
    let rest = play(&stale) { s, _ in s.pending?.id != set }
    #expect(rest.contains(.judged(set, .miss)))
}

/// A human's attack context for an athlete of `team`.
private func attackContext(_ s: GameState, team: TeamSide = .home) -> TouchContext {
    let hitter = s.rosters[team.rawValue].ids(.outside)[0]
    return Rally.context(.attack, hitter, s, timing: 1, quality: 0.8, power: 0, slack: 1, blockers: 1)
}

@Test func shotIsTheThumbs() {
    // The shot decides what an attack is, wherever it's aimed.
    let s = homeHuman()
    var rng = SeededRNG(seed: 5)
    var landed: [Shot: Int] = [:]
    for i in 0..<100 {
        let l = Float(i % 9) - 4
        for d: Float in [1.4, 6.5] {
            let aim = LocalFrame.toWorld(LocalSpot(d: d, l: l), team: .away)
            for shot in [Shot.power, .tip, .powerTip, .downBall, .roll, .tool] {
                let r = HumanTouch.result(HumanPlay(grade: .perfect, aim: aim, shot: shot), attackContext(s), rng: &rng,
                                          settings: s.settings)
                #expect(r.tip == (shot == .tip || shot == .roll || shot == .powerTip))
                guard r.error == nil else { continue }
                landed[shot, default: 0] += 1
                // The ball goes about where it was aimed, as deep as the shot can.
                let reach: Float = switch shot {
                case .tip: Tuning.tipDepth
                case .powerTip: Tuning.powerTipDepth
                case .roll: Tuning.rollDepth
                default: 9
                }
                let reached = LocalFrame.toWorld(LocalSpot(d: min(d, reach), l: l), team: .away)
                #expect((r.target!.xz - reached).length < 1.5)
                switch shot {
                case .power: #expect(r.power > 0.6)
                case .tip: #expect(r.power == Tuning.tipPower)
                case .powerTip: #expect(r.power == Tuning.powerTipPower && r.power > Tuning.tipPower)
                case .downBall: #expect(r.power > Tuning.powerTipPower && r.power < 0.85)
                case .roll: #expect(r.power == Tuning.rollPower && r.power > Tuning.tipPower)
                case .tool: #expect(r.power > Tuning.rollPower && r.power < 0.6)
                case .curveLeft, .curveRight, .float: break
                }
            }
        }
    }
    for shot in [Shot.power, .tip, .powerTip, .downBall, .roll, .tool] { #expect(landed[shot]! > 160, "\(shot)") }
}

@Test func floatIsTheReleasesShot() {
    let s = homeHuman()
    let server = s.lineups[TeamSide.home.rawValue].server()
    let c = PendingContact(kind: .serve, team: .home, athlete: server, tick: 1000, id: ContactID(raw: 9), owner: h1)
    func input(_ tick: Int, _ a: InputAction) -> PlayerInput { PlayerInput(human: h1, tick: tick, offset: 0.002, action: a) }
    let contactTick = 700 + Int(Tuning.tossSeconds * 60)
    let spot = LocalFrame.toWorld(LocalSpot(d: 6, l: -2), team: .away)
    // A press tosses it, and nothing strikes it yet. A tap isn't a toss.
    let tossed = [input(700, .press(contact: c.id))]
    #expect(HumanTouch.toss(tossed)?.strike == nil && HumanTouch.toss(tossed) != nil)
    #expect(HumanTouch.striking(c, inputs: tossed) == nil)
    #expect(HumanTouch.toss([input(700, .tap(contact: c.id))]) == nil)
    // Any shot but power is a float; power is a jump serve. Each is judged and aimed.
    func serve(_ tick: Int, _ shot: Shot) -> HumanPlay {
        HumanTouch.play(for: c, inputs: tossed + [input(tick, .release(contact: c.id, aim: spot, shot: shot))], slow: SlowTime())
    }
    for shot in [Shot.float, .tip] {
        #expect(serve(contactTick, shot).float && serve(contactTick, shot).grade == .perfect && serve(contactTick, shot).aim == spot)
    }
    for shot in [Shot.power, .curveLeft, .curveRight] {
        #expect(!serve(contactTick, shot).float && serve(contactTick, shot).grade == .perfect && serve(contactTick, shot).aim == spot)
    }
    let float = serve(contactTick, .tip), jump = serve(contactTick, .power)
    #expect(serve(contactTick - 12, .tip).float && serve(contactTick - 12, .tip).grade == .early)
    #expect(!jump.float && jump.grade == .perfect && jump.aim == spot)
    // A quick release is the strike too, as early as can be: there's no second tap.
    #expect(serve(706, .tip).grade == .wayEarly)
    // Nobody strikes it: as late as can be.
    #expect(HumanTouch.play(for: c, inputs: tossed, slow: SlowTime()) == HumanPlay(grade: .wayLate))

    let context = Rally.context(.serve, server, s, timing: 0, quality: 1, power: 0, slack: 1, blockers: 0)
    var rng = SeededRNG(seed: 8)
    var floatPower: Float = 0, jumpPower: Float = 0
    var floatErrors = 0, lateErrors = 0
    let late = HumanPlay(grade: .wayLate, shot: .tip)
    for _ in 0..<400 {
        let f = HumanTouch.result(float, context, rng: &rng, settings: s.settings)
        if let target = f.target, f.error == nil {
            // Softer, still tough to pass, and about where it was aimed.
            #expect(f.quality >= Tuning.floatMinQuality && f.power == Tuning.floatServePower)
            #expect((target.xz - spot).length < 1.5)
        } else {
            floatErrors += 1
        }
        floatPower += f.power
        jumpPower += HumanTouch.result(jump, context, rng: &rng, settings: s.settings).power
        if HumanTouch.result(late, context, rng: &rng, settings: s.settings).error != nil { lateErrors += 1 }
    }
    #expect(floatPower < jumpPower)
    // A float can err, and a badly timed one errs more.
    #expect(lateErrors > floatErrors)
}

/// Home serves in a match: pressed at once, released at the toss's top as `shot`.
private func serveInAMatch(_ shot: Shot, seed: UInt64) -> (flight: Double, landing: Vec2, grade: Grade?)? {
    var settings = MatchSettings()
    settings.seed = seed
    settings.firstServer = .home
    var s = GameState(settings: settings, humans: [HumanSlot(id: h1, team: .home)])
    let spot = LocalFrame.toWorld(LocalSpot(d: 5, l: 2), team: .away)
    let events = play(&s, inputs: { s in
        guard let c = s.pending, c.kind == .serve, c.owner == h1 else { return [] }
        if s.serveToss == nil { return [PlayerInput(human: h1, tick: s.step, action: .press(contact: c.id))] }
        guard s.step == s.contactStep(c) else { return [] }
        return [PlayerInput(human: h1, tick: s.step, action: .release(contact: c.id, aim: spot, shot: shot))]
    }, until: { _, events in events.contains { if case .served = $0 { true } else { false } } })
    guard !events.contains(where: { if case .erred = $0 { true } else { false } }), let f = s.ball else { return nil }
    let grade = events.compactMap { if case .judged(_, let g) = $0 { g } else { nil } }.first
    return (f.duration, f.position(at: f.endTime).xz, grade)
}

@Test func floatAndJumpServesInAMatch() {
    // Each is judged and goes where it was aimed, and the jump serve is faster.
    let spot = LocalFrame.toWorld(LocalSpot(d: 5, l: 2), team: .away)
    var served = 0
    for seed in UInt64(1)...6 {
        guard let float = serveInAMatch(.tip, seed: seed), let jump = serveInAMatch(.power, seed: seed) else { continue }
        served += 1
        #expect(float.grade == .perfect && jump.grade == .perfect)
        #expect((float.landing - spot).length < 2.5 && (jump.landing - spot).length < 2.5)
        #expect(jump.flight < float.flight)
    }
    #expect(served >= 3)
}

@Test func heldTossIsWayLate() {
    // Pressed and never let go: the ring passes, the LATE window runs out,
    // and the serve goes as WAY LATE.
    var settings = MatchSettings()
    settings.firstServer = .home
    var s = GameState(settings: settings, humans: [HumanSlot(id: h1, team: .home)])
    var serve: (id: ContactID, step: Int)?
    var pressed = false
    var judgedStep: Int?
    let events = play(&s, inputs: { s in
        guard let w = serve, !pressed else { return [] }
        pressed = true
        return [PlayerInput(human: h1, tick: s.step, action: .press(contact: w.id))]
    }, until: { s, events in
        for w in windows(events) where w.kind == .serve { serve = (w.id, w.step) }
        if events.contains(where: { if case .judged = $0 { true } else { false } }) { judgedStep = s.step }
        return judgedStep != nil
    })
    guard let w = serve, let judgedStep else { Issue.record("no serve"); return }
    #expect(events.contains(.judged(w.id, .wayLate)))
    #expect(judgedStep - w.step >= Int(Tuning.earlyLateWindow * 60))
}

@Test func catchUpIgnoresHumans() {
    var settings = MatchSettings()
    settings.humanSides = [.home]
    var behind = GameState(settings: settings, humans: [HumanSlot(id: h1, team: .home)])
    behind.score.points = [2, 9]
    var ahead = behind
    ahead.score.points = [9, 2]
    #expect(CatchUp.level(behind)[.home] == 1 && CatchUp.level(ahead)[.home] == -1)
    let roster = behind.rosters[TeamSide.home.rawValue]
    for kind in [TouchKind.serve, .receive, .set, .attack, .dig] {
        let athlete = kind == .set ? roster.ids(.setter)[0] : roster.ids(.outside)[0]
        let id = ContactID(raw: 40)
        let c = PendingContact(kind: kind, team: .home, athlete: athlete, tick: 500, quality: 0.6, power: 0.6, slack: 0.2,
                               id: id, owner: h1)
        for tap in [480, 497, 500, 503] {
            let action: InputAction = switch kind {
            case .serve: .press(contact: id)
            case .attack: .release(contact: id, aim: Vec2(x: 6, z: 1), shot: .power)
            case .set: .setTo(contact: id, hitter: roster.ids(.outside)[1])
            default: .tap(contact: id)
            }
            let inputs = [PlayerInput(human: h1, tick: tap, action: action)]
            var a = behind, b = ahead
            for _ in 0..<20 {
                #expect(HumanTouch.resolve(c, inputs: inputs, &a) == HumanTouch.resolve(c, inputs: inputs, &b))
            }
        }
    }
}

@Test func serveTossAndRelease() {
    // Home serves: the window opens as the line-ups are ready, the press
    // tosses (the window comes again with the toss's top), and the release
    // at the top strikes a perfect serve.
    var settings = MatchSettings()
    settings.firstServer = .home
    var s = GameState(settings: settings, humans: [HumanSlot(id: h1, team: .home)])
    var serve: (id: ContactID, step: Int)?
    var pressed = false
    let events = play(&s, inputs: { s in
        guard let w = serve else { return [] }
        if !pressed { return [PlayerInput(human: h1, tick: s.step, action: .press(contact: w.id))] }
        guard s.step == w.step else { return [] }
        return [PlayerInput(human: h1, tick: s.step, action: .release(contact: w.id, aim: Vec2(x: 6, z: 2), shot: .power))]
    }, until: { _, events in
        for w in windows(events) where w.kind == .serve {
            if serve != nil { pressed = true }
            serve = (w.id, w.step)
        }
        return events.contains { if case .served = $0 { true } else { false } }
    })
    let ws = windows(events).filter { $0.kind == .serve }
    #expect(ws.count == 2 && ws[0].id == ws[1].id)
    guard ws.count == 2 else { return }
    #expect(ws[1].step - ws[0].step < 60)
    #expect(events.contains(.judged(ws[0].id, .perfect)))
    #expect(s.serveTick == s.tick && s.step == ws[1].step + 1)
}

@Test func serveClockRunsOut() {
    var settings = MatchSettings()
    settings.firstServer = .home
    var s = GameState(settings: settings, humans: [HumanSlot(id: h1, team: .home)])
    let events = play(&s) { _, e in e.contains { if case .point = $0 { true } else { false } } }
    guard let w = windows(events).first else { Issue.record("no window"); return }
    #expect(w.kind == .serve)
    #expect(events.contains(.judged(w.id, .miss)))
    #expect(events.contains(.point(.away, .serviceError)))
}
