import SpikeCore

/// Two thumbs to SpikeCore actions (thumb controls spec §1): the right one is power, the left one
/// soft, and each is down, pushes one of eight directions and comes up. It knows no screen and no
/// device: `ThumbSticks` (the touch screen) and `ControllerInput` (a gamepad) feed it the same
/// calls, and a console would write another front end.
///
/// It works on the local human's next window:
/// - serve: a fresh press tosses, and the release on the ring strikes: power is a jump serve,
///   soft a float;
/// - pass and dig: a press within `earlyLine` of the contact is the tap; otherwise the release is;
/// - set: the release sets the hitter the push means, or with the soft thumb dumps;
/// - attack: the release swings at the zone the push means, with that thumb's shot;
/// - block: the push reads their hitter while they pass and set, and the release jumps.
/// No push is `AutoAim`'s choice.
///
/// A thumb already down when a window opens is the hold for it (a serve still needs a fresh press).
/// A release more than `earlyLine` before the contact does nothing. A window gets one action. With
/// both thumbs down the newest one counts; lifting the older one does nothing.
///
/// Times are seconds on the touch clock (`UITouch.timestamp`, the client loop's clock), and every
/// deadline is in the player's own time: slow time never moves them.
@MainActor
final class ActionPad {
    /// What a release would do now, or for a window already played, what it did: the lit zone or
    /// hitter.
    struct Choice: Equatable {
        /// For a read, the other side's coming touch.
        var contact: ContactID
        /// `.block` for a read too.
        var kind: TouchKind
        /// The thumb that counts; nil with none down.
        var thumb: PadThumb?
        /// A serve's, attack's or dump's.
        var aim: PadAim?
        /// Who a set goes to, or a block reads.
        var hitter: AthleteID?
        var dump: Bool
        /// The push chose it, not `AutoAim`.
        var pushed: Bool
    }

    /// A release earlier than this before the contact is safe, and a press later than this is a
    /// pass's tap.
    nonisolated static let earlyLine = 0.250
    /// Direction changes this soon before the thumb lifts are ignored.
    nonisolated static let liftLock = 0.050
    /// Times this close are the same.
    nonisolated private static let hair = 1e-6

    /// A thumb that is down: its pushes, oldest first.
    private struct Hold {
        var pushes: [(time: Double, direction: PadDirection?)] = []

        var direction: PadDirection? { pushes.last?.direction }

        /// The push that counts for a lift at `time`.
        func direction(liftedAt time: Double) -> PadDirection? {
            pushes.last { $0.time <= time - ActionPad.liftLock + ActionPad.hair }?.direction
        }
    }

    let human: HumanID
    let ownership: HumanOwnership
    /// Sends an action that happened at a touch time.
    var send: (InputAction, Double) -> Void
    /// A push picked a new direction (the haptic tick).
    var onDirection: (() -> Void)?

    /// The match is paused, here or by the host: the thumbs let go without acting, and none come
    /// down until it's on again.
    var isFrozen = false {
        didSet { if isFrozen { cancelAll() } }
    }

    private var holds: [PadThumb: Hold] = [:]
    /// The thumbs down, oldest press first.
    private var order: [PadThumb] = []
    /// The newest live state, and the real match time it was at which touch time.
    private var state: GameState?
    private var realTime = 0.0
    private var touchTime = 0.0
    /// What this human did with the windows they've played.
    private var played: [ContactID: Choice] = [:]
    /// Serves this human tossed, by the real match time of the press.
    private var tossed: [ContactID: Double] = [:]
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
        holds[t] = Hold()
        order.append(t)
        guard let w = window(at: matchTime(time)) else { return }
        switch w.kind {
        case .serve where !isTossed(w):
            tossed[w.id] = matchTime(time)
            send(.press(contact: w.id), time)
        case .receive, .dig:
            if isClose(w, time) { act(w, choice(w, t, nil), at: time) }
        default:
            break
        }
    }

    /// `t` pushes `d` (nil: back to the center) since `time`, which for a pad's stick may be
    /// before the press.
    func push(_ t: PadThumb, _ d: PadDirection?, at time: Double) {
        guard let hold = holds[t], hold.direction != d else { return }
        holds[t]!.pushes.append((time, d))
        if d != nil { onDirection?() }
    }

    func up(_ t: PadThumb, at time: Double) {
        guard let hold = holds[t] else { return }
        let newest = order.last == t
        cancel(t)
        guard newest else { return }
        let d = hold.direction(liftedAt: time)
        read(d, at: time)
        guard let w = window(at: matchTime(time)), w.kind != .serve || isTossed(w), isClose(w, time) else { return }
        act(w, choice(w, t, d), at: time)
    }

    /// The system took the thumb away: nothing is sent.
    func cancel(_ t: PadThumb) {
        holds[t] = nil
        order.removeAll { $0 == t }
    }

    func cancelAll() {
        for t in order { cancel(t) }
    }

    /// Takes the newest live state, after `ownership` observed its events: the match is at real time
    /// `time` (`ClientLoop.realTime`) at touch time `now`.
    func update(_ s: GameState, time: Double, now: Double) {
        state = s
        realTime = time
        touchTime = now
        played = played.filter { ownership.window($0.key) != nil }
        tossed = tossed.filter { ownership.isOpen($0.key) }
        if !isTheirs(s) { lastRead = nil }
        // A push settles once it has held as long as a lift would count it.
        if let t = order.last, let push = holds[t]!.pushes.last, push.time <= now - Self.liftLock + Self.hair {
            read(push.direction, at: now)
        }
    }

    /// Forgets everything but the thumbs, as at the start of a new match.
    func reset() {
        state = nil
        played = [:]
        tossed = [:]
        lastRead = nil
    }

    /// What is lit now.
    var choice: Choice? {
        guard let s = state else { return nil }
        let t = order.last
        let d = t.flatMap { holds[$0]?.direction }
        if let w = window(at: realTime) { return choice(w, t, d) }
        if let w = ownership.open.values.filter(isPlayed).min(by: { $0.id < $1.id }) { return played[w.id] }
        guard let c = s.pending, canRead, let hitter = reading(d) ?? lastRead else { return nil }
        return Choice(contact: c.id, kind: .block, thumb: t, aim: nil, hitter: hitter, dump: false, pushed: d != nil)
    }

    // MARK: Windows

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

    /// What thumb `t` pushing `d` means in `w`.
    private func choice(_ w: OwnedWindow, _ t: PadThumb?, _ d: PadDirection?) -> Choice {
        var c = Choice(contact: w.id, kind: w.kind, thumb: t, aim: nil, hitter: nil, dump: false, pushed: false)
        guard let s = state, let side = ownership.localSide else { return c }
        let thumb = t ?? .power
        switch w.kind {
        case .serve, .attack:
            let aim = AimPad.aim(w.kind, thumb, d, side: side, s)
            c.aim = aim ?? AutoAim.aim(w.id, w.kind, thumb, s)
            c.pushed = aim != nil
        case .set where thumb == .soft && AimPad.canDump(s, contact: w.id):
            let aim = AimPad.aim(.set, .soft, d, side: side, s)
            c.aim = aim ?? AutoAim.aim(w.id, .set, .soft, s)
            c.dump = true
            c.pushed = aim != nil
        case .set:
            let pushed = thumb == .power ? d.flatMap { AimPad.pick($0, AimPad.hitters(s, team: side)) } : nil
            c.hitter = pushed ?? AutoAim.hitter(w.id, s)
            c.pushed = pushed != nil
        case .block:
            let pushed = reading(d)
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
            send(.release(contact: w.id, aim: c.aim?.spot, shot: c.aim?.shot ?? (c.thumb == .soft ? .tip : .power)), time)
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
        return AimPad.pick(d, AimPad.reads(s, against: c.team))
    }

    /// Sends the read a settled push of `d` means, if it's new.
    private func read(_ d: PadDirection?, at time: Double) {
        guard let hitter = reading(d), hitter != lastRead else { return }
        lastRead = hitter
        send(.read(hitter: hitter), time)
    }
}
