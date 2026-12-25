import SpikeCore

/// Twin-thumb controls to SpikeCore actions:
/// - **Left thumb (`.aim`):** always direction — aims zones on serve & attack, picks a hitter on
///   set, and reads their hitter on block. Never tosses or strikes by itself.
/// - **Right thumb (`.action`):** selects what happens and times the touch:
///   - serve: fresh press tosses; hold + push direction (neutral/up = topspin, left = curve left,
///     right = curve right, down = float), release on the ring to strike;
///   - pass & dig: tap on the ring (a press within `earlyLine` fires on down; earlier press holds
///     and fires on release);
///   - set: tap on the ring (or hold & release) sets the aimed hitter; hold + push down dumps when
///     the front-row setter is eligible;
///   - attack: hold + push direction (neutral = spike, up = power tip, down = tip, left/right =
///     down ball), release on the ring to strike;
///   - block: tap on the ring (or hold & release) jumps; left thumb reads their hitter while they
///     pass and set.
/// No left-thumb push falls back to `AutoAim`.
///
/// Device-independent: `ThumbSticks` (touch) and `ControllerInput` (gamepad) feed the same calls.
@MainActor
final class ActionPad {
    /// What a strike would do now, or for a window already played, what it did: the lit zone or
    /// hitter, and the active shot.
    struct Choice: Equatable {
        /// For a read, the other side's coming touch.
        var contact: ContactID
        /// `.block` for a read too.
        var kind: TouchKind
        /// The shot chosen by the action thumb (default `.power`).
        var shot: Shot
        /// Whether the action thumb is currently held down.
        var actionDown: Bool
        /// The direction pushed on the action thumb, if any.
        var actionDirection: PadDirection?
        /// A serve's, attack's or dump's aim spot + shot.
        var aim: PadAim?
        /// Who a set goes to, or a block reads.
        var hitter: AthleteID?
        var dump: Bool
        /// The aim thumb actively chose the zone/hitter (not `AutoAim`).
        var pushed: Bool
    }

    /// A release earlier than this before the contact is safe, and a press later than this is a
    /// pass/set/block tap.
    nonisolated static let earlyLine = 0.250
    /// In one-tap play a tap this soon after another is one of a string of them, not a tap on green.
    nonisolated static let mashGap = 0.350
    /// Direction changes this soon before a thumb lifts are ignored.
    nonisolated static let liftLock = 0.050
    /// If the aim thumb lifts just before the action thumb strikes, keep its aim for this long.
    nonisolated static let aimReleaseGrace = 0.180
    /// A quick tap (with no drag) up to this duration on the aim half triggers a tap-anywhere touch
    /// on set, attack, or an already-tossed serve, stamped at touch-down.
    nonisolated static let quickTap = 0.150
    /// A crisp no-drag tap on the action half during an attack stamps at touch-down; longer holds
    /// use release timing for hold-and-release shot control.
    nonisolated static let attackQuickTap = 0.135
    /// Times this close are the same.
    nonisolated private static let hair = 1e-6

    /// A thumb that is down: when it touched down and its pushes, oldest first.
    private struct Hold {
        var downTime: Double
        var pushes: [(time: Double, direction: PadDirection?)] = []

        var direction: PadDirection? { pushes.last?.direction }
        var everPushed: Bool { pushes.contains { $0.direction != nil } }

        /// The push that counts for a lift at `time`.
        func direction(liftedAt time: Double) -> PadDirection? {
            pushes.last { $0.time <= time - ActionPad.liftLock + ActionPad.hair }?.direction
        }
    }

    var arcade = false
    let human: HumanID
    let ownership: HumanOwnership
    /// Sends an action that happened at a touch time.
    var send: (InputAction, Double) -> Void
    /// A push picked a new direction (the haptic tick).
    var onDirection: (() -> Void)?

    /// A tap that isn't a touch of the ball, which has its own haptic and sound.
    enum Answer: Equatable, Sendable {
        /// It tossed the ball up to serve.
        case toss
        /// One-tap play, with nothing to hit yet: the tap was felt, and that's all.
        case early
    }
    var onAnswer: ((Answer) -> Void)?

    /// The match is paused, here or by the host: the thumbs let go without acting, and none come
    /// down until it's on again.
    var isFrozen = false {
        didSet { if isFrozen { cancelAll() } }
    }
    /// Optional drill filter: only these hitters can be targeted when setting in isolated drills.
    var allowedHitters: Set<AthleteID>?
    /// Optional drill filter: only these opponent hitters can be read when blocking in isolated drills.
    var allowedReads: Set<AthleteID>?

    private var holds: [PadThumb: Hold] = [:]
    /// Last aimed direction briefly retained after lifting `.aim` so lifting slightly before
    /// striking doesn't snap back to AutoAim.
    private var recentAim: (direction: PadDirection, liftedAt: Double)?
    /// The newest live state, and the real match time it was at which touch time.
    private var state: GameState?
    private var realTime = 0.0
    private var touchTime = 0.0
    /// What this human did with the windows they've played.
    private var played: [ContactID: Choice] = [:]
    /// Serves this human tossed, by the real match time of the press.
    private var tossed: [ContactID: Double] = [:]
    /// Serve tossed by the currently-held action thumb (nil once lifted, enabling tap-to-toss + tap-to-hit).
    private var tossHoldContact: ContactID?
    /// The last one-tap tap, whatever it did.
    private var lastTap: Double?
    /// The read sent this possession.
    private var lastRead: AthleteID?

    init(human: HumanID, ownership: HumanOwnership, send: @escaping (InputAction, Double) -> Void) {
        self.human = human
        self.ownership = ownership
        self.send = send
    }

    func down(_ t: PadThumb, at time: Double) {
        cancel(t)
        guard !isFrozen else { return }
        if arcade {
            let mashing = lastTap.map { time - $0 < Self.mashGap } ?? false
            lastTap = time
            guard let w = window(at: matchTime(time)) else {
                onAnswer?(.early)
                return
            }
            if w.kind == .serve && !isTossed(w) {
                tossed[w.id] = matchTime(time)
                send(.press(contact: w.id), time)
                onAnswer?(.toss)
            } else if isClose(w, time) {
                // Buffer the leading edge of green into GOOD. PERFECT still takes precise timing, and hammering
                // the screen gets what its timing earns: it would never miss otherwise.
                let wait = mashing ? 0 : max(0, actTime(w) - matchTime(time) - Tuning.goodWindow)
                act(w, choice(w, aim: nil, action: nil, actionDown: true), at: time + wait)
            } else {
                onAnswer?(.early)
            }
            return
        }
        holds[t] = Hold(downTime: time)
        if t == .aim {
            recentAim = nil
            // Tap anywhere on pass or dig: fire immediately on touch-down within the window.
            if let w = window(at: matchTime(time)), (w.kind == .receive || w.kind == .dig), isClose(w, time) {
                act(w, choice(w, aim: nil, action: nil, actionDown: true), at: time)
            }
            return
        }
        guard let w = window(at: matchTime(time)) else { return }
        switch w.kind {
        case .serve where !isTossed(w):
            tossed[w.id] = matchTime(time)
            tossHoldContact = w.id
            send(.press(contact: w.id), time)
            onAnswer?(.toss)
        case .receive, .dig, .set, .block:
            if isClose(w, time) {
                act(w, choice(w, aim: aimDirection(at: time), action: nil, actionDown: true), at: time)
            }
        default:
            break
        }
    }

    /// `t` pushes `d` (nil: back to the center) since `time`, which for a pad's stick may be
    /// before the press.
    func push(_ t: PadThumb, _ d: PadDirection?, at time: Double) {
        guard let hold = holds[t], hold.direction != d else { return }
        holds[t]!.pushes.append((time, d))
        if t == .aim { recentAim = nil }
        if d != nil { onDirection?() }
    }

    func up(_ t: PadThumb, at time: Double) {
        guard let hold = holds[t] else { return }
        let d = hold.direction(liftedAt: time)
        let held = time - hold.downTime
        let cleanTap = !hold.everPushed && d == nil
        let wasSameTossHold = tossHoldContact == window(at: matchTime(time))?.id
        cancel(t)
        if t == .aim {
            if let aimLift = d ?? hold.direction {
                recentAim = (aimLift, time)
                read(aimLift, at: time)
                return
            }
            guard let w = window(at: matchTime(time)) else { return }
            if (w.kind == .receive || w.kind == .dig), isClose(w, time) {
                // Early hold on either side for pass/dig releases on the ring.
                act(w, choice(w, aim: nil, action: nil, actionDown: true), at: time)
            } else if cleanTap, holds[.action] == nil, held <= Self.quickTap + Self.hair,
                      (w.kind == .set || w.kind == .attack || w.kind == .block || (w.kind == .serve && isTossed(w))),
                      isClose(w, hold.downTime) {
                // Tap anywhere on set, attack, block, or a tossed serve: stamp at touch-down with AutoAim.
                act(w, choice(w, aim: nil, action: nil, actionDown: true), at: hold.downTime)
            }
            return
        }
        guard let w = window(at: matchTime(time)), w.kind != .serve || isTossed(w) else { return }
        let isQuickStrike = cleanTap && held <= Self.attackQuickTap + Self.hair
            && (w.kind == .attack || (w.kind == .serve && !wasSameTossHold))
        let strikeAt = isQuickStrike ? hold.downTime : time
        guard isClose(w, strikeAt) else { return }
        act(w, choice(w, aim: aimDirection(at: strikeAt), action: d, actionDown: true), at: strikeAt)
    }

    /// The system took the thumb away: nothing is sent.
    func cancel(_ t: PadThumb) {
        holds[t] = nil
        if t == .aim { recentAim = nil }
        if t == .action { tossHoldContact = nil }
    }

    func cancelAll() {
        for t in [PadThumb.aim, .action] { cancel(t) }
    }

    /// Takes the newest live state, after `ownership` observed its events: the match is at real time
    /// `time` (`ClientLoop.realTime`) at touch time `now`.
    func update(_ s: GameState, time: Double, now: Double) {
        state = s
        realTime = time
        touchTime = now
        played = played.filter { ownership.window($0.key) != nil }
        tossed = tossed.filter { ownership.isOpen($0.key) }
        // Give an idle first-time player the same green cue instead of a serve-clock fault.
        if arcade, let w = window(at: time), w.kind == .serve, !isTossed(w),
           time - w.openedTime >= Tuning.serveClock - Tuning.tossSeconds - 0.5 {
            down(.action, at: now)
        }
        if !isTheirs(s) { lastRead = nil }
        if let recent = recentAim, now - recent.liftedAt > Self.aimReleaseGrace { recentAim = nil }
        // An aim push settles once it has held as long as a lift would count it.
        if let push = holds[.aim]?.pushes.last, push.time <= now - Self.liftLock + Self.hair {
            read(push.direction, at: now)
        }
    }

    /// Forgets everything but the thumbs, as at the start of a new match.
    func reset() {
        state = nil
        played = [:]
        tossed = [:]
        tossHoldContact = nil
        lastRead = nil
        recentAim = nil
    }

    /// What is lit now.
    var choice: Choice? {
        guard let s = state else { return nil }
        let aimD = liveAimDirection()
        let actHold = holds[.action]
        let actD = actHold?.direction
        if let w = window(at: realTime) {
            return choice(w, aim: aimD, action: actD, actionDown: actHold != nil)
        }
        if let w = ownership.open.values.filter(isPlayed).min(by: { $0.id < $1.id }) { return played[w.id] }
        guard let c = s.pending, canRead, let hitter = reading(aimD) ?? lastRead else { return nil }
        return Choice(contact: c.id, kind: .block, shot: .power, actionDown: actHold != nil, actionDirection: actD,
                      aim: nil, hitter: hitter, dump: false, pushed: aimD != nil)
    }

    // MARK: Windows

    /// The live aim direction while aiming (for HUD/glow preview).
    private func liveAimDirection() -> PadDirection? {
        if let hold = holds[.aim] { return hold.direction }
        if let recent = recentAim, touchTime - recent.liftedAt <= Self.aimReleaseGrace { return recent.direction }
        return nil
    }

    /// The aim direction that counts for a strike at `time`.
    private func aimDirection(at time: Double) -> PadDirection? {
        if let hold = holds[.aim] { return hold.direction(liftedAt: time) ?? hold.direction }
        if let recent = recentAim, time - recent.liftedAt <= Self.aimReleaseGrace + Self.hair { return recent.direction }
        return nil
    }

    /// The window the thumbs act on at real match time `t`: the earliest still to play. A block's is open
    /// until the attack crosses the net, but past the attack it's too late to jump: a tap then is for the dig.
    private func window(at t: Double) -> OwnedWindow? {
        guard state?.phase == .rally else { return nil }
        return ownership.open.values.filter { !isPlayed($0) && ($0.kind != .block || t <= $0.contactTime) }.min { ($0.actTime, $0.id) < ($1.actTime, $1.id) }
    }

    /// A corrected prediction can give a contact's number to another kind of touch, which is a new
    /// window.
    private func isPlayed(_ w: OwnedWindow) -> Bool { played[w.id]?.kind == w.kind }

    /// The real match time of touch time `t`: what touches are judged in, however slow play time runs.
    private func matchTime(_ t: Double) -> Double { realTime + (t - touchTime) }

    private func isTossed(_ w: OwnedWindow) -> Bool { w.tossed || tossed[w.id] != nil }

    /// The moment to act in `w`: the contact, the block's jump or the toss at its top.
    private func actTime(_ w: OwnedWindow) -> Double {
        guard w.kind == .serve else { return w.actTime }
        if let s = state, s.pending?.id == w.id, let toss = s.serveToss?.toss { return toss.contactTime }
        return tossed[w.id].map(HumanTouch.apexTime(pressTime:)) ?? w.actTime
    }

    /// Whether `time` is past the early line of `w`.
    private func isClose(_ w: OwnedWindow, _ time: Double) -> Bool {
        matchTime(time) >= actTime(w) - Self.earlyLine - Self.hair
    }

    /// What left-thumb `aimD` and right-thumb `actionD` mean in `w`.
    private func choice(_ w: OwnedWindow, aim aimD: PadDirection?, action actionD: PadDirection?, actionDown: Bool) -> Choice {
        var c = Choice(contact: w.id, kind: w.kind, shot: .power, actionDown: actionDown, actionDirection: actionD,
                       aim: nil, hitter: nil, dump: false, pushed: false)
        guard let s = state, let side = ownership.localSide else { return c }
        switch w.kind {
        case .serve:
            let shot = AimPad.serveShot(actionD)
            c.shot = shot
            let aim = AimPad.aim(.serve, shot: shot, aimD, side: side, s)
            c.aim = aim ?? AutoAim.aim(w.id, .serve, shot: shot, s)
            c.pushed = aim != nil
        case .attack:
            let shot = AimPad.attackShot(actionD)
            c.shot = shot
            let aim = AimPad.aim(.attack, shot: shot, aimD, side: side, s)
            c.aim = aim ?? AutoAim.aim(w.id, .attack, shot: shot, s)
            c.pushed = aim != nil
        case .set where AimPad.wantsDump(actionD) && AimPad.canDump(s, contact: w.id):
            c.shot = .tip
            let aim = AimPad.aim(.set, shot: .tip, aimD, side: side, s)
            c.aim = aim ?? AutoAim.aim(w.id, .set, shot: .tip, s)
            c.dump = true
            c.pushed = aim != nil
        case .set:
            let map = filteredHitters(s, team: side)
            let pushed = aimD.flatMap { AimPad.pick($0, map) }
            let auto = AutoAim.hitter(w.id, s).flatMap { allowedHitters?.contains($0) ?? true ? $0 : nil }
                ?? PadDirection.allCases.compactMap { map[$0] }.first
            c.hitter = pushed ?? auto
            c.pushed = pushed != nil
        case .block:
            let pushed = reading(aimD)
            c.hitter = pushed ?? lastRead
            c.pushed = pushed != nil
        case .receive, .dig:
            break
        }
        return c
    }

    /// The window's one action.
    private func act(_ w: OwnedWindow, _ c: Choice, at time: Double) {
        played[w.id] = c
        switch w.kind {
        case .serve, .attack:
            send(.release(contact: w.id, aim: c.aim?.spot, shot: c.aim?.shot ?? c.shot), time)
        case .receive, .dig:
            send(.tap(contact: w.id), time)
        case .set:
            if c.dump {
                send(.dump(contact: w.id, aim: c.aim?.spot), time)
            } else if c.pushed, let hitter = c.hitter {
                send(.setTo(contact: w.id, hitter: hitter), time)
            } else {
                // Not aimed, so no BUTTER!: the match sets the one that's lit (`AutoAim.hitter`).
                send(.tap(contact: w.id), time)
            }
        case .block:
            send(.block(contact: w.id), time)
        }
    }

    // MARK: The read

    /// The other side has the ball.
    private func isTheirs(_ s: GameState) -> Bool {
        guard s.phase == .rally, let side = ownership.localSide, let c = s.pending, c.team == side.other else { return false }
        return [.receive, .dig, .set, .attack].contains(c.kind)
    }

    /// They pass or set, or your blocker hasn't jumped yet.
    private var canRead: Bool {
        guard let s = state, isTheirs(s) else { return false }
        return s.pending?.kind != .attack || window(at: realTime)?.kind == .block
    }

    /// Their hitter a push of `d` means, while the read can change.
    private func reading(_ d: PadDirection?) -> AthleteID? {
        guard let d, canRead, let s = state, let c = s.pending else { return nil }
        return AimPad.pick(d, filteredReads(s, against: c.team))
    }

    private func filteredHitters(_ s: GameState, team: TeamSide) -> [PadDirection: AthleteID] {
        let map = AimPad.hitters(s, team: team)
        guard let allowedHitters else { return map }
        return map.filter { allowedHitters.contains($0.value) }
    }

    private func filteredReads(_ s: GameState, against team: TeamSide) -> [PadDirection: AthleteID] {
        let map = AimPad.reads(s, against: team)
        guard let allowedReads else { return map }
        return map.filter { allowedReads.contains($0.value) }
    }

    /// Sends the read a settled push of `d` means, if it's new.
    private func read(_ d: PadDirection?, at time: Double) {
        guard let hitter = reading(d), hitter != lastRead else { return }
        lastRead = hitter
        send(.read(hitter: hitter), time)
    }
}
