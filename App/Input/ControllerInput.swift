import CoreGraphics
import Foundation
import GameController
import QuartzCore
import SpikeCore

/// A game controller (plan 5, radial huddle design). In a rally A is the finger (down to tap or
/// press, up to let go) and the left stick moves it (aim on their court, or flick toward a hitter
/// for a set or a read); it drives the same `TouchTranslator` as the screen, with a virtual
/// finger. Nothing switches players mid-rally. In the huddle the pad drives the ring: the stick
/// moves a highlight between your players and A opens their ring; with it open the stick picks a
/// slice, A takes it and B closes it; Y toggles following the ball; Start (Menu) is READY.
@MainActor
final class ControllerInput {
    /// The virtual finger's touch key, apart from real fingers'.
    static let touchKey = -1
    /// How fast the stick moves the finger, in points per second at full tilt.
    static let speed: CGFloat = 700

    let translator: TouchTranslator
    /// The huddle's ring, which the pad drives between rallies.
    let hud: HUDModel

    private(set) var cursor: CGPoint?
    private var stick: CGPoint = .zero
    private var down = false
    private var lastWindow: ContactID?
    private var observers: [NSObjectProtocol] = []

    init(translator: TouchTranslator, hud: HUDModel) {
        self.translator = translator
        self.hud = hud
    }

    var isConnected: Bool { GCController.current?.extendedGamepad != nil }

    func start() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidBecomeCurrent, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attach() }
        })
        attach()
    }

    func stop() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
    }

    private func attach() {
        guard let pad = GCController.current?.extendedGamepad else { return }
        pad.buttonA.pressedChangedHandler = { [weak self] _, _, pressed in
            MainActor.assumeIsolated { self?.button(pressed) }
        }
        pad.leftThumbstick.valueChangedHandler = { [weak self] _, x, y in
            MainActor.assumeIsolated { self?.stick = CGPoint(x: CGFloat(x), y: CGFloat(-y)) }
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

    private func button(_ pressed: Bool) {
        // In the huddle, A is the ring's.
        if hud.huddle != nil, !down {
            if pressed { hud.controllerA() }
            return
        }
        let now = CACurrentMediaTime()
        guard let p = cursor else { return }
        if pressed {
            down = true
            translator.began(p, t: now, touch: Self.touchKey)
        } else if down {
            down = false
            translator.ended(p, t: now, touch: Self.touchKey)
        }
    }

    /// Once a frame: a new window puts the finger on the middle of their court (or the setter),
    /// and the stick moves it.
    func frame(dt: Double, view: ScreenProjector?, ownership: HumanOwnership, state: GameState) {
        guard isConnected, let view, let side = ownership.localSide else { return }
        // The huddle: the stick moves the ring's highlight, not the finger.
        if hud.controllerStick(stick), !down { return }
        let next = ownership.next
        if next?.id != lastWindow, !down {
            lastWindow = next?.id
            let home: CGPoint?
            switch next?.kind {
            case .set?:
                home = next?.athlete.flatMap { state.motion[$0] }.flatMap { view.point($0.pos, height: 0) }
            default:
                home = view.point(LocalFrame.toWorld(LocalSpot(d: 5, l: 0), team: side.other), height: 0)
            }
            cursor = home ?? CGPoint(x: view.size.width / 2, y: view.size.height / 2)
        }
        guard var c = cursor else { return }
        c.x = min(max(c.x + stick.x * Self.speed * CGFloat(dt), 0), view.size.width)
        c.y = min(max(c.y + stick.y * Self.speed * CGFloat(dt), 0), view.size.height)
        cursor = c
        if down { translator.moved(c, t: CACurrentMediaTime(), touch: Self.touchKey) }
    }
}
