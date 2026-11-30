import CoreGraphics
import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

/// Fingers to thumbs (thumb controls spec §1, "The stick").
@MainActor
@Suite struct ThumbSticksTests {
    private func sticks(_ rig: WindowRig, swapped: Bool = false) -> ThumbSticks {
        let sticks = ThumbSticks(pad: rig.pad)
        sticks.size = phoneLayouts[1].size
        sticks.swapped = { swapped }
        return sticks
    }

    /// A rig with an attack open, half a second off, and its clock.
    private func attack() -> (WindowRig, OwnedWindow, Double) {
        let rig = WindowRig()
        let w = rig.open(.attack, 4, athlete: rig.home(.z4))
        return (rig, w, rig.clock(w.contactTime))
    }

    private func polar(_ c: CGPoint, _ degrees: Double, _ r: Double = 30) -> CGPoint {
        CGPoint(x: c.x + CGFloat(r * sin(degrees * .pi / 180)), y: c.y - CGFloat(r * cos(degrees * .pi / 180)))
    }

    /// The right half is power and the left one soft, anywhere in it; swapped, mirrored.
    @Test func halves() {
        for (x, swapped, thumb) in [(10.0, false, PadThumb.soft), (436, false, .soft), (437, false, .power), (870, false, .power),
                                    (10, true, .power), (436, true, .power), (437, true, .soft), (870, true, .soft)] {
            for y in [20.0, 200, 400] {
                let (rig, w, t) = attack()
                let sticks = sticks(rig, swapped: swapped)
                sticks.began(CGPoint(x: x, y: y), t: t - 0.4, touch: 1)
                #expect(rig.pad.choice?.thumb == thumb, "\(x) \(swapped)")
                sticks.ended(CGPoint(x: x, y: y), t: t, touch: 1)
                #expect(rig.contacts() == [w.id])
            }
        }
        // The setting is the switch's.
        let defaults = UserDefaults(suiteName: "ThumbSticksTests")!
        defaults.removePersistentDomain(forName: "ThumbSticksTests")
        #expect(!FeelSettings.swapThumbs(in: defaults))
        defaults.set(true, forKey: "controls.swapThumbs")
        #expect(FeelSettings.swapThumbs(in: defaults))
    }

    /// The stick is centered where the thumb lands, wherever that is; crossing the middle of the
    /// screen doesn't change whose thumb it is.
    @Test func floatingCenter() {
        for c in [CGPoint(x: 800, y: 380), CGPoint(x: 450, y: 60)] {
            let (rig, w, t) = attack()
            let sticks = sticks(rig)
            sticks.began(c, t: t - 0.4, touch: 1)
            #expect(sticks.sticks[.power]?.center == c)
            sticks.moved(CGPoint(x: c.x - 40, y: c.y - 40), t: t - 0.3, touch: 1)
            let want = AimPad.aim(.attack, .power, .upLeft, side: .home, rig.s)!
            #expect(rig.pad.choice?.aim == want && rig.pad.choice?.pushed == true)
            sticks.ended(CGPoint(x: c.x - 40, y: c.y - 40), t: t, touch: 1)
            #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .power)])
            #expect(rig.sink.sent[0].time == t)
            #expect(sticks.sticks.isEmpty)
        }
    }

    /// Every direction, through the glass.
    @Test func eightDirections() {
        for d in PadDirection.allCases {
            let (rig, _, t) = attack()
            let sticks = sticks(rig), c = CGPoint(x: 100, y: 300)
            sticks.began(c, t: t - 0.4, touch: 1)
            sticks.moved(polar(c, Double(d.rawValue) * 45), t: t - 0.3, touch: 1)
            #expect(rig.pad.choice?.aim == AimPad.aim(.attack, .soft, d, side: .home, rig.s), "\(d)")
        }
    }

    /// Within 14 points it's no push; past it it is.
    @Test func deadZone() {
        let (rig, _, t) = attack()
        let sticks = sticks(rig), c = CGPoint(x: 700, y: 300)
        sticks.began(c, t: t - 0.4, touch: 1)
        for a in stride(from: 0.0, to: 360, by: 30) {
            sticks.moved(polar(c, a, 13.9), t: t - 0.3, touch: 1)
            #expect(rig.pad.choice?.pushed == false)
        }
        sticks.moved(polar(c, 0, 14.1), t: t - 0.3, touch: 1)
        #expect(rig.pad.choice?.pushed == true)
        // A thumb resting on the edge doesn't flicker; back at the center it's no push.
        sticks.moved(polar(c, 0, 13), t: t - 0.28, touch: 1)
        #expect(rig.pad.choice?.pushed == true)
        sticks.moved(polar(c, 0, 5), t: t - 0.26, touch: 1)
        #expect(rig.pad.choice?.pushed == false)
    }

    /// A direction holds until the thumb is 8° past its edge.
    @Test func hysteresis() {
        for base in PadDirection.allCases {
            for sign in [-1.0, 1] {
                var push = PadPush(deadZone: 14)
                func move(_ degrees: Double) -> PadDirection? {
                    let a = (Double(base.rawValue) * 45 + sign * degrees) * .pi / 180
                    _ = push.move(right: 30 * sin(a), up: 30 * cos(a))
                    return push.direction
                }
                let next = PadDirection(rawValue: UInt8((Int(base.rawValue) + Int(sign) + 8) % 8))
                #expect(move(0) == base)
                #expect(move(22.4) == base)
                #expect(move(30.4) == base)
                #expect(move(30.6) == next)
                // And the same on the way back.
                #expect(move(14.6) == next)
                #expect(move(14.4) == base)
            }
        }
    }

    /// Lifting a thumb never moves the aim: a slide in its last 50 ms is ignored.
    @Test func liftLock() {
        let (rig, w, t) = attack()
        let sticks = sticks(rig), c = CGPoint(x: 700, y: 300)
        sticks.began(c, t: t - 0.4, touch: 1)
        sticks.moved(polar(c, 0), t: t - 0.3, touch: 1)
        sticks.moved(polar(c, 90), t: t - 0.03, touch: 1)
        sticks.ended(polar(c, 180), t: t, touch: 1)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: AimPad.aim(.attack, .power, .up, side: .home, rig.s)!.spot, shot: .power)])
    }

    /// Touches on the X and READY are theirs.
    @Test func hudRectsExcluded() {
        let rig = WindowRig()
        let w = rig.open(.receive, 3, athlete: rig.home(.z1))
        let t = rig.clock(w.contactTime)
        let sticks = sticks(rig), layout = phoneLayouts[1]
        sticks.excludedRects = [layout.menuRect, layout.readyRect]
        for (i, r) in [layout.menuRect, layout.readyRect].enumerated() {
            let p = CGPoint(x: r.midX, y: r.midY)
            sticks.began(p, t: t - 0.1, touch: i)
            sticks.moved(CGPoint(x: p.x, y: p.y + 60), t: t - 0.08, touch: i)
            sticks.ended(p, t: t - 0.05, touch: i)
        }
        #expect(rig.sink.sent.isEmpty && sticks.sticks.isEmpty)
        sticks.began(CGPoint(x: 600, y: 250), t: t, touch: 9)
        #expect(rig.sink.actions == [.tap(contact: w.id)])
    }

    /// One thumb per half: a third finger, or a second in the same half, does nothing at all.
    @Test func extraFingersIgnored() {
        let (rig, w, t) = attack()
        let sticks = sticks(rig)
        let power = CGPoint(x: 800, y: 300), soft = CGPoint(x: 60, y: 300)
        sticks.began(soft, t: t - 0.4, touch: 1)
        sticks.began(power, t: t - 0.3, touch: 2)
        sticks.moved(polar(power, 0), t: t - 0.25, touch: 2)
        let lit = rig.pad.choice
        for (key, p) in [(3, CGPoint(x: 700, y: 200)), (4, CGPoint(x: 200, y: 200))] {
            sticks.began(p, t: t - 0.2, touch: key)
            sticks.moved(polar(p, 90), t: t - 0.15, touch: key)
            #expect(rig.pad.choice == lit)
            sticks.ended(p, t: t - 0.1, touch: key)
            sticks.cancelled(touch: key)
        }
        #expect(rig.sink.sent.isEmpty && sticks.sticks.count == 2)
        sticks.ended(power, t: t, touch: 2)
        sticks.ended(soft, t: t + 0.01, touch: 1)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: lit!.aim!.spot, shot: .power)])
    }

    /// Both thumbs, one cancelled by the system; and a cancel of everything.
    @Test func cancels() {
        let (rig, w, t) = attack()
        let sticks = sticks(rig)
        sticks.began(CGPoint(x: 800, y: 300), t: t - 0.4, touch: 1)
        sticks.began(CGPoint(x: 60, y: 300), t: t - 0.3, touch: 2)
        sticks.cancelled(touch: 2)
        #expect(rig.pad.choice?.thumb == .power)
        sticks.cancelAll()
        #expect(rig.pad.choice?.thumb == nil && sticks.sticks.isEmpty)
        sticks.ended(CGPoint(x: 800, y: 300), t: t, touch: 1)
        #expect(rig.sink.sent.isEmpty)
        _ = w
    }

    /// Paused, the court takes no thumbs, and one that was down lets go without acting.
    @Test func pausedLetsGo() {
        let (rig, _, t) = attack()
        let sticks = sticks(rig)
        let loop = GameLoop(client: LocalClientLoop(state: rig.s), clock: { t })
        loop.touches = sticks
        let p = CGPoint(x: 800, y: 300)
        loop.touch(.began, p, t: t - 0.3, key: 1)
        #expect(rig.pad.choice?.thumb == .power)
        loop.pause()
        loop.touch(.ended, p, t: t, key: 1)
        loop.touch(.began, p, t: t, key: 2)
        #expect(sticks.sticks.isEmpty && rig.sink.sent.isEmpty)
    }

    /// Two thumbs' touches come as a set: they count in the order they happened, and at the very same
    /// time left before right.
    @Test func touchesInOrder() {
        func finger(_ x: Double, _ t: Double, _ key: Int, y: Double = 300) -> CourtARView.Finger {
            .init(at: CGPoint(x: x, y: y), t: t, key: key)
        }
        let want = [finger(800, 1, 9), finger(60, 2, 5), finger(800, 2, 1), finger(800, 2, 3), finger(10, 3, 2)]
        for _ in 0..<20 { #expect(CourtARView.ordered(want.shuffled()) == want) }
    }

    /// Frozen, no thumb comes down, and one that was down lets go without spending its window.
    @Test func frozenTakesNoThumbs() {
        let (rig, w, t) = attack()
        let sticks = sticks(rig), p = CGPoint(x: 800, y: 300)
        sticks.began(p, t: t - 0.4, touch: 1)
        rig.pad.isFrozen = true
        sticks.cancelAll()
        sticks.ended(p, t: t - 0.1, touch: 1)
        sticks.began(p, t: t - 0.09, touch: 2)
        rig.pad.down(.soft, at: t - 0.09)
        rig.pad.up(.soft, at: t - 0.08)
        #expect(sticks.sticks.isEmpty && rig.pad.choice?.thumb == nil)
        rig.pad.isFrozen = false
        sticks.ended(p, t: t - 0.07, touch: 2)
        #expect(rig.sink.sent.isEmpty)
        sticks.began(p, t: t - 0.06, touch: 3)
        sticks.ended(p, t: t, touch: 3)
        #expect(rig.contacts() == [w.id])
    }

    /// The whole path without a person: robot thumbs on the glass, the pad turns them into actions,
    /// the client loop stamps them, and SpikeCore judges real touches of every kind.
    @Test func robotThumbsPlayEverything() {
        var grades: [Grade] = [], kinds: Set<TouchKind> = [], counts: [String: Int] = [:], rallies = 0
        for seed in UInt64(21)...23 {
            let settings = StartChoices().matchSettings(seed: seed)
            let client = LocalClientLoop(state: GameState(settings: settings, humans: [HumanSlot(id: soloHuman, team: .home)]))
            let ownership = HumanOwnership(human: soloHuman, side: .home)
            let pad = ActionPad(human: soloHuman, ownership: ownership) { _, _ in }
            let sticks = ThumbSticks(pad: pad)
            sticks.size = phoneLayouts[1].size
            sticks.swapped = { seed == 22 }
            let thumbs = DemoThumbs(sticks: sticks, ownership: ownership, spread: 0.03, seed: seed)
            pad.send = { [weak client] a, t in
                thumbs.sent(a)
                client?.send(PlayerInput(human: soloHuman, tick: 0, action: a), at: t)
            }
            var clock = 1000.0
            _ = client.advance(to: clock)
            for _ in 0..<(180 * 60) {
                clock += Tuning.dt
                let events = client.advance(to: clock)
                ownership.observe(events, in: client.current)
                pad.update(client.current, now: clock - client.alpha * Tuning.dt)
                thumbs.frame(client.current, time: client.current.time + client.alpha * Tuning.dt, clock: clock)
                // READY in the huddle, as a person would.
                if case .huddle = client.current.phase, client.current.human(soloHuman)?.ready == false {
                    client.send(PlayerInput(human: soloHuman, tick: 0, action: .ready), at: clock)
                }
                for e in events {
                    if case .judged(let id, let g) = e, let w = ownership.window(id) {
                        grades.append(g)
                        kinds.insert(w.kind)
                    }
                    if case .point = e { rallies += 1 }
                }
                if client.current.phase == .matchOver { break }
            }
            for (k, n) in thumbs.counts { counts[k, default: 0] += n }
        }
        print("robot thumbs: \(rallies) rallies, \(counts.sorted { $0.key < $1.key })")
        let good = grades.filter { $0 == .perfect || $0 == .good }.count
        #expect(grades.count > 100)
        #expect(Double(good) / Double(max(grades.count, 1)) > 0.85, "\(grades)")
        #expect(kinds.isSuperset(of: [.serve, .receive, .set, .attack, .dig, .block]), "\(kinds)")
        let all = ["toss", "jump serve", "float serve", "pass", "dig", "set", "dump", "kill", "tip", "roll", "tool", "block", "read"]
        for k in all { #expect(counts[k, default: 0] > 0, "no \(k): \(counts)") }
    }
}
