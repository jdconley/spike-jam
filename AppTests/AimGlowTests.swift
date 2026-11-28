import CoreGraphics
import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

/// The floor glow that shows how to aim (aim-glow plan): their court for an attack or a serve,
/// the set's lanes, and nothing else.
@MainActor
@Suite struct AimGlowTests {
    private func glow(_ rig: WindowRig, _ g: inout AimGlow, time: Double = 10) -> GlowState {
        g.frame(live: rig.s, ownership: rig.ownership, aim: rig.translator.aim, setAim: rig.translator.setAim, time: time)
    }

    /// An attack lights their court with the tip strip; a serve lights it without; the other
    /// windows, no window and the huddle light nothing.
    @Test func glowPerWindowKind() {
        var g = AimGlow()
        let attack = WindowRig()
        attack.open(.attack, 3, athlete: attack.home(.z4))
        let a = glow(attack, &g)
        #expect(a.court == GlowState.Court(side: .away, kind: .attack, level: 1, spot: nil))
        #expect(a.court?.tip == true && a.lanes.isEmpty)

        let serve = WindowRig()
        serve.open(.serve, 2, athlete: serve.s.lineups[0].server(), inTicks: 300)
        let s = glow(serve, &g)
        #expect(s.court?.side == .away && s.court?.kind == .serve && s.court?.tip == false)

        for kind in [TouchKind.receive, .dig, .block] {
            let rig = WindowRig()
            rig.open(kind, 4, athlete: rig.home(.z1))
            #expect(glow(rig, &g).isEmpty, "\(kind)")
        }
        let none = WindowRig()
        #expect(glow(none, &g).isEmpty)

        // The window closing takes the glow with it.
        attack.closeAll()
        #expect(glow(attack, &g).court == nil)

        // Not in the huddle, even with a window left over.
        let huddle = WindowRig()
        huddle.open(.attack, 5, athlete: huddle.home(.z4))
        huddle.s.phase = .huddle(untilTick: huddle.s.tick + 600)
        #expect(glow(huddle, &g).isEmpty)

        // Nobody playing (autoplay): nothing.
        let bots = WindowRig()
        bots.open(.attack, 6, athlete: bots.home(.z4))
        var b = AimGlow()
        #expect(b.frame(live: bots.s, ownership: .nobody, aim: nil, setAim: nil, time: 10).isEmpty)
    }

    /// A float stays lit after its quick tap tosses it, until the second tap strikes it.
    @Test func floatServeStaysLit() {
        var g = AimGlow()
        let rig = WindowRig()
        let c = ContactID(raw: 2)
        rig.open(.serve, 2, athlete: rig.s.lineups[0].server(), inTicks: 300)
        let p = rig.onTheirCourt(d: 6)
        rig.translator.began(p, t: 30, touch: 1)
        rig.translator.ended(p, t: 30.1, touch: 1)
        rig.ownership.observe([.window(c, .serve, owner: soloHuman, contactTick: rig.s.tick + 60)], in: rig.s)
        let lit = glow(rig, &g)
        #expect(lit.court?.kind == .serve && lit.court?.level == 1 && lit.court?.spot == nil)
    }

    /// Dragging: a soft spot under the finger on their court; off their court, no spot and the
    /// glow dims (no aim: the AI picks).
    @Test func spotFollowsAndDimsOffCourt() {
        var g = AimGlow()
        let rig = WindowRig()
        rig.open(.attack, 3, athlete: rig.home(.z4))
        rig.translator.began(rig.onTheirCourt(d: 6, l: 2), t: 5, touch: 1)
        let on = glow(rig, &g)
        let spot = LocalFrame.toWorld(LocalSpot(d: 6, l: 2), team: .away)
        #expect(on.court?.level == 1)
        #expect(on.court?.spot.map { ($0 - spot).length < 0.05 } == true)

        // Onto your own court.
        let own = rig.view.point(LocalFrame.toWorld(LocalSpot(d: 5, l: 0), team: .home), height: 0)!
        rig.translator.moved(own, t: 5.1, touch: 1)
        let off = glow(rig, &g)
        #expect(off.court?.spot == nil)
        #expect(off.court?.level == AimGlow.offCourtDim)
        #expect(AimGlow.courtAlpha(level: AimGlow.offCourtDim, time: 0) < AimGlow.courtAlpha(level: 1, time: 0))
    }

    /// Faint: the court glow pulses within 15–25%, lanes stay at or under about 20%, and nothing
    /// is brighter than the timing ring's stroke.
    @Test func faint() {
        for t in stride(from: 0.0, to: 4, by: 0.05) {
            let a = AimGlow.courtAlpha(level: 1, time: t)
            #expect(a >= 0.15 && a <= 0.25, "at \(t)")
        }
        #expect(AimGlow.laneOpacity * AimGlow.lit <= 0.2 + 1e-6)
        #expect(AimGlow.spotOpacity < Float(HUDStyle.ringStroke))
        #expect(AimGlow.discOpacity * AimGlow.lit * AimGlow.flashBoost < Float(HUDStyle.ringStroke))
    }

    /// The tip strip is SpikeCore's tip zone: an aim just inside it plays as a tip and one just
    /// past it as a swing, by SpikeCore's own rule (`HumanTouch.result`).
    @Test func tipStripIsSpikeCores() {
        #expect(AimGlow.tipDepth == Tuning.tipZone)
        let s = GameState(settings: MatchSettings(), humans: [])
        let hitter = s.rosters[0].athletes[0]
        let c = TouchContext(kind: .attack, toucher: hitter, incomingQuality: 0.8, incomingPower: 0, reachSlack: 1,
                             blockersAligned: 0, catchUp: 0)
        for (d, tip) in [(Tuning.tipZone - 0.05, true), (Tuning.tipZone + 0.05, false), (0.6, true), (7, false)] {
            for side in [TeamSide.away, .home] {
                let aim = LocalFrame.toWorld(LocalSpot(d: d, l: 1.5), team: side)
                #expect(AimGlow.isTip(aim, defending: side) == tip, "d \(d)")
                var rng = SeededRNG(seed: 3)
                let attacker = side.other
                var ctx = c
                ctx.toucher = s.rosters[attacker.rawValue].athletes[0]
                let r = HumanTouch.result(HumanPlay(grade: .perfect, aim: aim), ctx, rng: &rng, settings: s.settings)
                #expect(r.tip == tip, "d \(d) on \(side)")
            }
        }
    }

    /// The set: a lane to each live hitter, and while swiping the lane lit is the hitter
    /// `SetCompass.pick` then sets, for every hitter.
    @Test func compassHighlightIsThePick() {
        let probe = WindowRig()
        let setter = probe.s.lineups[0].settingSetter(isServing: probe.s.isServing(.home))
        let hitters = liveCalls(probe.s, team: .home, passQuality: probe.s.notes.passQuality).map(\.0)
        #expect(hitters.count >= 2)
        for target in hitters where target != setter {
            var g = AimGlow()
            let rig = WindowRig()
            rig.open(.set, 7, athlete: setter)
            let rest = glow(rig, &g)
            #expect(Set(rest.lanes.map(\.hitter)) == Set(hitters))
            #expect(rest.lanes.allSatisfy { !$0.lit && $0.level == 1 })
            #expect(rest.lanes.allSatisfy { $0.from == rig.s.motion[setter]!.pos && $0.to == rig.s.motion[$0.hitter]!.pos })

            let from = rig.view.point(rig.s.motion[setter]!.pos, height: 0)!
            let to = rig.view.point(rig.s.motion[target]!.pos, height: 0)!
            let d = hypot(to.x - from.x, to.y - from.y)
            func along(_ by: CGFloat) -> CGPoint { CGPoint(x: from.x + (to.x - from.x) / d * by, y: from.y + (to.y - from.y) / d * by) }
            rig.translator.began(from, t: 12, touch: 1)
            // Down but not moved: nothing lit yet.
            #expect(rig.translator.setAim == TouchTranslator.SetAim(contact: ContactID(raw: 7), hitter: nil))
            rig.translator.moved(along(12), t: 12.02, touch: 1)
            let pointed = rig.translator.setAim?.hitter
            #expect(pointed == rig.translator.compassPick(rig.ownership.window(ContactID(raw: 7))!, from: from, to: along(12)))
            let swiping = glow(rig, &g)
            #expect(swiping.lanes.filter(\.lit).map(\.hitter) == [pointed].compactMap { $0 })
            #expect(swiping.lanes.first { $0.lit }?.level == AimGlow.lit)
            #expect(rig.sink.sent.isEmpty)
            // Keep going the same way: the set goes to the lane that was lit.
            rig.translator.moved(along(40), t: 12.04, touch: 1)
            #expect(rig.sink.actions == [.setTo(contact: ContactID(raw: 7), hitter: pointed!)])
            #expect(pointed == target)
        }
    }

    /// After the set the chosen lane flashes and the rest fade; then the floor is clear.
    @Test func chosenLaneFlashes() {
        var g = AimGlow()
        let rig = WindowRig()
        let setter = rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home))
        rig.open(.set, 7, athlete: setter)
        let lanes = glow(rig, &g, time: 10).lanes
        let chosen = lanes.first { $0.hitter != setter }!.hitter
        // SpikeCore played the set: the attack comes next, for the chosen hitter.
        rig.s.pending = PendingContact(kind: .attack, team: .home, athlete: chosen, tick: rig.s.tick + 50, id: ContactID(raw: 8), owner: nil)
        rig.ownership.observe([], in: rig.s)
        let first = glow(rig, &g, time: 10.05)
        #expect(first.lanes.filter(\.lit).map(\.hitter) == [chosen])
        #expect(first.lanes.first { $0.lit }!.level > AimGlow.lit)
        let later = glow(rig, &g, time: 10.2)
        #expect(later.lanes.first { $0.hitter == chosen }!.level < first.lanes.first { $0.hitter == chosen }!.level)
        #expect(later.lanes.filter { !$0.lit }.allSatisfy { $0.level < 0.5 })
        // The rest are gone before the flash is.
        let mid = glow(rig, &g, time: 10.4)
        #expect(mid.lanes.map(\.hitter) == [chosen])
        #expect(glow(rig, &g, time: 10.9).lanes.isEmpty)
    }

    /// A set that goes nowhere of yours (an error, or the rally ends): every lane just fades.
    @Test func noChosenLaneFadesAll() {
        var g = AimGlow()
        let rig = WindowRig()
        let setter = rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home))
        rig.open(.set, 7, athlete: setter)
        _ = glow(rig, &g, time: 10)
        rig.closeAll()
        let after = glow(rig, &g, time: 10.05)
        #expect(!after.lanes.isEmpty && after.lanes.allSatisfy { !$0.lit })
        #expect(glow(rig, &g, time: 10.3).lanes.isEmpty)
    }
}
