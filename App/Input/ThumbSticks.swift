import CoreGraphics
import SpikeCore

/// Fingers on the court to `ActionPad` thumbs: the left half of the screen is
/// the aim thumb (8-way direction for serve/set/attack/block) and the right half
/// is the action thumb (4-way shot selection + timing), or mirrored via Swap
/// Thumbs. A thumb's stick is centered where it lands. One finger per half:
/// another is ignored, as is one that lands on the HUD's own buttons.
@MainActor
final class ThumbSticks {
    /// A thumb on the glass.
    struct Stick {
        /// Its finger.
        var key: Int
        var center: CGPoint
        var at: CGPoint
        var push: PadPush
    }

    /// Points a thumb moves before it's a push.
    static let deadZone = 14.0

    let pad: ActionPad
    /// The court view's size.
    var size: CGSize = .zero
    /// The menu button and READY, in this view's coordinates.
    var excludedRects: [CGRect] = []
    /// When true, left half is action and right half is aim.
    var swapped: () -> Bool = { FeelSettings.swapThumbs() }
    /// The thumbs down, for drawing.
    private(set) var sticks: [PadThumb: Stick] = [:]

    init(pad: ActionPad) {
        self.pad = pad
    }

    /// The thumb whose half `p` is in.
    func thumb(at p: CGPoint) -> PadThumb {
        (p.x >= size.width / 2) != swapped() ? .action : .aim
    }

    func began(_ p: CGPoint, t: Double, touch key: Int) {
        guard size.width > 0, !pad.isFrozen, !excludedRects.contains(where: { $0.contains(p) }) else { return }
        let thumb = thumb(at: p)
        guard sticks[thumb] == nil else { return }
        sticks[thumb] = Stick(key: key, center: p, at: p, push: PadPush(deadZone: Self.deadZone, fourWay: thumb == .action))
        pad.down(thumb, at: t)
    }

    func moved(_ p: CGPoint, t: Double, touch key: Int) {
        guard let thumb = thumb(of: key) else { return }
        sticks[thumb]!.at = p
        let c = sticks[thumb]!.center
        if sticks[thumb]!.push.move(right: Double(p.x - c.x), up: Double(c.y - p.y)) {
            pad.push(thumb, sticks[thumb]!.push.direction, at: t)
        }
    }

    func ended(_ p: CGPoint, t: Double, touch key: Int) {
        // Where it lifts is inside the lift lock: the direction is already set.
        guard let thumb = thumb(of: key) else { return }
        sticks[thumb] = nil
        pad.up(thumb, at: t)
    }

    func cancelled(touch key: Int) {
        guard let thumb = thumb(of: key) else { return }
        sticks[thumb] = nil
        pad.cancel(thumb)
    }

    func cancelAll() {
        for s in sticks.values { cancelled(touch: s.key) }
    }

    private func thumb(of key: Int) -> PadThumb? {
        sticks.first { $0.value.key == key }?.key
    }
}
