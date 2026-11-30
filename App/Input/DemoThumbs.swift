import CoreGraphics
import Foundation
import SpikeCore

/// Robot thumbs for `-demo assist` and the app tests: they play the local human's touches through
/// the real `ThumbSticks`, at screen points, timed a little off the perfect moment, so the whole
/// path from thumb to SpikeCore runs without a person. They use everything: both serves, taps and
/// holds, sets and dumps, every swing, and reads held into the block.
@MainActor
final class DemoThumbs {
    enum Phase: Equatable { case down, push(PadDirection), up }

    struct Step: Equatable {
        var time: Double
        var thumb: PadThumb
        var phase: Phase
    }

    let sticks: ThumbSticks
    let ownership: HumanOwnership
    /// The timing error's spread, in seconds.
    var spread: Double
    /// How often it serves, swings or dumps with the soft thumb, when it may.
    var softShare: Float = 0.35
    private var rng: SeededRNG
    private var handled: Set<ContactID> = []
    private var tossHandled: Set<ContactID> = []
    private(set) var queue: [Step] = []
    /// What it has done, by kind, for the log.
    private(set) var counts: [String: Int] = [:]
    /// The touch keys, one for each thumb.
    private static let keys: [PadThumb: Int] = [.power: -2, .soft: -3]
    /// How far a thumb pushes, in points.
    private static let reach: CGFloat = 40

    init(sticks: ThumbSticks, ownership: HumanOwnership, spread: Double = 0.04, seed: UInt64 = 7) {
        self.sticks = sticks
        self.ownership = ownership
        self.spread = spread
        rng = SeededRNG(seed: seed)
    }

    /// Once a frame, with the live state, the match's real time and the touch clock's now.
    func frame(_ s: GameState, time: Double, clock: Double) {
        if let w = ownership.next { plan(w, s, time) } else { planRead(s, time) }
        while let step = queue.first, step.time <= time {
            queue.removeFirst()
            touch(step, at: clock - (time - step.time))
        }
    }

    /// Counts an action the thumbs sent.
    func sent(_ a: InputAction) {
        guard let name = name(a) else { return }
        counts[name, default: 0] += 1
    }

    private func plan(_ w: OwnedWindow, _ s: GameState, _ time: Double) {
        let act = w.actTime + error()
        if w.kind == .serve, w.tossed {
            guard tossHandled.insert(w.id).inserted, let thumb = down ?? upcoming else { return }
            add(max(act, time), thumb, .up)
            return
        }
        guard handled.insert(w.id).inserted else { return }
        let soft = rng.chance(softShare)
        switch w.kind {
        case .serve:
            let toss = max(time, w.openedTime) + 0.7
            let thumb: PadThumb = soft ? .soft : .power
            add(toss, thumb, .down)
            if let d = direction() { add(toss + 0.25, thumb, .push(d)) }
        case .receive, .dig:
            // Mostly taps, sometimes held.
            let hold = rng.chance(0.3) ? 0.6 : 0
            let press = max(time, act - hold)
            add(press, soft ? .soft : .power, .down)
            add(max(act, press) + (hold > 0 ? 0 : 0.06), soft ? .soft : .power, .up)
        case .set, .attack:
            let thumb: PadThumb = soft ? .soft : .power
            let press = max(time, act - 0.45)
            add(press, thumb, .down)
            if let d = direction() { add(press + 0.1, thumb, .push(d)) }
            add(max(act, press + 0.01), thumb, .up)
        case .block:
            // The read's thumb, if it's still down.
            let thumb = down ?? .power
            let press = max(time, act - 0.2)
            if down == nil { add(press, thumb, .down) }
            add(max(act, press + 0.01), thumb, .up)
        }
    }

    /// As they set, holds a push toward one of their hitters, which the block's jump lets go of. A
    /// thumb left down with nothing of theirs coming lets go.
    private func planRead(_ s: GameState, _ time: Double) {
        guard queue.isEmpty else { return }
        let theirs = s.phase == .rally && s.pending.map { $0.team != ownership.localSide && $0.kind != nil } == true
        if let thumb = down {
            if !theirs { add(time, thumb, .up) }
        } else if theirs, let c = s.pending, c.kind == .set, handled.insert(c.id).inserted, rng.chance(0.6) {
            let reads = AimPad.reads(s, against: c.team)
            let options = PadDirection.allCases.filter { reads[$0] != nil }
            guard !options.isEmpty else { return }
            let d = options[rng.int(in: 0..<options.count)]
            add(time + 0.1, .power, .down)
            add(time + 0.2, .power, .push(d))
        }
    }

    /// The thumb on the glass, if any.
    private var down: PadThumb? { Self.keys.first { sticks.sticks[$0.key]?.key == $0.value }?.key }

    /// The thumb about to go down.
    private var upcoming: PadThumb? { queue.last { $0.phase == .down }?.thumb }

    /// A push, or sometimes none.
    private func direction() -> PadDirection? {
        rng.chance(0.2) ? nil : PadDirection.allCases[rng.int(in: 0..<PadDirection.allCases.count)]
    }

    private func add(_ time: Double, _ thumb: PadThumb, _ phase: Phase) {
        let i = queue.firstIndex { $0.time > time } ?? queue.count
        queue.insert(Step(time: time, thumb: thumb, phase: phase), at: i)
    }

    private func touch(_ step: Step, at t: Double) {
        let right = (step.thumb == .power) != sticks.swapped()
        let home = CGPoint(x: sticks.size.width * (right ? 0.85 : 0.15), y: sticks.size.height * 0.75)
        let key = Self.keys[step.thumb]!
        switch step.phase {
        case .down:
            sticks.began(home, t: t, touch: key)
        case .push(let d):
            let a = Double(d.rawValue) * .pi / 4
            sticks.moved(CGPoint(x: home.x + Self.reach * CGFloat(sin(a)), y: home.y - Self.reach * CGFloat(cos(a))), t: t, touch: key)
        case .up:
            sticks.ended(home, t: t, touch: key)
        }
    }

    /// A normal-ish timing error.
    private func error() -> Double {
        let z = (rng.unit() + rng.unit() + rng.unit() - 1.5) * 2
        return Double(z) * spread
    }

    private func name(_ a: InputAction) -> String? {
        switch a {
        case .press: "toss"
        case .release(let c, _, let shot):
            if ownership.window(c)?.kind == .serve {
                shot == .power ? "jump serve" : "float serve"
            } else {
                shot == .power ? "kill" : "\(shot)"
            }
        case .tap(let c): ownership.window(c).map { $0.kind == .receive ? "pass" : "\($0.kind)" }
        case .setTo: "set"
        case .dump: "dump"
        case .block: "block"
        case .read: "read"
        default: nil
        }
    }
}
