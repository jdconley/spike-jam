import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

/// Twin-thumb controls (left thumb = direction/aim, right thumb = shot selection + timing) on real
/// matches: what is sent, when, and how SpikeCore judges it.
@MainActor
@Suite struct ActionPadTests {
    private func canDump(_ s: GameState) -> Bool { s.pending.map { AimPad.canDump(s, contact: $0.id) } ?? false }

    // MARK: Serve

    /// Right thumb tosses and selects spin/float; left thumb aims zones. Every direction and serve
    /// type sends its zone and shot.
    @Test func serveTossesAndStrikes() {
        for (actDir, expectedShot) in [(nil, Shot.power), (.up, .power), (.left, .curveLeft),
                                       (.right, .curveRight), (.down, .float)] as [(PadDirection?, Shot)] {
            for d in PadDirection.allCases {
                let rig = PlayRig(.opening(.serve))
                let c = rig.w.id
                let toss = rig.now + 0.3
                rig.down(.action, at: toss)
                #expect(rig.sink.actions == [.press(contact: c)])
                #expect(rig.sink.sent[0].time == toss)
                if let actDir { rig.push(.action, actDir, at: toss + 0.35) }
                rig.down(.aim, at: toss + 0.3)
                rig.push(.aim, d, at: toss + 0.4)
                let want = AimPad.aim(.serve, shot: expectedShot, d, side: .home, rig.s)!
                #expect(rig.pad.choice == ActionPad.Choice(contact: c, kind: .serve, shot: expectedShot, actionDown: true,
                                                           actionDirection: actDir, aim: want, hitter: nil, dump: false, pushed: true))
                rig.up(.action, at: toss + Tuning.tossSeconds)
                #expect(rig.sink.actions.dropFirst() == [.release(contact: c, aim: want.spot, shot: expectedShot)])
                #expect(rig.sink.sent[1].time == toss + Tuning.tossSeconds)
                rig.go(for: 0.1)
                #expect(rig.judged[c] == .perfect)
            }
        }
    }

    /// Left thumb alone never tosses or strikes a serve; no left push uses AutoAim.
    @Test func serveWithoutAPush() {
        let rig = PlayRig(.opening(.serve))
        let c = rig.w.id
        // Aiming with left thumb alone doesn't toss.
        rig.down(.aim, at: rig.now + 0.05)
        rig.push(.aim, .upLeft, at: rig.now + 0.06)
        rig.up(.aim, at: rig.now + 0.08)
        #expect(rig.sink.actions.isEmpty)

        // Wait past aim release grace so AutoAim applies.
        let toss = rig.now + 0.3
        let want = AutoAim.aim(c, .serve, shot: .float, rig.s)!
        rig.down(.action, at: toss)
        rig.push(.action, .down, at: toss + 0.2)
        #expect(rig.pad.choice?.aim == want && rig.pad.choice?.pushed == false && rig.pad.choice?.shot == .float)
        rig.up(.action, at: toss + Tuning.tossSeconds)
        #expect(rig.sink.actions == [.press(contact: c), .release(contact: c, aim: want.spot, shot: .float)])
    }

    /// Letting go before the line leaves the toss up: press again and release on the ring.
    @Test func serveEarlyReleaseLeavesTheTossUp() {
        let rig = PlayRig(.opening(.serve))
        let c = rig.w.id, toss = rig.now + 0.2, ring = toss + Tuning.tossSeconds
        rig.down(.action, at: toss)
        rig.up(.action, at: ring - 0.251)
        #expect(rig.sink.actions == [.press(contact: c)])
        rig.down(.action, at: ring - 0.2)
        #expect(rig.sink.actions == [.press(contact: c)])
        rig.up(.action, at: ring)
        #expect(rig.sink.actions.count == 2)
        rig.go(for: 0.1)
        #expect(rig.judged[c] == .perfect)

        // Right on the line it's graded, and it was the only chance.
        let on = PlayRig(.opening(.serve))
        on.down(.action, at: on.now + 0.2)
        on.up(.action, at: on.now + Tuning.tossSeconds - 0.25)
        #expect(on.sink.actions.count == 2)
        on.go(for: 0.1)
        #expect(on.judged[c] == .early)
    }

    /// A toss never struck is WAY LATE, held or not.
    @Test func tossNeverStruckIsWayLate() {
        for held in [true, false] {
            let rig = PlayRig(.opening(.serve))
            let c = rig.w.id
            rig.down(.action, at: rig.now + 0.2)
            if !held { rig.up(.action, at: rig.now + 0.3) }
            rig.go(for: 1.4)
            #expect(rig.judged[c] == .wayLate)
            rig.up(.action, at: rig.now)
            #expect(rig.sink.actions == [.press(contact: c)])
        }
    }

    /// Only a fresh action press tosses: a thumb down from before the window doesn't.
    @Test func onlyAFreshPressTosses() {
        let rig = WindowRig()
        rig.update()
        rig.pad.down(.action, at: rig.clock(rig.s.time))
        rig.wait(30)
        let w = rig.open(.serve, 2, athlete: rig.s.lineups[0].server(), inTicks: 300)
        rig.wait(290)
        #expect(rig.sink.sent.isEmpty)
        rig.pad.up(.action, at: rig.clock(w.contactTime - 0.1))
        #expect(rig.sink.sent.isEmpty)
        rig.pad.down(.action, at: rig.clock(rig.s.time))
        #expect(rig.sink.actions == [.press(contact: ContactID(raw: 2))])
    }

    // MARK: Pass and dig

    /// Tapping anywhere (left or right half) within 250 ms of contact fires pass/dig on down.
    @Test func passTapIsTimedOnTheDown() {
        for kind in [TouchKind.receive, .dig] {
            for thumb in [PadThumb.action, .aim] {
                for off in [-0.25, -0.1, 0, 0.09] {
                    let rig = PlayRig(.opening(kind))
                    let w = rig.w
                    let t = rig.clock(w.contactTime, off)
                    guard t > rig.now else { continue }
                    rig.down(thumb, at: t)
                    #expect(rig.sink.actions == [.tap(contact: w.id)], "\(kind) \(thumb) \(off)")
                    #expect(rig.sink.sent.first?.time == t)
                    rig.up(thumb, at: t + 0.05)
                    #expect(rig.acts == [.tap(contact: w.id)])
                    rig.go(for: 0.2)
                    #expect(rig.judged[w.id] == TimingJudge.grade(inputTime: w.contactTime + off, contactTime: w.contactTime))
                }
            }
        }
    }

    /// Tapping anywhere (left or right half) cleanly plays set, attack, and an already-tossed serve,
    /// while dragging the left half still purely aims without firing on lift.
    @Test func tapAnywhereOnSetAttackAndTossedServe() {
        // Set: quick tap on left half fires AutoAim set at touch-down.
        do {
            let rig = PlayRig(.opening(.set))
            let w = rig.w, t = rig.clock(w.contactTime)
            rig.down(.aim, at: t)
            rig.up(.aim, at: t + 0.06)
            #expect(rig.sink.actions == [.tap(contact: w.id)])
            #expect(rig.sink.sent[0].time == t)
            rig.go(for: 0.2)
            #expect(rig.judged[w.id] == .perfect)
        }
        // Attack: quick tap on either half fires a full spike stamped at touch-down.
        for thumb in [PadThumb.aim, .action] {
            let rig = PlayRig(.opening(.attack))
            let w = rig.w, t = rig.clock(w.contactTime)
            let want = AutoAim.aim(w.id, .attack, shot: .power, rig.s)!
            rig.down(thumb, at: t)
            rig.up(thumb, at: t + 0.05)
            #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .power)], "\(thumb)")
            #expect(rig.sink.sent[0].time == t)
            rig.go(for: 0.2)
            #expect(rig.judged[w.id] == .perfect)
        }
        // Dragging the left half on attack still purely aims and never fires on lift.
        do {
            let rig = PlayRig(.opening(.attack))
            let w = rig.w, t = rig.clock(w.contactTime)
            rig.down(.aim, at: t - 0.08)
            rig.push(.aim, .upLeft, at: t - 0.06)
            rig.up(.aim, at: t - 0.01)
            #expect(rig.sink.sent.isEmpty)
        }
        // Serve: tap-to-toss, then tap either half on green to strike.
        for strikeThumb in [PadThumb.action, .aim] {
            let rig = PlayRig(.opening(.serve))
            let c = rig.w.id
            let toss = rig.now + 0.1
            rig.down(.action, at: toss)
            rig.up(.action, at: toss + 0.06)
            #expect(rig.sink.actions == [.press(contact: c)])
            let apex = toss + Tuning.tossSeconds
            rig.down(strikeThumb, at: apex)
            rig.up(strikeThumb, at: apex + 0.05)
            #expect(rig.sink.actions.count == 2, "\(strikeThumb)")
            rig.go(for: 0.2)
            #expect(rig.judged[c] == .perfect, "\(strikeThumb)")
        }
    }

    /// A press earlier than 250 ms is a hold: the release counts, unless much too early.
    @Test func passHeldIsTimedOnTheRelease() {
        let rig = PlayRig(.opening(.receive))
        let w = rig.w
        rig.down(.action, at: rig.clock(w.contactTime, -0.26))
        #expect(rig.sink.sent.isEmpty)
        rig.up(.action, at: rig.clock(w.contactTime, 0.03))
        #expect(rig.sink.actions == [.tap(contact: w.id)])
        #expect(rig.sink.sent[0].time == rig.clock(w.contactTime, 0.03))
        rig.go(for: 0.1)
        #expect(rig.judged[w.id] == .perfect)

        let safe = PlayRig(.opening(.receive))
        safe.down(.action, at: safe.clock(w.contactTime, -0.6))
        safe.up(.action, at: safe.clock(w.contactTime, -0.3))
        #expect(safe.sink.sent.isEmpty)
        safe.down(.action, at: safe.clock(w.contactTime, 0))
        #expect(safe.sink.actions == [.tap(contact: w.id)])
    }

    /// An action thumb already down when the window opens is a hold.
    @Test func thumbDownAsThePassOpensIsAHold() {
        let rig = WindowRig()
        rig.update()
        rig.pad.down(.action, at: rig.clock(rig.s.time))
        rig.wait(6)
        let w = rig.open(.dig, 3, athlete: rig.home(.z5), inTicks: 12)
        rig.wait(6)
        #expect(rig.sink.sent.isEmpty)
        rig.pad.up(.action, at: rig.clock(w.contactTime))
        #expect(rig.sink.actions == [.tap(contact: w.id)])
        #expect(rig.sink.sent[0].time == rig.clock(w.contactTime))
    }

    // MARK: Set

    /// Left thumb picks the hitter; right thumb taps on the ring to set.
    @Test func setGoesWhereItIsPushed() {
        var sent: Set<AthleteID> = []
        for d in PadDirection.allCases {
            let rig = PlayRig(.opening(.set, "good") { $0.notes.passQuality > 0.6 })
            let w = rig.w
            let map = AimPad.hitters(rig.s, team: .home)
            rig.down(.aim, at: rig.now + 0.1)
            rig.push(.aim, d, at: rig.now + 0.1)
            let lit = rig.pad.choice!
            #expect(lit.pushed && !lit.dump)
            #expect(lit.hitter == AimPad.pick(d, map))
            if let there = map[d] { #expect(lit.hitter == there) }
            let t = rig.clock(w.contactTime, -0.04)
            rig.down(.action, at: t)
            #expect(rig.sink.actions == [.setTo(contact: w.id, hitter: lit.hitter!)])
            #expect(rig.sink.sent[0].time == t)
            rig.go(for: 0.2)
            #expect(rig.judged[w.id] == .perfect)
            #expect(rig.s.pending?.athlete == lit.hitter || rig.events.contains { if case .erred = $0 { true } else { false } })
            sent.insert(lit.hitter!)
        }
        #expect(sent.count >= 3)
    }

    /// No left push uses AutoAim hitter; a plain tap never dumps.
    @Test func setWithoutAPush() {
        let rig = PlayRig(.opening(.set, "dump", where: canDump))
        let w = rig.w
        let auto = AutoAim.hitter(w.id, rig.s)!
        #expect(auto != w.athlete)
        #expect(rig.pad.choice?.hitter == auto && rig.pad.choice?.dump == false && rig.pad.choice?.pushed == false)
        rig.down(.action, at: rig.clock(w.contactTime))
        #expect(rig.sink.actions == [.tap(contact: w.id)])
        #expect(rig.pad.choice?.hitter == auto)
    }

    /// Holding action thumb and pushing down dumps to left thumb's spot (or AutoAim) when eligible.
    @Test func actionDownDumps() {
        for d in [nil] + PadDirection.allCases.map(Optional.some) {
            let rig = PlayRig(.opening(.set, "dump", where: canDump))
            let w = rig.w
            let want = AimPad.aim(.set, shot: .tip, d, side: .home, rig.s) ?? AutoAim.aim(w.id, .set, shot: .tip, rig.s)!
            let t = rig.clock(w.contactTime)
            rig.down(.action, at: t - 0.4)
            rig.push(.action, .down, at: t - 0.35)
            if let d {
                rig.down(.aim, at: t - 0.35)
                rig.push(.aim, d, at: t - 0.3)
            }
            #expect(rig.pad.choice == ActionPad.Choice(contact: w.id, kind: .set, shot: .tip, actionDown: true,
                                                       actionDirection: .down, aim: want, hitter: nil, dump: true, pushed: d != nil))
            rig.up(.action, at: t)
            #expect(rig.sink.actions == [.dump(contact: w.id, aim: want.spot)])
            rig.go(for: 0.1)
            #expect(rig.judged[w.id] == .perfect)
            #expect(rig.events.contains(.setCall(w.athlete!, .dump)))
        }
    }

    /// Where a dump isn't allowed, pushing down on action sets the lit hitter instead.
    @Test func actionDownWithoutADump() {
        let rig = PlayRig(.opening(.set, "no dump") { !canDump($0) })
        let w = rig.w
        let auto = AutoAim.hitter(w.id, rig.s)!
        rig.down(.action, at: rig.now + 0.1)
        rig.push(.action, .down, at: rig.now + 0.12)
        #expect(rig.pad.choice?.hitter == auto && rig.pad.choice?.dump == false && rig.pad.choice?.pushed == false)
        rig.up(.action, at: rig.clock(w.contactTime))
        #expect(rig.sink.actions == [.tap(contact: w.id)])
    }

    /// A hitter bailing the setter out can't be set to.
    @Test func bailOutSetterIsNotTheirOwnHitter() {
        let rig = WindowRig()
        let map = AimPad.hitters(rig.s, team: .home)
        let (d, setter) = map.sorted { $0.key.rawValue < $1.key.rawValue }[0]
        let w = rig.open(.set, 4, athlete: setter)
        rig.pad.down(.aim, at: rig.clock(w.contactTime - 0.5))
        rig.pad.push(.aim, d, at: rig.clock(w.contactTime - 0.4))
        let lit = rig.pad.choice?.hitter
        #expect(lit != nil && lit != setter)
        rig.pad.down(.action, at: rig.clock(w.contactTime))
        #expect(rig.sink.actions == [.setTo(contact: w.id, hitter: lit!)])
    }

    // MARK: Hit

    /// Left thumb aims the zone; right thumb picks the attack shot (neutral = spike, up = power tip,
    /// down = tip, left/right = down ball) and releases on the ring.
    @Test func hitGoesWhereItIsPushed() {
        var shots: Set<Shot> = []
        for (actDir, expectedShot) in [(nil, Shot.power), (.up, .powerTip), (.down, .tip),
                                       (.left, .downBall), (.right, .downBall)] as [(PadDirection?, Shot)] {
            for d in [nil, PadDirection.upLeft, .right, .down] as [PadDirection?] {
                let rig = PlayRig(.opening(.attack))
                let w = rig.w
                let want = AimPad.aim(.attack, shot: expectedShot, d, side: .home, rig.s) ?? AutoAim.aim(w.id, .attack, shot: expectedShot, rig.s)!
                let t = rig.clock(w.contactTime, 0.02)
                rig.down(.action, at: rig.now + 0.05)
                if let actDir { rig.push(.action, actDir, at: rig.now + 0.02) }
                if let d {
                    rig.down(.aim, at: rig.now + 0.02)
                    rig.push(.aim, d, at: rig.now + 0.02)
                }
                #expect(rig.pad.choice == ActionPad.Choice(contact: w.id, kind: .attack, shot: expectedShot, actionDown: true,
                                                           actionDirection: actDir, aim: want, hitter: nil, dump: false, pushed: d != nil))
                rig.up(.action, at: t)
                #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: expectedShot)])
                #expect(rig.sink.sent[0].time == t)
                rig.go(for: 0.2)
                #expect(rig.judged[w.id] == .perfect)
                shots.insert(expectedShot)
            }
        }
        #expect(shots == [.power, .powerTip, .tip, .downBall])
    }

    /// Lifting the left aim thumb slightly before releasing the right thumb keeps the aimed zone.
    @Test func aimReleaseGraceKeepsZone() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        rig.down(.aim, at: t - 0.4)
        rig.push(.aim, .upLeft, at: t - 0.35)
        rig.down(.action, at: t - 0.3)
        rig.up(.aim, at: t - 0.08)
        rig.up(.action, at: t)
        let want = AimPad.aim(.attack, shot: .power, .upLeft, side: .home, rig.s)!
        #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .power)])
    }

    /// Aiming a quick before the set goes up: thumbs down early count for the attack that opens.
    @Test func holdingEarlyCounts() throws {
        let rig = PlayRig(.opening(.set))
        let set = rig.w
        rig.down(.action, at: rig.clock(set.contactTime))
        rig.up(.action, at: rig.now + 0.02)
        rig.down(.aim, at: rig.now + 0.01)
        rig.push(.aim, .upRight, at: rig.now + 0.01)
        rig.down(.action, at: rig.now + 0.01)
        try #require(rig.go(upTo: 2) { rig.ownership.next?.kind == .attack })
        let w = rig.w
        let want = AimPad.aim(.attack, shot: .power, .upRight, side: .home, rig.s)!
        #expect(rig.pad.choice?.aim == want && rig.pad.choice?.pushed == true)
        rig.up(.action, at: rig.clock(w.contactTime))
        #expect(rig.sink.actions.last == .release(contact: w.id, aim: want.spot, shot: .power))
        rig.go(for: 0.1)
        #expect(rig.judged[w.id] == .perfect)
    }

    /// More than 250 ms early is safe for a set and a hit; nearer is graded.
    @Test func earlyReleaseIsSafe() {
        for kind in [TouchKind.set, .attack] {
            let rig = PlayRig(.opening(kind))
            let w = rig.w
            rig.down(.action, at: rig.now + 0.02)
            rig.up(.action, at: rig.clock(w.contactTime, -0.2505))
            #expect(rig.sink.sent.isEmpty)
            rig.down(.action, at: rig.clock(w.contactTime, -0.15))
            if kind == .attack {
                #expect(rig.sink.sent.isEmpty)
                rig.up(.action, at: rig.clock(w.contactTime))
            }
            #expect(rig.sink.actions.count == 1)
            rig.go(for: 0.25)
            #expect(rig.judged[w.id] == (kind == .attack ? .perfect : .early))

            let near = PlayRig(.opening(kind))
            near.down(.action, at: near.now + 0.02)
            near.up(.action, at: near.clock(w.contactTime, -0.2495))
            near.go(for: 0.4)
            #expect(near.judged[w.id] == .early)
        }
    }

    /// Never letting go is a miss: nothing is sent for it.
    @Test func neverLettingGoIsAMiss() {
        for kind in [TouchKind.receive, .set, .attack, .block] {
            let rig = PlayRig(.opening(kind))
            let w = rig.w
            rig.down(.action, at: rig.now + 0.02)
            rig.go(until: { rig.judged[w.id] != nil })
            #expect(rig.judged[w.id] == .miss, "\(kind)")
            #expect(rig.sink.sent.isEmpty)
        }
    }

    /// Direction changes on the action thumb in the last 50 ms before lift are ignored.
    @Test func liftLock() {
        for (off, counts) in [(-0.05, true), (-0.049, false)] {
            let rig = PlayRig(.opening(.attack))
            let w = rig.w, t = rig.clock(w.contactTime)
            rig.down(.action, at: rig.now + 0.02)
            rig.push(.action, .up, at: t - 0.2)
            rig.push(.action, .down, at: t + off)
            rig.up(.action, at: t)
            guard case .release(w.id, _, let shot)? = rig.sink.actions.first else {
                Issue.record("no swing")
                return
            }
            #expect(shot == (counts ? .tip : .powerTip), "\(off)")
        }
    }

    /// A light tick for each new direction on either thumb.
    @Test func directionTicks() {
        let rig = PlayRig(.opening(.attack))
        var ticks = 0
        rig.pad.onDirection = { ticks += 1 }
        rig.push(.aim, .left, at: rig.now)
        #expect(ticks == 0)
        rig.down(.aim, at: rig.now)
        rig.push(.aim, .left, at: rig.now)
        rig.push(.aim, .left, at: rig.now)
        #expect(ticks == 1)
        rig.push(.aim, .upLeft, at: rig.now)
        rig.push(.aim, nil, at: rig.now)
        #expect(ticks == 2)
    }

    /// Cancelling the action thumb sends nothing; cancelling a serve leaves the toss up.
    @Test func cancelSendsNothing() {
        for kind in [TouchKind.receive, .set, .attack, .block] {
            let rig = PlayRig(.opening(kind))
            let w = rig.w, t = rig.clock(w.actTime)
            rig.down(.action, at: rig.now + 0.01)
            rig.go(to: t - 0.05)
            rig.pad.cancel(.action)
            rig.up(.action, at: t - 0.02)
            #expect(rig.sink.sent.isEmpty, "\(kind)")
            rig.down(.action, at: t - 0.01)
            rig.up(.action, at: t)
            #expect(rig.sink.sent.count == 1)
        }
        let serve = PlayRig(.opening(.serve))
        let toss = serve.now + 0.1
        serve.down(.action, at: toss)
        serve.go(to: toss + 0.5)
        serve.pad.cancelAll()
        serve.down(.action, at: toss + 0.6)
        serve.up(.action, at: toss + Tuning.tossSeconds)
        #expect(serve.sink.actions.count == 2)
    }

    // MARK: One touch into the next

    /// A set held into the hit acts on the hit only.
    @Test func setHeldIntoTheHit() {
        let rig = WindowRig()
        let set = rig.open(.set, 4, athlete: rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home)))
        rig.pad.down(.action, at: rig.clock(rig.s.time))
        rig.wait(47)
        rig.closeAll()
        let hit = rig.open(.attack, 5, athlete: rig.home(.z4), inTicks: 60)
        rig.wait(55)
        #expect(rig.sink.sent.isEmpty)
        rig.pad.up(.action, at: rig.clock(hit.contactTime))
        #expect(rig.contacts() == [hit.id])
        #expect(rig.sink.sent[0].time == rig.clock(hit.contactTime))
        _ = set
    }

    /// A block held into the dig acts on the dig.
    @Test func blockHeldIntoTheDig() {
        var dug = false
        for n in 0..<8 where !dug {
            let rig = PlayRig(.opening(.block, "after \(n)") { $0.tick > n * 3000 })
            let block = rig.w
            rig.down(.action, at: rig.now + 0.01)
            guard rig.go(upTo: 3, until: { rig.ownership.next?.kind == .dig }) else { continue }
            dug = true
            let dig = rig.w
            #expect(rig.judged[block.id] == .miss)
            #expect(rig.sink.sent.isEmpty)
            let t = max(rig.now, rig.clock(dig.contactTime, -0.02))
            rig.up(.action, at: t)
            #expect(rig.sink.actions == [.tap(contact: dig.id)])
        }
        #expect(dug)
    }

    /// A tap past the block's attack isn't a jump.
    @Test func aTapPastTheBlockIsNoJump() {
        var tapped = 0
        for n in 0..<6 {
            let rig = PlayRig(.opening(.block, "past \(n)") { $0.tick > n * 2000 })
            let block = rig.w
            rig.go(until: block.contactTime + 0.01)
            guard rig.ownership.isOpen(block.id) else { continue }
            tapped += 1
            rig.down(.action, at: rig.now)
            #expect(rig.pad.choice?.kind != .block || rig.pad.choice?.contact != block.id)
            rig.up(.action, at: rig.now + 0.005)
            #expect(!rig.acts.contains(.block(contact: block.id)))
            rig.go(for: 1)
            #expect(rig.judged[block.id] == .miss)
        }
        #expect(tapped > 0)
    }

    // MARK: Block and the read

    /// While they pass or set, the left thumb reads their hitter; tapping the right thumb jumps.
    @Test func pushReadsAndTapBlocks() throws {
        let rig = PlayRig(.theirs(.set))
        let map = AimPad.reads(rig.s, against: .away)
        let targets = PadDirection.allCases.filter { map[$0] != nil }
        #expect(targets.count >= 2)
        rig.down(.aim, at: rig.now + 0.01)
        rig.push(.aim, targets[0], at: rig.now)
        #expect(rig.pad.choice?.hitter == map[targets[0]] && rig.pad.choice?.kind == .block)
        rig.go(for: 0.07)
        #expect(rig.reads == [.read(hitter: map[targets[0]]!)])
        rig.up(.aim, at: rig.now + 0.01)
        try #require(rig.go(upTo: 3) { rig.ownership.next?.kind == .block })
        let w = rig.w, t = rig.clock(w.actTime)
        rig.down(.action, at: t)
        #expect(rig.acts == [.block(contact: w.id)])
        rig.go(for: 0.1)
        #expect(rig.judged[w.id] == .perfect)
    }

    /// Away side: up is over the net for them too.
    @Test func awaySide() {
        let rig = PlayRig(.opening(.attack, side: .away))
        let w = rig.w, t = rig.clock(w.contactTime)
        rig.down(.aim, at: t - 0.3)
        rig.push(.aim, .up, at: t - 0.25)
        rig.down(.action, at: t - 0.25)
        rig.up(.action, at: t)
        guard case .release(w.id, let aim?, .power) = rig.sink.actions.last else {
            Issue.record("\(rig.sink.actions)")
            return
        }
        let spot = LocalFrame.toLocal(aim, team: .home)
        #expect(spot.d > 6 && abs(spot.l) < 1)
    }

    /// A new match numbers its contacts from the start again: they are new windows.
    @Test func resetForgetsTheLastMatch() {
        let rig = WindowRig()
        let w = rig.open(.dig, 3, athlete: rig.home(.z5))
        rig.pad.down(.action, at: rig.clock(w.contactTime))
        #expect(rig.sink.sent.count == 1)
        rig.ownership.reset()
        rig.pad.reset()
        let again = rig.open(.dig, 3, athlete: rig.home(.z5))
        rig.pad.down(.action, at: rig.clock(again.contactTime))
        #expect(rig.sink.sent.count == 2)
    }

    /// A natural 120 ms attack tap landing right on green (or +30 ms) lifts past 100 ms but still
    /// stamps at touch-down and grades PERFECT instead of being killed by graceWindow.
    @Test func attackTapAndLateHoldReleaseGradeCleanly() {
        // Natural 120 ms tap starting 25 ms past contact: lifts at +145 ms, still PERFECT!
        do {
            let rig = PlayRig(.opening(.attack))
            let w = rig.w
            let downAt = rig.clock(w.contactTime, 0.025)
            rig.down(.aim, at: downAt - 0.35)
            rig.push(.aim, .upLeft, at: downAt - 0.30)
            rig.down(.action, at: downAt)
            rig.up(.action, at: downAt + 0.120)
            let want = AimPad.aim(.attack, shot: .power, .upLeft, side: .home, rig.s)!
            #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .power)])
            #expect(rig.sink.sent[0].time == downAt)
            rig.go(for: 0.3)
            #expect(rig.judged[w.id] == .perfect)
        }
        // Hold-and-release slightly late (+125 ms, inside goodWindow 145 ms): grades GOOD, not MISS!
        do {
            let rig = PlayRig(.opening(.attack))
            let w = rig.w
            let t = rig.clock(w.contactTime)
            rig.down(.aim, at: t - 0.35)
            rig.push(.aim, .right, at: t - 0.30)
            rig.down(.action, at: t - 0.30)
            rig.push(.action, .up, at: t - 0.20)
            rig.up(.action, at: t + 0.125)
            let want = AimPad.aim(.attack, shot: .powerTip, .right, side: .home, rig.s)!
            #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .powerTip)])
            rig.go(for: 0.3)
            #expect(rig.judged[w.id] == .good)
        }
    }
}

@MainActor
@Suite struct ArcadeTests {
    @Test func eitherThumbCanTossAndHit() {
        for early in [0.0, ActionPad.earlyLine] {
            let rig = PlayRig(.opening(.serve))
            rig.pad.arcade = true
            let id = rig.w.id, toss = rig.now + 0.2
            rig.down(.aim, at: toss)
            rig.up(.aim, at: toss + 0.06)
            let hit = toss + Tuning.tossSeconds - early
            rig.down(.action, at: hit)
            rig.up(.action, at: hit + 0.04)
            rig.down(.aim, at: hit + 0.05)
            rig.go(for: 0.4)
            #expect(rig.sink.actions.count == 2)
            #expect(rig.judged[id] == (early == 0 ? Grade.perfect : Grade.good))
        }
    }

    @Test func idlePlayerGetsATossBeforeTheServeClockExpires() {
        let rig = PlayRig(.opening(.serve))
        rig.pad.arcade = true
        let id = rig.w.id
        rig.go(for: Tuning.serveClock - Tuning.tossSeconds)
        #expect(rig.sink.actions == [.press(contact: id)])
        #expect(rig.s.serveToss != nil)
    }

    /// Every tap answers: the toss, a tap with the ring still wide open, and a tap at nothing. A tap at the ball
    /// doesn't, as the touch has its own haptic.
    @Test func everyTapAnswers() {
        let rig = PlayRig(.opening(.serve))
        rig.pad.arcade = true
        var answers: [ActionPad.Answer] = []
        rig.pad.onAnswer = { answers.append($0) }
        let toss = rig.now + 0.2
        rig.down(.action, at: toss)
        #expect(answers == [.toss])
        rig.down(.action, at: toss + Tuning.tossSeconds - ActionPad.earlyLine - 0.1)
        #expect(answers == [.toss, .early] && rig.sink.actions.count == 1)
        rig.down(.action, at: toss + Tuning.tossSeconds)
        #expect(answers.count == 2 && rig.sink.actions.count == 2)
        rig.down(.action, at: toss + Tuning.tossSeconds + 0.05)
        #expect(answers == [.toss, .early, .early] && rig.sink.actions.count == 2)
    }

    /// One tap at the front of green is kept for GOOD. The same tap in a string of them is EARLY.
    @Test func hammeringTheScreenIsJudgedWhenItLands() {
        for mashing in [false, true] {
            let rig = PlayRig(.opening(.serve))
            rig.pad.arcade = true
            let id = rig.w.id, toss = rig.now + 0.2
            rig.down(.action, at: toss)
            let hit = toss + Tuning.tossSeconds - 0.2
            if mashing { rig.down(.action, at: hit - 0.15) }
            rig.down(.action, at: hit)
            rig.go(for: 0.4)
            #expect(rig.judged[id] == (mashing ? .early : .good))
        }
    }

    @Test func bestComboIsKept() throws {
        let name = "arcade-best-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(ArcadeBest.record(6, in: defaults) == nil)
        #expect(ArcadeBest.record(9, in: defaults) == 6)
        #expect(ArcadeBest.record(4, in: defaults) == 9)
        #expect(ArcadeBest.record(0, in: defaults) == 9)
    }

    @Test func streakCountsOnlyCleanTouches() {
        var combo = ArcadeCombo()
        for grade in [Grade.good, .perfect, .miss, .good] { combo.record(grade) }
        #expect(combo.current == 1 && combo.best == 2 && combo.perfects == 1)
    }

    /// Only react to visible cues, with a 200ms reaction time and no volleyball decisions.
    @Test(arguments: GameType.allCases)
    func playOnGreen(game: GameType) {
        let settings = StartChoices(gameType: game).arcadeSettings(seed: 21)
        #expect(settings.gameType == game && settings.pointsToWin == 5 && settings.winBy == 1)
        let client = LocalClientLoop(state: GameState(settings: settings, humans: [HumanSlot(id: soloHuman, team: .home, pick: .ball)]))
        let ownership = HumanOwnership(human: soloHuman, side: .home)
        let hud = HUDModel(human: soloHuman, ownership: ownership)
        let view = ScreenProjector(shot: CameraDirector.wideSideline, size: CGSize(width: 874, height: 402))
        let pad = ActionPad(human: soloHuman, ownership: ownership) { action, time in
            client.send(PlayerInput(human: soloHuman, tick: 0, action: action), at: time)
        }
        hud.arcade = true
        pad.arcade = true
        var cue = 0
        var lit = 0, wasHot = false
        var grades: [Grade] = []
        for frame in 0..<(300 * 60) {
            let now = Double(frame) / 60
            let events = client.advance(to: now)
            let s = client.current
            ownership.observe(events, in: s)
            pad.update(s, time: client.realTime, now: now)
            if case .huddle = s.phase, !hud.readyTapped {
                hud.readyTapped = true
                client.send(PlayerInput(human: soloHuman, tick: 0, action: .ready), at: now)
            }
            hud.update(.init(live: s, events: events, time: client.realTime, view: view, choice: pad.choice))
            if hud.isHot, !wasHot {
                lit += 1
                #expect(hud.flashes.contains { $0.text == HUDModel.fireWord && $0.hot })
                #expect(hud.combo.current == Tuning.comboFire)
            }
            wasHot = hud.isHot
            for case .judged(let contact, let grade) in events where ownership.window(contact) != nil {
                grades.append(grade)
            }
            cue = hud.tapNow || hud.serveReady != nil ? cue + 1 : 0
            if cue == 13 {
                pad.down(.aim, at: now)
                pad.up(.aim, at: now)
            }
            if s.phase == .matchOver { break }
        }
        #expect(client.current.phase == .matchOver)
        #expect(max(hud.score.home, hud.score.away) == 5)
        #expect(hud.combo.best >= 3)
        // Every touch was clean, so the team caught fire on the way, once, and said so at the touch.
        #expect(settings.comboFire == Tuning.comboFire && hud.fireAt == Tuning.comboFire && hud.score.pointsToWin == 5)
        #expect(lit == (grades.count >= Tuning.comboFire ? 1 : 0) && hud.isHot == (lit == 1))
        #expect(grades.count >= 5)
        #expect(grades.allSatisfy { $0 == .perfect || $0 == .good }, "\(grades)")
        hud.startOver()
        #expect(hud.combo == ArcadeCombo() && !hud.isHot)
    }
}
