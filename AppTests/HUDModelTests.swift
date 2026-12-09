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

    /// The ring is green (`perfect`) only within ±`Tuning.perfectWindow` of the owned contact time,
    /// and its rendered diameter decelerates as it approaches the target.
    @Test func ringTurnsGreen() {
        let rig = WindowRig()
        let w = rig.open(.receive, 3, athlete: rig.home(.z1), inTicks: 60)
        let (hud, _) = model(rig)
        let t = w.contactTime
        let p = Tuning.perfectWindow
        for (off, perfect) in [(-0.2, false), (-(p + 0.0005), false), (-(p - 0.0005), true), (0, true), (p - 0.001, true), (p + 0.0005, false), (0.12, false)] {
            hud.update(.init(live: rig.s, time: t + off, view: rig.view))
            #expect(hud.ring?.perfect == perfect, "at \(off)")
        }
        // Decelerating approach: closes slower over the last 10% than over the first 10%.
        let nearDelta = HUDModel.RingState.easedDiameter(progress: 0.1) - HUDModel.RingState.easedDiameter(progress: 0)
        let farDelta = HUDModel.RingState.easedDiameter(progress: 1.0) - HUDModel.RingState.easedDiameter(progress: 0.9)
        #expect(nearDelta < farDelta * 0.65)
        // It closes toward the moment: wide early, shut on time.
        hud.update(.init(live: rig.s, time: t - 0.5, view: rig.view))
        let early = hud.ring!.progress
        hud.update(.init(live: rig.s, time: t, view: rig.view))
        #expect(early > 0.3 && hud.ring!.progress == 0)
        // A block's ring closes half a jump before the attack: the jump peaks on it.
        let block = OwnedWindow(id: ContactID(raw: 9), kind: .block, contactStep: 900, athlete: nil, openedStep: 850)
        let jumpAt = block.contactTime - Double(Tuning.blockJumpTicks / 2) * Tuning.dt
        #expect(HUDModel.ring(for: block, at: .zero, time: jumpAt).perfect)
        #expect(!HUDModel.ring(for: block, at: .zero, time: block.contactTime).perfect)
    }

    /// The serve's ring closes on the ball, at the contact point the toss rises to (never on the
    /// aim), from the toss to the contact; it's green only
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
        rig.ownership.observe([.window(c, .serve, owner: soloHuman, contactStep: Int((contact * 60).rounded(.up)))], in: rig.s)
        let ball = rig.view.point(SceneMapping.tossContact(rig.s.motion[server]!.pos, team: .home, game: rig.s.settings.gameType))!
        // Aiming: the ring stays on the ball.
        let spot = LocalFrame.toWorld(LocalSpot(d: 6, l: 1), team: .away)
        let choice = ActionPad.Choice(contact: c, kind: .serve, shot: .power, actionDown: true, actionDirection: nil,
                                      aim: PadAim(spot: spot, shot: .power), hitter: nil, dump: false, pushed: true)
        hud.update(.init(live: rig.s, time: press + 0.3, view: rig.view, choice: choice))
        guard let ring = hud.ring else {
            Issue.record("no ring")
            return
        }
        #expect(hypot(ring.center.x - ball.x, ring.center.y - ball.y) < 0.5)
        // Wide as the toss goes up, closing to the contact.
        hud.update(.init(live: rig.s, time: press + 0.01, view: rig.view))
        #expect(hud.ring!.progress > 0.95 && hud.serveReady == nil)
        let p = Tuning.perfectWindow
        for (off, perfect) in [(-0.2, false), (-(p + 0.0005), false), (-(p - 0.0005), true), (0, true), (p - 0.001, true), (p + 0.0005, false), (0.2, false)] {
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

    /// In a real match the ring sits where the ball is met, in the air, not on the player's legs.
    @Test func ringIsWhereTheBallIsMet() {
        var seen: [TouchKind: Int] = [:]
        playSolo(seed: 3, seconds: 120) { s, _, ownership in
            guard let w = ownership.next, w.kind != .serve, w.kind != .block, s.phase == .rally, s.pending?.id == w.id, let b = s.ball else { return }
            let view = ScreenProjector(shot: CameraDirector.wideSideline, size: CGSize(width: 874, height: 402))
            let hud = HUDModel(human: soloHuman, ownership: ownership)
            hud.update(.init(live: s, view: view))
            guard let ring = hud.ring, let met = view.point(b.position(at: b.endTime)) else {
                Issue.record("\(w.kind): no ring")
                return
            }
            seen[w.kind, default: 0] += 1
            #expect(hypot(ring.center.x - met.x, ring.center.y - met.y) < 0.5, "\(w.kind)")
            // The arrow keeps off the ball.
            if let at = hud.arrowAt, let ball = view.point(b.position(at: min(s.time, b.endTime))) {
                #expect(hypot(at.x - ball.x, at.y - ball.y) > 18)
            }
        }
        #expect(seen.count >= 3 && seen.values.allSatisfy { $0 > 20 }, "\(seen)")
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
        // Your setter's dump is the soft thumb's, with no label.
        #expect(hud.setLabels.map(\.text) == live.filter { $0.0 != setter }.map(\.1.display))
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

    /// The labels say who the set is going to, and how surely; the others aren't lit. They're drawn,
    /// never touched: a thumb on one is a thumb like any other.
    @Test func chosenSetLabelIsLit() {
        for d in [nil] + PadDirection.allCases.map(Optional.some) {
            let rig = WindowRig()
            let w = rig.open(.set, 7, athlete: rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home)))
            let (hud, _) = model(rig)
            rig.pad.down(.aim, at: rig.clock(w.contactTime - 0.4))
            if let d { rig.pad.push(.aim, d, at: rig.clock(w.contactTime - 0.3)) }
            hud.update(.init(live: rig.s, view: rig.view, choice: rig.pad.choice))
            let lit = hud.setLabels.filter { $0.lit != .no }
            #expect(lit.map(\.lit) == [d == nil ? .auto : .pushed])
            let sticks = ThumbSticks(pad: rig.pad)
            sticks.size = rig.view.size
            sticks.swapped = { false }
            sticks.excludedRects = [HUDLayout(size: rig.view.size).menuRect]
            rig.pad.cancelAll()
            for label in hud.setLabels {
                sticks.began(label.at, t: rig.clock(w.contactTime - 0.4), touch: 1)
                #expect(sticks.sticks.values.map(\.center) == [label.at])
                sticks.ended(label.at, t: rig.clock(w.contactTime - 0.35), touch: 1)
            }
            #expect(rig.sink.actions.isEmpty)
            if let d {
                rig.pad.down(.aim, at: rig.clock(w.contactTime - 0.4))
                rig.pad.push(.aim, d, at: rig.clock(w.contactTime - 0.3))
            }
            rig.pad.down(.action, at: rig.clock(w.contactTime))
            #expect(rig.sink.actions == [d == nil ? .tap(contact: w.id) : .setTo(contact: w.id, hitter: lit[0].id)])
        }
    }

    /// The prompts: one word each.
    @Test func promptsExact() {
        let rig = WindowRig()
        let (hud, _) = model(rig)
        func prompt() -> String? {
            hud.update(.init(live: rig.s, view: rig.view, choice: rig.pad.choice))
            return hud.prompt
        }
        #expect(prompt() == nil)
        rig.open(.serve, 2, athlete: rig.s.lineups[0].server(), inTicks: 300)
        #expect(prompt() == "SERVE!")
        #expect(hud.ring == nil && hud.serveReady != nil) // ready cue until the toss is up
        rig.s.inputBuffer = [PlayerInput(human: soloHuman, tick: rig.s.tick, action: .press(contact: ContactID(raw: 2)))]
        #expect(prompt() == "AIM!")
        #expect(hud.serveReady == nil)
        rig.s.inputBuffer = []
        rig.closeAll()
        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        #expect(prompt() == "AIM!")
        let w0 = rig.clock(w.contactTime - 0.5)
        rig.pad.down(.aim, at: w0)
        #expect(prompt() == "AIM!")
        // The ring doesn't follow the aim.
        let ring = hud.ring
        rig.pad.push(.aim, .upLeft, at: w0)
        _ = prompt()
        #expect(hud.ring == ring)
        rig.closeAll()
        rig.open(.set, 4, athlete: rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home)))
        #expect(prompt() == "SET!")
        for (kind, word) in [(TouchKind.receive, "PASS!"), (.dig, "PASS!"), (.block, "BLOCK!")] {
            rig.closeAll()
            rig.open(kind, 5, athlete: rig.home(.z2))
            #expect(prompt() == word)
        }
        // Theirs to set: your read moves the block.
        rig.closeAll()
        rig.s.pending = PendingContact(kind: .set, team: .away, athlete: rig.s.lineups[1].server(), tick: rig.s.tick + 60,
                                       id: ContactID(raw: 9), owner: nil)
        #expect(prompt() == "BLOCK!")
    }

    /// Top control tips, shot badge, and trajectory arc reflect the live action thumb direction and
    /// respect Swap Thumbs.
    @Test(arguments: [false, true])
    func topTipsAndShotBadges(swapped: Bool) {
        let rig = WindowRig()
        let (hud, _) = model(rig)
        hud.swapped = { swapped }
        func update() { hud.update(.init(live: rig.s, view: rig.view, choice: rig.pad.choice)) }
        update()
        #expect(hud.tip == nil && hud.shotBadge == nil && hud.shotArc == nil)

        rig.open(.serve, 2, athlete: rig.s.lineups[0].server(), inTicks: 300)
        update()
        #expect(hud.tip?.aimLabel == (swapped ? "R AIM" : "L AIM"))
        #expect(hud.shotBadge?.text == "TOPSPIN")
        #expect(hud.shotArc != nil)
        let st = rig.clock(rig.s.time)
        rig.pad.down(.action, at: st)
        for (dir, label, shot) in [(PadDirection.up, "TOPSPIN", Shot.power), (.left, "CURVE ←", .curveLeft),
                                   (.right, "CURVE →", .curveRight), (.down, "FLOAT", .float)] {
            rig.pad.push(.action, dir, at: st + 0.1)
            update()
            #expect(hud.shotBadge?.text == label && hud.shotBadge?.shot == shot && hud.shotBadge?.active == true)
            #expect(hud.shotArc?.shot == shot)
        }
        rig.pad.cancelAll()
        rig.closeAll()

        let w = rig.open(.attack, 3, athlete: rig.home(.z4))
        update()
        #expect(hud.shotBadge?.text == "SPIKE" && hud.shotBadge?.active == false)
        let t = rig.clock(w.contactTime)
        rig.pad.down(.action, at: t - 0.4)
        for (dir, label, shot) in [(nil, "SPIKE", Shot.power), (.up, "POWER TIP", .powerTip),
                                   (.down, "TIP", .tip), (.left, "DOWN BALL", .downBall), (.right, "DOWN BALL", .downBall)] as [(PadDirection?, String, Shot)] {
            rig.pad.push(.action, dir, at: t - 0.3)
            update()
            #expect(hud.shotBadge?.text == label && hud.shotBadge?.shot == shot && hud.shotBadge?.active == true, "\(String(describing: dir))")
            #expect(hud.shotArc?.shot == shot)
        }
        rig.pad.cancelAll()
        rig.closeAll()
        update()
        #expect(hud.tip == nil && hud.shotBadge == nil)

        // Never outside a rally.
        rig.open(.attack, 10, athlete: rig.home(.z4))
        rig.s.phase = .huddle(untilTick: rig.s.tick + 600)
        update()
        #expect(hud.tip == nil && hud.shotBadge == nil)
    }

    /// DUMP appears in the set tip strip only when the set can be dumped.
    @Test func dumpTipOnlyWhenItCan() {
        var seen: Set<Bool> = []
        for rotation in 0..<6 {
            for quality: Float in [0.2, 1] {
                let rig = WindowRig()
                for _ in 0..<rotation { rig.s.lineups[0].rotate() }
                rig.s.notes.passQuality = quality
                let w = rig.open(.set, 7, athlete: rig.s.lineups[0].settingSetter(isServing: rig.s.isServing(.home)))
                let (hud, _) = model(rig)
                hud.swapped = { false }
                hud.update(.init(live: rig.s, view: rig.view, choice: rig.pad.choice))
                let can = AimPad.canDump(rig.s, contact: w.id)
                seen.insert(can)
                #expect(hud.tip?.items.contains { $0.id == "dump" } == can)
            }
        }
        #expect(seen == [true, false])
    }

    /// After 5 GOOD-or-better uses of a touch its tip strip is gone, and stay gone until reset; other
    /// touches keep theirs, and a worse grade doesn't count.
    @Test func tipsStopOnceLearnedAndCanReset() {
        let name = "HUDModelTests.\(UUID())"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let rig = WindowRig()
        let (hud, _) = model(rig)
        hud.defaults = d
        var id: UInt32 = 10
        func play(_ kind: TouchKind, _ grade: Grade) -> Bool {
            id += 1
            let w = rig.open(kind, id, athlete: rig.home(.z4), inTicks: 20)
            hud.update(.init(live: rig.s, view: rig.view))
            let shown = hud.tip != nil
            rig.ownership.observe([.judged(w.id, grade)], in: rig.s)
            rig.closeAll()
            hud.update(.init(live: rig.s, events: [.judged(w.id, grade)], view: rig.view))
            #expect(hud.tip == nil)
            return shown
        }
        for g in [Grade.perfect, .early, .good, .miss, .late, .good, .wayLate, .perfect] { #expect(play(.attack, g)) }
        #expect(play(.attack, .good)) // the fifth
        #expect(!play(.attack, .good))
        #expect(play(.serve, .good))
        #expect(FeelSettings.goodUses(.attack, in: d) == 5 && FeelSettings.goodUses(.serve, in: d) == 1)
        // The next match, on this phone.
        let (next, _) = model(rig)
        next.defaults = d
        rig.open(.attack, 90, athlete: rig.home(.z4))
        next.update(.init(live: rig.s, view: rig.view))
        #expect(next.tip == nil)
        // Resetting restores tips.
        FeelSettings.resetHints(in: d)
        let (reset, _) = model(rig)
        reset.defaults = d
        reset.update(.init(live: rig.s, view: rig.view))
        #expect(reset.tip != nil)
    }

    /// A ring shows where a thumb came down, with the way it pushes, and fades as it lifts.
    @Test func thumbRings() {
        let rig = WindowRig()
        let (hud, _) = model(rig)
        let sticks = ThumbSticks(pad: rig.pad)
        sticks.size = rig.view.size
        sticks.swapped = { false }
        func update(_ time: Double) {
            var f = HUDModel.Frame(live: rig.s, time: time, view: rig.view)
            f.sticks = sticks.sticks
            hud.update(f)
        }
        update(10)
        #expect(hud.thumbs.isEmpty)
        let p = CGPoint(x: 800, y: 320)
        sticks.began(p, t: 1010, touch: 1)
        update(10.01)
        #expect(hud.thumbs == [HUDModel.ThumbRing(thumb: .action, center: p, direction: nil, opacity: 1)])
        sticks.moved(CGPoint(x: 800, y: 280), t: 1010.1, touch: 1)
        update(10.1)
        #expect(hud.thumbs.map(\.center) == [p] && hud.thumbs[0].direction == .up)
        sticks.ended(CGPoint(x: 800, y: 280), t: 1010.2, touch: 1)
        update(10.2)
        update(10.3)
        #expect(hud.thumbs.count == 1 && hud.thumbs[0].opacity > 0.3 && hud.thumbs[0].opacity < 0.9)
        update(10.5)
        #expect(hud.thumbs.isEmpty)
    }

    /// Nothing presented during a rally (prompts, tips, grades, big words) ever enters the lower
    /// thumb zones; and READY in the huddle sits cleanly in the bottom-right corner off the top bar.
    @Test func nothingUnderThumbsAndReadyInCorner() {
        for layout in phoneLayouts {
            let thumbs = layout.thumbZones
            #expect(thumbs.count == 2)
            for rect in layout.fixedRects + [layout.tipRect] {
                for tz in thumbs {
                    #expect(!rect.intersects(tz), "\(rect) intersects thumb zone \(tz)")
                }
            }
            for x in stride(from: CGFloat(0), through: layout.size.width, by: 20) {
                for y in stride(from: CGFloat(0), through: layout.size.height, by: 40) {
                    let p = HUDModel.beside(CGPoint(x: x, y: y), in: layout.size)
                    #expect(abs(p.x - x) >= HUDModel.flashHalf + 12)
                    #expect(p.x >= HUDModel.flashHalf && p.x <= layout.size.width - HUDModel.flashHalf && p.y > HUDLayout.topBand)
                    #expect(p.y < layout.thumbZoneTop, "grade flash entered thumb zone")
                }
            }
            // Big words (high or low) stay above the thumb zones.
            for high in [true, false] {
                let w = HUDModel.BigWord(text: "BOUNCE!", pool: .power, tilt: 4, high: high, serial: 1)
                #expect(HUDModel.wordRect(w, layout.size).midY < layout.thumbZoneTop)
            }
            // Huddle READY floats cleanly in the bottom-right safe area, well clear of the top bar & score.
            let ready = layout.readyRect
            #expect(ready.minY > HUDLayout.topBand + 100)
            #expect(ready.maxX <= layout.size.width - layout.trailing)
            #expect(ready.maxY <= layout.size.height - max(layout.insets.bottom, HUDLayout.edge))
            #expect(!ready.intersects(layout.scoreRect))
        }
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
        f.events = [.point(.home, .block)]
        hud.update(f)
        #expect(hud.banner?.text == "ROOF")
        f.events = [.fire(rig.home(.z4), on: true)]
        hud.update(f)
        #expect(hud.banner?.text == "ON FIRE" && hud.banner?.hot == true)
        #expect(HUDModel.banner(for: .point(.away, .kill))?.0 == "KILL")
        #expect(HUDModel.banner(for: .point(.home, .ace))?.0 == "ACE")
        #expect(HUDModel.banner(for: .point(.home, .attackError)) == nil)
    }

}
