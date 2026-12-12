import CoreGraphics
import Foundation
import SpikeCore

/// Robot thumbs for `-demo assist` and the app tests: they play the local human's touches through
/// the real `ThumbSticks`, at screen points, timed a little off the perfect moment, so the whole
/// path from thumb to SpikeCore runs without a person. Left thumb aims; right thumb selects shots
/// and times touches (all serves, taps and holds, sets and dumps, every attack shot, and reads
/// held into the block).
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
    /// How often it picks a non-default shot (curve/float serve, tip/powerTip/downBall, dump).
    var craftShare: Float = 0.45
    private var rng: SeededRNG
    private var handled: Set<ContactID> = []
    private var tossHandled: Set<ContactID> = []
    private(set) var queue: [Step] = []
    /// What it has done, by kind, for the log.
    private(set) var counts: [String: Int] = [:]
    /// The touch keys, one for each thumb.
    private static let keys: [PadThumb: Int] = [.aim: -3, .action: -2]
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
        if let w = ownership.next {
            if sticks.pad.arcade {
                let toss = w.kind == .serve && !w.tossed
                let fresh = w.kind == .serve && w.tossed
                    ? tossHandled.insert(w.id).inserted : handled.insert(w.id).inserted
                if fresh {
                    let tap = toss ? time + 1.1 : max(time, w.actTime + error())
                    add(tap, .action, .down)
                    add(tap + 0.06, .action, .up)
                }
            } else {
                plan(w, s, time)
            }
        } else if !sticks.pad.arcade {
            planRead(s, time)
        }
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
            guard tossHandled.insert(w.id).inserted else { return }
            let releaseAt = max(act, time)
            add(releaseAt, .action, .up)
            if isDown(.aim) || hasUpcoming(.aim) { add(releaseAt + 0.04, .aim, .up) }
            return
        }
        guard handled.insert(w.id).inserted else { return }
        let craft = rng.chance(craftShare)
        switch w.kind {
        case .serve:
            let toss = max(time, w.openedTime) + 0.7
            add(toss, .action, .down)
            if craft, let sd = cardinal() { add(toss + 0.25, .action, .push(sd)) }
            if let ad = direction() {
                add(toss + 0.1, .aim, .down)
                add(toss + 0.22, .aim, .push(ad))
            }
        case .receive, .dig:
            // Mostly taps, sometimes held.
            let hold = rng.chance(0.3) ? 0.6 : 0
            let press = max(time, act - hold)
            add(press, .action, .down)
            add(max(act, press) + (hold > 0 ? 0 : 0.06), .action, .up)
        case .set:
            let dump = craft && AimPad.canDump(s, contact: w.id)
            if let ad = direction() {
                let aimAt = max(time, act - 0.45)
                add(aimAt, .aim, .down)
                add(aimAt + 0.08, .aim, .push(ad))
                add(max(act, aimAt) + 0.05, .aim, .up)
            }
            if dump {
                let press = max(time, act - 0.45)
                add(press, .action, .down)
                add(press + 0.1, .action, .push(.down))
                add(max(act, press + 0.01), .action, .up)
            } else {
                let press = max(time, act)
                add(press, .action, .down)
                add(press + 0.06, .action, .up)
            }
        case .attack:
            let press = max(time, act - 0.45)
            add(press, .action, .down)
            if craft, let sd = cardinal() { add(press + 0.1, .action, .push(sd)) }
            if let ad = direction() {
                add(press, .aim, .down)
                add(press + 0.08, .aim, .push(ad))
                add(max(act, press + 0.01) + 0.05, .aim, .up)
            }
            add(max(act, press + 0.01), .action, .up)
        case .block:
            let press = max(time, act)
            add(press, .action, .down)
            add(press + 0.06, .action, .up)
            if isDown(.aim) { add(press + 0.06, .aim, .up) }
        }
    }

    /// As they set, holds a left-thumb push toward one of their hitters.
    private func planRead(_ s: GameState, _ time: Double) {
        guard queue.isEmpty else { return }
        let theirs = s.phase == .rally && s.pending.map { $0.team != ownership.localSide && $0.kind != nil } == true
        if isDown(.aim) {
            if !theirs { add(time, .aim, .up) }
        } else if theirs, let c = s.pending, c.kind == .set, handled.insert(c.id).inserted, rng.chance(0.6) {
            let reads = AimPad.reads(s, against: c.team)
            let options = PadDirection.allCases.filter { reads[$0] != nil }
            guard !options.isEmpty else { return }
            let d = options[rng.int(in: 0..<options.count)]
            add(time + 0.1, .aim, .down)
            add(time + 0.2, .aim, .push(d))
        }
    }

    private func isDown(_ thumb: PadThumb) -> Bool { sticks.sticks[thumb]?.key == Self.keys[thumb] }
    private func hasUpcoming(_ thumb: PadThumb) -> Bool { queue.contains { $0.thumb == thumb && $0.phase == .down } }

    /// A push, or sometimes none.
    private func direction() -> PadDirection? {
        rng.chance(0.2) ? nil : PadDirection.allCases[rng.int(in: 0..<PadDirection.allCases.count)]
    }

    /// One of the 4 cardinal action directions.
    private func cardinal() -> PadDirection? {
        let all: [PadDirection] = [.up, .right, .down, .left]
        return all[rng.int(in: 0..<all.count)]
    }

    private func add(_ time: Double, _ thumb: PadThumb, _ phase: Phase) {
        let i = queue.firstIndex { $0.time > time } ?? queue.count
        queue.insert(Step(time: time, thumb: thumb, phase: phase), at: i)
    }

    private func touch(_ step: Step, at t: Double) {
        let right = (step.thumb == .action) != sticks.swapped()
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
                switch shot {
                case .power: "topspin serve"
                case .curveLeft: "curve left serve"
                case .curveRight: "curve right serve"
                case .float, .tip: "float serve"
                default: "\(shot) serve"
                }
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
