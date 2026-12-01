import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

/// Thumbs to actions (thumb controls spec §1), on real matches: what is sent, when, and how
/// SpikeCore judges it.
@MainActor
@Suite struct ActionPadTests {
    private func isClose(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    private func canDump(_ s: GameState) -> Bool { s.pending.map { AimPad.canDump(s, contact: $0.id) } ?? false }

    // MARK: Serve

    /// Press tosses, push aims, let go on the ring: a jump serve with the power thumb, a float with
    /// the soft one. Every direction sends its zone.
    @Test func serveTossesAndStrikes() {
        for thumb in [PadThumb.power, .soft] {
            for d in PadDirection.allCases {
                let rig = PlayRig(.opening(.serve))
                let c = rig.w.id
                let toss = rig.now + 0.3
                rig.down(thumb, at: toss)
                #expect(rig.sink.actions == [.press(contact: c)])
                #expect(rig.sink.sent[0].time == toss)
                rig.push(thumb, d, at: toss + 0.4)
                let want = AimPad.aim(.serve, thumb, d, side: .home, rig.s)!
                #expect(rig.pad.choice == ActionPad.Choice(contact: c, kind: .serve, thumb: thumb, aim: want, hitter: nil,
                                                           dump: false, pushed: true))
                rig.up(thumb, at: toss + Tuning.tossSeconds)
                #expect(rig.sink.actions.dropFirst() == [.release(contact: c, aim: want.spot, shot: want.shot)])
                #expect(rig.sink.sent[1].time == toss + Tuning.tossSeconds)
                #expect((want.shot == .power) == (thumb == .power))
                rig.go(for: 0.1)
                #expect(rig.judged[c] == .perfect)
            }
        }
    }

    /// No push sends the AI's choice, the one lit from before the press.
    @Test func serveWithoutAPush() {
        for thumb in [PadThumb.power, .soft] {
            let rig = PlayRig(.opening(.serve))
            let c = rig.w.id
            #expect(rig.pad.choice?.thumb == nil && rig.pad.choice?.aim == AutoAim.aim(c, .serve, .power, rig.s))
            let want = AutoAim.aim(c, .serve, thumb, rig.s)!
            rig.down(thumb, at: rig.now + 0.1)
            #expect(rig.pad.choice?.aim == want && rig.pad.choice?.pushed == false)
            rig.up(thumb, at: rig.now + Tuning.tossSeconds)
            #expect(rig.sink.actions == [.press(contact: c), .release(contact: c, aim: want.spot, shot: want.shot)])
        }
    }

    /// Letting go before the line leaves the toss up: press again and release on the ring.
    @Test func serveEarlyReleaseLeavesTheTossUp() {
        let rig = PlayRig(.opening(.serve))
        let c = rig.w.id, toss = rig.now + 0.2, ring = toss + Tuning.tossSeconds
        rig.down(.power, at: toss)
        rig.up(.power, at: ring - 0.251)
        #expect(rig.sink.actions == [.press(contact: c)])
        rig.down(.power, at: ring - 0.2)
        #expect(rig.sink.actions == [.press(contact: c)])
        rig.up(.power, at: ring)
        #expect(rig.sink.actions.count == 2)
        rig.go(for: 0.1)
        #expect(rig.judged[c] == .perfect)

        // Right on the line it's graded, and it was the only chance.
        let on = PlayRig(.opening(.serve))
        on.down(.power, at: on.now + 0.2)
        on.up(.power, at: on.now + Tuning.tossSeconds - 0.25)
        #expect(on.sink.actions.count == 2)
        on.go(for: 0.1)
        #expect(on.judged[c] == .early)
    }

    /// A toss never struck is WAY LATE, held or not.
    @Test func tossNeverStruckIsWayLate() {
        for held in [true, false] {
            let rig = PlayRig(.opening(.serve))
            let c = rig.w.id
            rig.down(.soft, at: rig.now + 0.2)
            if !held { rig.up(.soft, at: rig.now + 0.3) }
            rig.go(for: 1.4)
            #expect(rig.judged[c] == .wayLate)
            rig.up(.soft, at: rig.now)
            #expect(rig.sink.actions == [.press(contact: c)])
        }
    }

    /// The kind is the thumb that strikes, not the one that tossed.
    @Test func serveStruckWithTheOtherThumb() {
        for (toss, strike) in [(PadThumb.power, PadThumb.soft), (.soft, .power)] {
            // Let go of the tossing thumb first, or after.
            for swap in [true, false] {
                let rig = PlayRig(.opening(.serve))
                let c = rig.w.id, t = rig.now + 0.2
                rig.down(toss, at: t)
                if swap { rig.up(toss, at: t + 0.3) }
                rig.down(strike, at: t + 0.5)
                rig.push(strike, .upLeft, at: t + 0.6)
                rig.up(strike, at: t + 1)
                rig.up(toss, at: t + 1.05)
                let want = AimPad.aim(.serve, strike, .upLeft, side: .home, rig.s)!
                #expect(rig.sink.actions == [.press(contact: c), .release(contact: c, aim: want.spot, shot: want.shot)])
                #expect((want.shot == .power) == (strike == .power))
            }
        }
    }

    /// Only a fresh press tosses: a thumb down from before the window doesn't, and lifting it
    /// doesn't strike anything.
    @Test func onlyAFreshPressTosses() {
        let rig = WindowRig()
        rig.update()
        rig.pad.down(.power, at: rig.clock(rig.s.time))
        rig.wait(30)
        let w = rig.open(.serve, 2, athlete: rig.s.lineups[0].server(), inTicks: 300)
        // Lifted as the serve clock runs out, when it would be on time for a touch.
        rig.wait(290)
        #expect(rig.sink.sent.isEmpty)
        rig.pad.up(.power, at: rig.clock(w.contactTime - 0.1))
        #expect(rig.sink.sent.isEmpty)
        // The other thumb, or the same one again, does.
        rig.pad.down(.power, at: rig.clock(rig.s.time))
        #expect(rig.sink.actions == [.press(contact: ContactID(raw: 2))])
        // A second press doesn't toss again.
        rig.pad.down(.soft, at: rig.clock(rig.s.time) + 0.1)
        #expect(rig.sink.sent.count == 1)
    }

    // MARK: Pass and dig

    /// Either thumb: a press within 250 ms of the contact is timed as it goes down, and lifting it
    /// sends nothing more.
    @Test func passTapIsTimedOnTheDown() {
        for kind in [TouchKind.receive, .dig] {
            for thumb in [PadThumb.power, .soft] {
                for off in [-0.25, -0.1, 0, 0.09] {
                    let rig = PlayRig(.opening(kind))
                    let w = rig.w
                    let t = rig.clock(w.contactTime, off)
                    guard t > rig.now else { continue }
                    rig.down(thumb, at: t)
                    #expect(rig.sink.actions == [.tap(contact: w.id)], "\(kind) \(off)")
                    #expect(rig.sink.sent.first?.time == t)
                    rig.up(thumb, at: t + 0.05)
                    #expect(rig.acts == [.tap(contact: w.id)])
                    rig.go(for: 0.2)
                    #expect(rig.judged[w.id] == TimingJudge.grade(inputTime: w.contactTime + off, contactTime: w.contactTime))
                }
            }
        }
    }

    /// A press earlier than that is a hold: the release counts, unless it's much too early, after
    /// which another press works.
    @Test func passHeldIsTimedOnTheRelease() {
        let rig = PlayRig(.opening(.receive))
        let w = rig.w
        rig.down(.soft, at: rig.clock(w.contactTime, -0.26))
        #expect(rig.sink.sent.isEmpty)
        rig.up(.soft, at: rig.clock(w.contactTime, 0.03))
        #expect(rig.sink.actions == [.tap(contact: w.id)])
        #expect(rig.sink.sent[0].time == rig.clock(w.contactTime, 0.03))
        rig.go(for: 0.1)
        #expect(rig.judged[w.id] == .perfect)

        let safe = PlayRig(.opening(.receive))
        safe.down(.power, at: safe.clock(w.contactTime, -0.6))
        safe.up(.power, at: safe.clock(w.contactTime, -0.3))
        #expect(safe.sink.sent.isEmpty)
        safe.down(.power, at: safe.clock(w.contactTime, 0))
        #expect(safe.sink.actions == [.tap(contact: w.id)])
    }

    /// A thumb already down when the window opens is a hold, however late it opens.
    @Test func thumbDownAsThePassOpensIsAHold() {
        let rig = WindowRig()
        rig.update()
        rig.pad.down(.power, at: rig.clock(rig.s.time))
        rig.wait(6)
        let w = rig.open(.dig, 3, athlete: rig.home(.z5), inTicks: 12)
        rig.wait(6)
        #expect(rig.sink.sent.isEmpty)
        rig.pad.up(.power, at: rig.clock(w.contactTime))
        #expect(rig.sink.actions == [.tap(contact: w.id)])
        #expect(rig.sink.sent[0].time == rig.clock(w.contactTime))
    }

    // MARK: Set

    /// The right thumb pushes toward a hitter: what is lit is what is sent, for every direction.
    @Test func setGoesWhereItIsPushed() {
        var sent: Set<AthleteID> = []
        for d in PadDirection.allCases {
            let rig = PlayRig(.opening(.set, "good") { $0.notes.passQuality > 0.6 })
            let w = rig.w
            let map = AimPad.hitters(rig.s, team: .home)
            rig.down(.power, at: rig.now + 0.1)
            rig.push(.power, d, at: rig.now + 0.1)
            let lit = rig.pad.choice!
            #expect(lit.pushed && !lit.dump && lit.thumb == .power)
            #expect(lit.hitter == AimPad.pick(d, map))
            if let there = map[d] { #expect(lit.hitter == there) }
            let t = rig.clock(w.contactTime, -0.04)
            rig.up(.power, at: t)
            #expect(rig.sink.actions == [.setTo(contact: w.id, hitter: lit.hitter!)])
            #expect(rig.sink.sent[0].time == t)
            rig.go(for: 0.2)
            #expect(rig.judged[w.id] == .perfect)
            #expect(rig.s.pending?.athlete == lit.hitter || rig.events.contains { if case .erred = $0 { true } else { false } })
            sent.insert(lit.hitter!)
        }
        #expect(sent.count >= 3)
    }

    /// No push is the AI's hitter, lit as the window opens; a right thumb never dumps.
    @Test func setWithoutAPush() {
        let rig = PlayRig(.opening(.set, "dump", where: canDump))
        let w = rig.w
        let auto = AutoAim.hitter(w.id, rig.s)!
        #expect(auto != w.athlete)
        #expect(rig.pad.choice == ActionPad.Choice(contact: w.id, kind: .set, thumb: nil, aim: nil, hitter: auto, dump: false,
                                                   pushed: false))
        rig.play(.power, nil, at: rig.clock(w.contactTime))
        #expect(rig.sink.actions == [.tap(contact: w.id)])
        // What was chosen stays lit.
        #expect(rig.pad.choice?.hitter == auto && rig.pad.choice?.thumb == .power)
    }

    /// The left thumb dumps to a spot when that's allowed, and no push is the AI's spot.
    @Test func softSetDumps() {
        for d in [nil] + PadDirection.allCases.map(Optional.some) {
            let rig = PlayRig(.opening(.set, "dump", where: canDump))
            let w = rig.w
            let want = AimPad.aim(.set, .soft, d, side: .home, rig.s) ?? AutoAim.aim(w.id, .set, .soft, rig.s)!
            let t = rig.clock(w.contactTime)
            rig.down(.soft, at: t - 0.4)
            if let d { rig.push(.soft, d, at: t - 0.3) }
            #expect(rig.pad.choice == ActionPad.Choice(contact: w.id, kind: .set, thumb: .soft, aim: want, hitter: nil, dump: true,
                                                       pushed: d != nil))
            rig.up(.soft, at: t)
            #expect(rig.sink.actions == [.dump(contact: w.id, aim: want.spot)])
            rig.go(for: 0.1)
            #expect(rig.judged[w.id] == .perfect)
            #expect(rig.events.contains(.setCall(w.athlete!, .dump)))
        }
    }

    /// Where a dump isn't allowed, the left thumb sets the AI's choice, pushed or not.
    @Test func softSetWithoutADump() {
        for d in [nil, PadDirection.left, .down] {
            let rig = PlayRig(.opening(.set, "no dump") { !canDump($0) })
            let w = rig.w
            let auto = AutoAim.hitter(w.id, rig.s)!
            rig.down(.soft, at: rig.now + 0.1)
            if let d { rig.push(.soft, d, at: rig.now) }
            #expect(rig.pad.choice?.hitter == auto && rig.pad.choice?.dump == false && rig.pad.choice?.pushed == false)
            #expect(rig.pad.choice?.aim == nil)
            rig.up(.soft, at: rig.clock(w.contactTime))
            #expect(rig.sink.actions == [.tap(contact: w.id)])
            // They get it (or it's mishandled).
            rig.go(for: 0.1)
            #expect(rig.s.pending?.athlete == auto || rig.s.pending?.kind != .attack)
        }
    }

    /// A hitter bailing the setter out can't be set to: the push lands on someone else, who gets it.
    @Test func bailOutSetterIsNotTheirOwnHitter() {
        let rig = WindowRig()
        let map = AimPad.hitters(rig.s, team: .home)
        let (d, setter) = map.sorted { $0.key.rawValue < $1.key.rawValue }[0]
        let w = rig.open(.set, 4, athlete: setter)
        rig.pad.down(.power, at: rig.clock(w.contactTime - 0.5))
        rig.pad.push(.power, d, at: rig.clock(w.contactTime - 0.4))
        let lit = rig.pad.choice?.hitter
        #expect(lit != nil && lit != setter)
        rig.pad.up(.power, at: rig.clock(w.contactTime))
        #expect(rig.sink.actions == [.setTo(contact: w.id, hitter: lit!)])
    }

    // MARK: Hit

    /// The right thumb kills to the lit zone, the left one tips, rolls or tools.
    @Test func hitGoesWhereItIsPushed() {
        var shots: Set<Shot> = []
        for thumb in [PadThumb.power, .soft] {
            for d in [nil] + PadDirection.allCases.map(Optional.some) {
                let rig = PlayRig(.opening(.attack))
                let w = rig.w
                let want = AimPad.aim(.attack, thumb, d, side: .home, rig.s) ?? AutoAim.aim(w.id, .attack, thumb, rig.s)!
                let t = rig.clock(w.contactTime, 0.02)
                rig.down(thumb, at: rig.now + 0.1)
                if let d { rig.push(thumb, d, at: rig.now) }
                #expect(rig.pad.choice == ActionPad.Choice(contact: w.id, kind: .attack, thumb: thumb, aim: want, hitter: nil,
                                                           dump: false, pushed: d != nil))
                rig.up(thumb, at: t)
                #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: want.shot)])
                #expect(rig.sink.sent[0].time == t)
                rig.go(for: 0.2)
                #expect(rig.judged[w.id] == .perfect)
                shots.insert(want.shot)
                if thumb == .power { #expect(want.shot == .power) }
                if thumb == .soft, let d, [.down, .downLeft, .downRight].contains(d) { #expect(want.shot == .tool) }
            }
        }
        #expect(shots == [.power, .tip, .roll, .tool])
    }

    /// The choice with no push stays put while the ball is on its way.
    @Test func autoChoiceStaysPut() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w
        rig.down(.power, at: rig.now + 0.02)
        let lit = rig.pad.choice
        rig.go(until: { rig.now >= rig.clock(w.contactTime) })
        #expect(rig.pad.choice == lit && lit?.aim != nil)
        // It's also what the release sends.
        rig.up(.power, at: rig.now)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: lit!.aim!.spot, shot: .power)])
    }

    /// Aiming a quick before the set goes up: a thumb down and pushed early is the hold for the
    /// attack that opens.
    @Test func holdingEarlyCounts() throws {
        let rig = PlayRig(.opening(.set))
        let set = rig.w
        rig.play(.soft, nil, at: rig.clock(set.contactTime), hold: 0.3)
        // Nothing of theirs is open yet: the set is on its way.
        rig.down(.power, at: rig.now)
        rig.push(.power, .upRight, at: rig.now + 0.01)
        try #require(rig.go(upTo: 2) { rig.ownership.next?.kind == .attack })
        let w = rig.w
        let want = AimPad.aim(.attack, .power, .upRight, side: .home, rig.s)!
        #expect(rig.pad.choice?.aim == want && rig.pad.choice?.pushed == true)
        #expect(rig.sink.actions.count == 1)
        rig.up(.power, at: rig.clock(w.contactTime))
        #expect(rig.sink.actions.last == .release(contact: w.id, aim: want.spot, shot: .power))
        rig.go(for: 0.1)
        #expect(rig.judged[w.id] == .perfect)
    }

    /// More than 250 ms early is safe for a set and a hit too; nearer is graded.
    @Test func earlyReleaseIsSafe() {
        for kind in [TouchKind.set, .attack] {
            let rig = PlayRig(.opening(kind))
            let w = rig.w
            rig.down(.power, at: rig.now + 0.02)
            rig.up(.power, at: rig.clock(w.contactTime, -0.2505))
            #expect(rig.sink.sent.isEmpty)
            rig.down(.power, at: rig.clock(w.contactTime, -0.15))
            rig.up(.power, at: rig.clock(w.contactTime))
            #expect(rig.sink.actions.count == 1)
            rig.go(for: 0.1)
            #expect(rig.judged[w.id] == .perfect)

            let near = PlayRig(.opening(kind))
            near.down(.power, at: near.now + 0.02)
            near.up(.power, at: near.clock(w.contactTime, -0.2495))
            near.go(for: 0.4)
            #expect(near.judged[w.id] == .early)
        }
    }

    /// A quick tap inside the line is a strike timed on the up.
    @Test func quickTapStrikesOnTheUp() {
        for kind in [TouchKind.set, .attack] {
            let rig = PlayRig(.opening(kind))
            let w = rig.w
            rig.down(.power, at: rig.clock(w.contactTime, -0.2))
            #expect(rig.sink.sent.isEmpty)
            rig.up(.power, at: rig.clock(w.contactTime, -0.12))
            #expect(rig.sink.sent.count == 1 && rig.sink.sent[0].time == rig.clock(w.contactTime, -0.12))
        }
    }

    /// Never letting go is a miss: nothing is sent for it.
    @Test func neverLettingGoIsAMiss() {
        for kind in [TouchKind.receive, .set, .attack, .block] {
            let rig = PlayRig(.opening(kind))
            let w = rig.w
            rig.down(.power, at: rig.now + 0.02)
            rig.go(until: { rig.judged[w.id] != nil })
            #expect(rig.judged[w.id] == .miss, "\(kind)")
            #expect(rig.sink.sent.isEmpty)
        }
    }

    /// Letting go inside the grace still plays the touch; after it, nothing is sent.
    @Test func lateRelease() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w
        rig.down(.power, at: rig.now + 0.02)
        rig.up(.power, at: rig.clock(w.contactTime, 0.07))
        rig.go(for: 0.1)
        #expect(rig.judged[w.id] == .good)

        let after = PlayRig(.opening(.attack))
        after.down(.power, at: after.now + 0.02)
        after.up(.power, at: after.clock(w.contactTime, 0.15))
        #expect(after.sink.sent.isEmpty)
    }

    /// Direction changes in the last 50 ms before the lift are ignored.
    @Test func liftLock() {
        for (off, counts) in [(-0.05, true), (-0.049, false)] {
            let rig = PlayRig(.opening(.attack))
            let w = rig.w, t = rig.clock(w.contactTime)
            rig.down(.power, at: rig.now + 0.02)
            rig.push(.power, .left, at: t - 0.2)
            rig.push(.power, .upRight, at: t + off)
            rig.up(.power, at: t)
            let want = AimPad.aim(.attack, .power, counts ? .upRight : .left, side: .home, rig.s)!
            #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .power)], "\(off)")
        }
        // Back to the center in time is no push; at the last moment it's still the push.
        for (off, d) in [(-0.1, nil), (-0.02, PadDirection.left)] as [(Double, PadDirection?)] {
            let rig = PlayRig(.opening(.attack))
            let w = rig.w, t = rig.clock(w.contactTime)
            rig.down(.power, at: rig.now + 0.02)
            rig.push(.power, .left, at: t - 0.2)
            rig.push(.power, nil, at: t + off)
            rig.up(.power, at: t)
            let want = AimPad.aim(.attack, .power, d, side: .home, rig.s) ?? AutoAim.aim(w.id, .attack, .power, rig.s)!
            #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .power)])
        }
        // Nothing but a late push: no push.
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        rig.down(.power, at: t - 0.1)
        rig.push(.power, .left, at: t - 0.03)
        rig.up(.power, at: t)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: AutoAim.aim(w.id, .attack, .power, rig.s)!.spot, shot: .power)])
    }

    /// A light tick for each new direction, from the thumb that's down.
    @Test func directionTicks() {
        let rig = PlayRig(.opening(.attack))
        var ticks = 0
        rig.pad.onDirection = { ticks += 1 }
        rig.push(.power, .left, at: rig.now) // not down
        #expect(ticks == 0)
        rig.down(.power, at: rig.now)
        rig.push(.power, .left, at: rig.now)
        rig.push(.power, .left, at: rig.now)
        #expect(ticks == 1)
        rig.push(.power, .upLeft, at: rig.now)
        rig.push(.power, nil, at: rig.now)
        #expect(ticks == 2)
    }

    // MARK: Two thumbs

    /// Switching thumbs is a fake: the newest thumb's kind wins and its release strikes. Kill to
    /// tip, and set to dump.
    @Test func newestThumbWins() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        rig.down(.power, at: rig.now + 0.02)
        rig.push(.power, .upLeft, at: rig.now)
        #expect(rig.pad.choice?.aim?.shot == .power)
        rig.down(.soft, at: t - 0.2)
        rig.push(.soft, .left, at: t - 0.15)
        let tip = AimPad.aim(.attack, .soft, .left, side: .home, rig.s)!
        #expect(rig.pad.choice?.aim == tip && rig.pad.choice?.thumb == .soft)
        rig.up(.soft, at: t)
        // The kill's thumb, lifted after, is nothing.
        rig.up(.power, at: t + 0.02)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: tip.spot, shot: .tip)])

        let dump = PlayRig(.opening(.set, "dump", where: canDump))
        let set = dump.w, s = dump.clock(set.contactTime)
        dump.down(.power, at: s - 0.5)
        dump.push(.power, .left, at: s - 0.45)
        #expect(dump.pad.choice?.hitter != nil)
        dump.down(.soft, at: s - 0.2)
        dump.up(.soft, at: s)
        dump.up(.power, at: s + 0.01)
        #expect(dump.sink.actions == [.dump(contact: set.id, aim: AutoAim.aim(set.id, .set, .soft, dump.s)?.spot)])
    }

    /// Review Focus 2: lifted in either order it's one action, the newest thumb's.
    @Test func oneActionInEitherOrder() {
        for olderFirst in [true, false] {
            for kind in [TouchKind.set, .attack, .block] {
                let rig = PlayRig(.opening(kind))
                let w = rig.w, t = rig.clock(w.actTime)
                rig.down(.power, at: rig.now + 0.01)
                rig.down(.soft, at: rig.now + 0.02)
                rig.up(olderFirst ? .power : .soft, at: t - 0.03)
                #expect(rig.sink.sent.count == (olderFirst ? 0 : 1), "\(kind)")
                rig.up(olderFirst ? .soft : .power, at: t)
                #expect(rig.sink.sent.count == 1)
                #expect(rig.sink.sent[0].time == (olderFirst ? t : t - 0.03))
                if kind == .attack, case .release(_, _, let shot) = rig.sink.actions[0] { #expect(shot == .tip) }
                // Nor does anything after that act on the same window.
                rig.down(.power, at: t + 0.01)
                rig.up(.power, at: t + 0.02)
                #expect(rig.sink.sent.count == 1)
            }
        }
        // The newest let go much too early: the older one is the hold again.
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        rig.down(.power, at: rig.now + 0.01)
        rig.down(.soft, at: rig.now + 0.02)
        rig.up(.soft, at: t - 0.3)
        rig.up(.power, at: t)
        #expect(rig.sink.actions.count == 1)
        if case .release(_, _, let shot) = rig.sink.actions[0] { #expect(shot == .power) }
    }

    /// Review Focus 2: a thumb the system cancels sends nothing, and the older one is the hold again.
    @Test func cancelSendsNothing() {
        for kind in [TouchKind.receive, .set, .attack, .block] {
            let rig = PlayRig(.opening(kind))
            let w = rig.w, t = rig.clock(w.actTime)
            rig.down(.power, at: rig.now + 0.01)
            rig.go(to: t - 0.05)
            rig.pad.cancel(.power)
            rig.up(.power, at: t - 0.02) // too late to mean anything
            #expect(rig.sink.sent.isEmpty, "\(kind)")
            rig.down(.soft, at: t - 0.01)
            rig.up(.soft, at: t)
            #expect(rig.sink.sent.count == 1)
        }
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        rig.down(.power, at: rig.now + 0.01)
        rig.push(.power, .upLeft, at: rig.now + 0.02)
        rig.down(.soft, at: t - 0.2)
        rig.go(to: t - 0.1)
        rig.pad.cancel(.soft)
        let kill = AimPad.aim(.attack, .power, .upLeft, side: .home, rig.s)!
        #expect(rig.pad.choice?.aim == kill && rig.pad.choice?.thumb == .power)
        rig.up(.power, at: t)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: kill.spot, shot: .power)])

        // A toss stays up through a cancel.
        let serve = PlayRig(.opening(.serve))
        let toss = serve.now + 0.1
        serve.down(.power, at: toss)
        serve.go(to: toss + 0.5)
        serve.pad.cancelAll()
        serve.down(.power, at: toss + 0.6)
        serve.up(.power, at: toss + Tuning.tossSeconds)
        #expect(serve.sink.actions.count == 2)
    }

    // MARK: One touch into the next

    /// Review Focus 1: a set held into the hit never fires by itself, and its release acts on the
    /// hit only.
    @Test func setHeldIntoTheHit() {
        let rig = WindowRig()
        let set = rig.open(.set, 4, athlete: rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home)))
        rig.pad.down(.power, at: rig.clock(rig.s.time))
        rig.wait(47)
        rig.closeAll() // a miss
        let hit = rig.open(.attack, 5, athlete: rig.home(.z4), inTicks: 60)
        rig.wait(55)
        #expect(rig.sink.sent.isEmpty)
        rig.pad.up(.power, at: rig.clock(hit.contactTime))
        #expect(rig.contacts() == [hit.id])
        #expect(rig.sink.sent[0].time == rig.clock(hit.contactTime))
        _ = set
    }

    /// Review Focus 1: a block held into the dig, on a real match: the attack goes by, the dig opens
    /// and the release digs.
    @Test func blockHeldIntoTheDig() {
        var dug = false
        for n in 0..<8 where !dug {
            let rig = PlayRig(.opening(.block, "after \(n)") { $0.tick > n * 3000 })
            let block = rig.w
            rig.down(.power, at: rig.now + 0.01)
            guard rig.go(upTo: 3, until: { rig.ownership.next?.kind == .dig }) else { continue }
            dug = true
            let dig = rig.w
            #expect(rig.judged[block.id] == .miss)
            #expect(rig.sink.sent.isEmpty)
            let t = max(rig.now, rig.clock(dig.contactTime, -0.02))
            rig.up(.power, at: t)
            #expect(rig.sink.actions == [.tap(contact: dig.id)])
            #expect(rig.sink.sent[0].time == t)
        }
        #expect(dug)
    }

    /// The attack is past your blocker, who never jumped, and the block's window hasn't closed yet: a tap
    /// for the dig then isn't a jump.
    @Test func aTapPastTheBlockIsNoJump() {
        var tapped = 0
        for n in 0..<6 {
            let rig = PlayRig(.opening(.block, "past \(n)") { $0.tick > n * 2000 })
            let block = rig.w
            rig.go(until: block.contactTime + 0.01)
            guard rig.ownership.isOpen(block.id) else { continue }
            tapped += 1
            rig.down(.power, at: rig.now)
            #expect(rig.pad.choice?.kind != .block || rig.pad.choice?.contact != block.id)
            rig.up(.power, at: rig.now + 0.005)
            #expect(!rig.acts.contains(.block(contact: block.id)))
            rig.go(for: 1)
            #expect(rig.judged[block.id] == .miss)
        }
        #expect(tapped > 0)
    }

    /// A tap that passed is still down as the set opens: lifting it there is too early to matter.
    @Test func passTapDoesNotSet() throws {
        let rig = PlayRig(.opening(.receive))
        let w = rig.w
        rig.down(.power, at: rig.clock(w.contactTime))
        try #require(rig.go(upTo: 1) { rig.ownership.next?.kind == .set })
        rig.up(.power, at: rig.now)
        #expect(rig.sink.actions == [.tap(contact: w.id)])
    }

    // MARK: Block and the read

    /// While they pass, a settled push reads the hitter it means, from the other side of the net,
    /// and can change.
    @Test func pushReads() {
        for kind in [TouchKind.receive, .set] {
            let rig = PlayRig(.theirs(kind))
            let map = AimPad.reads(rig.s, against: .away)
            let targets = PadDirection.allCases.filter { map[$0] != nil }
            #expect(targets.count >= 2)
            rig.down(.power, at: rig.now + 0.01)
            rig.go(for: 0.1)
            #expect(rig.sink.sent.isEmpty && rig.pad.choice == nil)
            let pushed = rig.now
            rig.push(.power, targets[0], at: pushed)
            #expect(rig.pad.choice?.hitter == map[targets[0]] && rig.pad.choice?.kind == .block)
            #expect(rig.sink.sent.isEmpty) // not settled yet
            rig.go(for: 0.06)
            #expect(rig.sink.actions == [.read(hitter: map[targets[0]]!)])
            #expect(rig.sink.sent[0].time >= pushed + 0.05 - 1e-6 && rig.sink.sent[0].time < pushed + 0.06)
            rig.go(for: 0.02)
            #expect(rig.s.notes.humanReads[0] == map[targets[0]])
            // Holding sends it once; another hitter sends again, and back again.
            rig.push(.power, targets[1], at: rig.now)
            rig.go(for: 0.07)
            rig.push(.power, targets[0], at: rig.now)
            rig.go(for: 0.07)
            #expect(rig.sink.actions == [targets[0], targets[1], targets[0]].map { .read(hitter: map[$0]!) })
            // A push through on the way settles on nothing.
            rig.push(.power, targets[1], at: rig.now)
            rig.go(for: 0.02)
            rig.push(.power, targets[0], at: rig.now)
            rig.go(for: 0.07)
            #expect(rig.sink.sent.count == 3)
        }
    }

    /// Letting go before the block's window keeps the read and doesn't jump.
    @Test func releaseBeforeTheWindowKeepsTheRead() throws {
        let rig = PlayRig(.theirs(.set))
        let map = AimPad.reads(rig.s, against: .away)
        let d = PadDirection.allCases.first { map[$0] != nil }!
        rig.down(.soft, at: rig.now + 0.02)
        rig.push(.soft, d, at: rig.now)
        rig.up(.soft, at: rig.now + 0.1)
        rig.go(for: 0.05)
        #expect(rig.sink.actions == [.read(hitter: map[d]!)])
        #expect(rig.s.notes.humanReads[0] == map[d])
        #expect(rig.pad.choice?.hitter == map[d] && rig.pad.choice?.pushed == false)
        try #require(rig.go(upTo: 3) { rig.ownership.next?.kind == .block })
        // Then a quick tap with no push just jumps.
        let w = rig.w
        let t = rig.clock(w.actTime)
        rig.down(.power, at: max(rig.now, t - 0.1))
        rig.up(.power, at: t)
        #expect(rig.sink.actions == [.read(hitter: map[d]!), .block(contact: w.id)])
        #expect(rig.sink.sent[1].time == t)
        rig.go(for: 0.1)
        #expect(rig.judged[w.id] == .perfect)
    }

    /// Held from their set into the window, the release jumps, with the push's read. The read can
    /// change until the jump and not after.
    @Test func blockHoldReadsAndJumps() {
        let rig = PlayRig(.opening(.block))
        let w = rig.w
        let map = AimPad.reads(rig.s, against: .away)
        let targets = PadDirection.allCases.filter { map[$0] != nil }
        let t = rig.clock(w.actTime)
        rig.down(.soft, at: rig.now + 0.01)
        rig.push(.soft, targets[0], at: rig.now)
        #expect(rig.pad.choice == ActionPad.Choice(contact: w.id, kind: .block, thumb: .soft, aim: nil, hitter: map[targets[0]],
                                                   dump: false, pushed: true))
        rig.push(.soft, targets[1], at: max(rig.now, t - 0.06))
        rig.up(.soft, at: t)
        #expect(rig.acts == [.block(contact: w.id)])
        #expect(rig.reads.last == .read(hitter: map[targets[1]]!))
        let reads = rig.reads.count
        rig.down(.soft, at: t + 0.01)
        rig.push(.soft, targets[0], at: t + 0.02)
        rig.go(for: 0.08)
        #expect(rig.reads.count == reads)
        rig.go(for: 0.1)
        #expect(rig.judged[w.id] == .perfect)
    }

    /// A block let go much too early is safe too.
    @Test func blockEarlyReleaseIsSafe() {
        let rig = PlayRig(.opening(.block, "slow") { s in s.notes.block.map { $0.attackTick - s.tick > 42 } ?? false })
        let w = rig.w, t = rig.clock(w.actTime)
        rig.down(.power, at: rig.now)
        rig.up(.power, at: t - 0.26)
        #expect(rig.sink.sent.isEmpty)
        rig.down(.power, at: t - 0.1)
        rig.up(.power, at: t)
        #expect(rig.sink.actions == [.block(contact: w.id)])
    }

    /// A new possession is a new read, even of the same hitter.
    @Test func readsAgainNextPossession() {
        let rig = WindowRig()
        func theirs(_ id: UInt32) {
            rig.s.pending = PendingContact(kind: .receive, team: .away, athlete: rig.s.lineups[1].server(), tick: rig.s.tick + 60,
                                           id: ContactID(raw: id), owner: nil)
            rig.update()
        }
        theirs(3)
        rig.pad.down(.power, at: rig.clock(rig.s.time))
        rig.pad.push(.power, .up, at: rig.clock(rig.s.time))
        rig.wait(10)
        rig.wait(10)
        #expect(rig.sink.sent.count == 1)
        // Our ball, then theirs again, the thumb still held.
        rig.closeAll()
        rig.wait(5)
        theirs(5)
        #expect(rig.sink.sent.count == 2)
        #expect(rig.sink.actions.first == rig.sink.actions.last)
    }

    // MARK: Elsewhere

    /// The away side: up is over the net for them too.
    @Test func awaySide() {
        let rig = PlayRig(.opening(.attack, side: .away))
        let w = rig.w
        rig.play(.power, .up, at: rig.clock(w.contactTime), hold: 0.3)
        guard case .release(w.id, let aim?, .power) = rig.sink.actions.last else {
            Issue.record("\(rig.sink.actions)")
            return
        }
        let spot = LocalFrame.toLocal(aim, team: .home)
        #expect(spot.d > 6 && abs(spot.l) < 1)

        // Left is their left: from behind the away side, home's right.
        let left = PlayRig(.opening(.attack, side: .away))
        left.play(.power, .upLeft, at: left.clock(left.w.contactTime), hold: 0.3)
        guard case .release(_, let wide?, _) = left.sink.actions.last else {
            Issue.record("\(left.sink.actions)")
            return
        }
        #expect(LocalFrame.toLocal(wide, team: .away).l < -2)
        #expect(LocalFrame.toLocal(wide, team: .home).l > 2)

        // And a read to the left is their hitter at home's right.
        for (d, sign) in [(PadDirection.left, Float(1)), (.right, -1)] {
            let read = PlayRig(.theirs(.receive, side: .away))
            read.down(.power, at: read.now + 0.01)
            read.push(.power, d, at: read.now)
            read.go(for: 0.07)
            guard case .read(let hitter)? = read.sink.actions.first, let call = liveCalls(read.s, team: .home, passQuality: 1)
                .first(where: { $0.0 == hitter })?.1 else {
                Issue.record("\(read.sink.actions)")
                continue
            }
            // Where their set goes, as home sees it: their right is the away side's left.
            #expect(PlayBook.approachStart(call).l * sign > 0, "\(d) \(call)")
        }
    }

    /// A corrected prediction gives a contact's number to another kind of touch: it's a new window,
    /// to play again.
    @Test func correctedPredictionIsANewWindow() {
        let rig = WindowRig()
        let set = rig.open(.set, 6, athlete: rig.home(.z4))
        rig.pad.down(.power, at: rig.clock(set.contactTime - 0.1))
        rig.pad.up(.power, at: rig.clock(set.contactTime))
        #expect(rig.sink.sent.count == 1)
        // The same number, the same kind, moved: still played.
        let same = rig.open(.set, 6, athlete: rig.home(.z4), inTicks: 50)
        rig.pad.down(.power, at: rig.clock(same.contactTime - 0.1))
        rig.pad.up(.power, at: rig.clock(same.contactTime))
        #expect(rig.sink.sent.count == 1)
        let hit = rig.open(.attack, 6, athlete: rig.home(.z4))
        #expect(hit.kind == .attack && rig.pad.choice?.kind == .attack && rig.pad.choice?.aim != nil)
        rig.pad.down(.soft, at: rig.clock(hit.contactTime - 0.1))
        rig.pad.up(.soft, at: rig.clock(hit.contactTime))
        #expect(rig.sink.sent.count == 2)
        guard case .release(hit.id, _, let shot)? = rig.sink.actions.last else {
            Issue.record("\(rig.sink.actions)")
            return
        }
        #expect(shot == .tip)
    }

    /// No window, no rally, or the window's contact not pending: nothing breaks and the AI picks.
    @Test func nothingToActOn() {
        let rig = WindowRig()
        rig.pad.down(.power, at: 1) // before the first state
        rig.pad.up(.power, at: 2)
        rig.s.phase = .huddle(untilTick: rig.s.tick + 600)
        rig.update()
        rig.pad.down(.power, at: rig.clock(rig.s.time))
        rig.pad.push(.power, .up, at: rig.clock(rig.s.time))
        rig.pad.up(.power, at: rig.clock(rig.s.time) + 0.2)
        #expect(rig.sink.sent.isEmpty && rig.pad.choice == nil)

        rig.s.phase = .rally
        for (kind, thumb, want) in [(TouchKind.attack, PadThumb.power, InputAction.release(contact: ContactID(raw: 9), aim: nil, shot: .power)),
                                    (.attack, .soft, .release(contact: ContactID(raw: 9), aim: nil, shot: .tip)),
                                    (.set, .power, .tap(contact: ContactID(raw: 9))), (.dig, .soft, .tap(contact: ContactID(raw: 9)))] {
            let rig = WindowRig()
            let w = rig.open(kind, 9, athlete: rig.home(.z4))
            rig.s.pending = nil
            rig.s.notes.afterBlock = PendingContact(kind: kind, team: .home, athlete: rig.home(.z4), tick: w.contactStep, id: w.id,
                                                    owner: soloHuman)
            rig.ownership.observe([], in: rig.s)
            rig.update()
            rig.pad.down(thumb, at: rig.clock(w.contactTime - 0.4))
            #expect(rig.pad.choice?.aim == nil)
            rig.pad.up(thumb, at: rig.clock(w.contactTime))
            #expect(rig.sink.actions == [want], "\(kind)")
        }
    }

    /// A new match numbers its contacts from the start again: they are new windows.
    @Test func resetForgetsTheLastMatch() {
        let rig = WindowRig()
        let w = rig.open(.dig, 3, athlete: rig.home(.z5))
        rig.pad.down(.power, at: rig.clock(w.contactTime))
        #expect(rig.sink.sent.count == 1)
        rig.ownership.reset()
        rig.pad.reset()
        let again = rig.open(.dig, 3, athlete: rig.home(.z5))
        rig.pad.down(.power, at: rig.clock(again.contactTime))
        #expect(rig.sink.sent.count == 2)
    }
}
