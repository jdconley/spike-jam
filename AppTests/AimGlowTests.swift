import CoreGraphics
import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

/// What the floor shows you're about to do (thumb controls spec §1, "What you see"): the zone, the
/// hands, or the hitter a release would send is lit, the rest are faint.
@MainActor
@Suite struct AimGlowTests {
    private func glow(_ rig: WindowRig, _ g: inout AimGlow, time: Double = 10) -> GlowState {
        g.frame(live: rig.s, ownership: rig.ownership, choice: rig.pad.choice, time: time)
    }

    private var directions: [PadDirection?] { [nil] + PadDirection.allCases.map(Optional.some) }

    private func setter(_ rig: WindowRig) -> AthleteID { rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home)) }

    /// A rig whose setter is in the front row and may dump.
    private func dumpRig() -> WindowRig {
        for r in 0..<6 {
            let rig = WindowRig()
            for _ in 0..<r { rig.s.lineups[0].rotate() }
            rig.open(.set, 7, athlete: setter(rig))
            if AimPad.canDump(rig.s, contact: ContactID(raw: 7)) { return rig }
        }
        fatalError("no rotation can dump")
    }

    /// The lit zone is exactly where the release then sends the ball, for each thumb and push, and
    /// every other zone is faint. A tool lights the blockers' hands and no floor zone.
    @Test(arguments: [TouchKind.serve, .attack], [PadThumb.power, .soft])
    func litZoneIsWhereTheSentAimLands(kind: TouchKind, thumb: PadThumb) {
        for d in directions {
            var g = AimGlow()
            let rig = WindowRig()
            let athlete = kind == .serve ? rig.s.lineups[0].server() : rig.home(.z4)
            let w = rig.open(kind, 3, athlete: athlete, inTicks: kind == .serve ? 300 : 40)
            var t = rig.clock(w.contactTime)
            rig.pad.down(thumb, at: rig.clock(rig.s.time))
            if kind == .serve { t = rig.clock(rig.s.time + Tuning.tossSeconds) }
            if let d { rig.pad.push(thumb, d, at: t - 0.3) }
            let lit = glow(rig, &g)
            rig.pad.up(thumb, at: t)
            guard case .release(_, let aim?, let shot)? = rig.sink.actions.last else {
                Issue.record("\(kind) \(thumb) \(String(describing: d)): nothing sent")
                continue
            }
            let on = lit.zones.filter { $0.lit != .no }
            #expect(lit.side == .away)
            #expect(lit.zones.filter { $0.lit == .no }.allSatisfy { $0.light.alpha <= AimGlow.faint && $0.light.edge == 0 })
            if shot == .tool {
                #expect(on.isEmpty)
                #expect(!lit.blockers.isEmpty && lit.blockers.allSatisfy { $0.lit == .pushed && $0.athlete.team == .away })
            } else {
                #expect(on.map(\.aim) == [PadAim(spot: aim, shot: shot)], "\(kind) \(thumb) \(String(describing: d))")
                #expect(on.allSatisfy { $0.lit == (d == nil ? .auto : .pushed) })
                #expect(lit.blockers.allSatisfy { $0.lit == .no })
            }
        }
    }

    /// A dump, the same: its zones replace the lanes while the soft thumb is down.
    @Test func litZoneIsWhereTheDumpLands() {
        for d in directions {
            var g = AimGlow()
            let rig = dumpRig()
            let w = rig.ownership.next!
            #expect(glow(rig, &g).zones.isEmpty)
            let t = rig.clock(w.contactTime)
            rig.pad.down(.soft, at: t - 0.4)
            if let d { rig.pad.push(.soft, d, at: t - 0.3) }
            let lit = glow(rig, &g)
            rig.pad.up(.soft, at: t)
            guard case .dump(_, let aim?)? = rig.sink.actions.last else {
                Issue.record("\(String(describing: d)): no dump")
                continue
            }
            #expect(lit.lanes.isEmpty && lit.blockers.isEmpty)
            #expect(lit.zones.filter { $0.lit != .no }.map(\.aim.spot) == [aim])
        }
    }

    /// With no thumb down the power zones show faintly, the AI's choice lit, less than a push's.
    @Test func noThumbShowsThePowerZones() {
        var g = AimGlow()
        let rig = WindowRig()
        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        let rest = glow(rig, &g)
        #expect(Set(rest.zones.map(\.direction)) == Set(AimPad.zones(.attack, .power, side: .home, rig.s).map(\.0)))
        #expect(rest.blockers.isEmpty)
        let auto = rest.zones.filter { $0.lit != .no }
        #expect(auto.map(\.aim) == [AutoAim.aim(w.id, .attack, .power, rig.s)!])
        #expect(auto.allSatisfy { $0.lit == .auto })
        for t in stride(from: 0.0, to: 4, by: 0.05) {
            let no = AimGlow.light(.no, time: t), auto = AimGlow.light(.auto, time: t), pushed = AimGlow.light(.pushed, time: t)
            #expect(auto.alpha > no.alpha + 0.08 && auto.alpha < pushed.alpha - 0.12)
            #expect(no.edge == 0 && auto.edge > 0 && auto.edge < pushed.edge - 0.3)
        }
        // The soft thumb lights its own, and the hands it can tool.
        rig.pad.down(.soft, at: rig.clock(w.contactTime - 0.4))
        let soft = glow(rig, &g)
        #expect(soft.zones.allSatisfy { $0.aim.shot == .tip || $0.aim.shot == .roll })
        #expect(!soft.blockers.isEmpty && soft.blockers.allSatisfy { $0.lit == .no })
        // Right over the blocker's head, so it reads as theirs.
        for b in soft.blockers {
            let m = rig.s.motion[b.athlete]!, head = rig.s.rosters[1][b.athlete].heightM + m.height(atTick: rig.s.tick)
            #expect(b.hands.x == m.pos.x && b.hands.z == m.pos.z && b.hands.y > head && b.hands.y < head + 0.4)
        }
    }

    /// Nothing for the other windows, no window, the huddle, or when nobody plays.
    @Test func nothingElse() {
        var g = AimGlow()
        for kind in [TouchKind.receive, .dig] {
            let rig = WindowRig()
            rig.open(kind, 4, athlete: rig.home(.z1))
            #expect(glow(rig, &g).isEmpty, "\(kind)")
        }
        #expect(glow(WindowRig(), &g).isEmpty)
        let huddle = WindowRig()
        huddle.open(.attack, 5, athlete: huddle.home(.z4))
        huddle.s.phase = .huddle(untilTick: huddle.s.tick + 600)
        #expect(glow(huddle, &g).isEmpty)
        let bots = WindowRig()
        bots.open(.attack, 6, athlete: bots.home(.z4))
        var b = AimGlow()
        #expect(b.frame(live: bots.s, ownership: .nobody, choice: nil, time: 10).isEmpty)
    }

    /// Each zone is big, holds its spot, stays on their court from either side, and the power zones
    /// cover it.
    @Test(arguments: TeamSide.allCases)
    func zonesCoverTheCourt(side: TeamSide) {
        for (kind, thumb) in [(TouchKind.serve, PadThumb.power), (.attack, .power), (.attack, .soft), (.set, .soft)] {
            for (d, aim) in AimPad.zones(kind, thumb, side: side, WindowRig().s) where aim.shot != .tool {
                let r = AimGlow.area(kind, thumb, d, aim, side: side)
                let a = LocalFrame.toLocal(aim.spot, team: side.other), c = LocalFrame.toLocal(r.center, team: side.other)
                #expect(abs(a.d - c.d) < 0.45 && abs(a.l - c.l) < 0.55, "\(kind) \(thumb) \(d)")
                #expect(c.d - r.depth / 2 >= -1e-3 && c.d + r.depth / 2 <= Court.halfLength + 1e-3)
                #expect(abs(c.l) + r.across / 2 <= Court.halfWidth + 1e-3)
                #expect(r.depth >= 1.2 && r.across >= 1.2)
            }
        }
        let areas = AimPad.zones(.attack, .power, side: side, WindowRig().s)
            .map { AimGlow.area(.attack, .power, $0.0, $0.1, side: side) }
        var covered = 0, all = 0
        for d in stride(from: Float(3.3), to: 9, by: 0.25) {
            for l in stride(from: Float(-4.4), through: 4.4, by: 0.2) {
                all += 1
                if areas.contains(where: { r in
                    let c = LocalFrame.toLocal(r.center, team: side.other)
                    return abs(d - c.d) <= r.depth / 2 && abs(l - c.l) <= r.across / 2
                }) { covered += 1 }
            }
        }
        #expect(Double(covered) / Double(all) > 0.9)
    }

    /// What you push is unmistakable: a bright edge, a full fill, and the rest faint. Only the ball,
    /// which is opaque, is brighter.
    @Test func theChoiceIsUnmistakable() {
        let pushed = AimGlow.light(.pushed, time: 0)
        #expect(pushed.alpha >= 0.4 && pushed.edge >= 0.75 && pushed.edge < 1)
        #expect(AimGlow.faint <= pushed.alpha / 5 && AimGlow.laneFaint <= pushed.alpha / 4)
        #expect((2...3).contains(AimGlowView.edgePoints))
    }

    /// A new choice pops for a moment; the same one, held, and the AI's don't.
    @Test func aNewChoicePops() {
        var g = AimGlow()
        let rig = WindowRig()
        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        let t = rig.clock(w.contactTime)
        func pop(_ time: Double) -> Float { glow(rig, &g, time: time).zones.map(\.light.pop).max()! }
        #expect(pop(10) == 0)
        rig.pad.down(.power, at: t - 0.5)
        #expect(pop(10) == 0)
        rig.pad.push(.power, .upLeft, at: t - 0.45)
        #expect(pop(10.1) == 1)
        let later = pop(10.2)
        #expect(later > 0 && later < 1)
        #expect(pop(10.11 + AimGlow.popSeconds) == 0)
        // Back to the same zone: it isn't new.
        rig.pad.push(.power, .left, at: t - 0.3)
        #expect(pop(10.5) == 1)
        rig.pad.push(.power, .downLeft, at: t - 0.28)
        #expect(pop(10.8) == 0)
        // The zone the AI had chosen, pushed: it's yours now.
        let auto = WindowRig()
        let wa = auto.open(.attack, 3, athlete: auto.home(.z4))
        var a = AimGlow()
        let its = glow(auto, &a, time: 10).zones.first { $0.lit == .auto }!.direction
        auto.pad.down(.power, at: auto.clock(wa.contactTime) - 0.5)
        auto.pad.push(.power, its, at: auto.clock(wa.contactTime) - 0.4)
        #expect(glow(auto, &a, time: 10.1).zones.first { $0.direction == its }!.light.pop == 1)
        // A hitter, the same.
        let set = WindowRig()
        let ws = set.open(.set, 7, athlete: setter(set))
        var h = AimGlow()
        #expect(glow(set, &h, time: 10).lanes.allSatisfy { $0.light.pop == 0 })
        set.pad.down(.power, at: set.clock(ws.contactTime) - 0.5)
        set.pad.push(.power, .left, at: set.clock(ws.contactTime) - 0.4)
        let lanes = glow(set, &h, time: 10).lanes
        #expect(lanes.filter { $0.light.pop == 1 }.map(\.hitter) == lanes.filter { $0.lit == .pushed }.map(\.hitter))
    }

    /// Every blocker a tool would go off glows, there already or on the way, and no one else; with
    /// nobody lined up, the nearest does.
    @Test func everyBlockerLinedUpGlows() {
        let rig = WindowRig()
        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        let front = [Zone.z4, .z3, .z2].map { rig.s.lineups[1].occupant($0, isServing: rig.s.isServing(.away)) }
        func stand(_ i: Int, _ l: Float, d: Float = 0.5, goal: Float? = nil) {
            rig.s.motion[front[i]]!.pos = LocalFrame.toWorld(LocalSpot(d: d, l: l), team: .away)
            rig.s.motion[front[i]]!.goal = LocalFrame.toWorld(LocalSpot(d: 0.5, l: goal ?? l), team: .away)
        }
        func lit() -> Set<AthleteID> {
            rig.update()
            var g = AimGlow()
            let b = glow(rig, &g).blockers
            #expect(b.allSatisfy { $0.lit == .pushed && $0.light.edge >= 0.75 && $0.light.alpha >= 0.4 })
            return Set(b.map(\.athlete))
        }
        rig.s.ball = nil // met in the middle
        stand(0, -0.7)
        stand(1, 0.1)
        stand(2, 3.5, goal: 0.8)
        rig.pad.down(.soft, at: rig.clock(w.contactTime - 0.4))
        rig.pad.push(.soft, .down, at: rig.clock(w.contactTime - 0.3))
        #expect(lit() == Set(front))
        stand(2, 3.5)
        #expect(lit() == Set(front.prefix(2)))
        stand(1, 0.1, d: 2.5, goal: 2)
        #expect(lit() == [front[0]])
        stand(0, -3)
        stand(1, 2)
        #expect(lit() == [front[1]])
    }

    /// After the strike the flash is what was sent, even when the thumb slid as it lifted, and the
    /// rest fade.
    @Test func flashIsWhatWasSent() {
        var g = AimGlow()
        let rig = WindowRig()
        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        let t = rig.clock(w.contactTime)
        rig.pad.down(.power, at: t - 0.4)
        rig.pad.push(.power, .upLeft, at: t - 0.3)
        rig.pad.push(.power, .right, at: t - 0.02)
        #expect(glow(rig, &g, time: 10).zones.first { $0.lit != .no }?.direction == .right)
        rig.pad.up(.power, at: t)
        for a in rig.sink.actions { g.sent(a) }
        guard case .release(_, let aim?, _)? = rig.sink.actions.last else {
            Issue.record("nothing sent")
            return
        }
        rig.closeAll()
        let first = glow(rig, &g, time: 10.05)
        #expect(first.zones.filter { $0.lit != .no }.map(\.aim.spot) == [aim])
        #expect(first.zones.first { $0.lit != .no }!.light.edge > 0.6)
        let mid = glow(rig, &g, time: 10.4)
        #expect(mid.zones.map(\.aim.spot) == [aim])
        #expect(glow(rig, &g, time: 10.9).isEmpty)
    }

    /// A thumb that never let go sent nothing: nothing flashes.
    @Test func noFlashForAMiss() {
        var g = AimGlow()
        let rig = WindowRig()
        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        rig.pad.down(.power, at: rig.clock(w.contactTime - 0.4))
        _ = glow(rig, &g, time: 10)
        rig.closeAll()
        #expect(glow(rig, &g, time: 10.05).zones.allSatisfy { $0.lit == .no })
        #expect(glow(rig, &g, time: 10.3).isEmpty)
    }

    /// A tool's flash is the hands.
    @Test func toolFlashesTheHands() {
        var g = AimGlow()
        let rig = WindowRig()
        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        let t = rig.clock(w.contactTime)
        rig.pad.down(.soft, at: t - 0.4)
        rig.pad.push(.soft, .downLeft, at: t - 0.3)
        _ = glow(rig, &g, time: 10)
        rig.pad.up(.soft, at: t)
        for a in rig.sink.actions { g.sent(a) }
        rig.closeAll()
        let f = glow(rig, &g, time: 10.05)
        #expect(!f.blockers.isEmpty && f.blockers.allSatisfy { $0.lit == .pushed })
        #expect(f.zones.allSatisfy { $0.lit == .no })
    }

    /// A serve stays lit from the toss to the strike, through an early release.
    @Test func serveStaysLit() {
        var g = AimGlow()
        let rig = WindowRig()
        let c = ContactID(raw: 2)
        rig.open(.serve, 2, athlete: rig.s.lineups[0].server(), inTicks: 300)
        let t = rig.clock(rig.s.time)
        rig.pad.down(.soft, at: t)
        rig.pad.up(.soft, at: t + 0.1)
        rig.ownership.observe([.window(c, .serve, owner: soloHuman, contactStep: rig.s.tick + 60)], in: rig.s)
        let lit = glow(rig, &g)
        #expect(lit.side == .away && lit.zones.filter { $0.lit != .no }.count == 1)
    }

    /// The set: a lane to each hitter a push can send, and the lane lit is the hitter then set,
    /// pushed or not.
    @Test func litLaneIsTheHitterSent() {
        for d in directions {
            var g = AimGlow()
            let rig = WindowRig()
            let setter = setter(rig)
            let w = rig.open(.set, 7, athlete: setter)
            let hitters = Set(AimPad.hitters(rig.s, team: .home).values)
            #expect(hitters.count >= 2)
            let rest = glow(rig, &g)
            #expect(Set(rest.lanes.map(\.hitter)) == hitters && rest.zones.isEmpty)
            #expect(rest.lanes.filter { $0.lit != .no }.map(\.lit) == [.auto])
            #expect(rest.lanes.allSatisfy { $0.from == rig.s.motion[setter]!.pos && $0.to == rig.s.motion[$0.hitter]!.pos })
            let t = rig.clock(w.contactTime)
            rig.pad.down(.power, at: t - 0.4)
            if let d { rig.pad.push(.power, d, at: t - 0.3) }
            let lit = glow(rig, &g).lanes.filter { $0.lit != .no }
            #expect(lit.count == 1 && lit[0].lit == (d == nil ? .auto : .pushed) 
                    && lit[0].light.alpha == AimGlow.light(lit[0].lit, time: 10).alpha)
            rig.pad.up(.power, at: t)
            #expect(rig.sink.actions == [d == nil ? .tap(contact: w.id) : .setTo(contact: w.id, hitter: lit[0].hitter)])
            #expect(d != nil || lit[0].hitter == AutoAim.hitter(w.id, rig.s))
        }
    }

    /// A soft thumb that can't dump sets the AI's choice: its lane is lit, no zones.
    @Test func noDumpLightsTheLane() {
        var g = AimGlow()
        let rig = WindowRig()
        rig.s.notes.passQuality = 0.2
        let w = rig.open(.set, 7, athlete: setter(rig))
        #expect(!AimPad.canDump(rig.s, contact: w.id))
        let t = rig.clock(w.contactTime)
        rig.pad.down(.soft, at: t - 0.4)
        rig.pad.push(.soft, .upLeft, at: t - 0.3)
        let lit = glow(rig, &g)
        rig.pad.up(.soft, at: t)
        #expect(lit.zones.isEmpty)
        #expect(rig.sink.actions == [.tap(contact: w.id)])
        #expect(lit.lanes.first { $0.lit != .no }!.hitter == AutoAim.hitter(w.id, rig.s))
    }

    /// After the set the chosen lane flashes and the rest fade; then the floor is clear.
    @Test func chosenLaneFlashes() {
        var g = AimGlow()
        let rig = WindowRig()
        rig.open(.set, 7, athlete: setter(rig))
        let lanes = glow(rig, &g, time: 10).lanes
        let chosen = lanes.first { $0.lit != .no }!.hitter
        // SpikeCore played the set: the attack comes next, for the chosen hitter.
        rig.s.pending = PendingContact(kind: .attack, team: .home, athlete: chosen, tick: rig.s.tick + 50, id: ContactID(raw: 8), owner: nil)
        rig.ownership.observe([], in: rig.s)
        let first = glow(rig, &g, time: 10.05)
        #expect(first.lanes.filter { $0.lit != .no }.map(\.hitter) == [chosen])
        #expect(first.lanes.first { $0.lit != .no }!.light.edge > 0.6)
        let later = glow(rig, &g, time: 10.2)
        #expect(later.lanes.first { $0.hitter == chosen }!.light.alpha < first.lanes.first { $0.hitter == chosen }!.light.alpha)
        #expect(later.lanes.filter { $0.lit == .no }.allSatisfy { $0.light.alpha < 0.1 })
        // The rest are gone before the flash is.
        #expect(glow(rig, &g, time: 10.4).lanes.map(\.hitter) == [chosen])
        #expect(glow(rig, &g, time: 10.9).lanes.isEmpty)
    }

    /// Your own hit right after your set: the zones open while the set's lane still flashes.
    @Test func theHitOpensUnderTheSetsFlash() {
        var g = AimGlow()
        let rig = WindowRig()
        rig.open(.set, 7, athlete: setter(rig))
        let chosen = glow(rig, &g, time: 10).lanes.first { $0.lit != .no }!.hitter
        rig.open(.attack, 8, athlete: chosen)
        let both = glow(rig, &g, time: 10.05)
        #expect(!both.zones.isEmpty && both.lanes.filter { $0.lit != .no }.map(\.hitter) == [chosen])
    }

    /// A set that goes nowhere of yours (an error, or the rally ends): every lane just fades.
    @Test func noChosenLaneFadesAll() {
        var g = AimGlow()
        let rig = WindowRig()
        rig.open(.set, 7, athlete: setter(rig))
        _ = glow(rig, &g, time: 10)
        rig.closeAll()
        let after = glow(rig, &g, time: 10.05)
        #expect(!after.lanes.isEmpty && after.lanes.allSatisfy { $0.lit == .no })
        #expect(glow(rig, &g, time: 10.3).lanes.isEmpty)
    }

    /// While they pass and set, the hitter you read is lit under their feet and their others are
    /// faint; nothing of the sort while your side has the ball.
    @Test func litReadIsTheHitterSent() {
        for d in PadDirection.allCases {
            var g = AimGlow()
            let p = PlayRig(Moment.theirs(.set))
            let hitters = Set(AimPad.reads(p.s, against: .away).values)
            func frame() -> GlowState { g.frame(live: p.s, ownership: p.ownership, choice: p.pad.choice, time: p.s.realTime) }
            let rest = frame()
            #expect(Set(rest.lanes.map(\.hitter)) == hitters && rest.lanes.allSatisfy { $0.lit == .no && $0.from == $0.to })
            p.down(.power, at: p.now)
            p.push(.power, d, at: p.now + 0.02)
            p.go(for: 0.08)
            let lit = frame().lanes.filter { $0.lit != .no }
            guard case .read(let hitter)? = p.reads.last else {
                Issue.record("\(d): no read")
                continue
            }
            #expect(lit.map(\.hitter) == [hitter] && lit[0].lit == .pushed)
        }
    }
}
