import CoreGraphics
import Foundation
import SpikeCore
import SwiftUI
import Testing
import UIKit
@testable import SpikeJam

let soloHuman = HumanID(raw: 1)

/// Landscape iPhones: an SE (667×375, no insets) and a 17 Pro (874×402, the Dynamic Island and
/// the home indicator in landscape).
let phoneLayouts: [HUDLayout] = [
    HUDLayout(size: CGSize(width: 667, height: 375)),
    HUDLayout(size: CGSize(width: 874, height: 402), insets: .init(top: 0, leading: 62, bottom: 21, trailing: 62)),
]

/// A match on screen, in a window of its own.
@MainActor
func onScreen(_ mode: MatchMode, _ act: (MatchHost) async throws -> Void) async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let host = MatchHost(mode: mode)
    window.rootViewController = UIHostingController(rootView: MatchView(host: host, exit: {}))
    window.makeKeyAndVisible()
    await until { host.loop?.isRunning == true }
    try await act(host)
    window.rootViewController = UIViewController()
    await until { host.loop?.isRunning != true }
}

/// Waits for `done`, ten seconds at most.
@MainActor
func until(_ done: () -> Bool) async {
    for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(50)) }
}

/// A match with one human on `local`, played by a `SimHuman` (following the ball, so every touch
/// on their side is theirs), watched by a `HumanOwnership`. Hands every state and its events to
/// `visit`.
@MainActor
func playSolo(local: TeamSide = .home, seed: UInt64, seconds: Double, skill: Float = 0.8,
              difficulty: Difficulty = .medium, tempo: Tempo = .faster,
              until done: () -> Bool = { false },
              _ visit: (GameState, [GameEvent], HumanOwnership) -> Void) {
    var settings = MatchSettings()
    settings.seed = seed
    settings.difficulty = difficulty
    settings.tempo = tempo
    var sim = SimHuman(id: soloHuman, team: local, skill: skill, seed: seed)
    var s = GameState(settings: settings, humans: [sim.slot])
    let ownership = HumanOwnership(human: soloHuman, side: local)
    for _ in 0..<Int(seconds * Double(Tuning.stepsPerSecond)) {
        let events = step(&s, inputs: sim.inputs(for: s))
        ownership.observe(events, in: s)
        visit(s, events, ownership)
        if s.phase == .matchOver || done() { break }
    }
}

/// The serve or attack a human aims: the court they aim at has to be in view.
enum AimWindow: Equatable {
    case serve
    case attack
}

extension HumanOwnership {
    /// The serve or attack the local human owns in `s`: the contact coming next is theirs.
    func aimWindow(in s: GameState) -> AimWindow? {
        guard let human, let p = s.pending, p.owner == human else { return nil }
        switch p.kind {
        case .serve?: return .serve
        case .attack?: return .attack
        default: return nil
        }
    }
}

/// Collects what the pad or the HUD sends.
@MainActor
final class Sink {
    var sent: [(action: InputAction, time: Double)] = []
    var actions: [InputAction] { sent.map(\.action) }

    func send(_ a: InputAction, _ t: Double) { sent.append((a, t)) }
}

/// A hand-built rally for the pad and HUD tests: a solo match with windows opened by hand.
@MainActor
final class WindowRig {
    var s: GameState
    let ownership = HumanOwnership(human: soloHuman, side: .home)
    let sink = Sink()
    let pad: ActionPad
    let view = ScreenProjector(shot: CameraDirector.wideSideline, size: CGSize(width: 874, height: 402))

    init(pick: Pick = .ball) {
        s = GameState(settings: MatchSettings(), humans: [HumanSlot(id: soloHuman, team: .home, pick: pick)])
        s.phase = .rally
        s.tick = 600
        s.step = 600
        pad = ActionPad(human: soloHuman, ownership: ownership) { [sink] a, t in sink.send(a, t) }
    }

    /// The touch time of real match time `t`.
    func clock(_ t: Double) -> Double { 1000 + t }

    func update() { pad.update(s, time: s.realTime, now: clock(s.realTime)) }

    /// The home athlete in `zone`.
    func home(_ zone: Zone) -> AthleteID {
        s.lineups[0].occupant(zone, isServing: s.isServing(.home))
    }

    /// Opens `kind`'s window for `athlete` as contact `id`, `inTicks` from now.
    @discardableResult
    func open(_ kind: TouchKind, _ id: UInt32, athlete: AthleteID, inTicks: Int = 40) -> OwnedWindow {
        let c = ContactID(raw: id)
        s.pending = PendingContact(kind: kind, team: athlete.team, athlete: athlete, tick: s.tick + inTicks, id: c, owner: soloHuman)
        ownership.observe([.window(c, kind, owner: soloHuman, contactStep: s.step + inTicks)], in: s)
        update()
        return ownership.window(c)!
    }

    /// The pending contact goes away (it was played, or the rally ended).
    func closeAll() {
        s.pending = nil
        ownership.observe([], in: s)
        update()
    }

    /// Steps the clock on by `ticks` with nothing happening.
    func wait(_ ticks: Int) {
        s.tick += ticks
        s.step += ticks
        ownership.observe([], in: s)
        update()
    }

    func contacts() -> [ContactID] {
        sink.actions.compactMap { PlayerInput(human: soloHuman, tick: 0, action: $0).contact }
    }
}

/// A moment of a real match with one human following the ball: right after a window of theirs
/// opened, or the first step that passes.
@MainActor
struct Moment {
    var s: GameState
    /// The window that opened on this step, if the moment is one.
    var window: GameEvent?
    var side: TeamSide

    private static var found: [String: Moment] = [:]

    /// The first time a window of `kind` opens (and the state passes) over a few matches.
    static func opening(_ kind: TouchKind, side: TeamSide = .home, _ label: String = "", difficulty: Difficulty = .medium,
                        tempo: Tempo = .faster, where passes: (GameState) -> Bool = { _ in true }) -> Moment {
        find("\(kind) \(side) \(label) \(difficulty) \(tempo)", side, difficulty, tempo) { s, window in
            if case .window(_, kind, _, _)? = window { passes(s) } else { false }
        }
    }

    /// The first time the other side's `kind` touch is coming, with time to play with.
    static func theirs(_ kind: TouchKind, side: TeamSide = .home) -> Moment {
        find("theirs \(kind) \(side)", side) { s, window in
            guard window == nil, let c = s.pending else { return false }
            return c.kind == kind && c.team == side.other && c.tick > s.tick + 40
        }
    }

    private static func find(_ key: String, _ side: TeamSide, _ difficulty: Difficulty = .medium, _ tempo: Tempo = .faster,
                             _ passes: (GameState, GameEvent?) -> Bool) -> Moment {
        if let m = found[key] { return m }
        var out: Moment?
        for seed in UInt64(1)...12 where out == nil {
            playSolo(local: side, seed: seed, seconds: 400, difficulty: difficulty, tempo: tempo, until: { out != nil }) { s, events, _ in
                let window = events.first { if case .window(_, _, soloHuman, _) = $0 { true } else { false } }
                if passes(s, window) { out = Moment(s: s, window: window, side: side) }
            }
        }
        found[key] = out
        return out!
    }
}

/// A real match from a `Moment` on, played through a pad by a test: its actions go into the real
/// client loop, stamped, and SpikeCore judges them.
@MainActor
final class PlayRig {
    let side: TeamSide
    let ownership: HumanOwnership
    let sink = Sink()
    let client: LocalClientLoop
    let pad: ActionPad
    private(set) var now = 1000.0
    private let start: Double
    private(set) var judged: [ContactID: Grade] = [:]
    private(set) var events: [GameEvent] = []

    init(_ m: Moment) {
        side = m.side
        start = m.s.realTime
        ownership = HumanOwnership(human: soloHuman, side: m.side)
        client = LocalClientLoop(state: m.s)
        _ = client.advance(to: now)
        pad = ActionPad(human: soloHuman, ownership: ownership) { [sink, client] a, t in
            sink.send(a, t)
            client.send(PlayerInput(human: soloHuman, tick: 0, action: a), at: t)
        }
        ownership.observe([m.window].compactMap { $0 }, in: m.s)
        pad.update(m.s, time: m.s.realTime, now: now)
    }

    var s: GameState { client.current }
    /// The window to play.
    var w: OwnedWindow { ownership.next! }

    /// The touch time `off` seconds from real match time `match`.
    func clock(_ match: Double, _ off: Double = 0) -> Double { 1000 + match - start + off }

    /// Runs the match on to touch time `t`, a 120 Hz frame at a time.
    func go(to t: Double) {
        while now < t {
            now = min(now + 1.0 / 120, t)
            let new = client.advance(to: now)
            ownership.observe(new, in: s)
            pad.update(s, time: client.realTime, now: now)
            events += new
            for case .judged(let id, let g) in new { judged[id] = g }
        }
    }

    func go(for seconds: Double) { go(to: now + seconds) }

    /// Runs on to real match time `t`.
    func go(until t: Double) { go(to: clock(t)) }

    /// Runs on until it passes, at most `seconds`.
    @discardableResult
    func go(upTo seconds: Double = 8, until passes: () -> Bool) -> Bool {
        let end = now + seconds
        while !passes(), now < end { go(for: 1.0 / 120) }
        return passes()
    }

    func down(_ t: PadThumb, at time: Double) {
        go(to: time)
        pad.down(t, at: time)
    }

    func push(_ t: PadThumb, _ d: PadDirection?, at time: Double) {
        go(to: time)
        pad.push(t, d, at: time)
    }

    func up(_ t: PadThumb, at time: Double) {
        go(to: time)
        pad.up(t, at: time)
    }

    /// Press, push and let go, ending at `time`.
    func play(_ t: PadThumb, _ d: PadDirection?, at time: Double, hold: Double = 0.4) {
        down(t, at: max(now, time - hold))
        if let d { push(t, d, at: max(now, time - hold) + 0.05) }
        up(t, at: time)
    }

    /// The contacts acted on.
    var contacts: [ContactID] { sink.actions.compactMap { PlayerInput(human: soloHuman, tick: 0, action: $0).contact } }

    /// What was sent but the reads.
    var acts: [InputAction] { sink.actions.filter { if case .read = $0 { false } else { true } } }
    var reads: [InputAction] { sink.actions.filter { if case .read = $0 { true } else { false } } }
}
