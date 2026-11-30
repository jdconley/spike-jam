import SpikeCore
import SwiftUI

/// What the thumbs leave on the glass (thumb controls spec §1): a faint ring where each came down,
/// its edge a little brighter the way it pushes, and, while a touch is yours, a faint word over each
/// bottom corner. The words aren't buttons and have no background.
struct ThumbOverlay: View {
    let model: HUDModel
    let layout: HUDLayout

    static let ringOpacity = 0.2
    static let pushOpacity = 0.4
    static let ringRadius: CGFloat = 42
    static let hintOpacity = 0.45
    static let activeHintOpacity = 0.7

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                for t in model.thumbs {
                    var faded = ctx
                    faded.opacity = t.opacity
                    let r = CGRect(x: t.center.x - Self.ringRadius, y: t.center.y - Self.ringRadius,
                                   width: 2 * Self.ringRadius, height: 2 * Self.ringRadius)
                    faded.stroke(Path(ellipseIn: r), with: .color(.white.opacity(Self.ringOpacity)), lineWidth: 3)
                    if let d = t.direction {
                        // Clockwise from up, in eighths; the canvas measures from the right.
                        let middle = Angle.degrees(Double(d.rawValue) * 45 - 90)
                        var arc = Path()
                        arc.addArc(center: t.center, radius: Self.ringRadius, startAngle: middle - .degrees(20),
                                   endAngle: middle + .degrees(20), clockwise: false)
                        faded.stroke(arc, with: .color(.white.opacity(Self.pushOpacity)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    }
                }
            }
            ForEach(model.hints) { hint in
                let rect = hint.rect
                Text(hint.text)
                    .font(HUDStyle.font(15)).italic()
                    .foregroundStyle(.white.opacity(hint.active ? Self.activeHintOpacity : Self.hintOpacity))
                    .shadow(color: .black.opacity(0.35), radius: 1)
                    .frame(width: rect.width, height: rect.height, alignment: hint.right ? .trailing : .leading)
                    .position(x: rect.midX, y: rect.midY)
                    .animation(.easeOut(duration: 0.12), value: rect)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
    }
}
