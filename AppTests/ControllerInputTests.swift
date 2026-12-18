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

    /// One thing a hand does on the twin-thumb pad.
    private enum Move {
        case press, aim(PadDirection), aimCenter, shot(PadDirection), shotCenter, release
    }

    private func vector(_ d: PadDirection) -> CGPoint {
        let a = Double(d.rawValue) * .pi / 4
        return CGPoint(x: sin(a), y: -cos(a))
    }

    private func controller(_ pad: ActionPad, _ ownership: HumanOwnership) -> (ControllerInput, HUDModel) {
        let hud = HUDModel(human: soloHuman, ownership: ownership)
        return (ControllerInput(pad: pad, hud: hud), hud)
    }

    /// The same script through the screen and the gamepad, on a real match's moment: the same actions
    /// at the same times.
    @Test func sameActionsAsThumbs() {
        let scripts: [[(Double, Move)]] = [
            [(-0.5, .press), (-0.4, .aim(.upLeft)), (-0.35, .shot(.up)), (0, .release)],
            [(-0.5, .press), (-0.4, .aim(.right)), (-0.35, .shot(.down)), (-0.02, .shot(.up)), (0.01, .release)],
            [(-0.5, .press), (-0.4, .aim(.down)), (-0.2, .aimCenter), (0, .release)],
            [(-0.5, .press), (-0.3, .release), (-0.1, .press), (0.02, .release)],
            [(-0.1, .press), (0, .release)],
        ]
        for kind in [TouchKind.serve, .receive, .set, .attack, .block] {
            let moment = Moment.opening(kind, "late") { s in
                kind != .block || s.notes.block.map { $0.attackTick - s.tick > 42 } ?? false
            }
            for script in scripts {
                let want = run(moment, script) { rig in
                    let sticks = ThumbSticks(pad: rig.pad)
                    sticks.size = phoneLayouts[0].size
                    sticks.swapped = { false }
                    let aimHome = CGPoint(x: 90, y: 280), actHome = CGPoint(x: 560, y: 280)
                    var aimDown = false
                    return { move, t in
                        switch move {
                        case .press: sticks.began(actHome, t: t, touch: 1)
                        case .aim(let d):
                            if !aimDown {
                                sticks.began(aimHome, t: t, touch: 2)
                                aimDown = true
                            }
                            let v = self.vector(d)
                            sticks.moved(CGPoint(x: aimHome.x + v.x * 40, y: aimHome.y + v.y * 40), t: t, touch: 2)
                        case .aimCenter:
                            if aimDown {
                                sticks.moved(aimHome, t: t, touch: 2)
                                sticks.ended(aimHome, t: t, touch: 2)
                                aimDown = false
                            }
                        case .shot(let d):
                            let v = self.vector(d)
                            sticks.moved(CGPoint(x: actHome.x + v.x * 40, y: actHome.y + v.y * 40), t: t, touch: 1)
                        case .shotCenter:
                            sticks.moved(actHome, t: t, touch: 1)
                        case .release:
                            sticks.ended(actHome, t: t, touch: 1)
                        }
                    }
                }
                #expect(!want.isEmpty)
                for button in [ControllerInput.Button.a, .rightTrigger] {
                    for dpad in [false, true] {
                        let got = run(moment, script) { rig in
                            let (controller, hud) = self.controller(rig.pad, rig.ownership)
                            let pulls = button == .rightTrigger
                            return { move, t in
                                _ = hud
                                @MainActor func aim(_ v: CGPoint) {
                                    if dpad {
                                        func snap(_ c: CGFloat) -> CGFloat { abs(c) < 0.3 ? 0 : c < 0 ? -1 : 1 }
                                        controller.moved(dpad: CGPoint(x: snap(v.x), y: snap(v.y)), at: t, from: one)
                                    } else {
                                        controller.moved(stick: v, at: t, from: one)
                                    }
                                }
                                switch move {
                                case .press:
                                    if pulls { controller.trigger(button, 1, at: t, from: one) } else { controller.button(button, true, at: t, from: one) }
                                case .aim(let d): aim(self.vector(d))
                                case .aimCenter: aim(.zero)
                                case .shot(let d): controller.moved(rightStick: self.vector(d), at: t, from: one)
                                case .shotCenter: controller.moved(rightStick: .zero, at: t, from: one)
                                case .release:
                                    if pulls { controller.trigger(button, 0, at: t, from: one) } else { controller.button(button, false, at: t, from: one) }
                                }
                            }
                        }
                        #expect(got == want, "\(kind) \(button) d-pad \(dpad): \(got) not \(want)")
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
        let ring = serve ? rig.now + 0.1 + Tuning.tossSeconds : rig.clock(rig.w.actTime)
        for (i, (off, move)) in script.enumerated() {
            let t = serve && i == 0 ? rig.now + 0.1 : max(rig.now, ring + off)
            rig.go(to: t)
            hand(move, t)
        }
        rig.go(for: 0.1)
        return rig.sink.sent.map { "\($0.action) \(String(format: "%.6f", $0.time))" }
    }

    /// A left stick already over when the action button goes down aims the swing; face-button
    /// shortcuts select shot variations directly.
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
        #expect(rig.sink.actions == [.release(contact: w.id, aim: AimPad.aim(.attack, shot: .power, .upRight, side: .home, rig.s)!.spot,
                                              shot: .power)])
        // Shortcut buttons (X = tip, Y = powerTip, B/LT = downBall).
        for (btn, shot) in [(ControllerInput.Button.x, Shot.tip), (.y, .powerTip), (.b, .downBall), (.leftTrigger, .downBall)] {
            let r2 = PlayRig(.opening(.attack))
            let w2 = r2.w, t2 = r2.clock(w2.contactTime)
            let (c2, h2) = self.controller(r2.pad, r2.ownership)
            _ = h2
            c2.button(btn, true, at: t2 - 0.1, from: one)
            c2.button(btn, false, at: t2, from: one)
            guard case .release(_, _, let got)? = r2.sink.actions.last else {
                Issue.record("\(btn): nothing sent")
                continue
            }
            #expect(got == shot, "\(btn)")
        }
    }

    /// A small tilt is no push; the d-pad wins over the left stick.
    @Test func deadZoneAndDpad() {
        let rig = PlayRig(.opening(.attack))
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        controller.button(.x, true, at: rig.now, from: one)
        controller.moved(stick: CGPoint(x: 0.3, y: 0), at: rig.now, from: one)
        #expect(rig.pad.choice?.pushed == false && rig.pad.choice?.shot == .tip)
        controller.moved(stick: CGPoint(x: 1, y: 0), at: rig.now, from: one)
        #expect(rig.pad.choice?.aim == AimPad.aim(.attack, shot: .tip, .right, side: .home, rig.s))
        controller.moved(dpad: CGPoint(x: -1, y: 0), at: rig.now, from: one)
        #expect(rig.pad.choice?.aim == AimPad.aim(.attack, shot: .tip, .left, side: .home, rig.s))
        controller.moved(dpad: .zero, at: rig.now, from: one)
        #expect(rig.pad.choice?.aim == AimPad.aim(.attack, shot: .tip, .right, side: .home, rig.s))
    }

    /// The trigger and its face button are one action thumb: it's up when both are. Unplugged, it
    /// lets go without acting.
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
        #expect(gone.sink.sent.isEmpty && gone.pad.choice?.actionDown == false)
    }

    /// A trigger is down at half a pull and up at under a third: a noisy ramp is one press and one
    /// release, and a pass held through it plays once, on the release.
    @Test func noisyTriggerIsOnePress() {
        let rig = PlayRig(.opening(.receive))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        rig.go(to: t - 0.4)
        for (i, v) in [0.05, 0.2, 0.35, 0.28, 0.45, 0.49].enumerated() {
            controller.trigger(.rightTrigger, v, at: t - 0.4 + Double(i) * 0.001, from: one)
        }
        #expect(rig.pad.choice?.actionDown == false)
        controller.trigger(.rightTrigger, 0.5, at: t - 0.39, from: one)
        #expect(rig.pad.choice?.actionDown == true)
        rig.go(to: t - 0.2)
        for (i, v) in [0.7, 0.48, 0.52, 0.31, 0.6, 0.35, 0.5, 0.32].enumerated() {
            controller.trigger(.rightTrigger, v, at: t - 0.2 + Double(i) * 0.01, from: one)
        }
        #expect(rig.sink.sent.isEmpty && rig.pad.choice?.actionDown == true)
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
        #expect(rig.pad.choice?.actionDown == false)
        controller.trigger(.rightTrigger, 0.9, at: rig.now, from: one)
        for v in [0.05, 0.2, 0.49, 0.1, 0.35, 0] { controller.trigger(.leftTrigger, v, at: rig.now, from: one) }
        #expect(rig.pad.choice?.actionDown == true && rig.pad.choice?.shot == .power)
        rig.go(to: t)
        controller.trigger(.rightTrigger, 0, at: t, from: one)
        #expect(rig.contacts == [w.id])
        if case .release(_, _, let shot)? = rig.sink.actions.last { #expect(shot == .power) }
    }

    /// Paused, presses do nothing, in the rally or the huddle; nothing is left behind, so the next
    /// press after it plays.
    @Test func pausedPressesDoNothing() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, hud) = controller(rig.pad, rig.ownership)
        var paused = false
        controller.isPaused = { paused }
        controller.button(.a, true, at: rig.now, from: one)
        rig.go(to: t - 0.2)
        paused = true
        rig.pad.isFrozen = true
        controller.letGo()
        controller.button(.a, false, at: t - 0.19, from: one)
        controller.button(.x, true, at: t - 0.18, from: one)
        controller.button(.x, false, at: t - 0.17, from: one)
        controller.trigger(.leftTrigger, 1, at: t - 0.16, from: one)
        controller.trigger(.leftTrigger, 0, at: t - 0.15, from: one)
        controller.trigger(.rightTrigger, 1, at: t - 0.14, from: one)
        #expect(rig.sink.sent.isEmpty && rig.pad.choice?.actionDown == false)
        paused = false
        rig.pad.isFrozen = false
        controller.moved(stick: vector(.upLeft), at: t - 0.12, from: one)
        controller.trigger(.rightTrigger, 0.8, at: t - 0.1, from: one)
        controller.trigger(.rightTrigger, 0, at: t - 0.09, from: one)
        #expect(rig.sink.sent.isEmpty)
        controller.trigger(.rightTrigger, 1, at: t - 0.05, from: one)
        controller.trigger(.rightTrigger, 0, at: t, from: one)
        let want = AimPad.aim(.attack, shot: .power, .upLeft, side: .home, rig.s)!
        #expect(rig.sink.actions == [.release(contact: w.id, aim: want.spot, shot: .power)])
        _ = hud

        let guest = PlayRig(.opening(.attack))
        let (held, hud3) = self.controller(guest.pad, guest.ownership)
        guest.pad.isFrozen = true
        held.button(.a, true, at: guest.now, from: one)
        guest.pad.isFrozen = false
        held.trigger(.rightTrigger, 1, at: guest.now, from: one)
        #expect(guest.pad.choice?.actionDown == true)
        _ = hud3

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

    /// A press on another controller takes over.
    @Test func anotherControllerTakesOver() {
        let rig = PlayRig(.opening(.attack))
        let w = rig.w, t = rig.clock(w.contactTime)
        let (controller, _hud) = controller(rig.pad, rig.ownership)
        _ = _hud
        controller.button(.x, true, at: rig.now, from: one)
        controller.button(.a, true, at: rig.now, from: two)
        #expect(rig.pad.choice?.actionDown == true && rig.pad.choice?.shot == .power)
        controller.gone(one)
        controller.moved(stick: CGPoint(x: 0.1, y: 0), at: rig.now, from: one)
        controller.button(.x, false, at: rig.now, from: one)
        #expect(rig.pad.choice?.actionDown == true)
        rig.go(to: t)
        controller.button(.a, false, at: t, from: two)
        #expect(rig.contacts == [w.id])
        controller.button(.x, true, at: t, from: two)
        controller.gone(two)
        #expect(rig.sink.sent.count == 1)
    }

    /// A, X or a trigger skips an argument, once, as a tap does.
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
                    #expect(match.pad?.choice?.actionDown != true)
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
        window.rootViewController = UIHostingController(rootView: RootView(launch: launch, journey: Journey(progress: SeasonProgress(defaults: UserDefaults(suiteName: "edges")!))))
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
