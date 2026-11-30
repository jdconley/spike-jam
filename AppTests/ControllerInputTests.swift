import CoreGraphics
import Foundation
import SpikeCore
import SwiftUI
import Testing
import UIKit
@testable import SpikeJam

/// A gamepad plays exactly the same way as thumbs (thumb controls spec §1, "Gamepad").
@MainActor
@Suite struct ControllerInputTests {
    /// Two controllers.
    private let one = ObjectIdentifier(NSObject.self), two = ObjectIdentifier(NSString.self)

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
                                let pulls = button == .rightTrigger || button == .leftTrigger
                                return { move, t in
                                    _ = hud
                                    @MainActor func stick(_ v: CGPoint) {
                                        if dpad {
                                            // A d-pad is all or nothing on each axis.
                                            func snap(_ c: CGFloat) -> CGFloat { abs(c) < 0.3 ? 0 : c < 0 ? -1 : 1 }
                                            controller.moved(dpad: CGPoint(x: snap(v.x), y: snap(v.y)), at: t, from: one)
                                        } else {
                                            controller.moved(stick: v, at: t, from: one)
                                        }
                                    }
                                    switch move {
                                    case .press:
                                        if pulls { controller.trigger(button, 1, at: t, from: one) } else { controller.button(button, true, at: t, from: one) }
                                    case .push(let d): stick(self.vector(d))
                                    case .center: stick(.zero)
                                    case .release:
                                        if pulls { controller.trigger(button, 0, at: t, from: one) } else { controller.button(button, false, at: t, from: one) }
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
        controller.moved(stick: vector(.upRight), at: rig.now, from: one)
        rig.go(to: t - 0.02)
        controller.button(.a, true, at: t - 0.02, from: one)
        rig.go(to: t)
        controller.button(.a, false, at: t, from: one)
        #expect(rig.sink.actions == [.release(contact: w.id, aim: AimPad.aim(.attack, .power, .upRight, side: .home, rig.s)!.spot,
                                              shot: .power)])
    }

    /// A small tilt is no push; the d-pad wins over the stick.
    @Test func deadZoneAndDpad() {
        let rig = PlayRig(.opening(.attack))
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        controller.button(.leftTrigger, true, at: rig.now, from: one)
        controller.moved(stick: CGPoint(x: 0.3, y: 0), at: rig.now, from: one)
        #expect(rig.pad.choice?.pushed == false && rig.pad.choice?.thumb == .soft)
        controller.moved(stick: CGPoint(x: 1, y: 0), at: rig.now, from: one)
        #expect(rig.pad.choice?.aim == AimPad.aim(.attack, .soft, .right, side: .home, rig.s))
        controller.moved(dpad: CGPoint(x: -1, y: 0), at: rig.now, from: one)
        #expect(rig.pad.choice?.aim == AimPad.aim(.attack, .soft, .left, side: .home, rig.s))
        controller.moved(dpad: .zero, at: rig.now, from: one)
        #expect(rig.pad.choice?.aim == AimPad.aim(.attack, .soft, .right, side: .home, rig.s))
    }

    /// The trigger and its face button are one thumb: it's up when both are. Unplugged, it lets go
    /// without acting.
    @Test func triggerAndButtonAreOneThumb() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        controller.button(.rightTrigger, true, at: rig.now, from: one)
        rig.go(to: t - 0.1)
        controller.button(.a, true, at: t - 0.1, from: one)
        controller.button(.rightTrigger, false, at: t - 0.05, from: one)
        #expect(rig.sink.sent.isEmpty)
        rig.go(to: t)
        controller.button(.a, false, at: t, from: one)
        #expect(rig.contacts == [w.id])

        let gone = PlayRig(.opening(.attack))
        let (pad, hud) = self.controller(gone.pad, gone.ownership)
        _ = hud
        pad.button(.a, true, at: gone.now, from: one)
        gone.go(to: t - 0.1)
        pad.gone(one)
        pad.button(.a, false, at: t - 0.05, from: one)
        #expect(gone.sink.sent.isEmpty && gone.pad.choice?.thumb == nil)
    }

    /// A trigger is down at half a pull and up at under a third: a noisy ramp is one press and one
    /// release, and a pass held through it plays once, on the release.
    @Test func noisyTriggerIsOnePress() {
        let rig = PlayRig(.opening(.receive))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        rig.go(to: t - 0.4)
        // Up through the system's threshold and back, more than once.
        for (i, v) in [0.05, 0.2, 0.35, 0.28, 0.45, 0.49].enumerated() {
            controller.trigger(.rightTrigger, v, at: t - 0.4 + Double(i) * 0.001, from: one)
        }
        #expect(rig.pad.choice?.thumb == nil)
        controller.trigger(.rightTrigger, 0.5, at: t - 0.39, from: one)
        #expect(rig.pad.choice?.thumb == .power)
        // Held loosely into the last 250 ms: no press, no release.
        rig.go(to: t - 0.2)
        for (i, v) in [0.7, 0.48, 0.52, 0.31, 0.6, 0.35, 0.5, 0.32].enumerated() {
            controller.trigger(.rightTrigger, v, at: t - 0.2 + Double(i) * 0.01, from: one)
        }
        #expect(rig.sink.sent.isEmpty && rig.pad.choice?.thumb == .power)
        rig.go(to: t)
        controller.trigger(.rightTrigger, 0.3, at: t, from: one)
        for (i, v) in [0.33, 0.28, 0.4, 0.1, 0].enumerated() {
            controller.trigger(.rightTrigger, v, at: t + Double(i) * 0.001, from: one)
        }
        #expect(rig.sink.actions == [.tap(contact: w.id)])
        #expect(rig.sink.sent.first?.time == t)
    }

    /// A trigger at rest reading a little is nothing, and noise on one while the other is held doesn't
    /// take the hit over.
    @Test func restingTriggerIsNothing() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        controller.trigger(.leftTrigger, 0.05, at: rig.now, from: one)
        #expect(rig.pad.choice?.thumb == nil)
        controller.trigger(.rightTrigger, 0.9, at: rig.now, from: one)
        for v in [0.05, 0.2, 0.49, 0.1, 0.35, 0] { controller.trigger(.leftTrigger, v, at: rig.now, from: one) }
        #expect(rig.pad.choice?.thumb == .power)
        rig.go(to: t)
        controller.trigger(.rightTrigger, 0, at: t, from: one)
        #expect(rig.contacts == [w.id])
        if case .release(_, _, let shot)? = rig.sink.actions.last { #expect(shot == .power) }
    }

    /// Paused, presses do nothing, in the rally or the huddle; nothing is left behind, so the next
    /// press after it plays. One still held from the pause needs a fresh press, and the stick is
    /// where it was left.
    @Test func pausedPressesDoNothing() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, hud) = controller(rig.pad, rig.ownership)
        var paused = false
        controller.isPaused = { paused }
        controller.button(.a, true, at: rig.now, from: one) // held as it pauses
        rig.go(to: t - 0.2)
        paused = true
        rig.pad.isFrozen = true
        controller.letGo()
        controller.button(.a, false, at: t - 0.19, from: one)
        controller.button(.x, true, at: t - 0.18, from: one)
        controller.button(.x, false, at: t - 0.17, from: one)
        controller.trigger(.leftTrigger, 1, at: t - 0.16, from: one)
        controller.trigger(.leftTrigger, 0, at: t - 0.15, from: one)
        controller.trigger(.rightTrigger, 1, at: t - 0.14, from: one) // and kept
        controller.moved(stick: vector(.upLeft), at: t - 0.13, from: one)
        #expect(rig.sink.sent.isEmpty && rig.pad.choice?.thumb == nil)
        paused = false
        rig.pad.isFrozen = false
        controller.trigger(.rightTrigger, 0.8, at: t - 0.1, from: one)
        controller.trigger(.rightTrigger, 0, at: t - 0.09, from: one)
        #expect(rig.sink.sent.isEmpty)
        controller.trigger(.rightTrigger, 1, at: t - 0.05, from: one)
        controller.trigger(.rightTrigger, 0, at: t, from: one)
        let want = AimPad.aim(.attack, .power, .upLeft, side: .home, rig.s)!
        #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .power)])
        _ = hud

        // While the host is paused, a button that goes down and stays isn't the thumb: its other
        // button is a fresh press.
        let guest = PlayRig(.opening(.attack))
        let (held, hud3) = self.controller(guest.pad, guest.ownership)
        guest.pad.isFrozen = true
        held.button(.a, true, at: guest.now, from: one)
        guest.pad.isFrozen = false
        held.trigger(.rightTrigger, 1, at: guest.now, from: one)
        #expect(guest.pad.choice?.thumb == .power)
        _ = hud3

        // The ring's A, too.
        let huddle = WindowRig()
        huddle.s.tick = 600
        Huddle.begin(&huddle.s)
        let (ring, hud2) = self.controller(huddle.pad, huddle.ownership)
        hud2.update(.init(live: huddle.s, view: huddle.view))
        ring.isPaused = { true }
        ring.button(.a, true, at: 1, from: one)
        ring.button(.a, false, at: 1.1, from: one)
        #expect(hud2.huddle != nil && hud2.huddle?.ring == nil)
    }

    /// A press on another controller takes over: the first one going away after that doesn't drop
    /// it, and the first one's drifting stick is nothing. Going away while in use lets go.
    @Test func anotherControllerTakesOver() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        controller.button(.x, true, at: rig.now, from: one)
        controller.button(.a, true, at: rig.now, from: two)
        #expect(rig.pad.choice?.thumb == .power)
        controller.gone(one)
        controller.moved(stick: CGPoint(x: 0.1, y: 0), at: rig.now, from: one)
        controller.button(.x, false, at: rig.now, from: one)
        #expect(rig.pad.choice?.thumb == .power)
        rig.go(to: t)
        controller.button(.a, false, at: t, from: two)
        #expect(rig.contacts == [w.id])
        controller.button(.x, true, at: t, from: two)
        controller.gone(two)
        #expect(rig.sink.sent.count == 1)
    }

    /// A, X or a trigger skips an argument, once, as a tap does, and isn't a thumb then; and a button held
    /// into it lets go without acting.
    @Test func aButtonSkipsAnArgument() throws {
        for b in [ControllerInput.Button.a, .x, .rightTrigger, .leftTrigger] {
            var s = GameState(settings: StartChoices().matchSettings(seed: 1), humans: [HumanSlot(id: soloHuman, team: .home)])
            let d = ArgumentTests.dispute()
            s.disputes.current = d
            s.phase = .dispute(untilTick: d.startTick + 900)
            let client = LocalClientLoop(state: s)
            let match = MatchHost(mode: .solo(s.settings), makeClient: { _, _ in client })
            match.attach(to: CourtARView(frame: CGRect(x: 0, y: 0, width: 400, height: 200), cameraMode: .nonAR, automaticallyConfigureSession: false))
            defer { match.stop() }
            let controller = try #require(match.controller)
            #expect(UIApplication.shared.isIdleTimerDisabled)
            for _ in 0..<2 {
                if b == .rightTrigger || b == .leftTrigger {
                    controller.trigger(b, 1, at: 1, from: one)
                    #expect(match.pad?.choice?.thumb == nil)
                    controller.trigger(b, 0, at: 1.1, from: one)
                } else {
                    controller.button(b, true, at: 1, from: one)
                    controller.button(b, false, at: 1.1, from: one)
                }
            }
            #expect(client.queued.map(\.input.action) == [.ready], "\(b)")
            match.stop()
            #expect(!UIApplication.shared.isIdleTimerDisabled)
        }
    }

    /// The screen's edges are the game's first. In a match the home indicator stays (an auto-hidden one
    /// wins over the deferral, and a push up from a bottom corner would leave); the menus hide it.
    @Test(arguments: [true, false])
    func edgesAreTheGames(match: Bool) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let launch = LaunchOptions(arguments: match ? ["app", "-demo", "solo"] : ["app"])
        window.rootViewController = UIHostingController(rootView: RootView(launch: launch))
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: .seconds(1))
        let root = try #require(window.rootViewController)
        var edges = root
        while let child = edges.childForScreenEdgesDeferringSystemGestures { edges = child }
        #expect(edges.preferredScreenEdgesDeferringSystemGestures == .all)
        var indicator = root
        while let child = indicator.childForHomeIndicatorAutoHidden { indicator = child }
        #expect(indicator.prefersHomeIndicatorAutoHidden == !match)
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

        controller.moved(stick: CGPoint(x: 1, y: 0), at: 1, from: one)
        controller.frame()
        #expect(hud.huddle?.highlight != nil)
        controller.moved(stick: .zero, at: 1.1, from: one)
        controller.frame()
        for b in [ControllerInput.Button.x, .rightTrigger, .leftTrigger] {
            controller.button(b, true, at: 2, from: one)
            controller.button(b, false, at: 2.1, from: one)
        }
        #expect(hud.huddle?.ring == nil && sink.sent.isEmpty)
        controller.button(.a, true, at: 3, from: one)
        controller.button(.a, false, at: 3.1, from: one)
        #expect(hud.huddle?.ring != nil)
        #expect(rig.sink.sent.isEmpty && rig.pad.choice == nil)

        // A button held from the rally into the huddle lets go without opening the ring.
        let held = WindowRig()
        held.update()
        let (pad, hud2) = self.controller(held.pad, held.ownership)
        pad.button(.a, true, at: held.clock(held.s.time), from: one)
        held.s = rig.s
        hud2.update(.init(live: held.s, view: held.view))
        #expect(hud2.huddle != nil)
        pad.button(.a, false, at: held.clock(held.s.time), from: one)
        #expect(hud2.huddle?.ring == nil && held.sink.sent.isEmpty)
    }
}
