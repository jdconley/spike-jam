import CoreGraphics
import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

@MainActor
@Suite struct HUDModelTests {
    private func model(_ rig: WindowRig) -> (HUDModel, Sink) {
        let hud = HUDModel(human: soloHuman, ownership: rig.ownership)
        let sink = Sink()
        hud.send = { sink.send($0, 0) }
        return (hud, sink)
    }

    /// The ring is green (`perfect`) only within ±60 ms of the owned contact time.
    @Test func ringTurnsGreen() {
        let rig = WindowRig()
        let w = rig.open(.receive, 3, athlete: rig.home(.z1), inTicks: 60)
        let (hud, _) = model(rig)
        let t = w.contactTime
        for (off, perfect) in [(-0.2, false), (-0.0605, false), (-0.0595, true), (0, true), (0.059, true), (0.0605, false), (0.09, false)] {
            hud.update(.init(live: rig.s, time: t + off, view: rig.view))
            #expect(hud.ring?.perfect == perfect, "at \(off)")
        }
        // It closes toward the moment: wide early, shut on time.
        hud.update(.init(live: rig.s, time: t - 0.5, view: rig.view))
        let early = hud.ring!.progress
        hud.update(.init(live: rig.s, time: t, view: rig.view))
        #expect(early > 0.3 && hud.ring!.progress == 0)
        // A block's ring closes half a jump before the attack: the jump peaks on it.
        let block = OwnedWindow(id: ContactID(raw: 9), kind: .block, contactTick: 900, athlete: nil, openedTick: 850)
        let jumpAt = block.contactTime - Double(Tuning.blockJumpTicks / 2) * Tuning.dt
        #expect(HUDModel.ring(for: block, at: .zero, time: jumpAt).perfect)
        #expect(!HUDModel.ring(for: block, at: .zero, time: block.contactTime).perfect)
    }

    /// The serve's ring closes on the ball, at the contact point the toss rises to (never on the
    /// aim, which has its reticle on their court), from the toss to the contact; it's green only
    /// within ±60 ms of the contact, then passes and fades.
    @Test func serveRingOnTheBall() {
        let rig = WindowRig()
        let server = rig.s.lineups[0].server()
        let c = ContactID(raw: 2)
        rig.open(.serve, 2, athlete: server, inTicks: 300)
        let (hud, _) = model(rig)
        let press = rig.s.time + 0.2
        let tick = Int((press / Tuning.dt).rounded(.down))
        rig.s.inputBuffer = [PlayerInput(human: soloHuman, tick: tick, offset: Float(press - Double(tick) * Tuning.dt),
                                         action: .press(contact: c))]
        let contact = press + Tuning.tossSeconds
        rig.ownership.observe([.window(c, .serve, owner: soloHuman, contactTick: Int((contact * 60).rounded(.up)))], in: rig.s)
        let ball = rig.view.point(SceneMapping.tossContact(rig.s.motion[server]!.pos, team: .home, game: rig.s.settings.gameType))!
        // Aiming: the reticle is on their court, the ring stays on the ball.
        let spot = LocalFrame.toWorld(LocalSpot(d: 6, l: 1), team: .away)
        let choice = ActionPad.Choice(contact: c, kind: .serve, thumb: .power, aim: PadAim(spot: spot, shot: .power), hitter: nil,
                                      dump: false, pushed: true)
        hud.update(.init(live: rig.s, time: press + 0.3, view: rig.view, choice: choice))
        guard let ring = hud.ring, let reticle = hud.reticle else {
            Issue.record("no ring or reticle")
            return
        }
        #expect(hypot(ring.center.x - ball.x, ring.center.y - ball.y) < 0.5)
        #expect(hypot(reticle.at.x - ball.x, reticle.at.y - ball.y) > 40)
        // Wide as the toss goes up, closing to the contact.
        hud.update(.init(live: rig.s, time: press + 0.01, view: rig.view))
        #expect(hud.ring!.progress > 0.95)
        for (off, perfect) in [(-0.2, false), (-0.0605, false), (-0.0595, true), (0, true), (0.059, true), (0.0605, false), (0.2, false)] {
            hud.update(.init(live: rig.s, time: contact + off, view: rig.view))
            #expect(hud.ring?.perfect == perfect, "at \(off)")
        }
        hud.update(.init(live: rig.s, time: contact, view: rig.view))
        #expect(hud.ring!.progress == 0 && hud.ring!.opacity == 1)
        // Held past it: the ring shrinks through and fades out over the LATE window.
        hud.update(.init(live: rig.s, time: contact + 0.15, view: rig.view))
        #expect(hud.ring!.progress < 0 && hud.ring!.opacity < 0.5)
        hud.update(.init(live: rig.s, time: contact + Tuning.earlyLateWindow, view: rig.view))
        #expect(hud.ring!.opacity == 0)
    }

    /// With your setter's window open, the labels read the live calls' names, and calls that
    /// aren't live off this pass are greyed.
    @Test func setLabelsUsePlayNames() {
        let rig = WindowRig()
        let setter = rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home))
        rig.open(.set, 7, athlete: setter)
        let (hud, _) = model(rig)
        rig.s.notes.passQuality = 1
        hud.update(.init(live: rig.s, view: rig.view))
        let live = liveCalls(rig.s, team: .home, passQuality: 1)
        #expect(!hud.setLabels.isEmpty)
        #expect(hud.setLabels.map(\.text) == live.map(\.1.display))
        #expect(hud.setLabels.allSatisfy { $0.live })

        // Off a poor pass the quick isn't live: the middle's label is grey, the rest fall back.
        rig.s.notes.passQuality = 0.4
        hud.update(.init(live: rig.s, view: rig.view))
        let poor = liveCalls(rig.s, team: .home, passQuality: 0.4)
        let grey = hud.setLabels.filter { !$0.live }
        #expect(!grey.isEmpty)
        for label in grey {
            #expect(rig.s.rosters[0][label.id].position == .middle)
            #expect(!poor.contains { $0.0 == label.id })
        }
        for label in hud.setLabels where label.live {
            #expect(poor.first { $0.0 == label.id }?.1.display == label.text)
        }
        // Not your set, no labels.
        rig.open(.receive, 8, athlete: rig.home(.z1))
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.setLabels.isEmpty)
    }

    /// The prompts: short, since the floor shows how to aim and set.
    @Test func promptsExact() {
        let rig = WindowRig()
        let (hud, _) = model(rig)
        rig.open(.serve, 2, athlete: rig.s.lineups[0].server(), inTicks: 300)
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.prompt == "TAP TO TOSS")
        #expect(hud.ring == nil) // no ring until the toss is up
        rig.s.inputBuffer = [PlayerInput(human: soloHuman, tick: rig.s.tick, action: .press(contact: ContactID(raw: 2)))]
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.prompt == "AIM!")
        rig.s.inputBuffer = []
        rig.closeAll()
        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.prompt == "AIM!")
        let w0 = rig.clock(w.contactTime - 0.5)
        rig.pad.down(.power, at: w0)
        hud.update(.init(live: rig.s, view: rig.view, choice: rig.pad.choice))
        #expect(hud.prompt == "AIM!")
        #expect(hud.reticle != nil)
        // The ring doesn't follow the aim, and a tool has no spot on the floor.
        let ring = hud.ring
        rig.pad.push(.power, .upLeft, at: w0)
        hud.update(.init(live: rig.s, view: rig.view, choice: rig.pad.choice))
        #expect(hud.ring == ring)
        rig.pad.down(.soft, at: w0)
        rig.pad.push(.soft, .down, at: w0)
        hud.update(.init(live: rig.s, view: rig.view, choice: rig.pad.choice))
        #expect(hud.reticle == nil)
        rig.closeAll()
        rig.open(.set, 4, athlete: rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home)))
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.prompt == "SET!")
    }

    /// A judged touch flashes its grade; banners name the big moments.
    @Test func gradesAndBanners() {
        let rig = WindowRig()
        let (hud, _) = model(rig)
        let w = rig.open(.receive, 3, athlete: rig.home(.z1))
        rig.ownership.observe([.judged(w.id, .perfect)], in: rig.s)
        hud.update(.init(live: rig.s, events: [.judged(w.id, .perfect), .judged(ContactID(raw: 99), .miss)], view: rig.view))
        #expect(hud.flashes.map(\.text) == ["PERFECT"])
        #expect(hud.flashes[0].perfect)
        var f = HUDModel.Frame(live: rig.s, view: rig.view)
        f.shownEvents = [.point(.home, .block)]
        hud.update(f)
        #expect(hud.banner?.text == "ROOF")
        f.shownEvents = [.fire(rig.home(.z4), on: true)]
        hud.update(f)
        #expect(hud.banner?.text == "ON FIRE" && hud.banner?.hot == true)
        #expect(HUDModel.banner(for: .point(.away, .kill))?.0 == "KILL")
        #expect(HUDModel.banner(for: .point(.home, .ace))?.0 == "ACE")
        #expect(HUDModel.banner(for: .point(.home, .attackError)) == nil)
    }

}
