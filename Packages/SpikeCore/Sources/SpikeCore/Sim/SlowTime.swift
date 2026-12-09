/// How play time runs against real time (thumb controls spec §3). The match
/// always runs at 60 real steps a second (`GameState.step`); the rules read
/// play ticks (`GameState.tick`), and a play tick is taken only once its real
/// step has come. Outside its spans that's one tick a step; a span takes its
/// ticks over `extra` more real steps than that, easing in and out of it.
///
/// It's part of the shared state and all integers, so it predicts, rewinds and
/// replays with the rest. Only `playTime` and `rate`, for drawing, aren't.
public struct SlowTime: Codable, Equatable, Sendable {
    /// How a span spreads its extra over its ticks.
    public enum Shape: UInt8, Codable, Sendable {
        /// Out of full speed and back into it, slowest half way.
        case ease
        /// The same rate throughout.
        case hold
        /// Out of full speed, slowest at the end.
        case into
        /// Slowest at the start, back into full speed.
        case outOf
    }

    public struct Span: Codable, Equatable, Sendable {
        /// It runs from the taking of play tick `from` to that of `to`…
        public var from: Int
        public var to: Int
        /// …and that takes this many more real steps than it has ticks.
        public var extra: Int
        /// `to`, or where a later span or the rally's end cut it short.
        public var end: Int
        public var shape = Shape.ease

        /// The real steps it has added by play tick `t` (`from...`).
        func added(by t: Int) -> Int {
            let n = to - from, i = min(t, end) - from
            guard i > 0 else { return 0 }
            guard i < n else { return extra }
            let k = i * SlowTime.segments / n, r = i * SlowTime.segments % n
            let share = SlowTime.eased(k, shape) * n + (SlowTime.eased(k + 1, shape) - SlowTime.eased(k, shape)) * r
            // Rounded up: a tick is never taken before its time (`playTime`).
            let whole = n * SlowTime.eased(SlowTime.segments, shape)
            return (extra * share + whole - 1) / whole
        }

        /// The real steps it takes in all.
        var steps: Int { end - from + added(by: end) }
    }

    /// In play order; they never overlap. Long-past ones are forgotten.
    public private(set) var spans: [Span] = []
    /// Real steps the forgotten spans added.
    public private(set) var past = 0

    public init() {}

    // MARK: Slowing down

    /// Play ticks `fromTick` to `toTick` take `extraSteps` more real steps than
    /// they would. It replaces what's left of any span it overlaps, so a flight
    /// never gets more than one extra. `fromTick` is the tick just taken, or
    /// one to come.
    public mutating func slow(fromTick: Int, toTick: Int, extraSteps: Int, shape: Shape = .ease) {
        guard fromTick >= 0, toTick > fromTick, toTick - fromTick <= Self.longest, (1...Self.longest).contains(extraSteps)
        else { return }
        var kept = spans.compactMap { s -> Span? in
            if s.end <= fromTick || s.from >= toTick { return s }
            return s.from < fromTick ? Self.cut(s, at: fromTick) : nil
        }
        let i = kept.firstIndex { $0.from > fromTick } ?? kept.count
        kept.insert(Span(from: fromTick, to: toTick, extra: extraSteps, end: toTick, shape: shape), at: i)
        spans = kept
    }

    /// Folds the spans long over by play tick `now` (the one just taken) into
    /// `past`.
    mutating func forget(now: Int) {
        while let old = spans.first, old.end < now - Self.memory {
            past += old.added(by: old.end)
            spans.removeFirst()
        }
    }

    /// Full speed from play tick `t` (the one just taken) on.
    public mutating func stop(atTick t: Int) {
        guard let last = spans.last, last.end > t else { return }
        spans = spans.compactMap { $0.from >= t ? nil : $0.end > t ? Self.cut($0, at: t) : $0 }
    }

    /// Resets active slow-time spans while keeping the `step ↔ tick` mapping exact so
    /// `realStep(ofTick: tick) == step` and `playTime(atStep: step) == tick * dt` hold cleanly
    /// across practice drill rep resets.
    public mutating func sync(tick: Int, step: Int) {
        spans = []
        past = max(step - tick, 0)
    }

    private static func cut(_ s: Span, at t: Int) -> Span {
        var s = s
        s.end = t
        return s
    }

    /// Play ticks a span is remembered for after its end.
    static let memory = 60
    /// The most ticks a span covers, and the most real steps it adds.
    static let longest = 3600
    /// The last play tick, or real step, taken from a peer or a file.
    static let lastTick = 1_000_000_000

    // MARK: From a peer or a file

    /// Refuses what no match makes, so none of the arithmetic here can overflow.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spans = try c.decode([Span].self, forKey: .spans)
        past = try c.decode(Int.self, forKey: .past)
        let ticks = 0...Self.lastTick
        var sane = spans.count <= 16 && ticks.contains(past)
        var last = 0
        for s in spans where sane {
            sane = ticks.contains(s.from) && ticks.contains(s.to) && s.from >= last && s.from < s.end && s.end <= s.to
                && s.to - s.from <= Self.longest && (1...Self.longest).contains(s.extra)
            last = s.end
        }
        guard sane else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a match's slow time"))
        }
    }

    // MARK: Real steps and play ticks

    /// The real step play tick `t` is (or was) taken on.
    public func realStep(ofTick t: Int) -> Int {
        var step = t + past
        for s in spans where t > s.from { step += s.added(by: t) }
        return step
    }

    /// The newest play tick taken by real step `step`.
    public func tick(atStep step: Int) -> Int {
        // Between full speed and every extra having gone by.
        var hi = max(step, 0) - past
        var lo = hi - spans.reduce(0) { $0 + $1.added(by: $1.end) }
        while lo < hi {
            let mid = hi - (hi - lo) / 2
            if realStep(ofTick: mid) <= max(step, 0) { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// The first play tick taken on or after real step `step`.
    public func firstTick(atOrAfterStep step: Int) -> Int {
        let t = tick(atStep: step)
        return realStep(ofTick: t) >= step ? t : t + 1
    }

    // MARK: Drawing

    /// The play time, in seconds, at real time `step` (in steps), for drawing: it runs on smoothly
    /// between ticks. At a whole step it's at or after the newest tick taken and before the next.
    /// (In a span a tick's own time falls between two steps and it's taken on the second, so just
    /// before that it's a little past the tick to come.) See `GameState.drawAlpha`.
    public func playTime(atStep step: Double) -> Double {
        var gone = Double(past)
        for s in spans {
            let start = Double(s.from) + gone
            guard step > start else { break }
            if step < start + Double(s.steps) {
                return (Double(s.from) + min(locate(s, step - start).ticks, Double(s.end - s.from))) * Tuning.dt
            }
            gone += Double(s.added(by: s.end))
        }
        return (step - gone) * Tuning.dt
    }

    /// How fast play time runs at real time `step` (in steps): 1 is full speed.
    public func rate(atStep step: Double) -> Double {
        var gone = Double(past)
        for s in spans {
            let start = Double(s.from) + gone
            guard step >= start else { break }
            if step < start + Double(s.steps) { return locate(s, step - start).rate }
            gone += Double(s.added(by: s.end))
        }
        return 1
    }

    /// Where span `s` is `x` real steps in: ticks in, and the rate.
    private func locate(_ s: Span, _ x: Double) -> (ticks: Double, rate: Double) {
        let n = Double(s.to - s.from), extra = Double(s.extra)
        let whole = Double(Self.eased(Self.segments, s.shape)), width = n / Double(Self.segments)
        for k in 0..<Self.segments {
            let a = Double(k) * width + extra * Double(Self.eased(k, s.shape)) / whole
            let b = Double(k + 1) * width + extra * Double(Self.eased(k + 1, s.shape)) / whole
            if x < b || k == Self.segments - 1 {
                return ((Double(k) + (x - a) / (b - a)) * width, width / (b - a))
            }
        }
        return (n, 1)
    }

    // MARK: The ease

    /// The share of a span's extra added by `k` of `segments` equal parts of its
    /// ticks, out of `eased(segments)`. An ease is a cubic: gently from full
    /// speed, to the slowest at three times as many extra steps a tick as it
    /// averages.
    static func eased(_ k: Int, _ shape: Shape) -> Int {
        let back = segments - k, cube = segments * segments * segments
        return switch shape {
        case .ease: k <= segments / 2 ? k * k * k : cube / 4 - back * back * back
        case .hold: k
        case .into: k * k * k
        case .outOf: cube - back * back * back
        }
    }

    static let segments = 64
}

// MARK: - Decision time

/// Time to decide: a human's touch slows the match as the ball comes to them,
/// by the level (spec §3). Serves don't: the server chooses when to toss.
extension SlowTime {
    /// Where the slow part of a flight ends, for a touch whose window opens at
    /// play tick `now` and whose contact is at `contact`: the last 0.3 s
    /// (`fullSpeedTail`) before it, or before the jump of a block, are at full
    /// speed. In a flight too short for that it's the last half, with no less
    /// slow than it takes to ease in and out.
    static func slowEnd(_ kind: TouchKind, contact: Int, now: Int) -> Int {
        let left = contact - now
        let toAct = kind == .block ? left - Tuning.blockJumpTicks / 2 : left
        let tail = ticks(Tuning.fullSpeedTail)
        let half = max(left / 2, 1)
        if toAct >= 2 * tail { return now + toAct - tail }
        return now + max(toAct / 2, min(half, Tuning.slowEaseTicks))
    }

    /// Where a big play at the start of the flight, and the camera's return,
    /// must be over: a play leaves as much at full speed as `slowEnd` does, and
    /// before a block's jump however quick the set.
    static func playEnd(_ kind: TouchKind, contact: Int, now: Int) -> Int {
        guard kind == .block else { return slowEnd(kind, contact: contact, now: now) }
        let toAct = contact - now - Tuning.blockJumpTicks / 2, tail = ticks(Tuning.fullSpeedTail)
        return now + (toAct >= 2 * tail ? toAct - tail : max(toAct, 0) / 2)
    }

    /// Adds `level`'s time to decide, between play ticks `from` and `to`.
    mutating func decide(from: Int, to: Int, _ level: Difficulty) {
        slow(fromTick: from, toTick: to, extraSteps: nearestTicks(level.decisionSeconds))
    }
}

extension GameState {
    /// How far from `previous`, the state before this one's newest play tick, to draw at real time
    /// `step` (in steps, this state's up to the next): a play tick behind the clock, in play time.
    /// At full speed that's the fraction of the step gone by. In slow time it's smooth whatever
    /// steps the ticks fall on, so it's at times a little over 1 (always under 2): draw on past this
    /// state, the ball along its flight and the players as they were going.
    public func drawAlpha(from previous: GameState, atStep step: Double) -> Double {
        guard tick > previous.tick else { return 0 }
        let t = slow.playTime(atStep: step) - Tuning.dt
        return min(max((t - previous.time) / (time - previous.time), 0), 2)
    }

    /// The real step of contact `c`, which its timing is judged against.
    public func contactStep(_ c: PendingContact) -> Int { slow.realStep(ofTick: c.tick) }

    /// The real step contact `id` is judged against, while it's open: the touch's own, or for a
    /// block the attack's. A dig still held behind the block is where its window will put it: the
    /// time the window adds is counted before it opens.
    public func contactStep(of id: ContactID) -> Int? {
        if let c = pending, c.id == id { return contactStep(c) }
        if let c = notes.afterBlock, c.id == id {
            guard let kind = c.kind, c.owner != nil, let opens = pending?.tick else { return contactStep(c) }
            var then = slow
            then.decide(from: opens, to: SlowTime.slowEnd(kind, contact: c.tick, now: opens), settings.difficulty)
            return then.realStep(ofTick: c.tick)
        }
        if let w = notes.block, w.id == id { return slow.realStep(ofTick: w.attackTick) }
        return nil
    }
}
