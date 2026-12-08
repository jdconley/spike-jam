import SpikeCore
import SwiftUI

/// The huddle on the court (radial huddle design). One rule: tap a player. Your six wear small
/// "#7 · 4" tags; the one you play as stands on a glowing ring with a ME badge, and a teammate's
/// pick shows their nickname. Tapping a player fans a ring of round buttons out around them: ME,
/// their plays and BALL. Pressing a play draws its approach and set on the court; one tap picks
/// and the ring closes. The countdown drains along the top edge, and READY floats in the
/// bottom-right corner. It all goes when the huddle does.
struct HuddleOverlay: View {
    let model: HUDModel
    let huddle: HUDModel.HuddleModel
    let layout: HUDLayout

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Taps on the court: a player opens their ring, empty court closes it.
            Color.clear
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { model.tapCourt(at: $0.location) })
                .accessibilityHidden(true)
            HuddleCanvas(huddle: huddle)
                .allowsHitTesting(false)
            ForEach(huddle.players) { p in
                PlayerTag(player: p, open: huddle.ring?.athlete == p.id)
                    .position(x: p.tagAt.x, y: p.tagAt.y - (p.me || p.takenBy != nil ? 11 : 0))
                    .onTapGesture { model.tapCourt(at: p.body) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("huddle-player-\(p.id.index)")
            }
            if let ring = huddle.ring {
                RingView(model: model, ring: ring)
                    .frame(width: layout.size.width, height: layout.size.height)
                    .id(ring.athlete)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.4, anchor: anchor(ring.center)).combined(with: .opacity),
                        removal: .scale(scale: 1.15, anchor: anchor(ring.center)).combined(with: .opacity)))
            }
            hint
            Countdown(fraction: huddle.fraction)
                .frame(width: layout.countdownRect.width, height: layout.countdownRect.height)
                .position(x: layout.countdownRect.midX, y: layout.countdownRect.midY)
                .allowsHitTesting(false)
            ReadyPill(ready: huddle.ready, action: model.tapReady)
                .frame(width: layout.readyRect.width, height: layout.readyRect.height)
                .position(x: layout.readyRect.midX, y: layout.readyRect.midY)
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .animation(.spring(response: 0.28, dampingFraction: 0.62), value: huddle.ring?.athlete)
    }

    /// The line in the top bar: the meaning after a long press, else the one rule, cleanly centered
    /// between the menu button and the score.
    private var hint: some View {
        let x0 = layout.menuRect.maxX + 10, x1 = layout.scoreRect.minX - 10
        return Text(huddle.meaning ?? (huddle.ring == nil ? "TAP A PLAYER" : "PICK ONE"))
            .font(HUDStyle.font(13)).italic()
            .lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(.white.opacity(huddle.meaning == nil ? 0.85 : 1))
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(HUDStyle.ink, in: Capsule())
            .frame(maxWidth: max(x1 - x0, 0))
            .position(x: (x0 + x1) / 2, y: HUDLayout.topBand / 2)
            .allowsHitTesting(false)
            .accessibilityIdentifier("huddle-hint")
    }

    private func anchor(_ p: CGPoint) -> UnitPoint {
        UnitPoint(x: p.x / max(layout.size.width, 1), y: p.y / max(layout.size.height, 1))
    }
}

/// The floor marks and the play preview, drawn under the tags.
private struct HuddleCanvas: View {
    let huddle: HUDModel.HuddleModel

    var body: some View {
        Canvas { ctx, _ in
            for p in huddle.players {
                let r = CGRect(x: p.floor.x - 30, y: p.floor.y - 11, width: 60, height: 22)
                if p.me {
                    // The glowing ring you stand on.
                    var glow = ctx
                    glow.addFilter(.blur(radius: 5))
                    glow.stroke(Path(ellipseIn: r), with: .color(HUDStyle.gold), lineWidth: 6)
                    ctx.stroke(Path(ellipseIn: r), with: .color(HUDStyle.gold), lineWidth: 2.5)
                } else if p.id == huddle.highlight || p.id == huddle.ring?.athlete {
                    ctx.stroke(Path(ellipseIn: r), with: .color(.white.opacity(0.8)), lineWidth: 2)
                }
            }
            if let pv = huddle.preview {
                // The approach, start to the set's spot, then the set up in the air.
                var run = Path()
                run.move(to: pv.from)
                run.addLine(to: pv.to)
                ctx.stroke(run, with: .color(HUDStyle.gold), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [10, 7]))
                let a = atan2(pv.to.y - pv.from.y, pv.to.x - pv.from.x)
                var head = Path()
                head.move(to: pv.to)
                head.addLine(to: CGPoint(x: pv.to.x - 14 * cos(a - 0.45), y: pv.to.y - 14 * sin(a - 0.45)))
                head.addLine(to: CGPoint(x: pv.to.x - 14 * cos(a + 0.45), y: pv.to.y - 14 * sin(a + 0.45)))
                head.closeSubpath()
                ctx.fill(head, with: .color(HUDStyle.gold))
                var up = Path()
                up.move(to: pv.to)
                up.addLine(to: pv.set)
                ctx.stroke(up, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                let ball = CGRect(x: pv.set.x - 9, y: pv.set.y - 9, width: 18, height: 18)
                ctx.fill(Path(ellipseIn: ball), with: .color(HUDStyle.gold.opacity(0.9)))
                ctx.stroke(Path(ellipseIn: ball), with: .color(.white), lineWidth: 2)
            }
        }
    }
}

/// A player's tag: "#7 · 4", with a ME badge or a teammate's nickname over it.
private struct PlayerTag: View {
    let player: HUDModel.HuddleModel.Player
    let open: Bool

    var body: some View {
        VStack(spacing: 2) {
            if player.me {
                Text("ME")
                    .font(HUDStyle.font(11))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(HUDStyle.gold, in: Capsule())
            } else if let name = player.takenBy {
                Label(name.uppercased(), systemImage: "lock.fill")
                    .font(HUDStyle.font(10))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Color(red: 0.2, green: 0.45, blue: 0.95), in: Capsule())
            }
            Text(player.tag)
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(open ? .black : .white)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(open ? Color.white : HUDStyle.ink, in: Capsule())
        }
        .fixedSize()
    }
}

/// The ring of round buttons around a player.
private struct RingView: View {
    let model: HUDModel
    let ring: HUDModel.RadialRing

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(ring.slices) { slice in
                SliceButton(model: model, slice: slice)
                    .position(x: ring.center.x + slice.offset.x, y: ring.center.y + slice.offset.y)
            }
        }
    }
}

/// One round button: big label, a tiny route glyph for a play, a check on the current one. A
/// press shows the play on the court, a long press says what it means, letting go on it picks.
private struct SliceButton: View {
    let model: HUDModel
    let slice: HUDModel.Slice
    @State private var down = false
    @State private var explained = false
    @State private var hold: Task<Void, Never>?

    private var d: CGFloat { RadialLayout.button }

    var body: some View {
        ZStack {
            Circle()
                .fill(fill)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 2)
            Circle()
                .stroke(slice.selected || down ? Color.white : .white.opacity(0.55), lineWidth: slice.selected || down ? 3 : 1.5)
            VStack(spacing: 1) {
                icon
                Text(slice.label)
                    .font(HUDStyle.font(label.count > 3 ? 12 : 17))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(ink)
                if case .play(let c) = slice.kind {
                    RouteGlyph(call: c)
                        .stroke(ink.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 22, height: 9)
                }
            }
            .padding(6)
            if slice.checked {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(HUDStyle.perfect, .white)
                    .offset(x: d * 0.36, y: -d * 0.36)
            }
        }
        .frame(width: d, height: d)
        .scaleEffect(down ? 1.12 : 1)
        .opacity(slice.locked ? 0.55 : 1)
        .animation(.spring(response: 0.18, dampingFraction: 0.6), value: down)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
                let inside = hypot(v.location.x - d / 2, v.location.y - d / 2) <= d / 2 + 8
                if inside != down {
                    down = inside
                    model.preview(inside ? slice.kind : nil)
                }
                if hold == nil {
                    explained = false
                    hold = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        guard !Task.isCancelled, down else { return }
                        explained = true
                        model.explain(slice.kind)
                    }
                }
            }
            .onEnded { v in
                hold?.cancel()
                hold = nil
                let inside = hypot(v.location.x - d / 2, v.location.y - d / 2) <= d / 2 + 8
                down = false
                if inside && !explained {
                    model.choose(slice.kind)
                } else {
                    model.preview(nil)
                }
            })
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(slice.checked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.choose(slice.kind) }
        .accessibilityIdentifier(identifier)
    }

    private var label: String { slice.label }

    private var fill: Color {
        if slice.locked { return Color(white: 0.3) }
        switch slice.kind {
        case .me: return slice.checked ? HUDStyle.gold : Color.black.opacity(0.7)
        case .ball: return slice.checked ? Color.white : Color.black.opacity(0.7)
        case .play: return slice.checked ? HUDStyle.gold : Color.black.opacity(0.7)
        }
    }

    private var ink: Color {
        slice.checked && !slice.locked ? .black : .white
    }

    @ViewBuilder private var icon: some View {
        switch slice.kind {
        case .me:
            Image(systemName: slice.locked ? "lock.fill" : "person.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
        case .ball:
            Image(systemName: "volleyball.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(ink)
        case .play:
            EmptyView()
        }
    }

    private var identifier: String {
        switch slice.kind {
        case .me: "ring-me"
        case .ball: "ring-ball"
        case .play(let c): "ring-play-\(c.rawValue)"
        }
    }

    private var accessibilityText: String {
        switch slice.kind {
        case .me: slice.locked ? "Taken by a teammate" : "Play as this player"
        case .ball: "Follow the ball"
        case .play(let c): c.meaning
        }
    }
}

/// A play's tiny route: the approach (the line) to where the set goes (the dot's side), drawn
/// from the play's spec, net along the top.
struct RouteGlyph: Shape {
    let call: PlayCall

    func path(in r: CGRect) -> Path {
        let start = PlayBook.approachStart(call)
        let spec = PlayBook.spec(call)
        // Team-local: l runs across the net (−4.5 left antenna … 4.5 right), d off the net (0…9).
        func pt(_ l: Float, _ d: Float) -> CGPoint {
            CGPoint(x: r.minX + CGFloat((l + 4.5) / 9) * r.width, y: r.minY + CGFloat(min(d, 9) / 9) * r.height * 1.8)
        }
        let from = pt(start.l, start.d)
        let to = pt(PlayBook.zoneCenter(spec.netZone), spec.lane.isBackRow ? 3.8 : 0.8)
        var p = Path()
        p.move(to: CGPoint(x: from.x, y: min(from.y, r.maxY)))
        p.addLine(to: CGPoint(x: to.x, y: min(to.y, r.maxY)))
        p.addEllipse(in: CGRect(x: to.x - 1.5, y: min(to.y, r.maxY) - 1.5, width: 3, height: 3))
        return p
    }
}

/// The bar draining along the top edge to the serve.
private struct Countdown: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15))
                Capsule().fill(.white.opacity(0.9)).frame(width: geo.size.width * fraction)
            }
        }
        .accessibilityIdentifier("huddle-countdown")
    }
}

/// READY, floating in the open bottom-right corner at natural thumb reach.
private struct ReadyPill: View {
    let ready: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: ready ? "checkmark.circle.fill" : "play.fill")
                    .font(.system(size: ready ? 16 : 13, weight: .black))
                Text(ready ? "READY" : "READY")
                    .font(HUDStyle.font(16)).italic()
                    .tracking(0.6)
            }
            .foregroundStyle(ready ? .white.opacity(0.85) : .black)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if ready {
                    Capsule()
                        .fill(HUDStyle.ink)
                        .overlay(Capsule().stroke(.white.opacity(0.35), lineWidth: 1.5))
                } else {
                    Capsule()
                        .fill(LinearGradient(colors: [Color(red: 1, green: 0.9, blue: 0.38),
                                                      Color(red: 1, green: 0.72, blue: 0.16)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(Capsule().stroke(.white.opacity(0.85), lineWidth: 2))
                        .shadow(color: .black.opacity(0.45), radius: 8, y: 4)
                }
            }
        }
        .buttonStyle(.plain)
        .scaleEffect(ready ? 0.96 : 1)
        .animation(.spring(response: 0.22, dampingFraction: 0.65), value: ready)
        .disabled(ready)
        .accessibilityIdentifier("huddle-ready")
    }
}
