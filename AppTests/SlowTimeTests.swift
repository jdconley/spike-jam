import CoreGraphics
import Foundation
import RealityKit
import simd
import SpikeCore
import SpikeNet
import Testing
@testable import SpikeJam

private let dt = Tuning.dt

/// A solo match at a level through the real client loop, a `SimHuman` playing it through `send`, drawn
/// as the match view draws it: frames every `frame` seconds, the presentation's frame and the play
/// time and ball it shows. Hands every frame to `visit`; stops when that's true.
@MainActor
private func drawn(_ level: Difficulty, _ tempo: Tempo = .faster, seed: UInt64, frame: Double, seconds: Double,
                   start: Double = 1000, visit: (Drawn) -> Bool) {
    var settings = MatchSettings()
    settings.seed = seed
    settings.difficulty = level
    settings.tempo = tempo
    var sim = SimHuman(id: soloHuman, team: .home, skill: 0.9, seed: seed)
    let loop = LocalClientLoop(state: GameState(settings: settings, humans: [sim.slot])) { s, _ in
        step(&s, inputs: sim.inputs(for: s))
    }
    let presentation = Presentation()
    let ownership = HumanOwnership(human: soloHuman, side: .home)
    var now = start
    while now < start + seconds {
        let events = loop.advance(to: now)
        ownership.observe(events, in: loop.current)
        let f = presentation.frame(prev: loop.previous, cur: loop.current, alpha: loop.alpha, realTime: loop.realTime, events: events)
        let t = SceneMapping.renderTime(prev: f.prev, cur: f.cur, alpha: f.alpha)
        if visit(Drawn(loop: loop, presentation: presentation, frame: f, ownership: ownership, events: events, now: now, time: t,
                       ball: SceneMapping.ballPosition(f.cur.ball, at: t))) { return }
        now += frame
    }
}

private final class Box {
    var value: SimHuman
    init(_ v: SimHuman) { value = v }
}

@MainActor
private struct Drawn {
    var loop: LocalClientLoop
    var presentation: Presentation
    var frame: Presentation.Frame
    var ownership: HumanOwnership
    var events: [GameEvent]
    var now: Double
    /// The play time drawn.
    var time: Double
    var ball: SIMD3<Float>?

    var s: GameState { loop.current }
    var rate: Double { s.slow.rate(atStep: loop.realTime / dt) }
}

@MainActor
@Suite struct SlowTimeTests {
    // MARK: The loop

    /// `previous` is the state a play tick back, `alpha` is in play time and not clamped, and inputs
    /// are stamped in real steps, through a match with slow time.
    @Test func theLoopDrawsBetweenPlayTicks() {
        var slow = 0, over = 0
        drawn(.easy, .stupidFast, seed: 5, frame: 1.0 / 120, seconds: 120) { d in
            let s = d.s, loop = d.loop
            guard s.tick > 0 else { return false }
            #expect(loop.previous.tick == s.tick - 1)
            #expect(abs(loop.realTime - (Double(s.step) * dt + loop.accumulator)) < 1e-9)
            #expect(loop.alpha == s.drawAlpha(from: loop.previous, atStep: Double(s.step) + loop.accumulator / dt))
            #expect(loop.stamp(at: d.now) == InputStamp(tick: s.step, offset: loop.stamp(at: d.now).offset))
            if d.rate < 0.99 { slow += 1 }
            if loop.alpha > 1 {
                over += 1
                // Drawn past the newest tick, not stopped at it.
                if d.presentation.lag == 0 { #expect(d.time > s.time) }
            }
            return false
        }
        #expect(slow > 300 && over > 20)
    }

    /// The solo loop and the networked one draw the same match the same way.
    @Test func theLoopsAgree() {
        var settings = MatchSettings()
        settings.seed = 11
        settings.difficulty = .easy
        let net = SimNetwork(seed: 1)
        let host = net.endpoint(), mine = net.endpoint()
        let server = ServerLoop(settings: settings, transport: host)
        let human = server.admit(mine.id, team: .home)
        // Nobody acts, so every touch is a miss and the two play on alike.
        let local = LocalClientLoop(state: server.state)
        let guest = PredictingClientLoop(transport: mine, server: host.id, human: human, settings: server.state.settings,
                                         startStep: server.state.step)
        _ = local.advance(to: 0)
        var now = 0.0, compared = 0, slow = 0
        while now < 90 {
            now += 1.0 / 120
            net.advance(to: now)
            server.tick(now: now)
            net.advance(to: now)
            _ = guest.advance(to: now)
            guard guest.snapshotStep != nil, guest.realTime > local.realTime else { continue }
            while local.realTime < guest.realTime - 1e-9 {
                let want = min(guest.realTime, local.realTime + 4 * dt)
                _ = local.advance(to: want)
            }
            #expect(local.current.step == guest.predicted.step)
            #expect(local.current.motion == guest.current.motion && local.current.ball == guest.current.ball)
            #expect(local.previous.tick == guest.previous.tick && abs(local.alpha - guest.alpha) < 1e-6)
            compared += 1
            if local.current.slow.rate(atStep: local.realTime / dt) < 0.99 { slow += 1 }
        }
        #expect(compared > 5000 && slow > 100)
    }

    /// Paused in slow time, the match comes back where it was: no jump, the same rate, and touches
    /// judged as before.
    @Test func pausedInSlowTime() {
        let m = Moment.opening(.set, "ring", difficulty: .easy) { $0.step > $0.tick + 120 }
        let client = LocalClientLoop(state: m.s)
        var now = 50.0
        let loop = GameLoop(client: client, clock: { now })
        loop.frame()
        for _ in 0..<40 {
            now += 1.0 / 120
            loop.frame()
        }
        func rate() -> Double { client.current.slow.rate(atStep: client.realTime / dt) }
        let real = client.realTime, r = rate()
        let play = SceneMapping.renderTime(prev: client.previous, cur: client.current, alpha: client.alpha)
        #expect(r < 0.95)
        loop.pause()
        now += 30
        loop.frame()
        loop.resume()
        loop.frame()
        #expect(abs(client.realTime - real) < 1e-9 && rate() == r)
        #expect(abs(SceneMapping.renderTime(prev: client.previous, cur: client.current, alpha: client.alpha) - play) < 1e-9)
        let stamp = client.stamp(at: now + 0.001)
        #expect(abs(Double(stamp.tick) * dt + stamp.offset - real - 0.001) < 1e-6)
        now += 1.0 / 120
        loop.frame()
        let next = SceneMapping.renderTime(prev: client.previous, cur: client.current, alpha: client.alpha)
        #expect(next > play && next - play < 1.0 / 120)
    }

    // MARK: Drawing

    /// Between any two display frames the ball's drawn step is within 1.5x its neighbours', through
    /// slow-in and slow-out. Near freezes are left out: they are that by design (the quickest sets at
    /// Easy, a dig just past the block).
    @Test(arguments: [(60.0, Difficulty.easy), (120, .easy), (60, .medium), (120, .medium), (60, .hard), (120, .hard)])
    func theBallMovesSmoothly(hz: Double, level: Difficulty) {
        var steps = 0, slowSteps = 0, worst = 1.0
        for (seed, start) in [(UInt64(3), 1000.0), (4, 1000 + 0.3 * dt), (5, 1000 + 0.77 * dt)] {
            var last: (flight: Flight, ball: SIMD3<Float>, time: Double, real: Double)?
            var lastStep: (flight: Flight, length: Double, play: Double)?
            drawn(level, seed: seed, frame: 1 / hz, seconds: 120, start: start) { d in
                guard let f = d.frame.cur.ball, let ball = d.ball, d.time > f.startTime, d.time < f.endTime,
                      ball.y > SceneMapping.ballRadius + 0.01, d.presentation.lag == 0 else {
                    last = nil
                    lastStep = nil
                    return false
                }
                defer { last = (f, ball, d.time, d.loop.realTime) }
                guard let was = last, was.flight == f else {
                    lastStep = nil
                    return false
                }
                let play = d.time - was.time
                #expect(play > 0)
                let length = Double(simd_distance(ball, was.ball))
                defer { lastStep = (f, length, play) }
                guard let before = lastStep, before.flight == f, !Self.isNearFreeze(d.s) else { return false }
                steps += 1
                if d.rate < 0.95 { slowSteps += 1 }
                worst = max(worst, play / before.play, before.play / play)
                // Near the top of a lob gravity alone changes the ball's step more than this.
                if Vec2(x: f.v0.x, z: f.v0.z).length > 3 { worst = max(worst, length / before.length, before.length / length) }
                return false
            }
        }
        print("ball at \(hz) Hz \(level): \(steps) steps, \(slowSteps) slow, worst \(worst)")
        #expect(worst <= 1.5, "\(hz) Hz \(level): \(worst)")
        #expect(steps > 3000)
        #expect(level == .hard ? slowSteps == 0 : slowSteps > 300)
    }

    /// A span that adds its extra over too few play ticks to ease: the quickest sets, their
    /// block, and digs just past the block.
    private static func isNearFreeze(_ s: GameState) -> Bool {
        s.slow.spans.contains { $0.from <= s.tick + 1 && s.tick <= $0.end + 1 && $0.to - $0.from < 12 }
    }

    /// Everyone on court keeps going through a frame drawn past the newest tick: the drawn players
    /// move on with the ball, and the scene takes what the states and alpha say.
    @Test func playersAreDrawnBetweenTicks() throws {
        var checked = 0
        let view = ARView(frame: CGRect(x: 0, y: 0, width: 400, height: 200), cameraMode: .nonAR, automaticallyConfigureSession: false)
        let scene = CourtScene(arView: view)
        drawn(.easy, .stupidFast, seed: 5, frame: 1.0 / 120, seconds: 60) { d in
            let f = d.frame
            guard f.alpha > 1.02, d.presentation.lag == 0, let (id, m) = f.cur.motion.max(by: { $0.value.vel.length < $1.value.vel.length }),
                  let before = f.prev.motion[id], (m.pos - before.pos).length > 0.01 else { return false }
            scene.update(prev: f.prev, cur: f.cur, alpha: f.alpha, realTime: f.realTime)
            let want = before.pos + (m.pos - before.pos) * Float(f.alpha)
            let rig = scene.rigs[id]!.entity.position
            #expect(abs(rig.x - want.x) < 1e-3 && abs(rig.z - want.z) < 1e-3)
            #expect(rig.y >= 0)
            let s = SceneMapping.interpolated(prev: f.prev, cur: f.cur, alpha: f.alpha)
            #expect((s.motion[id]!.pos - want).length < 1e-3)
            checked += 1
            return checked > 20
        }
        #expect(checked > 5)
    }

    /// A pose's progress runs on between ticks, with the picture.
    @Test func posesRunBetweenTicks() {
        let jump = Jump(startTick: 100, durationTicks: 30, height: 0.9)
        func phase(_ drawn: Double) -> Float {
            SceneMapping.pose(gait: .approach, velocity: .zero, jump: jump, tick: 110,
                              contact: SceneMapping.Contact(kind: TouchKind.attack.rawValue, secondsToGo: 0.1),
                              inRally: true, nearNet: true, drawnTick: drawn).phase
        }
        #expect(abs(phase(110) - 1.0 / 3) < 1e-5)
        #expect(abs(phase(110.5) - 10.5 / 30) < 1e-5)
        #expect(abs(phase(109.2) - 9.2 / 30) < 1e-5)
        #expect(phase(99) == 0)
        let rig = WindowRig()
        let id = rig.home(.z1)
        rig.open(.receive, 3, athlete: id, inTicks: 12)
        let c = SceneMapping.contact(for: id, in: rig.s, drawnTick: Double(rig.s.tick) - 0.5)
        #expect(abs((c?.secondsToGo ?? 0) - 12.5 * dt) < 1e-9)
    }

    /// A toss goes up in real time, which by the second rally isn't play time: it reaches the contact
    /// point as the ring closes.
    @Test func theTossRunsInRealTime() throws {
        let m = Moment.opening(.serve, "late", difficulty: .easy) { $0.step > $0.tick + 60 }
        let rig = PlayRig(m)
        let view = ARView(frame: CGRect(x: 0, y: 0, width: 400, height: 200), cameraMode: .nonAR, automaticallyConfigureSession: false)
        let scene = CourtScene(arView: view)
        let c = rig.w.id
        rig.go(for: 0.1)
        rig.down(.power, at: rig.now)
        rig.go(for: 2 * dt)
        let toss = try #require(rig.s.serveToss)
        let press = toss.toss.start.time, top = toss.toss.contactTime
        rig.go(until: press + 0.4 * (top - press))
        func height() -> Float {
            scene.update(prev: rig.client.previous, cur: rig.client.current, alpha: rig.client.alpha, realTime: rig.client.realTime)
            return scene.ballPosition!.y
        }
        let half = height()
        let want = SceneMapping.tossContact(rig.s.motion[toss.server]!.pos, team: .home, game: rig.s.settings.gameType).y
        #expect(half > 1 && half < want - 0.05)
        // Drawn a step behind, as everything is.
        rig.go(until: top + dt)
        #expect(abs(height() - want) < 0.01)
        #expect(rig.ownership.next?.id == c)
    }

    // MARK: The kill's slow motion

    /// It never runs while a human's window or slow time is live: the picture is the live match then.
    /// And the camera's seconds are real ones in slow time.
    @Test func thePictureIsLiveInSlowTime() {
        var live = 0, lagged = 0, camera = 0.0, first: Double?, last = 0.0, lost = 0.0
        drawn(.easy, seed: 6, frame: 1.0 / 60, seconds: 180) { d in
            let s = d.s
            if d.rate < 1 || s.pending?.owner != nil || s.notes.block != nil {
                live += 1
                #expect(d.presentation.lag == 0 && !d.presentation.isSlow)
                #expect(abs(d.time - SceneMapping.renderTime(prev: d.loop.previous, cur: d.loop.current, alpha: d.loop.alpha)) < 1e-9)
            }
            if d.presentation.lag > 0 { lagged += 1 }
            first = first ?? d.loop.realTime
            last = d.loop.realTime
            camera += d.frame.dt
            lost = d.presentation.lag
            return false
        }
        #expect(live > 500 && lagged > 30)
        #expect(abs(camera + lost - (last - first!)) < 0.05)
    }

    /// A guest's kill that turns out to be a dig of theirs, as the slow motion runs: it's dropped at once,
    /// and nothing it held is lost.
    @Test func aWindowEndsTheKillsSlowMotion() {
        let rig = WindowRig()
        let p = Presentation()
        var prev = rig.s, sent = 0, out = 0
        func frame(_ events: [GameEvent] = []) -> Presentation.Frame {
            sent += events.count
            let f = p.frame(prev: prev, cur: rig.s, alpha: 1, realTime: rig.s.realTime, events: events)
            out += f.events.count
            prev = rig.s
            return f
        }
        rig.s.pending = PendingContact(kind: nil, team: .away, athlete: nil, tick: rig.s.tick + 8, reason: .kill)
        for _ in 0..<6 {
            _ = frame()
            rig.wait(1)
        }
        _ = frame([.setCall(rig.home(.z4), .go)])
        rig.wait(1)
        #expect(p.lag > 0 && p.isSlow)
        rig.open(.dig, 9, athlete: rig.home(.z5), inTicks: 20)
        let f = frame()
        #expect(p.lag == 0 && !p.isSlow && f.cur == rig.s)
        #expect(sent == out)
        // Nor does it start while slow time runs.
        let q = Presentation()
        rig.closeAll()
        rig.s.pending = PendingContact(kind: nil, team: .away, athlete: nil, tick: rig.s.tick + 8, reason: .kill)
        rig.s.slow.slow(fromTick: rig.s.tick, toTick: rig.s.tick + 20, extraSteps: 40)
        rig.s.step += 1
        _ = q.frame(prev: prev, cur: rig.s, alpha: 1, realTime: rig.s.realTime, events: [])
        #expect(!q.isSlow)
    }

    /// Two teammates on a lossy link at Easy: whenever the state says a touch is this phone's, its window is
    /// open, and no other is, however the prediction was corrected since it opened. (A teammate's guessed touch can open it,
    /// turn out late, and open it again.)
    @Test func everyTouchOfYoursHasItsWindow() {
        var missing: [String] = [], phantoms: [String] = [], strangers: [String] = [], frames = 0, corrections = 0
        for seed in UInt64(21)...26 {
            var settings = MatchSettings()
            settings.seed = seed
            settings.difficulty = .easy
            let net = SimNetwork(seed: seed)
            let host = net.endpoint()
            let server = ServerLoop(settings: settings, transport: host)
            var phones: [(loop: PredictingClientLoop, ownership: HumanOwnership, human: HumanID)] = []
            for k in 0..<2 {
                let end = net.endpoint()
                // The hosting phone's own, and a guest's.
                net.setLink(k == 0 ? .perfect : .init(oneWayDelay: seed % 2 == 0 ? 0.01 : 0.04, jitter: 0.02, loss: 0.01), between: end.id, and: host.id)
                let human = server.admit(end.id, team: .home)
                let loop = PredictingClientLoop(transport: end, server: host.id, human: human, settings: server.state.settings,
                                                startStep: server.state.step)
                let sim = Box(SimHuman(id: human, team: .home, skill: 0.5, seed: seed + UInt64(k)))
                loop.inputSource = { sim.value.inputs(for: $0) }
                phones.append((loop, HumanOwnership(human: human, side: .home), human))
            }
            var now = 0.0
            while now < 120 {
                now += 1.0 / 120
                net.advance(to: now)
                server.tick(now: now)
                for p in phones {
                    let events = p.loop.advance(to: now)
                    let s = p.loop.current
                    p.ownership.observe(events, in: s)
                    for (c, kind, owner) in [(s.pending?.id, s.pending?.kind, s.pending?.owner), (s.notes.block?.id, .block, s.notes.block?.owner)] {
                        guard let c, let kind, owner == p.human, s.phase == .rally else { continue }
                        frames += 1
                        if p.ownership.open[c]?.kind != kind { missing.append("\(seed) \(kind) \(c.raw) at \(s.step)") }
                    }
                    for (id, w) in p.ownership.open where !Self.isOpen(w, id, p.human, s) {
                        phantoms.append("\(seed) \(w.kind) \(id.raw) at \(s.step)")
                    }
                    for (id, w) in p.ownership.open where w.athlete != HumanOwnership.athlete(for: id, s) {
                        strangers.append("\(seed) \(w.kind) \(id.raw) at \(s.step)")
                    }
                }
            }
            corrections += phones.reduce(0) { $0 + $1.loop.corrections }
        }
        print("windows: \(frames) frames, \(corrections) corrections, \(missing.count) without, \(phantoms.count) phantoms, \(strangers.count) of someone else")
        #expect(missing.isEmpty, "\(missing.prefix(5))")
        #expect(phantoms.isEmpty, "\(phantoms.prefix(5))")
        #expect(strangers.isEmpty, "\(strangers.prefix(5))")
        #expect(frames > 1000 && corrections > 20)
    }

    /// Whether `s` still has `w` to come for `human`.
    private static func isOpen(_ w: OwnedWindow, _ id: ContactID, _ human: HumanID, _ s: GameState) -> Bool {
        if w.kind == .block { return s.notes.block?.id == id && s.notes.block?.owner == human || s.pending?.id == id && s.pending?.kind == .block }
        return [s.pending, s.notes.afterBlock].contains { $0?.id == id && $0?.owner == human && $0?.kind == w.kind }
    }

    /// A correction that gives a contact's number to a touch that's nobody's (a shank), a teammate's, or of
    /// another kind closes the window; and one that gives it to another of your players follows it.
    @Test func aCorrectedContactClosesItsWindow() throws {
        for change in 0..<3 {
            let rig = WindowRig()
            let w = rig.open(.set, 4, athlete: rig.home(.z2))
            rig.s.pending!.athlete = rig.home(.z3)
            rig.ownership.observe([], in: rig.s)
            #expect(rig.ownership.open[w.id]?.athlete == rig.home(.z3))
            switch change {
            case 0:
                rig.s.pending!.owner = nil
                rig.s.pending!.kind = nil
            case 1: rig.s.pending!.owner = HumanID(raw: 2)
            default: rig.s.pending!.kind = .block
            }
            rig.ownership.observe([], in: rig.s)
            #expect(rig.ownership.next == nil && rig.ownership.window(w.id)?.closedStep == rig.s.step)
            rig.update()
            let hud = HUDModel(human: soloHuman, ownership: rig.ownership)
            hud.update(HUDModel.Frame(live: rig.s, view: rig.view))
            #expect(hud.ring == nil)
        }
        // The touch that comes is felt, whoever of yours makes it.
        let rig = WindowRig()
        let w = rig.open(.set, 4, athlete: rig.home(.z2))
        let setter = rig.home(.z3)
        rig.s.pending!.athlete = setter
        rig.ownership.observe([], in: rig.s)
        rig.closeAll()
        let pulses = Haptics.pulses(for: [FeltEvent(event: .judged(w.id, .perfect)), FeltEvent(event: .touched(.set, setter, quality: 0.2))],
                                    ownership: rig.ownership, in: rig.s)
        #expect(pulses.map(\.style) == [.rigid])
    }

    /// A tool's hands rise with the blocker, between ticks too.
    @Test func handsRiseBetweenTicks() throws {
        var m = Motion(pos: .zero)
        m.jump = Jump(startTick: 600, durationTicks: 36, height: 0.6)
        let a = SceneMapping.height(m, drawnTick: 605), b = SceneMapping.height(m, drawnTick: 606)
        #expect(a == m.height(atTick: 605) && b == m.height(atTick: 606) && b > a)
        #expect(abs(SceneMapping.height(m, drawnTick: 605.5) - (a + b) / 2) < 1e-5)
        #expect(SceneMapping.height(m, drawnTick: 590) == 0 && SceneMapping.height(m, drawnTick: 700.5) == 0)

        let rig = WindowRig()
        rig.open(.attack, 4, athlete: rig.home(.z4))
        for id in rig.s.motion.keys { rig.s.motion[id]!.jump = Jump(startTick: 590, durationTicks: 36, height: 0.6) }
        rig.update()
        rig.pad.down(.soft, at: rig.clock(rig.s.realTime))
        func hands(_ tick: Double) throws -> Float {
            var g = AimGlow()
            let glow = g.frame(live: rig.s, drawn: rig.s, drawnTick: tick, ownership: rig.ownership, choice: rig.pad.choice, time: 10)
            return try #require(glow.blockers.first).hands.y
        }
        let low = try hands(599), mid = try hands(599.5), high = try hands(600)
        #expect(low < mid && mid < high)
    }

    /// A new match starts with nothing of the last one's on the HUD: its clock is back at the start, and
    /// what was up would stay until it caught up.
    @Test func aRematchClearsTheHUD() {
        let match = MatchHost(mode: .solo(StartChoices().matchSettings(seed: 1)))
        match.hud.banner = HUDModel.Banner(text: "KILL", hot: false, serial: 1, until: 300)
        match.hud.flashes = [HUDModel.Flash(id: 1, text: "GOOD", perfect: false, at: .zero, until: 300)]
        match.hud.slow = 0.5
        match.playAgain()
        #expect(match.hud.banner == nil && match.hud.flashes.isEmpty && match.hud.slow == 0)
    }

    // MARK: The thumbs and the ring

    /// The early line is 250 ms of the player's own time before the contact's real step, and a touch on
    /// it is PERFECT, even on the quickest set, with time still slow a moment before.
    @Test func thumbDeadlinesAreReal() throws {
        for (kind, tempo) in [(TouchKind.dig, Tempo.faster), (.receive, .faster), (.set, .faster), (.attack, .stupidFast)] {
            let m = Moment.opening(kind, "real", difficulty: .easy, tempo: tempo) { s in
                s.step > s.tick + 120 && (kind != .attack || s.notes.play == .one)
            }
            let early = PlayRig(m)
            let w = early.w
            let left = (w.contactTime - early.s.realTime) * 60
            let playLeft = Double(m.s.pending!.tick - m.s.tick)
            #expect(left > playLeft + 50, "\(kind): no extra second")
            early.down(.power, at: early.clock(w.contactTime, -0.5))
            early.up(.power, at: early.clock(w.contactTime, -0.2515))
            #expect(early.acts.isEmpty, "\(kind) at -0.2515")
            // Safe: the thumb can come back and be on time.
            early.down(.power, at: early.clock(w.contactTime, -0.2515 + 0.05))
            if kind == .set || kind == .attack {
                #expect(early.acts.isEmpty)
                early.up(.power, at: early.clock(w.contactTime))
            }
            #expect(early.contacts == [w.id])
            early.go(for: 0.4)
            let grade = early.judged[w.id]
            #expect(kind == .set || kind == .attack ? grade == .perfect : grade == .early, "\(kind): \(String(describing: grade))")
            // Just inside it, it counts.
            let inside = PlayRig(m)
            inside.down(.power, at: inside.clock(w.contactTime, -0.5))
            inside.up(.power, at: inside.clock(w.contactTime, -0.2485))
            #expect(inside.contacts == [w.id], "\(kind) at -0.2485")
        }
    }

    /// The lift lock is 50 ms of real time in the slowest of slow time.
    @Test func theLiftLockIsReal() throws {
        let m = Moment.opening(.attack, "real", difficulty: .easy, tempo: .stupidFast) { $0.step > $0.tick + 120 && $0.notes.play == .one }
        for (hold, counts) in [(0.049, false), (0.0515, true)] {
            let rig = PlayRig(m)
            let t = rig.clock(rig.w.contactTime)
            rig.down(.power, at: t - 0.4)
            rig.push(.power, .upLeft, at: t - hold)
            rig.up(.power, at: t)
            let aim = AimPad.aim(.attack, .power, .upLeft, side: .home, rig.s)
            guard case .release(_, let spot, _)? = rig.acts.first else {
                Issue.record("no swing")
                return
            }
            #expect((spot == aim?.spot) == counts)
        }
    }

    /// The ring closes steadily in real time through slow time, and shuts on the contact.
    @Test func theRingClosesSteadily() {
        for (kind, tempo) in [(TouchKind.dig, Tempo.faster), (.set, .faster), (.attack, .stupidFast), (.block, .faster)] {
            let m = Moment.opening(kind, "ring", difficulty: .easy, tempo: tempo) { $0.step > $0.tick + 120 }
            let rig = PlayRig(m)
            let hud = HUDModel(human: soloHuman, ownership: rig.ownership)
            let view = ScreenProjector(shot: CameraDirector.wideSideline, size: CGSize(width: 874, height: 402))
            let w = rig.w
            var progress: [Double] = [], slow = false
            while rig.now < rig.clock(w.actTime) {
                rig.go(for: 1.0 / 60)
                let rate = rig.s.slow.rate(atStep: rig.client.realTime / dt)
                var f = HUDModel.Frame(live: rig.s, time: rig.client.realTime, view: view)
                f.drawnPrev = rig.client.previous
                f.alpha = rig.client.alpha
                f.rate = rate
                hud.update(f)
                guard rig.ownership.next?.id == w.id, let ring = hud.ring else { continue }
                if ring.progress < 1, ring.progress > 0 { progress.append(ring.progress) }
                if rate < 0.8 { slow = true }
            }
            let drops = zip(progress, progress.dropFirst()).map { $0 - $1 }
            #expect(slow && drops.count > 15, "\(kind): \(drops.count)")
            #expect(drops.allSatisfy { abs($0 - drops[0]) < 1e-6 }, "\(kind)")
            #expect((progress.last ?? 1) < 2.5 * (drops.first ?? 0))
        }
    }

    /// The ring sits where the ball is met, in the air, long after real time left play time behind.
    @Test func theRingIsOnTheBall() {
        for kind in [TouchKind.dig, .set, .attack, .block] {
            let m = Moment.opening(kind, "ring", difficulty: .easy) { $0.step > $0.tick + 120 }
            let rig = PlayRig(m)
            let hud = HUDModel(human: soloHuman, ownership: rig.ownership)
            let view = ScreenProjector(shot: CameraDirector.wideSideline, size: CGSize(width: 874, height: 402))
            let contact = kind == .block ? m.s.notes.block!.attackTick : m.s.pending!.tick
            let b = m.s.ball!
            let at = view.point(b.position(at: min(Double(contact) * dt, b.endTime)))!
            hud.update(HUDModel.Frame(live: m.s, view: view))
            #expect(hud.ring.map { hypot($0.center.x - at.x, $0.center.y - at.y) < 1 } == true, "\(kind)")
        }
    }

    /// A window whose contact moves (a later slow-down) is where the state has it now.
    @Test func aWindowFollowsItsContact() {
        let rig = WindowRig()
        let w = rig.open(.attack, 4, athlete: rig.home(.z4), inTicks: 60)
        rig.s.slow.slow(fromTick: rig.s.tick, toTick: rig.s.tick + 30, extraSteps: 30)
        rig.ownership.observe([], in: rig.s)
        #expect(rig.ownership.window(w.id)?.contactStep == rig.s.step + 90)
    }

    /// A guest's clock can step back a little: a ring just lifted keeps fading, and a window just
    /// closed isn't forgotten.
    @Test func realTimeMaySlipBack() {
        let rig = WindowRig()
        let hud = HUDModel(human: soloHuman, ownership: rig.ownership)
        let sticks = ThumbSticks(pad: rig.pad)
        sticks.size = rig.view.size
        func update(_ time: Double) {
            var f = HUDModel.Frame(live: rig.s, time: time, view: rig.view)
            f.sticks = sticks.sticks
            hud.update(f)
        }
        sticks.began(CGPoint(x: 800, y: 320), t: 1010, touch: 1)
        update(10)
        sticks.ended(CGPoint(x: 800, y: 320), t: 1010.2, touch: 1)
        update(10.2)
        update(10.15)
        #expect(hud.thumbs.count == 1 && hud.thumbs[0].opacity <= 1)
        update(1)
        #expect(hud.thumbs.isEmpty)
        let w = rig.open(.attack, 4, athlete: rig.home(.z4))
        rig.closeAll()
        rig.s.step -= 3
        rig.s.tick -= 3
        rig.ownership.observe([.judged(w.id, .good)], in: rig.s)
        #expect(rig.ownership.window(w.id) != nil && rig.ownership.grades[w.id] == .good)
        // A new match's clock starts over: that forgets them.
        rig.s.step = 5
        rig.s.tick = 5
        rig.ownership.observe([], in: rig.s)
        #expect(rig.ownership.window(w.id) == nil)

        // The glow's flash is never brighter than the choice was.
        var g = AimGlow()
        let hit = WindowRig()
        hit.open(.attack, 5, athlete: hit.home(.z4), inTicks: 10)
        hit.pad.down(.power, at: hit.clock(hit.s.realTime))
        hit.pad.push(.power, .up, at: hit.clock(hit.s.realTime))
        func glow(_ t: Double) -> GlowState {
            g.frame(live: hit.s, ownership: hit.ownership, choice: hit.pad.choice, time: t)
        }
        hit.pad.send = { a, _ in g.sent(a) }
        _ = glow(10)
        hit.pad.up(.power, at: hit.clock(hit.s.realTime + 0.15))
        hit.s.pending = nil
        hit.ownership.observe([], in: hit.s)
        _ = glow(10.1)
        #expect(glow(10.05).zones.allSatisfy { $0.light.alpha <= AimGlow.pushedAlpha })
    }

    // MARK: How it looks and sounds

    /// Faint, only while time is slow, fullest while the decision is yours, and eased in real time.
    @Test func slowTimeShows() {
        let rig = WindowRig()
        let hud = HUDModel(human: soloHuman, ownership: rig.ownership)
        var t = 10.0
        func run(_ rate: Double, _ seconds: Double) {
            let end = t + seconds
            while t < end {
                t += 1.0 / 60
                var f = HUDModel.Frame(live: rig.s, time: t, view: rig.view)
                f.rate = rate
                hud.update(f)
            }
        }
        run(1, 0.1)
        #expect(hud.slow == 0)
        run(0.4, 1)
        let theirs = hud.slow
        #expect(theirs > 0.1 && theirs < 0.8)
        rig.open(.set, 4, athlete: rig.home(.z2))
        run(0.4, 1)
        #expect(hud.slow > theirs && hud.slow <= 1)
        // A near freeze doesn't flash it: it comes and goes over a few frames.
        run(1, 1)
        #expect(hud.slow == 0)
        run(0.05, 1.0 / 60)
        #expect(hud.slow > 0 && hud.slow < 0.5)
        run(0.05, 1)
        #expect(hud.slow > 0.9 && hud.slow <= 1)
        run(1, 1)
        #expect(hud.slow == 0)
        // A serve has no slow time, and nothing shows at full speed with a window open.
        #expect(SlowLook.opacity <= 0.35)
    }

    /// The sound dips a little with the rate: lower and softer, never by much, and not at full speed.
    @Test func soundDipsWithTheRate() {
        #expect(Sounds.dip(rate: 1) == (1, 1))
        #expect(Sounds.dip(rate: 2) == (1, 1))
        var last = Sounds.dip(rate: 1)
        for rate in stride(from: 0.95, through: 0, by: -0.05) {
            let d = Sounds.dip(rate: rate)
            #expect(d.pitch < last.pitch && d.level < last.level)
            last = d
        }
        #expect(last.pitch >= 0.8 && last.level >= 0.6)
        // The crowd and the ball; the referee, the shoes and the perfect ding don't.
        #expect(Sounds.Cue.ball(power: 1).dips && Sounds.Cue.set.dips && Sounds.Cue.crowd(level: 1).dips && Sounds.Cue.ooh.dips)
        #expect(Sounds.Cue.net.dips && Sounds.Cue.floor.dips)
        for c in [Sounds.Cue.perfect, .whistle(.serve), .squeak(volume: 1), .babble(.player), .bleep] { #expect(!c.dips) }
    }

    /// The engine takes the dip, silent as it is in a test.
    @Test func theEngineDips() {
        let sounds = Sounds()
        sounds.start()
        defer { sounds.stop() }
        guard sounds.isRunning else { return }
        for rate in [1, 0.3, 1.0] {
            sounds.play([.ball(power: 1), .crowd(level: 1), .whistle(.serve)], rate: rate)
            let want = Sounds.dip(rate: rate)
            #expect(abs(sounds.dipped.pitch - want.pitch) < 1e-4 && abs(sounds.dipped.level - want.level) < 1e-4)
        }
    }

    @Test func launchLevel() {
        let o = LaunchOptions(arguments: ["app", "-demo", "assist", "-level", "easy", "-tempo", "stupidFast"])
        #expect(o.level == .easy && o.tempo == .stupidFast)
        #expect(LaunchOptions(arguments: ["app", "-level", "silly", "-tempo"]).level == nil)
        let s = o.demoSettings
        #expect(s.difficulty == .easy && s.tempo == .stupidFast && s.humanSides == [.home])
        #expect(LaunchOptions(arguments: ["app"]).demoSettings.difficulty == .medium)
    }
}
