/// Advances the match by exactly one fixed step of real time (1/60 s) and
/// returns what happened on it. Pure: everything it reads and writes is in `s`.
///
/// In slow time (`SlowTime`) some steps take no play tick: only the inputs
/// happen then, and everything else waits.
///
/// Each step first takes the inputs, then moves every on-court player toward
/// the goal the choreographer gave them, then applies the rules at those
/// positions (so a serve is judged where everyone stands when it is struck),
/// then sets new goals for what just happened.
///
/// `inputs` are the humans' inputs that happened since the last step, in the
/// order they arrived; an input stamped n belongs in the real step from
/// n to n + 1. A touch input counts only for the contact it names, and only
/// from that contact's owner; it waits in `inputBuffer` until the contact is
/// played. An owned contact is played on its tick if its input is in, else
/// as soon as the input comes, up to `Tuning.graceWindow` late, and then as
/// a miss.
///
/// `touches` is a stand-in for human timing, for tuning and tests: it plays
/// the touches nobody owns that it claims, with the timing it gives. Without
/// it the AI makes every touch no human owns.
public func step(_ s: inout GameState, inputs: [PlayerInput], touches: (any TouchSource)? = nil) -> [GameEvent] {
    s.step += 1
    let ticks = s.slow.realStep(ofTick: s.tick + 1) <= s.step
    if ticks { s.tick += 1 }
    var events: [GameEvent] = []
    let before = s.pending?.id
    for input in inputs { apply(input, &s, &events) }
    if ticks { playTick(&s, &events, touches) }
    Ownership.claim(&s, &events, before: before)
    let happened = events
    for e in happened { OnFire.record(e, &s, &events) }
    Choreographer.update(&s)
    s.pruneInputs()
    return events
}

/// The players' movement and the rules, at the new play tick.
func playTick(_ s: inout GameState, _ events: inout [GameEvent], _ touches: (any TouchSource)?) {
    s.slow.forget(now: s.tick)
    moveEveryone(&s)
    switch s.phase {
    case .preServe(let until):
        if s.tick >= until {
            // Wait for everyone to reach their spot, but not for ever: after
            // `formationWait` anyone still off it snaps there, so the
            // formation at the serve is always legal.
            let timedOut = s.tick >= until + ticks(Tuning.formationWait)
            if timedOut { Choreographer.snapToFormation(&s) }
            if timedOut || Choreographer.formationReady(s) {
                Rally.beginServe(&s, &events, touches)
            }
        }
    case .rally:
        if let c = s.pending, Rally.due(c, s) {
            s.pending = nil
            Rally.resolve(c, &s, &events, touches)
        }
    case .deadBall(let until):
        if s.tick >= until {
            if s.disputes.current != nil {
                Disputes.begin(&s)
            } else if s.humans.isEmpty {
                s.phase = .preServe(untilTick: s.tick + ticks(Tuning.serveDelay))
            } else {
                Huddle.begin(&s)
            }
        }
    case .huddle(let until):
        // It runs its full length, unless every human is ready sooner.
        if s.tick >= until || s.humans.allSatisfy(\.ready) {
            s.phase = .preServe(untilTick: s.tick + ticks(Tuning.serveDelay))
        }
    case .dispute(let until):
        // It runs its full length, unless every human taps to skip it.
        if s.tick >= until || (!s.humans.isEmpty && s.humans.allSatisfy(\.ready)) {
            Disputes.end(&s)
        }
    case .matchOver:
        break
    }
}

/// Takes one input: a touch input waits for its contact, a block jumps at
/// once, and the rest act on the huddle, the switch or the read.
func apply(_ raw: PlayerInput, _ s: inout GameState, _ events: inout [GameEvent]) {
    let input = raw.sane
    // Never from the future, and only from someone playing.
    guard input.tick < s.step, let slot = s.human(input.human) else { return }
    switch input.action {
    case .read(let hitter):
        read(hitter, by: slot, &s)
        return
    case .switchTo(let p):
        Huddle.switchTo(p, from: input.human, &s)
        return
    case .ready:
        if case .dispute = s.phase {
            if let i = s.humans.firstIndex(where: { $0.id == input.human }) { s.humans[i].ready = true }
        } else {
            Huddle.apply(input.action, from: input.human, &s)
        }
        return
    case .pick, .call, .combo, .teamSettings:
        Huddle.apply(input.action, from: input.human, &s)
        return
    default:
        break
    }
    guard let id = input.contact else { return }
    if let w = s.notes.block, w.id == id {
        guard w.owner == input.human, w.grade == nil else { return }
        switch input.action {
        case .block, .tap, .press: Rally.jump(input, &s, &events)
        default: break
        }
        return
    }
    let open = [s.pending, s.notes.afterBlock].compactMap { $0 }.first { $0.id == id && $0.owner == input.human }
    guard let c = open else { return }
    if c.kind == .serve, HumanTouch.press([input]) != nil, HumanTouch.press(s.inputs(for: c)) == nil, s.pending?.id == id {
        // The toss goes up: the serve is now judged against the moment it
        // reaches the contact point.
        let apex = HumanTouch.apexTime(pressTime: input.time)
        let top = max(s.step, Int((apex * Double(Tuning.stepsPerSecond) - 1e-9).rounded(.up)))
        let tick = s.slow.firstTick(atOrAfterStep: top)
        s.pending!.tick = tick
        events.append(.window(id, .serve, owner: input.human, contactStep: s.slow.realStep(ofTick: tick)))
    }
    s.inputBuffer.append(input)
}

/// A human's defensive read (spec §4.3): their side reads `hitter` for the
/// rest of the rally, over the AI's read; at once if the other side is
/// already setting.
func read(_ hitter: AthleteID, by slot: HumanSlot, _ s: inout GameState) {
    let side = slot.team
    guard hitter.team == side.other, s.motion[hitter] != nil, s.phase == .rally else { return }
    s.notes.humanReads[side.rawValue] = hitter
    if let c = s.pending, c.team == side.other, c.kind == .set || c.kind == .attack {
        s.notes.reads[side.rawValue] = hitter
    }
}

extension GameState {
    /// Drops buffered inputs for contacts that are no longer coming.
    mutating func pruneInputs() {
        guard !inputBuffer.isEmpty else { return }
        let open = [pending?.id, notes.afterBlock?.id, notes.block?.id].compactMap { $0 }
        inputBuffer.removeAll { input in !open.contains { $0 == input.contact } }
    }

    mutating func takeContactID() -> ContactID {
        let id = nextContactID
        nextContactID = ContactID(raw: id.raw + 1)
        return id
    }
}

/// One steering step for all twelve players on court.
func moveEveryone(_ s: inout GameState) {
    let tick = s.tick
    for id in s.motion.keys {
        let speed = s.rosters[id.team.rawValue][id].traits.speed
        Steering.advance(&s.motion[id]!, team: id.team, speedTrait: speed, dt: Tuning.dt, tick: tick,
                         capScale: OnFire.speedScale(id, s))
    }
}

/// Whole steps (or play ticks) covering `seconds`.
func ticks(_ seconds: Double) -> Int {
    Int((seconds * Double(Tuning.stepsPerSecond)).rounded(.up))
}

/// The nearest whole number of steps (or play ticks) to `seconds`.
func nearestTicks(_ seconds: Double) -> Int {
    Int((seconds * Double(Tuning.stepsPerSecond)).rounded())
}
