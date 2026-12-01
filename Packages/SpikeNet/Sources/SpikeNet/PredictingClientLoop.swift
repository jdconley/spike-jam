#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
import SpikeCore

/// A guest's match (spec §5.3): it runs ahead of the host by about half a round trip plus the
/// host's input buffer, so its own inputs reach the host just in time, and it predicts every
/// step itself, so its own touches play at once.
///
/// - Each snapshot is checked against what it predicted for that step. If they differ, it
///   restores the snapshot and replays the inputs the host hadn't played yet (its own and the
///   other humans' it has heard of), and the `Smoother` eases the drawn ball and players from
///   the old prediction to the new. Inputs are placed as the host places them (`Placement`).
/// - Another human's touch it hasn't heard of yet is guessed as on time, so the ball goes where
///   it most likely will until the host says otherwise. Nothing that rests on a guess starts a big
///   play or a DIME!: they start when the real touch arrives (`BigPlays.isGuess`).
/// - Events play at once, except celebrations (points, the score, kill banners, fire), which
///   wait for the host's confirmation: a predicted kill that the host turns into a stuff shows
///   only as the stuff. The drawn score is the confirmed one.
/// - When the host says it paused, the clock stops and nothing more is predicted (`hostPaused`)
///   until a snapshot from after the pause, then it runs on from where it stopped.
///
/// It is the app's `ClientLoop` (`previous`, `current`, `alpha`, `send(_:at:)`, `advance(to:)`,
/// `pause()`, `resume(at:)`); the app's conformance is one line. Times are seconds on the app's
/// clock. Not thread-safe: call it from one thread (the main one, in the app).
public final class PredictingClientLoop {
    public static let ringSize = 60
    /// The most steps one `advance` takes; a longer gap is caught up over the next frames.
    public static let maxStepsPerAdvance = 30
    /// How far ahead of the snapshot's step to start before the host has measured anything.
    public static let initialLead = 4.0
    /// Inputs per packet: each goes again in every packet until confirmed, oldest first.
    public static let maxItemsPerPacket = 32
    public static let reliableResend: Double = 0.1
    /// Celebrations: shown only once confirmed.
    public static func isCelebration(_ e: GameEvent) -> Bool { Celebration.kind(of: e) != nil }

    public let human: HumanID
    /// Drawn: the state before the newest play tick, and the newest, with corrections eased and the
    /// confirmed score. In slow time they are several real steps apart.
    public private(set) var previous: GameState
    public private(set) var current: GameState
    /// How far play time is from `previous` to `current`: 0...1, and in slow time now and then a
    /// little more (`GameState.drawAlpha`).
    public private(set) var alpha: Double = 0
    /// The prediction itself, undrawn, and the state before its newest play tick.
    public private(set) var predicted: GameState
    private var predictedBefore: GameState
    /// How far the clock is past the newest step, 0...1 of a step.
    private var fraction: Double = 0
    /// Where the match is in real time, in seconds: what inputs are stamped and judged in
    /// (`GameState.contactStep`), and what timing rings and other real timers run on.
    ///
    /// It isn't the app's clock: it goes back when the clock jumps back (`clockJumps`) and when a
    /// snapshot comes in that the prediction had run too far past, it stands still while the host is
    /// paused, and after a stall of more than `maxStepsPerAdvance` steps it's behind until the frames
    /// after have caught up. A timer that mustn't run twice or backwards needs its own latch.
    public var realTime: Double { (Double(predicted.step) + fraction) * Tuning.dt }
    /// Every celebration the host confirmed this match, in order.
    public private(set) var confirmedEvents: [GameEvent] = []
    /// The newest snapshot's real step; nil before the first.
    public private(set) var snapshotStep: Int?
    /// The host's steps through this one are final: nothing rewinds them.
    public private(set) var confirmedStep = -1
    /// The host's newest big play, as of the newest snapshot.
    private var hostBigPlay: BigPlay?
    /// The host said bye.
    public private(set) var hostLeft = false
    public private(set) var isPaused = false
    /// The host said it paused, and no snapshot since says it's back: the clock is stopped and
    /// nothing is predicted (the app shows "Host paused").
    public private(set) var hostPaused = false
    /// The hosting phone's own client: it pauses with the host directly, so it doesn't stop for
    /// the host's `paused`.
    public var ignoresHostPause = false
    /// Snapshots that disagreed with the prediction, and the steps replayed for them.
    public private(set) var corrections = 0
    public private(set) var replayedSteps = 0
    /// Times the clock jumped to get back in step with the host.
    public private(set) var clockJumps = 0
    /// Called before each new step (not replays) for inputs already stamped, such as a
    /// `SimHuman`'s; they go in as `enqueue` would put them.
    public var inputSource: ((GameState) -> [PlayerInput])?
    /// Each predicted celebration, held back until confirmed (for tests and logs).
    public var onPredictedCelebration: ((GameEvent, Int) -> Void)?
    /// Each input the first time it's sent to the host (for tests and logs).
    public var onInputSent: ((PlayerInput) -> Void)?

    private let transport: any Transport
    private let server: PeerID
    private let inbox = Inbox()

    // The clock: the real step `anchorStep` was at `anchorTime`, running at `rate`.
    private var anchorTime: Double?
    private var anchorStep: Double = 0
    private var rate: Double = 1
    /// The clock jumped to this step: don't jump again until the host has a packet sent since
    /// (one from before has a step below it, or, after a jump back, above the clock).
    private var jumpedAt: Int?
    /// While the host is paused: the step the clock stopped at.
    private var frozenStep: Double?
    /// The newest step the host said it paused at.
    private var pausedStep: Int?

    struct Own {
        var seq: UInt32
        var input: NetInput
    }

    /// Own inputs the host hasn't confirmed, for sending.
    private var own: [Own] = []
    private var nextSeq: UInt32 = 1
    private var confirmedSeq: UInt32 = 0
    /// Inputs the prediction hasn't played yet, as the host would hold them (`Placement`).
    private var waiting: [NetInput] = []

    struct Reliable {
        var seq: UInt32
        var action: InputAction
        var sent: Double
    }

    private var reliable: [Reliable] = []
    private var nextReliable: UInt32 = 1
    private var reliableIncluded: UInt32 = 0

    /// A predicted state, the inputs still waiting as it was reached, and the state before its
    /// newest play tick.
    struct Entry {
        var state: GameState
        var waiting: [NetInput]
        var before: GameState
    }

    /// One per real step, oldest first.
    private var ring: [Entry] = []
    private(set) var smoother = Smoother()
    /// Events already shown, by step, so a replay doesn't show them twice.
    private var shown: [(step: Int, event: GameEvent)] = []
    /// The newest big play and dime shown.
    private var shownPlay: BigPlay?
    private var shownDime: BigPlays.Dime?
    private var lastCelebration: UInt32 = 0
    private var points: [Int]
    private var winner: TeamSide?
    private var pendingEvents: [GameEvent] = []

    /// A guest of the host at `server`, as `human`, from the welcome. It shows nothing until
    /// the first snapshot.
    public init(transport: any Transport, server: PeerID, human: HumanID, settings: MatchSettings, startStep: Int) {
        self.transport = transport
        self.server = server
        self.human = human
        var s = GameState(settings: settings)
        s.tick = startStep
        s.step = startStep
        previous = s
        current = s
        predicted = s
        predictedBefore = s
        points = s.score.points
        let inbox = inbox
        transport.onReceive = { d, peer in inbox.put(d, from: peer) }
    }

    /// From a welcome message, else nil.
    public convenience init?(welcome: Message, transport: any Transport, server: PeerID) {
        guard case .welcome(let h, let settings, let startStep) = welcome else { return nil }
        self.init(transport: transport, server: server, human: h, settings: settings, startStep: startStep)
    }

    // MARK: - The clock

    /// The real step the clock is at, with the fraction into it.
    public func clockStep(_ now: Double) -> Double {
        if let frozenStep { return frozenStep }
        guard let anchorTime else { return Double(predicted.step) }
        return anchorStep + (now - anchorTime) / Tuning.dt * rate
    }

    /// The stamp of an input at `time`: the real step it belongs to, and how far into it.
    public func stamp(at time: Double) -> (tick: Int, offset: Double) {
        let t = clockStep(time)
        let tick = Int((t + 1e-7).rounded(.down))
        let offset = (t - Double(tick)) * Tuning.dt
        return (tick, min(max(offset, 0), Tuning.dt.nextDown))
    }

    func reanchor(_ now: Double) {
        anchorStep = clockStep(now)
        anchorTime = now
    }

    /// Stops the clock where it is for the host's pause, or starts it again from there.
    func setHostPaused(_ paused: Bool, _ now: Double) {
        guard paused != hostPaused else { return }
        hostPaused = paused
        if paused {
            frozenStep = clockStep(now)
        } else if let f = frozenStep {
            frozenStep = nil
            if anchorTime != nil {
                anchorStep = f
                anchorTime = now
            }
        }
    }

    // MARK: - Inputs

    /// Queues an input that happened at `time` (the app's `ClientLoop.send`). Huddle actions go
    /// reliably; the rest are stamped with the real step and offset of `time`.
    public func send(_ input: PlayerInput, at time: Double) {
        var input = input
        input.human = human
        switch input.action {
        case .pick, .call, .combo, .ready, .teamSettings:
            reliable.append(Reliable(seq: nextReliable, action: input.action, sent: -.infinity))
            nextReliable += 1
            input.tick = predicted.step
            input.offset = 0
            waiting.append(NetInput(input))
            sendReliable(now: time)
        default:
            let st = stamp(at: time)
            input.tick = st.tick
            input.offset = Float(st.offset)
            enqueue(input)
        }
    }

    /// Queues an input already stamped with its step and offset. A touch is sent with the
    /// contact's real step as predicted now, which the host judges it against. One for a step already
    /// taken is played from that step: the prediction rewinds to it, as the host will.
    public func enqueue(_ input: PlayerInput) {
        var input = input
        input.human = human
        let item = NetInput(input, seen: input.contact.flatMap { Placement.contactStep($0, predicted) })
        own.append(Own(seq: nextSeq, input: item))
        nextSeq += 1
        onInputSent?(input)
        if input.tick < predicted.step, input.tick >= (snapshotStep ?? .min), let i = ring.lastIndex(where: { $0.state.step == input.tick }) {
            let old = picture
            var start = ring[i]
            // What came in since that step waits there too.
            start.waiting += waiting.filter { !start.waiting.contains($0) }
            start.waiting.append(item)
            replay(from: start, to: predicted.step)
            smoother.correct(from: old, to: picture, at: realTime)
        } else {
            waiting.append(item)
        }
    }

    /// What another human's touch most likely is until the host says: on time, with the AI's
    /// choices. Their serves and blocks aren't guessed.
    func guesses(_ s: GameState, due: [PlayerInput], _ waiting: [NetInput]) -> [PlayerInput] {
        guard let c = s.pending, let owner = c.owner, owner != human, let kind = c.kind, s.contactStep(c) == s.step + 1,
              !(s.inputBuffer + due).contains(where: { $0.human == owner && $0.contact == c.id }),
              !waiting.contains(where: { $0.input.human == owner && $0.input.contact == c.id }) else { return [] }
        let action: InputAction
        switch kind {
        case .receive, .dig, .set: action = .tap(contact: c.id)
        case .attack: action = .release(contact: c.id, aim: nil, shot: .power)
        case .serve, .block: return []
        }
        return [PlayerInput(human: owner, tick: s.step, offset: Float(Tuning.dt).nextDown, action: action)]
    }

    /// Whether the ball gets to the block on the step from `s` with no jump heard of from the other
    /// human who may have made one.
    func guessesNoJump(_ s: GameState, due: [PlayerInput]) -> Bool {
        guard let c = s.pending, c.kind == .block, let w = s.notes.block, w.id == c.id, w.owner != human, w.grade == nil else { return false }
        return s.contactStep(c) <= s.step + 1 && !due.contains { $0.contact == w.id }
    }

    // MARK: - Stepping

    /// Runs the prediction up to `now` and returns the events of its steps, with the celebrations
    /// the host confirmed since the last call.
    public func advance(to now: Double) -> [GameEvent] {
        guard !isPaused else { return [] }
        receive(now)
        var events = pendingEvents
        pendingEvents = []
        guard snapshotStep != nil else { return events }
        let target = clockStep(now)
        let goal = Int((target + 1e-9).rounded(.down))
        var steps = 0
        while predicted.step < goal && steps < Self.maxStepsPerAdvance {
            events += stepLive()
            steps += 1
        }
        events += pendingEvents
        pendingEvents = []
        fraction = predicted.step == goal ? min(max(target - Double(goal), 0), 1) : (predicted.step < goal ? 1 : 0)
        if steps > 0 { sendInputs() }
        sendReliable(now: now)
        smoother.advance(to: realTime)
        draw()
        return events
    }

    /// One new step at the front of the prediction.
    func stepLive() -> [GameEvent] {
        if let source = inputSource {
            for i in source(predicted) { enqueue(i) }
        }
        let was = predicted
        let raw = stepOnce(&predicted, &waiting)
        if predicted.tick > was.tick { predictedBefore = was }
        remember(predicted, waiting, before: predictedBefore)
        return show(raw, before: was) + newPlays()
    }

    /// One step of a prediction: the inputs due, then the guesses.
    func stepOnce(_ s: inout GameState, _ waiting: inout [NetInput]) -> [GameEvent] {
        let due = Placement.takeDue(&waiting, s)
        let guessed = guesses(s, due: due, waiting)
        if !guessed.isEmpty || guessesNoJump(s, due: due) { s.bigPlays.guess() }
        return step(&s, inputs: due + guessed)
    }

    /// Predicts again from `start` to real step `last` with what it knows now.
    func replay(from start: Entry, to last: Int) {
        var s = start.state
        var w = start.waiting
        ring.removeAll { $0.state.step >= s.step }
        var before = start.before
        remember(s, w, before: before)
        while s.step < last {
            let was = s
            let raw = stepOnce(&s, &w)
            if s.tick > was.tick { before = was }
            replayedSteps += 1
            remember(s, w, before: before)
            pendingEvents += show(raw, before: was)
        }
        predictedBefore = before
        predicted = s
        waiting = w
    }

    /// About the state before `s`'s newest play tick, for drawing up to `s` (a snapshot has no more).
    static func tickBefore(_ s: GameState) -> GameState {
        var b = s
        b.tick &-= 1
        for id in b.motion.keys { b.motion[id]!.pos = b.motion[id]!.pos - b.motion[id]!.vel * Float(Tuning.dt) }
        return b
    }

    func remember(_ s: GameState, _ w: [NetInput], before: GameState) {
        if let last = ring.last, last.state.step >= s.step { ring.removeAll { $0.state.step >= s.step } }
        ring.append(Entry(state: s, waiting: w, before: before))
        if ring.count > Self.ringSize { ring.removeFirst(ring.count - Self.ringSize) }
    }

    /// The events of the step from `s` that haven't been shown: celebrations are held for the host, and
    /// a replay's repeats of what was already shown are dropped.
    func show(_ raw: [GameEvent], before s: GameState) -> [GameEvent] {
        let step = s.step + 1
        var out: [GameEvent] = []
        for e in raw {
            if Self.isCelebration(e) {
                onPredictedCelebration?(e, step)
                continue
            }
            // These show from the state (`newPlays`), so one that came in with a snapshot does too.
            switch e {
            case .bigPlay, .dime: continue
            default: break
            }
            let key = Self.key(e)
            // A touch a big play put off is judged again when it comes, the same.
            let once = if case .judged(let id, _) = key { s.bigPlayStall(to: id) > 0 } else { false }
            if shown.contains(where: { (once || abs($0.step - step) <= 12) && $0.event == key }) { continue }
            shown.append((step, key))
            out.append(e)
        }
        if shown.count > 256 { shown.removeFirst(shown.count - 256) }
        return out
    }

    /// The big play on now and the newest dime, unless they've been shown: at once for the phone
    /// whose player made them, and with the snapshot that brings the real touch for another's. A
    /// correction that changes which play it is, or its bits, shows it again. (One taken back is gone
    /// from the state; no event says so.)
    func newPlays() -> [GameEvent] {
        var out: [GameEvent] = []
        if let p = predicted.bigPlay, shownPlay.map({ $0.kind != p.kind || $0.bits != p.bits }) ?? true {
            shownPlay = p
            out.append(.bigPlay(p))
        }
        // A correction can renumber the pass, and move it a little.
        let near = Tuning.stepsPerSecond / 2
        if let d = predicted.bigPlays.dime, predicted.step - d.step < near,
           shownDime.map({ $0.athlete != d.athlete || abs($0.step - d.step) >= near }) ?? true {
            shownDime = d
            out.append(.dime(d.athlete))
        }
        return out
    }

    /// Whether the host has confirmed big play `p` for good, so its banner can't be taken back. Ask
    /// while it's on.
    public func isConfirmed(_ p: BigPlay) -> Bool { confirmedStep >= p.startStep && hostBigPlay == p }

    /// An event as compared for repeats: a touch's quality can shift a little in a replay. (A
    /// judgment the host overrules does show again, with the host's grade.)
    static func key(_ e: GameEvent) -> GameEvent {
        if case .touched(let kind, let id, _) = e { return .touched(kind, id, quality: 0) }
        return e
    }

    /// What the prediction shows now.
    var picture: Picture {
        Picture(previous: predictedBefore, current: predicted,
                alpha: predicted.drawAlpha(from: predictedBefore, atStep: Double(predicted.step) + fraction))
    }

    /// The states the app draws.
    func draw() {
        func shown(_ s: GameState) -> GameState {
            var d = smoother.draw(s)
            d.score.points = points
            d.score.winner = winner
            return d
        }
        let p = picture
        previous = shown(p.previous)
        current = shown(p.current)
        alpha = p.alpha
    }

    /// The predicted state at real step `step`, if the ring still has it.
    public func state(at step: Int) -> GameState? {
        ring.last { $0.state.step == step }?.state
    }

    // MARK: - Receiving

    func receive(_ now: Double) {
        var newest: Snapshot?
        for (data, from) in inbox.take() where from == server {
            guard let m = try? Wire.decode(data) else { continue }
            switch m {
            case .snapshot(let s):
                // One whose state isn't a match's at the step it says is nothing to go by.
                if s.isSane, s.step > (newest?.step ?? snapshotStep ?? Int.min) { newest = s }
            case .timeHint(let ppm):
                if anchorTime != nil { reanchor(now) }
                rate = 1 + Double(ppm) / 1_000_000
            case .ack(let seq):
                reliable.removeAll { $0.seq <= seq }
            case .bye:
                hostLeft = true
            case .paused(let step):
                // One that comes after a later snapshot is old news: the host is back.
                if !ignoresHostPause, step >= (snapshotStep ?? .min) { pausedStep = max(pausedStep ?? step, step) }
            case .welcome, .hello, .inputs, .reliable:
                break
            }
        }
        // A snapshot after the pause's step means the host is back.
        if let p = pausedStep, let newest, newest.step > p { pausedStep = nil }
        setHostPaused(pausedStep != nil, now)
        if let newest { take(newest, now) }
    }

    func take(_ snap: Snapshot, _ now: Double) {
        let firstOne = snapshotStep == nil
        snapshotStep = snap.step
        var packetStep: Int?
        if let c = snap.confirmedThrough.first(where: { $0.human == human }) {
            confirmedSeq = max(confirmedSeq, c.input)
            reliableIncluded = max(reliableIncluded, c.reliable)
            reliable.removeAll { $0.seq <= c.reliable }
            if c.packetStep >= 0 { packetStep = c.packetStep }
        }
        own.removeAll { $0.seq <= confirmedSeq }
        for c in snap.confirmed.celebrations.sorted(by: { $0.seq < $1.seq }) where c.seq > lastCelebration {
            lastCelebration = c.seq
            confirmedEvents.append(c.event)
            pendingEvents.append(c.event)
        }
        confirmedStep = snap.confirmed.step
        hostBigPlay = snap.dynamic.bigPlays.newest
        points = snap.confirmed.points
        winner = snap.confirmed.winner

        var host = predicted
        host.apply(snap.dynamic)
        // What the host has yet to play: what it holds, then what it hasn't heard yet (own inputs
        // and huddle actions), as it will get them.
        let waitingNow = snap.pending + own.map(\.input) + reliable.filter { $0.seq > reliableIncluded }.map {
            NetInput(PlayerInput(human: human, tick: snap.step, action: $0.action))
        }
        if firstOne {
            ring = []
            waiting = waitingNow
            remember(host, waiting, before: Self.tickBefore(host))
            predicted = host
            predictedBefore = Self.tickBefore(host)
            anchorStep = Double(snap.step) + Self.initialLead
            anchorTime = now
            draw()
            return
        }
        let target = Int((clockStep(now) + 1e-9).rounded(.down))
        let to = max(snap.step, min(predicted.step, target))
        if to == predicted.step, let mine = ring.last(where: { $0.state.step == snap.step }),
           mine.state == host, Self.same(mine.waiting, waitingNow) {
            syncClock(snap, packetStep, now)
            return
        }
        corrections += 1
        // A window already open in `host` isn't announced: no step replayed from here opens it. Go by the state.
        let old = picture
        replay(from: Entry(state: host, waiting: waitingNow, before: Self.tickBefore(host)), to: to)
        if old.current.step == predicted.step { smoother.correct(from: old, to: picture, at: realTime) }
        syncClock(snap, packetStep, now)
    }

    /// The same inputs, whatever the order they came in.
    static func same(_ a: [NetInput], _ b: [NetInput]) -> Bool {
        a.count == b.count && a.allSatisfy { x in b.contains(x) } && b.allSatisfy { x in a.contains(x) }
    }

    /// The coarse clock: the time hints keep the lead right, but far off (at the start, or after
    /// a stall) the clock jumps so the host gets inputs about two steps early.
    func syncClock(_ snap: Snapshot, _ packetStep: Int?, _ now: Double) {
        guard let p = packetStep else { return }
        if let j = jumpedAt {
            guard p >= j, Double(p) <= clockStep(now) + 2 else { return }
            jumpedAt = nil
        }
        let early = Double(p - snap.step)
        guard early < 0 || early > 5 else { return }
        reanchor(now)
        anchorStep += ServerLoop.targetSlack + 0.5 - early
        jumpedAt = Int(anchorStep.rounded(.down))
        clockJumps += 1
    }

    // MARK: - Sending

    func send(_ m: Message) {
        guard let d = try? Wire.encode(m) else { return }
        transport.send(d, to: server)
    }

    func sendInputs() {
        let unconfirmed = own.prefix(Self.maxItemsPerPacket)
        send(.inputs(step: predicted.step, ack: snapshotStep ?? -1, first: unconfirmed.first?.seq ?? nextSeq,
                     items: unconfirmed.map(\.input)))
    }

    func sendReliable(now: Double) {
        for i in reliable.indices where now - reliable[i].sent >= Self.reliableResend {
            reliable[i].sent = now
            send(.reliable(seq: reliable[i].seq, reliable[i].action))
        }
    }

    // MARK: - Pausing

    /// Stops the clock; `advance` does nothing until `resume`.
    public func pause() {
        isPaused = true
    }

    /// Starts the clock again from `now` where it stopped; the host's time hints and the next
    /// snapshot bring it back to the host's time.
    public func resume(at now: Double) {
        isPaused = false
        if anchorTime != nil, frozenStep == nil {
            anchorStep = Double(predicted.step) + fraction
            anchorTime = now
        }
    }

    /// Tells the host this guest is leaving.
    public func leave() {
        send(.bye)
    }
}
