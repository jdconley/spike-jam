import SpikeCore
import SwiftUI

/// What the thumbs leave on the glass: a faint ring where each thumb came down, its edge brighter
/// the way it pushes (with subtle cardinal notches on the action ring). Never draws text or labels
/// under where thumbs rest.
struct ThumbOverlay: View {
    let model: HUDModel
    let layout: HUDLayout

    static let ringOpacity = 0.2
    static let pushOpacity = 0.85
    static let ringRadius: CGFloat = 42
    /// One-tap play: a tap's ring, plain to see on the bright court, opening out as it goes.
    static let tapOpacity = 0.8
    static let tapRadius: CGFloat = 30
    static let tapGrowth: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { ctx, _ in
            for t in model.thumbs {
                var faded = ctx
                faded.opacity = t.opacity
                if model.arcade {
                    let radius = Self.tapRadius + (reduceMotion ? 0 : Self.tapGrowth * (1 - t.opacity))
                    let r = CGRect(x: t.center.x - radius, y: t.center.y - radius, width: 2 * radius, height: 2 * radius)
                    faded.stroke(Path(ellipseIn: r), with: .color(HUDStyle.navy.opacity(0.45)), lineWidth: 7)
                    faded.stroke(Path(ellipseIn: r), with: .color(.white.opacity(Self.tapOpacity)), lineWidth: 3)
                    continue
                }
                let r = CGRect(x: t.center.x - Self.ringRadius, y: t.center.y - Self.ringRadius,
                               width: 2 * Self.ringRadius, height: 2 * Self.ringRadius)
                faded.stroke(Path(ellipseIn: r), with: .color(.white.opacity(Self.ringOpacity)), lineWidth: 3)
                if t.thumb == .action {
                    // Subtle 4-way cardinal ticks so the action thumb feels directional without text.
                    for i in 0..<4 {
                        let a = Double(i) * .pi / 2
                        let p0 = CGPoint(x: t.center.x + (Self.ringRadius - 5) * CGFloat(sin(a)),
                                         y: t.center.y - (Self.ringRadius - 5) * CGFloat(cos(a)))
                        let p1 = CGPoint(x: t.center.x + (Self.ringRadius + 1) * CGFloat(sin(a)),
                                         y: t.center.y - (Self.ringRadius + 1) * CGFloat(cos(a)))
                        var tick = Path()
                        tick.move(to: p0)
                        tick.addLine(to: p1)
                        faded.stroke(tick, with: .color(.white.opacity(Self.ringOpacity * 1.1)), lineWidth: 2)
                    }
                }
                if let d = t.direction {
                    // Clockwise from up, in eighths; the canvas measures from the right.
                    let middle = Angle.degrees(Double(d.rawValue) * 45 - 90)
                    let span: Double = t.thumb == .action ? 30 : 20
                    var arc = Path()
                    arc.addArc(center: t.center, radius: Self.ringRadius, startAngle: middle - .degrees(span),
                               endAngle: middle + .degrees(span), clockwise: false)
                    faded.stroke(arc, with: .color((t.thumb == .action ? HUDStyle.pink : HUDStyle.mint).opacity(Self.pushOpacity)),
                                 style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }
}
