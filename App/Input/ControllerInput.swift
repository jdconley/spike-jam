import CoreGraphics
import Foundation
import GameController
import QuartzCore
import SpikeCore

/// A game controller mapped to the twin-thumb `ActionPad`:
/// - Left stick / d-pad continuously drives `.aim` (8-way aim / hitter / read).
/// - Right stick drives `.action`'s 4-way shot selection; A or Right Trigger presses/releases
///   `.action`.
/// - Face-button / Left-Trigger shortcuts also press `.action` with a fixed shot direction:
///   X = down (float / tip / dump), Y = up (topspin / power tip), B = right (curve right / down
///   ball), Left Trigger = left (curve left / down ball).
/// In the huddle, the left stick moves the highlight, A opens/picks, B closes, Y toggles follow
/// the ball, and Start (Menu) is READY.
@MainActor
final class ControllerInput {
    /// A button that presses the action thumb, optionally with a fixed shot direction.
    enum Button {
        case a, x, y, b, rightTrigger, leftTrigger

        /// Preset shot direction for shortcut buttons; nil uses the right stick's direction.
        var presetDirection: PadDirection? {
            switch self {
            case .a, .rightTrigger: nil
            case .x: .down
            case .y: .up
            case .b: .right
            case .leftTrigger: .left
            }
        }
    }

    /// How far a stick tilts before it's a push, of 1.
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
    /// The Menu button, outside the huddle: true when it called a time-out or ended one.
    var timeOut: () -> Bool = { false }
    /// A, with the time-out card up: true when it was, and the match plays on.
    var playOn: () -> Bool = { false }

    /// The controller in use: the last one pressed or pushed.
    private var source: ObjectIdentifier?
    /// The left stick, screen-down positive.
    private var stick: CGPoint = .zero
    private var dpad: CGPoint = .zero
    private var aimPush = PadPush(deadZone: ControllerInput.deadZone)
    private var aimDown = false
    /// The right stick, screen-down positive (4-way shot selection).
    private var rightStick: CGPoint = .zero
    private var actionPush = PadPush(deadZone: ControllerInput.deadZone, fourWay: true)
    private var actionPushTime = 0.0
    /// The triggers pulled, paused or not.
    private var pulled: Set<Button> = []
    /// The action buttons currently held down (newest last).
    private var held: [Button] = []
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
        if aimDown {
            pad.cancel(.aim)
            aimDown = false
        }
        if !held.isEmpty {
            pad.cancel(.action)
            held = []
        }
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
        rightStick = .zero
        aimPush = PadPush(deadZone: Self.deadZone)
        actionPush = PadPush(deadZone: Self.deadZone, fourWay: true)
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
        moved(rightStick: Self.point(g.rightThumbstick.xAxis.value, g.rightThumbstick.yAxis.value), at: t, from: id)
    }

    private static func point(_ x: Float, _ y: Float) -> CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(-y)) }

    /// Times are when the handler runs: GameController's own timestamps aren't "relative to any
    /// specific point in time" (GCDevicePhysicalInputState.h), so they can't be put on the touch clock.
    private func attach(_ c: GCController) {
        guard let g = c.extendedGamepad else { return }
        let id = ObjectIdentifier(c)
        for (input, button) in [(g.buttonA, Button.a), (g.buttonX, .x), (g.buttonY, .y), (g.buttonB, .b)] {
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
        g.rightThumbstick.valueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated { self?.moved(rightStick: Self.point(x, y), at: CACurrentMediaTime(), from: id) }
        }
        g.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { self?.menu(pressed) }
        }
    }

    func menu(_ pressed: Bool) {
        if pressed, timeOut() { return }
        huddle(pressed) { $0.controllerStart() }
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
        if pressed {
            if b == .a, playOn() { return }
            guard !isPaused() else { return }
            if skipArgument() { return }
            // In the huddle, A/B/Y drive the radial ring.
            if hud.huddle != nil {
                switch b {
                case .a: hud.controllerA()
                case .b: hud.controllerB()
                case .y: hud.controllerY()
                default: break
                }
                return
            }
            guard !pad.isFrozen else { return }
            let wasEmpty = held.isEmpty
            held.removeAll { $0 == b }
            held.append(b)
            if wasEmpty {
                pad.down(.action, at: t)
            }
            if let preset = b.presetDirection {
                // Preset takes effect immediately as if held since before the press.
                pad.push(.action, preset, at: t - ActionPad.liftLock)
            } else if let d = actionPush.direction {
                pad.push(.action, d, at: actionPushTime)
            } else {
                pad.push(.action, nil, at: t - ActionPad.liftLock)
            }
        } else {
            let wasPresent = held.contains(b)
            held.removeAll { $0 == b }
            guard wasPresent else { return }
            if held.isEmpty {
                pad.up(.action, at: t)
            } else if let remaining = held.last {
                pad.push(.action, remaining.presetDirection ?? actionPush.direction, at: t)
            }
        }
    }

    /// The left stick, screen-down positive.
    func moved(stick v: CGPoint, at t: Double, from id: ObjectIdentifier) {
        guard takes(id, over: hypot(v.x, v.y) > Self.deadZone) else { return }
        stick = v
        aimMoved(at: t)
    }

    func moved(dpad v: CGPoint, at t: Double, from id: ObjectIdentifier) {
        guard takes(id, over: v != .zero) else { return }
        dpad = v
        aimMoved(at: t)
    }

    /// The right stick, screen-down positive (4-way shot selection).
    func moved(rightStick v: CGPoint, at t: Double, from id: ObjectIdentifier) {
        guard takes(id, over: hypot(v.x, v.y) > Self.deadZone) else { return }
        rightStick = v
        guard actionPush.move(right: Double(v.x), up: Double(-v.y)) else { return }
        actionPushTime = t
        if let active = held.last, active.presetDirection == nil {
            pad.push(.action, actionPush.direction, at: t)
        }
    }

    /// The d-pad's push, else the left stick's, to `.aim`.
    private func aimMoved(at t: Double) {
        guard !pad.arcade else { return }
        let v = dpad == .zero ? stick : dpad
        guard aimPush.move(right: Double(v.x), up: Double(-v.y)) else { return }
        if let d = aimPush.direction {
            if !aimDown && !pad.isFrozen {
                pad.down(.aim, at: t)
                aimDown = true
            }
            if aimDown { pad.push(.aim, d, at: t) }
        } else if aimDown {
            pad.push(.aim, nil, at: t)
            pad.up(.aim, at: t)
            aimDown = false
        }
    }

    /// Once a frame: in the huddle the stick moves the ring's highlight.
    func frame() {
        hud.controllerStick(stick)
    }
}
