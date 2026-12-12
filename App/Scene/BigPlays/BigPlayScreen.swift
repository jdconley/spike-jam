import CoreGraphics
import Observation
import SwiftUI

/// What the big plays draw over the court rather than in it: a spotlight's dark, and comic speed lines. It
/// never draws over the ball.
@MainActor
@Observable
final class BigPlayScreen {
    struct Spotlight: Equatable {
        var center: CGPoint
        var radius: CGFloat
        /// How dark it is outside.
        var dark: Double
    }

    struct Lines: Equatable {
        var center: CGPoint
        /// How far from the center they start, as a share of the way to the edge.
        var inner: CGFloat
        var strength: Double
        /// Which way they lie: it changes a few times a second.
        var turn: Double
    }

    var spotlight: Spotlight?
    var lines: Lines?
    @ObservationIgnored var size: CGSize = .zero

    func clear() {
        if spotlight != nil { spotlight = nil }
        if lines != nil { lines = nil }
    }

    var isClear: Bool { spotlight == nil && lines == nil }
}

/// Under the HUD, over the court.
struct BigPlayOverlay: View {
    let screen: BigPlayScreen

    var body: some View {
        Canvas { ctx, size in
            if let s = screen.spotlight {
                var dark = Path(CGRect(origin: .zero, size: size))
                dark.addEllipse(in: CGRect(x: s.center.x - s.radius, y: s.center.y - s.radius, width: 2 * s.radius, height: 2 * s.radius))
                ctx.fill(dark, with: .color(HUDStyle.navy.opacity(s.dark)), style: FillStyle(eoFill: true))
                let rim = CGRect(x: s.center.x - s.radius, y: s.center.y - s.radius, width: 2 * s.radius, height: 2 * s.radius)
                ctx.stroke(Path(ellipseIn: rim), with: .color(HUDStyle.mint.opacity(0.9 * s.dark)), lineWidth: 5)
            }
            if let l = screen.lines {
                // Wedges from the edge of the screen in toward the ball, and nowhere near it.
                let far = hypot(size.width, size.height)
                var layers = [Path(), Path(), Path()]
                let n = 44
                for i in 0..<n {
                    let a = (Double(i) + 0.5 * Self.wander(i)) / Double(n) * 2 * .pi + l.turn
                    let half = 0.009 + 0.024 * abs(Self.wander(i + 57))
                    let near = size.height * (l.inner + 0.16 * CGFloat(abs(Self.wander(i + 101))))
                    var wedges = Path()
                    wedges.move(to: CGPoint(x: l.center.x + near * cos(a), y: l.center.y + near * sin(a)))
                    wedges.addLine(to: CGPoint(x: l.center.x + far * cos(a - half), y: l.center.y + far * sin(a - half)))
                    wedges.addLine(to: CGPoint(x: l.center.x + far * cos(a + half), y: l.center.y + far * sin(a + half)))
                    wedges.closeSubpath()
                    layers[i % 3].addPath(wedges)
                }
                for (wedges, color) in zip(layers, [HUDStyle.mint, .white, HUDStyle.pink]) {
                    ctx.fill(wedges, with: .color(color.opacity(l.strength)))
                    ctx.stroke(wedges, with: .color(HUDStyle.navy.opacity(0.75 * l.strength)), lineWidth: 1)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// −1...1, the same for an `i` every time.
    private static func wander(_ i: Int) -> Double {
        let x = sin(Double(i) * 12.9898) * 43758.5453
        return (x - x.rounded(.down)) * 2 - 1
    }
}
