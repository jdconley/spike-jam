import CoreGraphics
import Foundation
import SpikeCore
import Testing
import UIKit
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

    /// The left half is aim and the right half is action, anywhere in it; swapped, mirrored.
    @Test func halves() {
        for (x, swapped, thumb) in [(10.0, false, PadThumb.aim), (436, false, .aim), (437, false, .action), (870, false, .action),
                                    (10, true, .action), (436, true, .action), (437, true, .aim), (870, true, .aim)] {
            for y in [20.0, 200, 400] {
                let (rig, w, t) = attack()
                let sticks = sticks(rig, swapped: swapped)
                sticks.began(CGPoint(x: x, y: y), t: t - 0.4, touch: 1)
                #expect(sticks.sticks[thumb] != nil, "\(x) \(swapped)")
                #expect(rig.pad.choice?.actionDown == (thumb == .action), "\(x) \(swapped)")
                sticks.ended(CGPoint(x: x, y: y), t: t, touch: 1)
                #expect(rig.contacts() == (thumb == .action ? [w.id] : []))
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
        for c in [CGPoint(x: 100, y: 380), CGPoint(x: 410, y: 60)] {
            let (rig, w, t) = attack()
            let sticks = sticks(rig)
            sticks.began(c, t: t - 0.4, touch: 1)
            #expect(sticks.sticks[.aim]?.center == c)
            sticks.moved(CGPoint(x: c.x - 40, y: c.y - 40), t: t - 0.3, touch: 1)
            let want = AimPad.aim(.attack, shot: .power, .upLeft, side: .home, rig.s)!
            #expect(rig.pad.choice?.aim == want && rig.pad.choice?.pushed == true)
            let act = CGPoint(x: 780, y: 300)
            sticks.began(act, t: t - 0.35, touch: 2)
            sticks.ended(act, t: t, touch: 2)
            sticks.ended(CGPoint(x: c.x - 40, y: c.y - 40), t: t + 0.02, touch: 1)
            #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .power)])
            #expect(rig.sink.sent[0].time == t)
            #expect(sticks.sticks.isEmpty)
        }
    }

    /// Every 8-way direction on the aim thumb, and 4-way cardinal shots on the action thumb.
    @Test func eightDirections() {
        for d in PadDirection.allCases {
            let (rig, _, t) = attack()
            let sticks = sticks(rig), c = CGPoint(x: 100, y: 300)
            sticks.began(c, t: t - 0.4, touch: 1)
            sticks.moved(polar(c, Double(d.rawValue) * 45), t: t - 0.3, touch: 1)
            #expect(rig.pad.choice?.aim == AimPad.aim(.attack, shot: .power, d, side: .home, rig.s), "\(d)")
        }
        // Action thumb snaps cleanly to 4 cardinal directions for shot selection.
        for (deg, expectedShot) in [(0.0, Shot.powerTip), (30.0, .powerTip), (90.0, .downBall),
                                    (180.0, .tip), (270.0, .downBall)] {
            let (rig, _, t) = attack()
            let sticks = sticks(rig), c = CGPoint(x: 760, y: 300)
            sticks.began(c, t: t - 0.4, touch: 1)
            sticks.moved(polar(c, deg), t: t - 0.3, touch: 1)
            #expect(rig.pad.choice?.shot == expectedShot, "\(deg)")
        }
    }

    /// Within 14 points it's no push; past it it is.
    @Test func deadZone() {
        let (rig, _, t) = attack()
        let sticks = sticks(rig), c = CGPoint(x: 140, y: 300)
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

    /// A direction holds until the thumb is 8° past its edge (both 8-way aim and 4-way action).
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
        // 4-way cardinal mode holds 8° past 45°.
        var four = PadPush(deadZone: 14, fourWay: true)
        func move4(_ degrees: Double) -> PadDirection? {
            let a = degrees * .pi / 180
            _ = four.move(right: 30 * sin(a), up: 30 * cos(a))
            return four.direction
        }
        #expect(move4(0) == .up)
        #expect(move4(52.5) == .up)
        #expect(move4(53.5) == .right)
        #expect(move4(37.5) == .right)
        #expect(move4(36.5) == .up)
    }

    /// Lifting the action thumb never shifts its shot: a slide in its last 50 ms is ignored.
    @Test func liftLock() {
        let (rig, w, t) = attack()
        let sticks = sticks(rig), c = CGPoint(x: 700, y: 300)
        sticks.began(c, t: t - 0.4, touch: 1)
        sticks.moved(polar(c, 0), t: t - 0.3, touch: 1)
        sticks.moved(polar(c, 180), t: t - 0.03, touch: 1)
        sticks.ended(polar(c, 180), t: t, touch: 1)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: AutoAim.aim(w.id, .attack, shot: .powerTip, rig.s)!.spot, shot: .powerTip)])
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
        let action = CGPoint(x: 800, y: 300), aim = CGPoint(x: 60, y: 300)
        sticks.began(aim, t: t - 0.4, touch: 1)
        sticks.moved(polar(aim, 0), t: t - 0.35, touch: 1)
        sticks.began(action, t: t - 0.3, touch: 2)
        let lit = rig.pad.choice
        for (key, p) in [(3, CGPoint(x: 700, y: 200)), (4, CGPoint(x: 200, y: 200))] {
            sticks.began(p, t: t - 0.2, touch: key)
            sticks.moved(polar(p, 90), t: t - 0.15, touch: key)
            #expect(rig.pad.choice == lit)
            sticks.ended(p, t: t - 0.1, touch: key)
            sticks.cancelled(touch: key)
        }
        #expect(rig.sink.sent.isEmpty && sticks.sticks.count == 2)
        sticks.ended(action, t: t, touch: 2)
        sticks.ended(aim, t: t + 0.01, touch: 1)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: lit!.aim!.spot, shot: .power)])
    }

    /// Both thumbs, one cancelled by the system; and a cancel of everything.
    @Test func cancels() {
        let (rig, w, t) = attack()
        let sticks = sticks(rig)
        sticks.began(CGPoint(x: 800, y: 300), t: t - 0.4, touch: 1)
        sticks.began(CGPoint(x: 60, y: 300), t: t - 0.3, touch: 2)
        sticks.cancelled(touch: 2)
        #expect(rig.pad.choice?.actionDown == true)
        sticks.cancelAll()
        #expect(rig.pad.choice?.actionDown == false && sticks.sticks.isEmpty)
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
        #expect(rig.pad.choice?.actionDown == true)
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
        rig.pad.down(.aim, at: t - 0.09)
        rig.pad.up(.aim, at: t - 0.08)
        #expect(sticks.sticks.isEmpty && rig.pad.choice?.actionDown == false)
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
        for seed in UInt64(21)...26 {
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
            for _ in 0..<(300 * 60) {
                clock += Tuning.dt
                let events = client.advance(to: clock)
                ownership.observe(events, in: client.current)
                pad.update(client.current, time: client.realTime, now: clock)
                thumbs.frame(client.current, time: client.realTime, clock: clock)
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
        let all = ["toss", "topspin serve", "curve left serve", "curve right serve", "float serve",
                   "pass", "dig", "set", "dump", "kill", "tip", "powerTip", "downBall", "block", "read"]
        for k in all { #expect(counts[k, default: 0] > 0, "no \(k): \(counts)") }
    }

    /// `CourtARView` must always claim hit-testing itself with multitouch enabled so RealityKit's
    /// internal subviews (defaulting to `isMultipleTouchEnabled == false`) never swallow the right
    /// thumb while the left aim thumb is held down.
    @Test func courtARViewClaimsMultitouchOverInternalSubviews() {
        let view = CourtARView(frame: CGRect(x: 0, y: 0, width: 844, height: 390),
                               cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.isMultipleTouchEnabled = true
        let internalSubview = UIView(frame: view.bounds)
        internalSubview.isMultipleTouchEnabled = false
        internalSubview.isUserInteractionEnabled = true
        view.addSubview(internalSubview)

        #expect(view.isMultipleTouchEnabled)
        #expect(!internalSubview.isUserInteractionEnabled)
        #expect(view.hitTest(CGPoint(x: 120, y: 200), with: nil) === view)
        #expect(view.hitTest(CGPoint(x: 720, y: 200), with: nil) === view)
    }

    /// End-to-end Skills Camp drills driven through the real `LocalClientLoop` + `HumanOwnership`
    /// + `ActionPad` + `ThumbSticks` pipeline using simultaneous left-thumb aim and right-thumb
    /// tap / hold-and-release across multiple reps.
    @Test func campDrillsPlayCleanlyThroughTwinThumbStack() {
        let cases: [(DrillID, Bool)] = [
            (DrillID(.passing, .basic), false),
            (DrillID(.serving, .club), true),
            (DrillID(.setting, .club), true),
            (DrillID(.hitting, .club), true),
            (DrillID(.blocking, .club), true),
        ]
        for (drillID, useLeftThumb) in cases {
            var session = DrillSession(id: drillID, seed: 42)
            let client = LocalClientLoop(state: session.state) { state, inputs in
                let events = session.step(inputs: inputs)
                state = session.state
                return events
            }
            let ownership = HumanOwnership(human: soloHuman, side: .home)
            let pad = ActionPad(human: soloHuman, ownership: ownership) { _, _ in }
            let sticks = ThumbSticks(pad: pad)
            sticks.size = phoneLayouts[1].size
            pad.send = { [weak client] a, t in
                client?.send(PlayerInput(human: soloHuman, tick: 0, action: a), at: t)
            }

            var clock = 500.0
            _ = client.advance(to: clock)
            var leftDown = false
            var rightDown = false
            var activeContact: ContactID?
            var tossedContact: ContactID?
            var repIndex = 0
            let leftOrigin = CGPoint(x: 140, y: 280)
            let rightOrigin = CGPoint(x: 720, y: 280)

            for _ in 0..<4000 {
                clock += Tuning.dt
                let events = client.advance(to: clock)
                let live = client.current
                let cast = session.status.cast
                pad.allowedHitters = cast.activeHitters
                pad.allowedReads = cast.activeReads
                ownership.observe(events, in: live)
                pad.update(live, time: client.realTime, now: clock)

                // Club Blocking read beat before the block window opens.
                if drillID.station == .blocking, live.pending?.team == .away, live.pending?.kind == .set, !leftDown {
                    sticks.began(leftOrigin, t: clock, touch: 1)
                    let dx: CGFloat = repIndex % 2 == 0 ? -40 : 40
                    sticks.moved(CGPoint(x: leftOrigin.x + dx, y: leftOrigin.y), t: clock + 0.005, touch: 1)
                    leftDown = true
                }

                if let w = ownership.next {
                    if activeContact != w.id {
                        activeContact = w.id
                        tossedContact = nil
                        repIndex += 1
                    }
                    let actClock = clock + (w.actTime - client.realTime)

                    switch w.kind {
                    case .receive:
                        if !rightDown && client.realTime >= w.actTime {
                            sticks.began(rightOrigin, t: clock, touch: 2)
                            sticks.ended(rightOrigin, t: clock + 0.05, touch: 2)
                            rightDown = true
                        }
                    case .serve:
                        if tossedContact != w.id {
                            // Hold right thumb to toss, drag for spin/curve/float, and hold left thumb to aim!
                            tossedContact = w.id
                            sticks.began(rightOrigin, t: clock, touch: 2)
                            let shotOffsets: [CGPoint] = [CGPoint(x: 0, y: -40), CGPoint(x: -40, y: 0), CGPoint(x: 0, y: 40), CGPoint(x: 40, y: 0)]
                            let d = shotOffsets[(repIndex - 1) % shotOffsets.count]
                            sticks.moved(CGPoint(x: rightOrigin.x + d.x, y: rightOrigin.y + d.y), t: clock + 0.05, touch: 2)
                            rightDown = true
                            if useLeftThumb && !leftDown {
                                sticks.began(leftOrigin, t: clock + 0.02, touch: 1)
                                sticks.moved(CGPoint(x: leftOrigin.x - 35, y: leftOrigin.y - 35), t: clock + 0.05, touch: 1)
                                leftDown = true
                            }
                        } else if rightDown && client.realTime >= w.actTime {
                            sticks.ended(rightOrigin, t: actClock, touch: 2)
                            rightDown = false
                            if leftDown {
                                sticks.ended(leftOrigin, t: actClock + 0.02, touch: 1)
                                leftDown = false
                            }
                        }
                    case .set:
                        // Hold left thumb toward alternating hitters while tapping right thumb on green!
                        if useLeftThumb && !leftDown && client.realTime >= w.actTime - 0.55 {
                            sticks.began(leftOrigin, t: clock, touch: 1)
                            let d: CGPoint = repIndex % 2 == 0 ? CGPoint(x: -45, y: 0) : CGPoint(x: 0, y: -45)
                            sticks.moved(CGPoint(x: leftOrigin.x + d.x, y: leftOrigin.y + d.y), t: clock + 0.02, touch: 1)
                            leftDown = true
                        }
                        if !rightDown && client.realTime >= w.actTime {
                            sticks.began(rightOrigin, t: clock, touch: 2)
                            sticks.ended(rightOrigin, t: clock + 0.05, touch: 2)
                            rightDown = true
                            if leftDown {
                                sticks.ended(leftOrigin, t: clock + 0.06, touch: 1)
                                leftDown = false
                            }
                        }
                    case .attack:
                        // Hold left thumb to aim + hold right thumb (with shot direction) & release on green!
                        if useLeftThumb && !leftDown && client.realTime >= w.actTime - 0.55 {
                            sticks.began(leftOrigin, t: clock, touch: 1)
                            sticks.moved(CGPoint(x: leftOrigin.x + 35, y: leftOrigin.y - 35), t: clock + 0.02, touch: 1)
                            leftDown = true
                        }
                        if !rightDown && client.realTime >= w.actTime - 0.45 {
                            sticks.began(rightOrigin, t: clock, touch: 2)
                            let shotOffsets: [CGPoint] = [.zero, CGPoint(x: 0, y: -40), CGPoint(x: 0, y: 40), CGPoint(x: 40, y: 0)]
                            let d = shotOffsets[(repIndex - 1) % shotOffsets.count]
                            if d != .zero {
                                sticks.moved(CGPoint(x: rightOrigin.x + d.x, y: rightOrigin.y + d.y), t: clock + 0.03, touch: 2)
                            }
                            rightDown = true
                        } else if rightDown && client.realTime >= w.actTime {
                            sticks.ended(rightOrigin, t: actClock, touch: 2)
                            rightDown = false
                            if leftDown {
                                sticks.ended(leftOrigin, t: actClock + 0.02, touch: 1)
                                leftDown = false
                            }
                        }
                    case .block:
                        if !rightDown && client.realTime >= w.actTime {
                            sticks.began(rightOrigin, t: clock, touch: 2)
                            sticks.ended(rightOrigin, t: clock + 0.05, touch: 2)
                            rightDown = true
                            if leftDown {
                                sticks.ended(leftOrigin, t: clock + 0.06, touch: 1)
                                leftDown = false
                            }
                        }
                    default:
                        break
                    }
                } else {
                    if rightDown {
                        sticks.cancelAll()
                        rightDown = false
                        leftDown = false
                    }
                }

                if session.status.isComplete { break }
            }

            #expect(session.status.isComplete, "\(drillID) failed to complete through real twin-thumb stack: reps=\(session.status.repsCompleted)/\(session.status.spec.goalCount) subs=\(session.status.checkedSubs)")
        }
    }
}
