import CoreGraphics
import Foundation

/// Where the huddle ring's round buttons sit around a player (radial huddle design): a full
/// circle, starting at the top, when it fits on screen; near an edge, a half circle that opens
/// away from it; and if even that runs off, the whole ring slides back on screen. Buttons never
/// overlap.
enum RadialLayout {
    /// A button's diameter, big enough for a kid's finger.
    static let button: CGFloat = 58
    /// The space between two buttons.
    static let gap: CGFloat = 8

    /// The buttons' offsets from `center`, `count` of them, all inside `bounds` (when the ring
    /// fits in it at all).
    static func offsets(count: Int, center: CGPoint, bounds: CGRect, radius: CGFloat = 80) -> [CGPoint] {
        guard count > 0 else { return [] }
        guard count > 1 else { return [CGPoint(x: 0, y: -radius)] }
        let n = CGFloat(count)
        let inner = bounds.insetBy(dx: button / 2, dy: button / 2)

        // The full circle, ME at the top.
        let fullR = max(radius, (button + gap) / (2 * sin(.pi / n)))
        var candidates: [[CGPoint]] = [(0..<count).map { i in
            let a = -CGFloat.pi / 2 + 2 * .pi * CGFloat(i) / n
            return CGPoint(x: fullR * cos(a), y: fullR * sin(a))
        }]
        // Half circles opening toward the screen's middle, and turned a little either way.
        let toMiddle = atan2(bounds.midY - center.y, bounds.midX - center.x)
        let span = CGFloat.pi
        let step = span / (n - 1)
        let arcR = max(radius, (button + gap) / (2 * sin(step / 2)))
        for turn in [0, -0.5, 0.5, -1, 1] as [CGFloat] {
            let mid = toMiddle + turn
            candidates.append((0..<count).map { i in
                let a = mid - span / 2 + step * CGFloat(i)
                return CGPoint(x: arcR * cos(a), y: arcR * sin(a))
            })
        }

        func overflow(_ c: [CGPoint]) -> CGFloat {
            c.reduce(0) { sum, o in
                let p = CGPoint(x: center.x + o.x, y: center.y + o.y)
                return sum + max(inner.minX - p.x, 0) + max(p.x - inner.maxX, 0) + max(inner.minY - p.y, 0) + max(p.y - inner.maxY, 0)
            }
        }
        var best = candidates[0], least = CGFloat.infinity
        for c in candidates {
            let o = overflow(c)
            if o < least - 0.5 {
                best = c
                least = o
            }
            if o == 0 { break }
        }
        guard least > 0 else { return best }

        // Slide the whole ring back on screen.
        let xs = best.map { center.x + $0.x }, ys = best.map { center.y + $0.y }
        var dx: CGFloat = 0, dy: CGFloat = 0
        if let lo = xs.min(), lo < inner.minX { dx = inner.minX - lo }
        if let hi = xs.max(), hi + dx > inner.maxX { dx = inner.maxX - hi }
        if let lo = ys.min(), lo < inner.minY { dy = inner.minY - lo }
        if let hi = ys.max(), hi + dy > inner.maxY { dy = inner.maxY - hi }
        return best.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }
}
