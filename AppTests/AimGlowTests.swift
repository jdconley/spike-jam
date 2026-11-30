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
        g.frame(live: rig.s, ownership: rig.ownership, choice: rig.pad.choice, time: time)
    }

    /// An attack lights their court with the tip strip; a serve lights it without; the other
    /// windows, no window and the huddle light nothing.
    @Test func glowPerWindowKind() {
        var g = AimGlow()
        let attack = WindowRig()
        attack.open(.attack, 3, athlete: attack.home(.z4))
        let a = glow(attack, &g)
        #expect(a.court == GlowState.Court(side: .away, kind: .attack, level: 1, spot: attack.pad.choice?.aim?.spot))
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
        #expect(b.frame(live: bots.s, ownership: .nobody, choice: nil, time: 10).isEmpty)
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
        rig.ownership.observe([.window(c, .serve, owner: soloHuman, contactTick: rig.s.tick + 60)], in: rig.s)
        let lit = glow(rig, &g)
        #expect(lit.court?.kind == .serve && lit.court?.level == 1 && lit.court?.spot != nil)
    }

    /// The soft spot is the pad's aim, pushed or the AI's; a tool has none on the floor.
    @Test func spotIsTheAim() {
        var g = AimGlow()
        let rig = WindowRig()
        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        let t = rig.clock(w.contactTime)
        #expect(glow(rig, &g).court?.spot == AutoAim.aim(w.id, .attack, .power, rig.s)?.spot)
        rig.pad.down(.power, at: t - 0.4)
        rig.pad.push(.power, .upRight, at: t - 0.35)
        #expect(glow(rig, &g).court?.spot == AimPad.aim(.attack, .power, .upRight, side: .home, rig.s)?.spot)
        rig.pad.down(.soft, at: t - 0.3)
        rig.pad.push(.soft, .down, at: t - 0.25)
        let tool = glow(rig, &g)
        #expect(tool.court != nil && tool.court?.spot == nil)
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

    /// Tips land in the tip strip.
    @Test func tipsLandInTheTipStrip() {
        let rig = WindowRig()
        rig.open(.attack, 4, athlete: rig.home(.z4))
        let tips = AimPad.zones(.attack, .soft, side: .home, rig.s).map(\.1).filter { $0.shot == .tip }
        #expect(!tips.isEmpty)
        for tip in tips { #expect(LocalFrame.toLocal(tip.spot, team: .away).d < AimGlow.tipDepth + 0.2 + 1e-4) }
    }

    /// The set: a lane to each live hitter, and the lane lit is the hitter then set, pushed or not;
    /// a dump lights the setter's own.
    @Test func litLaneIsTheHitterSent() {
        let probe = WindowRig()
        let setter = probe.s.lineups[0].settingSetter(isServing: probe.s.isServing(.home))
        let hitters = liveCalls(probe.s, team: .home, passQuality: probe.s.notes.passQuality).map(\.0)
        #expect(hitters.count >= 2)
        for d in [nil] + PadDirection.allCases.map(Optional.some) {
            var g = AimGlow()
            let rig = WindowRig()
            let w = rig.open(.set, 7, athlete: setter)
            let rest = glow(rig, &g)
            #expect(Set(rest.lanes.map(\.hitter)) == Set(hitters))
            #expect(rest.lanes.allSatisfy { $0.from == rig.s.motion[setter]!.pos && $0.to == rig.s.motion[$0.hitter]!.pos })
            let t = rig.clock(w.contactTime)
            rig.pad.down(.power, at: t - 0.4)
            if let d { rig.pad.push(.power, d, at: t - 0.3) }
            let lit = glow(rig, &g).lanes.filter(\.lit)
            #expect(lit.count == 1 && lit[0].level == AimGlow.lit)
            rig.pad.up(.power, at: t)
            #expect(rig.sink.actions == [.setTo(contact: w.id, hitter: lit[0].hitter)])
        }
    }

    /// After the set the chosen lane flashes and the rest fade; then the floor is clear.
    @Test func chosenLaneFlashes() {
        var g = AimGlow()
        let rig = WindowRig()
        let setter = rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home))
        rig.open(.set, 7, athlete: setter)
        let lanes = glow(rig, &g, time: 10).lanes
        let chosen = lanes.first { $0.lit }!.hitter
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
