/// A simulated human for tests, tuning and autoplay: it plays its touches
/// through real `PlayerInput`s, exactly as a person's would arrive. It
/// watches for the touches it owns (each `window`, from the state) and plans
/// the right gesture for each, mistimed by a normal-ish error whose spread
/// falls with `skill` (`spread(skill:)`). It pushes serves and attacks in a
/// random direction of the pad (`AimPad`), jump serves and floats, swings,
/// tips, rolls and tools, sets a hitter the way the setter's odds lean,
/// sometimes dumps, sometimes makes the defensive read, and picks `pick` in the
/// huddle, then taps GO after `huddleBeat`. Its randomness is its own, never the game's.
public struct SimHuman: Sendable {
    /// How it plays.
    public enum Style: String, Sendable, CaseIterable {
        /// Classic: it aims, and picks its shots.
        case twoThumbs
        /// Arcade: one tap a touch, with everything aimed for it.
        case oneTap
        /// Arcade, by someone tapping all the time instead of watching the ring.
        case masher
    }

    public var id: HumanID
    public var team: TeamSide
    /// 0...1.
    public var skill: Float
    public var pick: Pick
    public var style: Style
    var rng: SeededRNG
    /// Inputs waiting for their step.
    var planned: [PlayerInput] = []
    /// The contacts planned for, and their real steps then.
    var aimedAt: [(id: ContactID, step: Int)] = []
    /// The contacts already planned for (the newest few).
    var handled: [ContactID] = []
    /// The huddle it last picked in, by its end tick.
    var pickedIn: Int?
    /// The set it last thought about reading.
    var readFor: ContactID?

    public init(id: HumanID, team: TeamSide, skill: Float, pick: Pick = .ball, style: Style = .twoThumbs, seed: UInt64 = 1) {
        self.id = id
        self.team = team
        self.skill = min(max(skill, 0), 1)
        self.pick = pick
        self.style = style
        rng = SeededRNG(seed: seed ^ (0x5157_4D48_554D_414E &+ UInt64(id.raw)))
    }

    /// The slot to start a match with.
    public var slot: HumanSlot { HumanSlot(id: id, team: team, pick: pick) }

    /// Seconds into a huddle it taps GO.
    public static let huddleBeat: Double = 1.5

    /// The timing error's standard deviation in seconds: 160 ms at skill 0,
    /// 35 ms at 1.
    public static func spread(skill: Float) -> Double {
        0.160 - 0.125 * Double(min(max(skill, 0), 1))
    }

    /// The inputs for the real step from `s.step` to the next.
    public mutating func inputs(for s: GameState) -> [PlayerInput] {
        if case .huddle(let until) = s.phase, pickedIn != until {
            pickedIn = until
            if s.human(id)?.pick != pick { planned.append(input(s.step, .pick(pick))) }
            // Done after a beat, as a person taps GO.
            planned.append(input(s.step + ticks(SimHuman.huddleBeat), .ready))
        }
        if let w = s.notes.block, w.owner == id, !handled.contains(w.id) {
            handle(w.id)
            aim(at: w.id, s)
            // The jump peaks half a block jump after the tap.
            let peak = Double(s.slow.realStep(ofTick: w.attackTick)) * Tuning.dt + error()
            planned.append(at(peak - Double(Tuning.blockJumpTicks / 2) * Tuning.dt, .block(contact: w.id), s))
        }
        if let c = s.pending, c.owner == id, let kind = c.kind, !handled.contains(c.id) {
            handle(c.id)
            if kind != .serve { aim(at: c.id, s) }
            plan(c, kind, s)
        }
        if style == .twoThumbs, let c = s.pending, c.kind == .set, c.team == team.other, readFor != c.id {
            readFor = c.id
            if let setter = c.athlete, rng.chance(0.5) {
                let options = SetterAI.options(s, team: c.team, passQuality: s.notes.passQuality, setter: setter)
                planned.append(input(s.step, .read(hitter: options[rng.int(in: 0..<options.count)].hitter)))
            }
        }
        wait(s)
        let due = planned.filter { $0.tick <= s.step }
        planned.removeAll { $0.tick <= s.step }
        return due
    }

    mutating func plan(_ c: PendingContact, _ kind: TouchKind, _ s: GameState) {
        let contact = Double(s.contactStep(c)) * Tuning.dt
        switch kind {
        case .serve:
            // A beat to settle, the toss, and the release at its top.
            let press = s.realTime + Double(rng.float(in: 0.2...0.7))
            planned.append(at(press, .press(contact: c.id), s))
            let release = HumanTouch.apexTime(pressTime: press) + error()
            guard style == .twoThumbs else {
                planned.append(at(release, plain(c.id, .serve, s), s))
                return
            }
            let serveShots: [Shot] = [.power, .curveLeft, .curveRight, .float]
            let shot = rng.chance(0.55) ? .power : serveShots[rng.int(in: 0..<serveShots.count)]
            planned.append(at(release, strike(c.id, .serve, shot, s), s))
        case .receive, .dig:
            planned.append(at(contact + error(), .tap(contact: c.id), s))
        case .set where style != .twoThumbs:
            planned.append(at(contact + error(), .tap(contact: c.id), s))
        case .attack where style != .twoThumbs:
            planned.append(at(contact + error(), plain(c.id, .attack, s), s))
        case .set:
            if AimPad.canDump(s, contact: c.id), rng.chance(0.05) {
                let aim = push(c.id, .set, .tip, s)
                planned.append(at(contact + error(), .dump(contact: c.id, aim: aim?.spot), s))
                return
            }
            var hitter: AthleteID?
            if let setter = c.athlete {
                let options = SetterAI.options(s, team: team, passQuality: s.notes.passQuality, setter: setter)
                    .filter { $0.call != .dump }
                var r = rng.unit()
                for o in options where hitter == nil {
                    r -= o.chance
                    if r < 0 { hitter = o.hitter }
                }
                hitter = hitter ?? options.last?.hitter
            }
            let action: InputAction = hitter.map { .setTo(contact: c.id, hitter: $0) } ?? .tap(contact: c.id)
            planned.append(at(contact + error(), action, s))
        case .attack:
            let craft: [Shot] = [.tip, .powerTip, .downBall]
            let shot = rng.chance(0.65) ? .power : craft[rng.int(in: 0..<craft.count)]
            planned.append(at(contact + error(), strike(c.id, .attack, shot, s), s))
        case .block:
            break
        }
    }

    /// A contact that has been put off further than its last moment (a big play this phone hears of
    /// late) is waited for, as a person would.
    mutating func wait(_ s: GameState) {
        for i in aimedAt.indices {
            guard let now = s.contactStep(of: aimedAt[i].id), abs(now - aimedAt[i].step) > 9 else { continue }
            let by = now - aimedAt[i].step
            aimedAt[i].step = now
            for k in planned.indices where planned[k].contact == aimedAt[i].id { planned[k].tick += by }
        }
    }

    /// Notes contact `id`'s step as planned for (not a serve's, which its own toss moves).
    mutating func aim(at id: ContactID, _ s: GameState) {
        guard let step = s.contactStep(of: id) else { return }
        aimedAt.append((id, step))
        if aimedAt.count > 8 { aimedAt.removeFirst() }
    }

    mutating func handle(_ id: ContactID) {
        handled.append(id)
        if handled.count > 8 { handled.removeFirst() }
    }

    /// A one-tap tap this early or later plays the touch, at the front of GOOD if it was earlier than that and
    /// not one of a string of taps (the app's `ActionPad`).
    static let earlyTap = 0.250
    /// Seconds between a masher's taps.
    static let mashEvery = 0.150

    /// A normal-ish timing error (the sum of three uniforms, so never beyond
    /// three spreads). In one-tap play an early tap waits for GOOD, but not a
    /// masher's, whose first tap that counts is judged when it came.
    mutating func error() -> Double {
        if style == .masher { return Double(rng.unit()) * Self.mashEvery - Self.earlyTap }
        let z = (rng.unit() + rng.unit() + rng.unit() - 1.5) * 2
        let e = Double(z) * SimHuman.spread(skill: skill)
        return style == .oneTap ? max(e, -Tuning.goodWindow) : e
    }

    /// A one-tap serve or swing: the match's own aim, full power.
    func plain(_ id: ContactID, _ kind: TouchKind, _ s: GameState) -> InputAction {
        let aim = AutoAim.aim(id, kind, shot: .power, s)
        return .release(contact: id, aim: aim?.spot, shot: aim?.shot ?? .power)
    }

    /// The pad's answer to a push in a random direction, or sometimes none.
    mutating func push(_ id: ContactID, _ kind: TouchKind, _ shot: Shot, _ s: GameState) -> PadAim? {
        let i = rng.int(in: 0..<PadDirection.allCases.count + 1)
        guard i > 0 else { return AutoAim.aim(id, kind, shot: shot, s) }
        return AimPad.aim(kind, shot: shot, PadDirection.allCases[i - 1], side: team, s)
    }

    /// A serve or attack struck as `shot`, pushed somewhere.
    mutating func strike(_ id: ContactID, _ kind: TouchKind, _ shot: Shot, _ s: GameState) -> InputAction {
        let aim = push(id, kind, shot, s)
        return .release(contact: id, aim: aim?.spot, shot: aim?.shot ?? shot)
    }

    func input(_ step: Int, _ a: InputAction) -> PlayerInput {
        PlayerInput(human: id, tick: step, offset: 0, action: a)
    }

    /// An input at real time `t`, or now if that has passed.
    func at(_ t: Double, _ a: InputAction, _ s: GameState) -> PlayerInput {
        let tick = Int((t / Tuning.dt).rounded(.down))
        guard tick >= s.step else { return input(s.step, a) }
        let offset = Float(t - Double(tick) * Tuning.dt)
        return PlayerInput(human: id, tick: tick, offset: min(max(offset, 0), Float(Tuning.dt).nextDown), action: a)
    }
}
