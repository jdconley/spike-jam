import Observation
import SpikeCore
import SwiftUI

/// What comes across the screen between one place and the next, and covers the arena being built.
@MainActor
@Observable
final class Curtain {
    struct Title: Equatable {
        var small: String
        var big: String
        var detail: String

        init(mission: Mission) {
            small = "CHAPTER \(mission.id.number)"
            big = mission.title
            detail = mission.pitch
        }
    }

    private(set) var isClosed = false
    private(set) var title: Title?
    @ObservationIgnored private var isMoving = false

    static let seconds = 0.30

    /// Closes, makes the change behind it, and opens on the new place. One at a time: what's asked for
    /// while it's moving is dropped, like a second tap on the same button.
    func pass(_ title: Title? = nil, _ change: @escaping @MainActor () -> Void) {
        guard !isMoving else { return }
        isMoving = true
        self.title = title
        isClosed = true
        Task {
            try? await Task.sleep(for: .seconds(Self.seconds + 0.06 + (title == nil ? 0 : 0.5)))
            change()
            // The new place builds its arena as it appears; then a few frames to settle.
            try? await Task.sleep(for: .seconds(title == nil ? 0.22 : 0.9))
            isClosed = false
            try? await Task.sleep(for: .seconds(Self.seconds))
            isMoving = false
        }
    }
}

/// Slanted bands of the game's colors, one after another.
struct CurtainView: View {
    let curtain: Curtain
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let lean = h * 0.35
            ZStack {
                if reduceMotion {
                    HUDStyle.navy.opacity(curtain.isClosed ? 1 : 0)
                        .animation(.easeInOut(duration: Curtain.seconds), value: curtain.isClosed)
                } else {
                    ForEach(Array([HUDStyle.pink, HUDStyle.mint, HUDStyle.navy].enumerated()), id: \.offset) { i, color in
                        Band(lean: lean)
                            .fill(color)
                            .frame(width: w + lean * 2)
                            .offset(x: curtain.isClosed ? 0 : (w + lean * 2.4))
                            .animation(.easeInOut(duration: Curtain.seconds - 0.05).delay(Double(curtain.isClosed ? i : 2 - i) * 0.04), value: curtain.isClosed)
                    }
                }
                if let t = curtain.title {
                    VStack(spacing: 2) {
                        Text(t.small).font(.system(size: 15, weight: .heavy)).tracking(4).foregroundStyle(HUDStyle.mint)
                        Text(t.big).poster(76, .white, shadow: HUDStyle.pink)
                        Text(t.detail).font(.system(size: 18, weight: .bold)).foregroundStyle(.white.opacity(0.9))
                    }
                    .rotationEffect(.degrees(-3))
                    .opacity(curtain.isClosed ? 1 : 0)
                    .scaleEffect(curtain.isClosed || reduceMotion ? 1 : 1.2)
                    .animation(.easeOut(duration: 0.2).delay(curtain.isClosed ? 0.22 : 0), value: curtain.isClosed)
                }
            }
            .frame(width: w, height: h)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .allowsHitTesting(curtain.isClosed)
    }

    private struct Band: Shape {
        let lean: CGFloat
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: r.minX + lean, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX + lean, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
                p.closeSubpath()
            }
        }
    }
}
