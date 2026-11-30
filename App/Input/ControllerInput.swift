import CoreGraphics
import Foundation
import GameController
import QuartzCore
import SpikeCore

/// A game controller (thumb controls spec §1, radial huddle design). In a rally the right trigger
/// or A is the power thumb, the left trigger or X the soft one, and the left stick or d-pad is
/// their push, feeding the same `ActionPad` as the screen. In the huddle the pad drives the ring:
/// the stick moves a highlight between your players and A opens their ring; with it open the stick
/// picks a slice, A takes it and B closes it; Y toggles following the ball; Start (Menu) is READY. Any
/// button that is a thumb skips an argument with the referee.
@MainActor
final class ControllerInput {
    /// A button that is a thumb.
    enum Button {
        case a, x, rightTrigger, leftTrigger

        var thumb: PadThumb { self == .a || self == .rightTrigger ? .power : .soft }
    }

    /// How far the stick tilts before it's a push, of 1.
    static let deadZone = 0.4

    /// A trigger is down at this pull, and up at that one: never chattering in between.
    static let triggerDown = 0.5
    static let triggerUp = 0.3

    let pad: ActionPad
    /// The huddle's ring, which the pad drives between rallies.
    let hud: HUDModel
    /// The app is paused: presses do nothing.
    var isPaused: () -> Bool = { false }
    /// Skips an argument with the referee, if one is on: true when the press went to that.
    var skipArgument: () -> Bool = { false }

    /// The controller in use: the last one pressed or pushed.
    private var source: ObjectIdentifier?
    /// The left stick, screen-down positive.
    private var stick: CGPoint = .zero
    private var dpad: CGPoint = .zero
    private var push = PadPush(deadZone: ControllerInput.deadZone)
    /// When the push last changed.
    private var pushTime = 0.0
    /// The triggers pulled, paused or not.
    private var pulled: Set<Button> = []
    /// The buttons down, as thumbs.
    private var held: Set<Button> = []
    private var observers: [NSObjectProtocol] = []

    init(pad: ActionPad, hud: HUDModel) {
        self.pad = pad
        self.hud = hud
    }

    func start() {
        let center = NotificationCenter.default
        func observe(_ name: Notification.Name, _ act: @escaping @MainActor (ControllerInput, GCController) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                nonisolated(unsafe) let controller = note.object as? GCController
                MainActor.assumeIsolated {
                    if let self, let controller { act(self, controller) }
                }
            })
        }
        // Every controller has its handlers from the start, so the press that makes one current counts.
        observe(.GCControllerDidConnect) { $0.attach($1) }
        observe(.GCControllerDidBecomeCurrent) { $0.attach($1) }
        observe(.GCControllerDidStopBeingCurrent) { $0.gone(ObjectIdentifier($1)) }
        observe(.GCControllerDidDisconnect) { $0.gone(ObjectIdentifier($1)) }
        for c in GCController.controllers() { attach(c) }
    }

    func stop() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
    }

    /// Lets go of the thumbs without acting (the match paused).
    func letGo() {
        for b in held { pad.cancel(b.thumb) }
        held = []
    }

    /// Controller `id` isn't there any more: what it held never comes up. Nothing happens to a press
    /// on another that has taken over.
    func gone(_ id: ObjectIdentifier) {
        guard id == source else { return }
        source = nil
        letGo()
        pulled = []
        stick = .zero
        dpad = .zero
        push = PadPush(deadZone: Self.deadZone)
    }

    /// Reads where the sticks and triggers are, while presses don't count: the app may have missed
    /// them moving.
    func sync() {
        guard let c = GCController.controllers().first(where: { ObjectIdentifier($0) == source }), let g = c.extendedGamepad
        else { return }
        let id = ObjectIdentifier(c), t = CACurrentMediaTime()
        trigger(.rightTrigger, Double(g.rightTrigger.value), at: t, from: id)
        trigger(.leftTrigger, Double(g.leftTrigger.value), at: t, from: id)
        moved(stick: Self.point(g.leftThumbstick.xAxis.value, g.leftThumbstick.yAxis.value), at: t, from: id)
        moved(dpad: Self.point(g.dpad.xAxis.value, g.dpad.yAxis.value), at: t, from: id)
    }

    private static func point(_ x: Float, _ y: Float) -> CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(-y)) }

    /// Times are when the handler runs: GameController's own timestamps aren't "relative to any
    /// specific point in time" (GCDevicePhysicalInputState.h), so they can't be put on the touch clock.
    private func attach(_ c: GCController) {
        guard let g = c.extendedGamepad else { return }
        let id = ObjectIdentifier(c)
        for (input, button) in [(g.buttonA, Button.a), (g.buttonX, .x)] {
            input.pressedChangedHandler = { [weak self] _, _, pressed in
                MainActor.assumeIsolated { self?.button(button, pressed, at: CACurrentMediaTime(), from: id) }
            }
        }
        for (input, button) in [(g.rightTrigger, Button.rightTrigger), (g.leftTrigger, .leftTrigger)] {
            input.valueChangedHandler = { [weak self] _, value, _ in
                MainActor.assumeIsolated { self?.trigger(button, Double(value), at: CACurrentMediaTime(), from: id) }
            }
        }
        g.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated { self?.moved(stick: Self.point(x, y), at: CACurrentMediaTime(), from: id) }
        }
        g.dpad.valueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated { self?.moved(dpad: Self.point(x, y), at: CACurrentMediaTime(), from: id) }
        }
        g.buttonB.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { self?.huddle(pressed) { $0.controllerB() } }
        }
        g.buttonY.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { self?.huddle(pressed) { $0.controllerY() } }
        }
        g.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { self?.huddle(pressed) { $0.controllerStart() } }
        }
    }

    private func huddle(_ pressed: Bool, _ act: (HUDModel) -> Void) {
        if pressed, !isPaused() { act(hud) }
    }

    /// Whether an event from controller `id` counts: from the one in use, or a press or push on
    /// another, which takes over.
    private func takes(_ id: ObjectIdentifier, over: Bool) -> Bool {
        if id == source { return true }
        guard over else { return false }
        if let source { gone(source) }
        source = id
        return true
    }

    /// A trigger's pull, 0...1.
    func trigger(_ b: Button, _ value: Double, at t: Double, from id: ObjectIdentifier) {
        guard takes(id, over: value >= Self.triggerDown) else { return }
        if value >= Self.triggerDown, pulled.insert(b).inserted {
            button(b, true, at: t, from: id)
        } else if value <= Self.triggerUp, pulled.remove(b) != nil {
            button(b, false, at: t, from: id)
        }
    }

    func button(_ b: Button, _ pressed: Bool, at t: Double, from id: ObjectIdentifier) {
        guard takes(id, over: pressed) else { return }
        let thumb = b.thumb
        if pressed {
            guard !isPaused() else { return }
            if skipArgument() { return }
            // In the huddle, A is the ring's and the others do nothing.
            if hud.huddle != nil {
                if b == .a { hud.controllerA() }
                return
            }
            guard !pad.isFrozen else { return }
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
    func moved(stick v: CGPoint, at t: Double, from id: ObjectIdentifier) {
        guard takes(id, over: hypot(v.x, v.y) > Self.deadZone) else { return }
        stick = v
        pushed(at: t)
    }

    func moved(dpad v: CGPoint, at t: Double, from id: ObjectIdentifier) {
        guard takes(id, over: v != .zero) else { return }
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
