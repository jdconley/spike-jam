import CoreGraphics
import Foundation
import SpikeCore
import Testing
@testable import SpikeJam

/// A gamepad plays exactly the same way as thumbs (thumb controls spec §1, "Gamepad").
@MainActor
@Suite struct ControllerInputTests {
    /// One thing a hand does.
    private enum Move {
        case press, push(PadDirection), center, release
    }

    private func vector(_ d: PadDirection) -> CGPoint {
        let a = Double(d.rawValue) * .pi / 4
        return CGPoint(x: sin(a), y: -cos(a))
    }

    private func controller(_ pad: ActionPad, _ ownership: HumanOwnership) -> (ControllerInput, HUDModel) {
        let hud = HUDModel(human: soloHuman, ownership: ownership)
        return (ControllerInput(pad: pad, hud: hud), hud)
    }

    /// The same script through the screen and the pad, on a real match's moment: the same actions at
    /// the same times.
    @Test func sameActionsAsThumbs() {
        // Seconds from the contact (or the toss's top, for a serve).
        let scripts: [[(Double, Move)]] = [
            [(-0.5, .press), (-0.4, .push(.upLeft)), (0, .release)],
            [(-0.5, .press), (-0.4, .push(.right)), (-0.02, .push(.up)), (0.01, .release)],
            [(-0.5, .press), (-0.4, .push(.down)), (-0.2, .center), (0, .release)],
            [(-0.5, .press), (-0.3, .release), (-0.1, .press), (0.02, .release)],
            [(-0.1, .press), (0, .release)],
        ]
        for kind in [TouchKind.serve, .receive, .set, .attack, .block] {
            let moment = Moment.opening(kind, "late") { s in
                kind != .block || s.notes.block.map { $0.attackTick - s.tick > 42 } ?? false
            }
            for thumb in [PadThumb.power, .soft] {
                for script in scripts {
                    let want = run(moment, script) { rig in
                        let sticks = ThumbSticks(pad: rig.pad)
                        sticks.size = phoneLayouts[0].size
                        sticks.swapped = { false }
                        let home = CGPoint(x: thumb == .power ? 560 : 90, y: 280)
                        return { move, t in
                            switch move {
                            case .press: sticks.began(home, t: t, touch: 1)
                            case .push(let d):
                                let v = self.vector(d)
                                sticks.moved(CGPoint(x: home.x + v.x * 40, y: home.y + v.y * 40), t: t, touch: 1)
                            case .center: sticks.moved(home, t: t, touch: 1)
                            case .release: sticks.ended(home, t: t, touch: 1)
                            }
                        }
                    }
                    #expect(!want.isEmpty)
                    let buttons: [ControllerInput.Button] = thumb == .power ? [.a, .rightTrigger] : [.x, .leftTrigger]
                    for button in buttons {
                        for dpad in [false, true] {
                            let got = run(moment, script) { rig in
                                let (controller, hud) = self.controller(rig.pad, rig.ownership)
                                return { move, t in
                                    _ = hud
                                    @MainActor func stick(_ v: CGPoint) {
                                        if dpad {
                                            // A d-pad is all or nothing on each axis.
                                            func snap(_ c: CGFloat) -> CGFloat { abs(c) < 0.3 ? 0 : c < 0 ? -1 : 1 }
                                            controller.moved(dpad: CGPoint(x: snap(v.x), y: snap(v.y)), at: t)
                                        } else {
                                            controller.moved(stick: v, at: t)
                                        }
                                    }
                                    switch move {
                                    case .press: controller.button(button, true, at: t)
                                    case .push(let d): stick(self.vector(d))
                                    case .center: stick(.zero)
                                    case .release: controller.button(button, false, at: t)
                                    }
                                }
                            }
                            #expect(got == want, "\(kind) \(thumb) \(button) d-pad \(dpad): \(got) not \(want)")
                        }
                    }
                }
            }
        }
    }

    /// Plays `script` on a fresh rig; what was sent and when.
    private func run(_ moment: Moment, _ script: [(Double, Move)], _ make: (PlayRig) -> @MainActor (Move, Double) -> Void) -> [String] {
        let rig = PlayRig(moment)
        let hand = make(rig)
        let serve = rig.w.kind == .serve
        // A serve's first press tosses: the ring is a toss later.
        let ring = serve ? rig.now + 0.1 + Tuning.tossSeconds : rig.clock(rig.w.actTime)
        for (i, (off, move)) in script.enumerated() {
            let t = serve && i == 0 ? rig.now + 0.1 : max(rig.now, ring + off)
            rig.go(to: t)
            hand(move, t)
        }
        rig.go(for: 0.1)
        return rig.sink.sent.map { "\($0.action) \(String(format: "%.6f", $0.time))" }
    }

    /// A stick already over when the button goes down is the push, however quick the press; back at
    /// the center it isn't.
    @Test func stickHeldBeforeThePress() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        controller.moved(stick: vector(.upRight), at: rig.now)
        rig.go(to: t - 0.02)
        controller.button(.a, true, at: t - 0.02)
        rig.go(to: t)
        controller.button(.a, false, at: t)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: AimPad.aim(.attack, .power, .upRight, side: .home, rig.s)!.spot,
                                              shot: .power)])
    }

    /// A small tilt is no push; the d-pad wins over the stick.
    @Test func deadZoneAndDpad() {
        let rig = PlayRig(.opening(.attack))
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        controller.button(.leftTrigger, true, at: rig.now)
        controller.moved(stick: CGPoint(x: 0.3, y: 0), at: rig.now)
        #expect(rig.pad.choice?.pushed == false && rig.pad.choice?.thumb == .soft)
        controller.moved(stick: CGPoint(x: 1, y: 0), at: rig.now)
        #expect(rig.pad.choice?.aim == AimPad.aim(.attack, .soft, .right, side: .home, rig.s))
        controller.moved(dpad: CGPoint(x: -1, y: 0), at: rig.now)
        #expect(rig.pad.choice?.aim == AimPad.aim(.attack, .soft, .left, side: .home, rig.s))
        controller.moved(dpad: .zero, at: rig.now)
        #expect(rig.pad.choice?.aim == AimPad.aim(.attack, .soft, .right, side: .home, rig.s))
    }

    /// The trigger and its face button are one thumb: it's up when both are. Unplugged, it lets go
    /// without acting.
    @Test func triggerAndButtonAreOneThumb() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        controller.button(.rightTrigger, true, at: rig.now)
        rig.go(to: t - 0.1)
        controller.button(.a, true, at: t - 0.1)
        controller.button(.rightTrigger, false, at: t - 0.05)
        #expect(rig.sink.sent.isEmpty)
        rig.go(to: t)
        controller.button(.a, false, at: t)
        #expect(rig.contacts == [w.id])

        let gone = PlayRig(.opening(.attack))
        let (pad, hud) = self.controller(gone.pad, gone.ownership)
        _ = hud
        pad.button(.a, true, at: gone.now)
        gone.go(to: t - 0.1)
        pad.cancelAll()
        pad.button(.a, false, at: t - 0.05)
        #expect(gone.sink.sent.isEmpty && gone.pad.choice?.thumb == nil)
    }

    /// In the huddle the pad is the ring's: A opens it, the triggers and X do nothing, the stick
    /// moves the highlight, and nothing reaches the thumbs. (`HuddleRingTests` has the rest.)
    @Test func huddleControlsUnchanged() throws {
        let rig = WindowRig()
        rig.s = GameState(settings: MatchSettings(), humans: [HumanSlot(id: soloHuman, team: .home)])
        rig.s.tick = 600
        Huddle.begin(&rig.s)
        rig.update()
        let (controller, hud) = controller(rig.pad, rig.ownership)
        let sink = Sink()
        hud.send = { sink.send($0, 0) }
        hud.update(.init(live: rig.s, view: rig.view))
        let before = try #require(hud.huddle)
        #expect(before.ring == nil)

        controller.moved(stick: CGPoint(x: 1, y: 0), at: 1)
        controller.frame()
        #expect(hud.huddle?.highlight != nil)
        controller.moved(stick: .zero, at: 1.1)
        controller.frame()
        for b in [ControllerInput.Button.x, .rightTrigger, .leftTrigger] {
            controller.button(b, true, at: 2)
            controller.button(b, false, at: 2.1)
        }
        #expect(hud.huddle?.ring == nil && sink.sent.isEmpty)
        controller.button(.a, true, at: 3)
        controller.button(.a, false, at: 3.1)
        #expect(hud.huddle?.ring != nil)
        #expect(rig.sink.sent.isEmpty && rig.pad.choice == nil)

        // A button held from the rally into the huddle lets go without opening the ring.
        let held = WindowRig()
        held.update()
        let (pad, hud2) = self.controller(held.pad, held.ownership)
        pad.button(.a, true, at: held.clock(held.s.time))
        held.s = rig.s
        hud2.update(.init(live: held.s, view: held.view))
        #expect(hud2.huddle != nil)
        pad.button(.a, false, at: held.clock(held.s.time))
        #expect(hud2.huddle?.ring == nil && held.sink.sent.isEmpty)
    }
}
