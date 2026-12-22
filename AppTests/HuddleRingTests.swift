import CoreGraphics
import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

/// The huddle on the court (radial huddle design): tap a player, pick from the ring around them.
@MainActor
@Suite struct HuddleRingTests {
    private func huddleRig(_ settings: MatchSettings = MatchSettings(), humans extra: [HumanSlot] = []) -> (WindowRig, HUDModel, Sink) {
        let rig = WindowRig()
        rig.s = GameState(settings: settings, humans: [HumanSlot(id: soloHuman, team: .home)] + extra)
        rig.s.tick = 600
        Huddle.begin(&rig.s)
        let hud = HUDModel(human: soloHuman, ownership: rig.ownership)
        let sink = Sink()
        hud.send = { sink.send($0, 0) }
        hud.update(.init(live: rig.s, view: rig.view))
        return (rig, hud, sink)
    }

    /// The home player on court in the front or back row at `position`.
    private func find(_ s: GameState, _ position: Position, front: Bool) -> AthleteID? {
        let court = s.lineups[0].onCourt(isServing: s.isServing(.home))
        return court.first { $0.key.isFrontRow == front && s.rosters[0][$0.value].position == position }?.value
    }

    private func open(_ hud: HUDModel, _ id: AthleteID) {
        guard let p = hud.huddle?.players.first(where: { $0.id == id }) else {
            Issue.record("\(id) has no tag")
            return
        }
        hud.tapCourt(at: p.body)
        #expect(hud.huddle?.ring?.athlete == id)
    }

    /// The ring is ME, the player's plays for their role and row, then BALL: an outside in the
    /// front row 4, GO, HUT, 32; in the back row PIPE, BIC, A; a front-row middle 1, 31, BACK 1,
    /// SLIDE; a 5-1 front-row setter DUMP; the libero only ME and BALL.
    @Test func ringContentsPerRoleAndRow() throws {
        let (rig, hud, _) = huddleRig()
        let s = rig.s
        func kinds(_ id: AthleteID) -> [HUDModel.SliceKind] {
            HUDModel.slices(for: id, s, human: soloHuman, pick: .ball, call: nil).map(\.kind)
        }
        let frontOH = try #require(find(s, .outside, front: true))
        #expect(kinds(frontOH) == [.me, .play(.four), .play(.go), .play(.hut), .play(.thirtyTwo), .ball])
        let backOH = try #require(find(s, .outside, front: false))
        #expect(kinds(backOH) == [.me, .play(.pipe), .play(.bic), .play(.a), .ball])
        let frontMB = try #require(find(s, .middle, front: true))
        #expect(kinds(frontMB) == [.me, .play(.one), .play(.thirtyOne), .play(.backOne), .play(.slide), .ball])
        let libero = s.lineups[0].libero
        if s.lineups[0].onCourt(isServing: s.isServing(.home)).values.contains(libero) {
            #expect(kinds(libero) == [.me, .ball])
        }
        // In the open ring: the current call is checked, and BALL while following the ball.
        open(hud, frontOH)
        let ring = try #require(hud.huddle?.ring)
        #expect(ring.slices.filter(\.checked).map(\.kind) == [.play(.four), .ball])
        #expect(ring.slices.count == 6)
        #expect(hud.huddle?.players.first { $0.id == frontOH }?.tag == "#\(s.rosters[0][frontOH].number) · 4")

        // A rotation with the setter in the front row: the dump.
        var dumped = false
        for r in 1...6 {
            var settings = MatchSettings()
            settings.teams[0].startingRotation = r
            let t = GameState(settings: settings, humans: [HumanSlot(id: soloHuman, team: .home)])
            guard let setter = find(t, .setter, front: true) else { continue }
            #expect(HUDModel.slices(for: setter, t, human: soloHuman, pick: .ball, call: nil).map(\.kind) == [.me, .play(.dump), .ball])
            dumped = true
        }
        #expect(dumped)
    }

    /// Six tags on your own side only, during the huddle only: "#n · CALL" or "#n". Nobody
    /// playing, or a rally, draws none.
    @Test func tagsOnlyOwnSixInHuddle() {
        let (rig, hud, _) = huddleRig()
        let tags = hud.huddle?.players ?? []
        #expect(tags.count == 6)
        #expect(tags.allSatisfy { $0.id.team == .home })
        for p in tags {
            let n = rig.s.rosters[0][p.id].number
            #expect(p.tag == (p.call.map { "#\(n) · \($0.display)" } ?? "#\(n)"))
        }
        #expect(tags.contains { $0.call == nil }) // the libero or a back-row middle or setter
        // No tag covers another, even with two players side by side.
        var close = tags
        close[1].head = CGPoint(x: close[0].head.x + 10, y: close[0].head.y + 4)
        close[1].tagAt = close[1].head
        // On a phone, and at an iPad's bigger text.
        let sizes: [CGFloat] = [1, 1, 1.6]
        for (tags, scale) in zip([tags, close, close], sizes) {
            var set = tags
            HUDModel.spreadTags(&set, scale: scale)
            let rects = set.map { p in
                let size = HUDModel.tagSize(p, scale: scale)
                return CGRect(x: p.tagAt.x - size.width / 2, y: p.tagAt.y - size.height + 11 * scale, width: size.width, height: size.height)
            }
            for a in rects.indices {
                for b in rects.indices where b > a { #expect(!rects[a].insetBy(dx: 1, dy: 1).intersects(rects[b].insetBy(dx: 1, dy: 1))) }
            }
        }
        rig.s.phase = .rally
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.huddle == nil)

        let bots = HUDModel(human: nil, ownership: .nobody)
        var s = GameState(settings: MatchSettings())
        Huddle.begin(&s)
        bots.update(.init(live: s, view: rig.view))
        #expect(bots.huddle == nil && bots.arrowAthlete == nil && bots.prompt == nil)
    }

    /// ME plays as them (one tap, the ring closes, they wear the ME badge); BALL follows the ball;
    /// a play is one tap too and shows on the court; empty court closes the ring.
    @Test func pickMeAndBall() throws {
        let (rig, hud, sink) = huddleRig()
        let oh = try #require(find(rig.s, .outside, front: true))
        #expect(hud.huddle?.ballPicked == true)
        #expect(hud.followsBall)
        #expect(hud.huddle?.players.contains { $0.me } == false)

        open(hud, oh)
        hud.choose(.me)
        #expect(sink.actions == [.pick(.athlete(oh))])
        #expect(hud.huddle?.ring == nil)
        #expect(hud.huddle?.players.first { $0.me }?.id == oh)
        #expect(hud.huddle?.ballPicked == false)
        #expect(!hud.followsBall)
        // SpikeCore takes it; the state shows it.
        #expect(Huddle.apply(sink.actions[0], from: soloHuman, &rig.s))
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.huddle?.players.first { $0.me }?.id == oh)

        // A play: one tap, drawn on the court for a moment.
        open(hud, oh)
        hud.preview(.play(.go))
        #expect(hud.huddle?.preview?.call == .go)
        hud.choose(.play(.go))
        #expect(sink.actions.last == .call(oh, .go))
        #expect(hud.huddle?.ring == nil)
        #expect(hud.huddle?.players.first { $0.id == oh }?.tag.hasSuffix("· GO") == true)
        #expect(hud.huddle?.preview?.call == .go)

        // BALL from another player's ring: nobody wears ME.
        let other = try #require(hud.huddle?.players.first { $0.id != oh }?.id)
        open(hud, other)
        // Tapping another player moves the ring.
        hud.tapCourt(at: try #require(hud.huddle?.players.first { $0.id == oh }).body)
        #expect(hud.huddle?.ring?.athlete == oh)
        hud.choose(.ball)
        #expect(sink.actions.last == .pick(.ball))
        #expect(hud.huddle?.players.contains { $0.me } == false)
        #expect(hud.huddle?.ballPicked == true)

        // Empty court closes it; the same player twice too.
        open(hud, oh)
        hud.tapCourt(at: CGPoint(x: 2, y: 398))
        #expect(hud.huddle?.ring == nil)
        open(hud, oh)
        hud.tapCourt(at: try #require(hud.huddle?.players.first { $0.id == oh }).body)
        #expect(hud.huddle?.ring == nil)

        // A long press says what it means.
        open(hud, oh)
        hud.explain(.play(.hut))
        #expect(hud.huddle?.meaning == PlayCall.hut.meaning)

        // READY.
        hud.tapReady()
        #expect(sink.actions.last == .ready)
        #expect(hud.huddle?.ready == true)
    }

    /// Two humans on one team: the player the other picked wears their nickname, ME on them is
    /// locked and sends nothing, and their plays can still be called.
    @Test func teammateLocksMe() throws {
        let mate = HumanID(raw: 2)
        let (rig0, _, _) = huddleRig()
        let oh = try #require(find(rig0.s, .outside, front: true))
        let (rig, hud, sink) = huddleRig(humans: [HumanSlot(id: mate, team: .home, pick: .athlete(oh))])
        hud.nickname = { $0 == mate ? "Kong Koala" : nil }
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.huddle?.players.first { $0.id == oh }?.takenBy == "Kong Koala")
        #expect(hud.huddle?.players.filter { $0.takenBy != nil }.count == 1)
        open(hud, oh)
        let me = try #require(hud.huddle?.ring?.slices.first { $0.kind == .me })
        #expect(me.locked)
        hud.choose(.me)
        #expect(sink.actions.isEmpty)
        #expect(hud.huddle?.ring != nil)
        hud.choose(.play(.hut))
        #expect(sink.actions == [.call(oh, .hut)])
        // Without a name for them, the badge still says it's taken.
        hud.nickname = { _ in nil }
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.huddle?.players.first { $0.id == oh }?.takenBy == "TEAMMATE")
    }

    /// The huddle ending with the ring open (the countdown ran out, or everyone's READY) takes
    /// the ring, the tags and READY with it; the next huddle starts closed.
    @Test func huddleEndsClosesRing() throws {
        let (rig, hud, _) = huddleRig()
        let oh = try #require(find(rig.s, .outside, front: true))
        open(hud, oh)
        hud.preview(.play(.go))
        rig.s.phase = .preServe(untilTick: rig.s.tick + 60)
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.huddle == nil)
        Huddle.begin(&rig.s)
        hud.update(.init(live: rig.s, view: rig.view))
        #expect(hud.huddle?.ring == nil && hud.huddle?.preview == nil && hud.huddle?.ready == false)
    }

    /// Nothing in the HUD switches players: through a whole huddle (taps and the controller) and a
    /// rally, only `pick`, `call` and `ready` go out.
    @Test func noSwitchFromTheUI() throws {
        let (rig, hud, sink) = huddleRig()
        let oh = try #require(find(rig.s, .outside, front: true))
        open(hud, oh)
        hud.choose(.me)
        open(hud, oh)
        hud.choose(.play(.hut))
        hud.controllerY()
        hud.controllerStick(CGPoint(x: 1, y: 0))
        hud.controllerStick(.zero)
        hud.controllerA()
        hud.controllerStick(CGPoint(x: 0, y: -1))
        hud.controllerStick(.zero)
        hud.controllerA()
        hud.controllerStart()
        rig.s.phase = .rally
        hud.update(.init(live: rig.s, view: rig.view))
        for f in [hud.controllerA(), hud.controllerB(), hud.controllerY(), hud.controllerStart(),
                  hud.controllerStick(CGPoint(x: 1, y: 0))] {
            #expect(!f)
        }
        #expect(!sink.actions.isEmpty)
        for a in sink.actions {
            switch a {
            case .pick, .call, .ready: break
            default: Issue.record("the HUD sent \(a)")
            }
        }
    }

    /// The controller in the huddle: the stick moves the highlight, A opens the ring, the stick
    /// picks a slice and A takes it, B closes, Y toggles the ball, Start is READY.
    @Test func controllerHuddleOnly() throws {
        let (rig, hud, sink) = huddleRig()
        let players = try #require(hud.huddle?.players)
        #expect(hud.controllerStick(CGPoint(x: 1, y: 0)))
        let first = try #require(hud.huddle?.highlight)
        hud.controllerStick(.zero)
        // Held over, it doesn't repeat until let go.
        hud.controllerStick(CGPoint(x: 1, y: 0))
        let second = hud.huddle?.highlight
        hud.controllerStick(CGPoint(x: 0.9, y: 0))
        #expect(hud.huddle?.highlight == second)
        #expect(players.contains { $0.id == first })
        hud.controllerStick(.zero)

        #expect(hud.controllerA())
        let ring = try #require(hud.huddle?.ring)
        #expect(ring.athlete == second)
        // The stick toward ME (at the top of a full ring) picks it.
        let meAt = try #require(ring.slices.first { $0.kind == .me }).offset
        let m = hypot(meAt.x, meAt.y)
        hud.controllerStick(CGPoint(x: meAt.x / m, y: meAt.y / m))
        #expect(hud.huddle?.ring?.slices.first { $0.selected }?.kind == .me)
        hud.controllerStick(.zero)
        hud.controllerA()
        #expect(sink.actions == [.pick(.athlete(ring.athlete))])
        #expect(hud.huddle?.ring == nil)

        hud.controllerA()
        #expect(hud.huddle?.ring != nil)
        #expect(hud.controllerB())
        #expect(hud.huddle?.ring == nil)

        hud.controllerY()
        #expect(sink.actions.last == .pick(.ball))
        hud.controllerY()
        #expect(sink.actions.last == .pick(.athlete(ring.athlete)))
        hud.controllerStart()
        #expect(sink.actions.last == .ready)

        // In a rally the pad isn't the huddle's.
        rig.s.phase = .rally
        hud.update(.init(live: rig.s, view: rig.view))
        let before = sink.actions.count
        #expect(!hud.controllerA() && !hud.controllerY() && !hud.controllerB() && !hud.controllerStart())
        #expect(sink.actions.count == before)
    }

    /// Review Focus 1: wherever the player stands, every button of a 2–6 button ring is on screen
    /// below the top bar, and no two overlap.
    @Test func ringStaysOnScreen() {
        for layout in phoneLayouts {
            let top = layout.topBand + 4
            let bottom = layout.size.height - max(layout.insets.bottom, HUDLayout.edge)
            let bounds = CGRect(x: layout.leading, y: top, width: layout.size.width - layout.leading - layout.trailing,
                                height: bottom - top)
            let inner = bounds.insetBy(dx: RadialLayout.button / 2 - 0.5, dy: RadialLayout.button / 2 - 0.5)
            for count in 2...6 {
                for i in 0...8 {
                    for j in 0...4 {
                        let c = CGPoint(x: layout.size.width * CGFloat(i) / 8, y: layout.size.height * CGFloat(j) / 4)
                        let offsets = RadialLayout.offsets(count: count, center: c, bounds: bounds)
                        #expect(offsets.count == count)
                        let ps = offsets.map { CGPoint(x: c.x + $0.x, y: c.y + $0.y) }
                        for p in ps { #expect(inner.contains(p), "\(layout.size) \(count) at \(c): \(p)") }
                        for a in 0..<ps.count {
                            for b in (a + 1)..<ps.count {
                                #expect(hypot(ps[a].x - ps[b].x, ps[a].y - ps[b].y) >= RadialLayout.button - 0.5)
                            }
                        }
                    }
                }
            }
        }
    }
}
