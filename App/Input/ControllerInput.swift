import CoreGraphics
import Foundation
import GameController
import QuartzCore
import SpikeCore

/// A game controller (thumb controls spec §1, radial huddle design). In a rally the right trigger
/// or A is the power thumb, the left trigger or X the soft one, and the left stick or d-pad is
/// their push, feeding the same `ActionPad` as the screen. In the huddle the pad drives the ring:
/// the stick moves a highlight between your players and A opens their ring; with it open the stick
/// picks a slice, A takes it and B closes it; Y toggles following the ball; Start (Menu) is READY.
@MainActor
final class ControllerInput {
    /// A button that is a thumb.
    enum Button {
        case a, x, rightTrigger, leftTrigger

        var thumb: PadThumb { self == .a || self == .rightTrigger ? .power : .soft }
    }

    /// How far the stick tilts before it's a push, of 1.
    static let deadZone = 0.4

    let pad: ActionPad
    /// The huddle's ring, which the pad drives between rallies.
    let hud: HUDModel

    /// The left stick, screen-down positive.
    private var stick: CGPoint = .zero
    private var dpad: CGPoint = .zero
    private var push = PadPush(deadZone: ControllerInput.deadZone)
    /// When the push last changed.
    private var pushTime = 0.0
    /// The buttons down, as thumbs.
    private var held: Set<Button> = []
    private var observers: [NSObjectProtocol] = []

    init(pad: ActionPad, hud: HUDModel) {
        self.pad = pad
        self.hud = hud
    }

    func start() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidBecomeCurrent, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attach() }
        })
        // Unplugged with a button down: it never comes up.
        observers.append(center.addObserver(forName: .GCControllerDidStopBeingCurrent, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancelAll() }
        })
        attach()
    }

    func stop() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
    }

    /// Lets go of everything without acting.
    func cancelAll() {
        for b in held { pad.cancel(b.thumb) }
        held = []
        moved(stick: .zero, at: CACurrentMediaTime())
        moved(dpad: .zero, at: CACurrentMediaTime())
    }

    private func attach() {
        guard let pad = GCController.current?.extendedGamepad else { return }
        let buttons: [(GCControllerButtonInput, Button)] = [
            (pad.buttonA, .a), (pad.buttonX, .x), (pad.rightTrigger, .rightTrigger), (pad.leftTrigger, .leftTrigger),
        ]
        for (input, button) in buttons {
            input.pressedChangedHandler = { [weak self] _, _, pressed in
                MainActor.assumeIsolated { self?.button(button, pressed, at: CACurrentMediaTime()) }
            }
        }
        pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated { self?.moved(stick: CGPoint(x: CGFloat(x), y: CGFloat(-y)), at: CACurrentMediaTime()) }
        }
        pad.dpad.valueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated { self?.moved(dpad: CGPoint(x: CGFloat(x), y: CGFloat(-y)), at: CACurrentMediaTime()) }
        }
        pad.buttonB.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { if pressed { self?.hud.controllerB() } }
        }
        pad.buttonY.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { if pressed { self?.hud.controllerY() } }
        }
        pad.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { if pressed { self?.hud.controllerStart() } }
        }
    }

    func button(_ b: Button, _ pressed: Bool, at t: Double) {
        let thumb = b.thumb
        if pressed {
            // In the huddle, A is the ring's and the others do nothing.
            if hud.huddle != nil {
                if b == .a { hud.controllerA() }
                return
            }
            let first = !held.contains { $0.thumb == thumb }
            held.insert(b)
            guard first else { return }
            pad.down(thumb, at: t)
            // The stick may already be over: it has pushed since then.
            if let d = push.direction { pad.push(thumb, d, at: pushTime) }
        } else if held.remove(b) != nil, !held.contains(where: { $0.thumb == thumb }) {
            pad.up(thumb, at: t)
        }
    }

    /// The left stick, screen-down positive.
    func moved(stick v: CGPoint, at t: Double) {
        stick = v
        pushed(at: t)
    }

    func moved(dpad v: CGPoint, at t: Double) {
        dpad = v
        pushed(at: t)
    }

    /// The d-pad's push, else the stick's, to every thumb down.
    private func pushed(at t: Double) {
        let v = dpad == .zero ? stick : dpad
        guard push.move(right: Double(v.x), up: Double(-v.y)) else { return }
        pushTime = t
        for thumb in Set(held.map(\.thumb)) { pad.push(thumb, push.direction, at: t) }
    }

    /// Once a frame: in the huddle the stick moves the ring's highlight.
    func frame() {
        hud.controllerStick(stick)
    }
}
