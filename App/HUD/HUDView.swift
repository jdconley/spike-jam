import SpikeCore
import SwiftUI

/// The HUD's look (spec §4.4): every signal white, one look each. Green only for perfect timing,
/// orange only for fire; team colors stay on the jerseys.
enum HUDStyle {
    static let ink = Color.black.opacity(0.5)
    static let perfect = Color(red: 0.2, green: 0.95, blue: 0.35)
    static let fire = Color(red: 1, green: 0.55, blue: 0.1)
    static let gold = Color(red: 1, green: 0.85, blue: 0.3)
    /// The timing ring: crisp high-contrast stroke over a dark backing halo so it reads against
    /// bright floors and arena lights, popping vivid green in the sweet spot.
    static let ringStroke = 0.90
    static let ringDisc = 0.24
    static let ringPerfect = 1.0

    static func font(_ size: CGFloat) -> Font { .system(size: size, weight: .black) }
}

/// The match HUD over the court: the drawn signals (arrow, ring, trajectory arc, labels, flashes),
/// the top band (menu, prompt + shot badge, score), the auto-hiding top control tip strip, and
/// banners. The huddle is its own overlay (`HuddleOverlay`), and so are the thumb rings
/// (`ThumbOverlay`). Nothing draws text underneath the lower thumb zones.
struct HUDView: View {
    let model: HUDModel
    let layout: HUDLayout
    let autoplay: Bool
    var isDrill: Bool = false
    let menu: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            HUDCanvas(model: model)
                .allowsHitTesting(false)
            Button(action: menu) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: HUDLayout.menuSize, height: HUDLayout.menuSize)
                    .background(HUDStyle.ink, in: Circle())
            }
            .accessibilityLabel("Menu")
            .position(x: layout.menuRect.midX, y: layout.menuRect.midY)
            if let prompt = model.prompt {
                HStack(spacing: 6) {
                    Text(prompt)
                        .font(HUDStyle.font(14)).italic()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(HUDStyle.ink, in: Capsule())
                        .accessibilityIdentifier("prompt")
                    if let badge = model.shotBadge {
                        ShotPill(badge: badge)
                    }
                }
                .frame(width: layout.promptRect.width, alignment: .leading)
                .position(x: layout.promptRect.midX, y: layout.promptRect.midY)
                .allowsHitTesting(false)
            }
            if !isDrill, let tip = model.tip {
                ControlTipBar(tip: tip)
                    .frame(width: layout.tipRect.width, height: layout.tipRect.height)
                    .position(x: layout.tipRect.midX, y: layout.tipRect.midY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if !isDrill {
                ScoreChip(score: model.score, autoplay: autoplay, you: model.ownership.localSide ?? .home, ball: model.followsBall)
                    .frame(width: layout.scoreRect.width, height: layout.scoreRect.height)
                    .position(x: layout.scoreRect.midX, y: layout.scoreRect.midY)
                    .allowsHitTesting(false)
            }
            if let b = model.banner {
                BannerText(banner: b)
                    .position(x: layout.size.width / 2, y: layout.size.height * 0.42)
                    .id(b.serial)
                    .transition(.scale(scale: 2.2).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
            if model.warmsWords {
                // Unseen, so that the first play's isn't the first one drawn.
                BigWordText(word: .init(text: "BUTTER!", pool: .butter, tilt: 4, high: true, serial: 0), width: layout.size.width * 0.9)
                    .opacity(0.004)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let w = model.bigWord {
                let box = HUDModel.wordRect(w, layout.size)
                BigWordText(word: w, width: layout.size.width * 0.9)
                    .position(x: box.midX, y: box.midY)
                    .id(w.serial)
                    .transition(.asymmetric(insertion: reduceMotion ? .opacity : .scale(scale: 0.1).combined(with: .opacity),
                                            removal: .opacity.animation(.easeOut(duration: HUDModel.wordOutSeconds))))
                    .allowsHitTesting(false)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .animation(.spring(response: 0.25, dampingFraction: 0.55), value: model.banner?.serial)
        .animation(.spring(response: 0.26, dampingFraction: 0.5), value: model.bigWord?.serial)
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.7), value: model.bigWord?.high)
    }
}

private struct ShotPill: View {
    let badge: HUDModel.ShotBadge

    var body: some View {
        Text(badge.text)
            .font(HUDStyle.font(12)).italic()
            .lineLimit(1).fixedSize()
            .foregroundStyle(badge.active ? .black : .white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(badge.active ? tint : HUDStyle.ink, in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(badge.active ? 1 : 0.7), lineWidth: 1.5))
            .accessibilityIdentifier("shotBadge")
    }

    private var tint: Color {
        HUDView.shotColor(badge.shot, dump: badge.dump)
    }
}

private struct ControlTipBar: View {
    let tip: HUDModel.ControlTip

    var body: some View {
        HStack(spacing: 6) {
            if let aim = tip.aimLabel {
                Text(aim)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.black.opacity(0.42), in: Capsule())
            }
            ForEach(tip.items) { item in
                Text(item.text)
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(item.active ? .black : .white.opacity(0.82))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(item.active ? HUDStyle.gold : Color.black.opacity(0.42), in: Capsule())
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

extension HUDView {
    static func shotColor(_ shot: Shot, dump: Bool = false) -> Color {
        if dump { return Color(red: 0.45, green: 0.88, blue: 1) }
        return switch shot {
        case .power: HUDStyle.gold
        case .curveLeft, .curveRight: Color(red: 0.35, green: 0.88, blue: 1)
        case .float: Color(red: 0.82, green: 0.95, blue: 1)
        case .powerTip: Color(red: 0.4, green: 0.9, blue: 1)
        case .tip, .roll: Color(red: 0.75, green: 0.92, blue: 1)
        case .downBall: HUDStyle.fire
        case .tool: Color(red: 0.7, green: 0.55, blue: 1)
        }
    }
}

private struct ScoreChip: View {
    let score: ScoreLine
    let autoplay: Bool
    /// The local player's side, which reads YOU (on the same Wi-Fi it can be away).
    var you: TeamSide = .home
    /// You follow the ball: a small ball by YOU (no player wears the ME ring).
    var ball = false

    var body: some View {
        HStack(spacing: 6) {
            cards(.home)
            side(name(.home), score.home, serving: score.serving == .home)
            Text("–").foregroundStyle(.white.opacity(0.6))
            side(name(.away), score.away, serving: score.serving == .away)
            cards(.away)
        }
        .font(HUDStyle.font(13))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HUDStyle.ink, in: Capsule())
        .accessibilityIdentifier("score")
    }

    /// A small yellow card for each player warned this set, with their number.
    @ViewBuilder private func cards(_ side: TeamSide) -> some View {
        ForEach(Array(score.cards(side).enumerated()), id: \.offset) { _, number in
            Text("\(number)")
                .font(.system(size: 8, weight: .black)).monospacedDigit()
                .foregroundStyle(.black)
                .frame(width: 11, height: 15)
                .background(Color(red: 1, green: 0.86, blue: 0.05), in: RoundedRectangle(cornerRadius: 2))
                .fixedSize()
                .accessibilityLabel("Yellow card, number \(number)")
        }
    }

    private func name(_ side: TeamSide) -> String {
        if autoplay { return side == .home ? "HOME" : "AWAY" }
        return side == you ? "YOU" : "THEM"
    }

    private func side(_ name: String, _ points: Int, serving: Bool) -> some View {
        HStack(spacing: 4) {
            Circle().fill(.white).frame(width: 6, height: 6).opacity(serving ? 1 : 0)
            if ball && !autoplay && name == "YOU" {
                Image(systemName: "volleyball.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                    .accessibilityLabel("Following the ball")
            }
            Text(name).font(HUDStyle.font(10)).foregroundStyle(.white.opacity(0.75)).fixedSize()
            Text("\(points)").font(HUDStyle.font(18)).monospacedDigit().fixedSize()
        }
    }
}

private struct BannerText: View {
    let banner: HUDModel.Banner

    var body: some View {
        Text(banner.text)
            .font(.system(size: 64, weight: .black).italic())
            .foregroundStyle(banner.hot
                ? AnyShapeStyle(LinearGradient(colors: [.yellow, HUDStyle.fire, .red], startPoint: .top, endPoint: .bottom))
                : AnyShapeStyle(LinearGradient(colors: [.white, Color(white: 0.82)], startPoint: .top, endPoint: .bottom)))
            .shadow(color: .black.opacity(0.8), radius: 0, x: 4, y: 4)
            .rotationEffect(.degrees(-6))
    }
}

/// A big play's word: comic letters, inked all round, in the play's colors.
private struct BigWordText: View {
    let word: HUDModel.BigWord
    let width: CGFloat

    /// Round the letters.
    private static let ink: [CGSize] = (0..<12).map { i in
        let a = Double(i) / 12 * 2 * .pi
        return CGSize(width: 5 * cos(a), height: 5 * sin(a))
    }

    var body: some View {
        ZStack {
            ForEach(Array(Self.ink.enumerated()), id: \.offset) { _, o in letters.foregroundStyle(.black).offset(o) }
            letters.foregroundStyle(.black).offset(x: 7, y: 8)
            letters.foregroundStyle(LinearGradient(colors: Self.colors(word.pool), startPoint: .top, endPoint: .bottom))
        }
        .frame(width: width)
        .rotationEffect(.degrees(word.tilt))
        .accessibilityElement()
        .accessibilityLabel(word.text)
        .accessibilityIdentifier("bigWord")
    }

    private var letters: some View {
        Text(word.text)
            .font(.system(size: HUDModel.wordSize, weight: .black, design: .rounded).italic())
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    static func colors(_ pool: BigPlay.Kind.Pool) -> [Color] {
        func c(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
        return switch pool {
        case .power: [c(1, 0.95, 0.3), c(1, 0.5, 0.08), c(0.95, 0.15, 0.12)]
        case .soft: [.white, c(0.62, 0.9, 1), c(0.35, 0.65, 1)]
        case .tool: [c(0.6, 1, 0.95), c(0.35, 0.6, 1), c(0.62, 0.3, 0.96)]
        case .stuff: [c(1, 0.85, 0.35), c(0.98, 0.35, 0.2), c(0.7, 0.12, 0.14)]
        case .touch: [.white, c(0.5, 0.95, 1), c(0.1, 0.7, 0.9)]
        case .ace: [c(1, 1, 0.5), c(0.65, 0.95, 0.2), c(0.15, 0.75, 0.3)]
        case .dig: [.white, c(0.45, 0.85, 1), c(0.15, 0.4, 0.98)]
        case .butter: [c(1, 0.98, 0.75), c(1, 0.85, 0.25), c(0.98, 0.65, 0.08)]
        }
    }
}

/// The signals drawn over the court each frame, in one Canvas so 12 tags at 120 Hz stay cheap.
private struct HUDCanvas: View {
    let model: HUDModel

    var body: some View {
        Canvas { ctx, _ in
            if let arc = model.shotArc, arc.points.count >= 2 {
                // On-court visual preview of the ball's curve / float / arc so players never look at
                // their thumbs. Keep clear of the timing ring's center so it never competes with it.
                let ringOrigin = model.ring?.center ?? model.serveReady?.at
                let trimmed: [CGPoint] = if let origin = ringOrigin {
                    arc.points.filter { hypot($0.x - origin.x, $0.y - origin.y) >= 22 }
                } else {
                    arc.points
                }
                let pts = trimmed.count >= 2 ? trimmed : arc.points
                let color = HUDView.shotColor(arc.shot, dump: arc.dump)
                var path = Path()
                path.move(to: pts[0])
                for p in pts.dropFirst() { path.addLine(to: p) }
                let dash: [CGFloat] = arc.shot == .float ? [5, 5] : [8, 6]
                ctx.stroke(path, with: .color(color.opacity(arc.active ? 0.78 : 0.38)),
                           style: StrokeStyle(lineWidth: arc.active ? 3 : 2, lineCap: .round, dash: dash))
                if let end = pts.last {
                    let dot = CGRect(x: end.x - 5, y: end.y - 5, width: 10, height: 10)
                    ctx.fill(Path(ellipseIn: dot), with: .color(color.opacity(arc.active ? 0.9 : 0.45)))
                }
            }
            if let landing = model.landing {
                // Faint: where the ball you receive or dig comes down.
                let r = CGRect(x: landing.x - 22, y: landing.y - 9, width: 44, height: 18)
                ctx.stroke(Path(ellipseIn: r), with: .color(.white.opacity(0.35)), lineWidth: 3)
            }
            if let at = model.arrowAt {
                var arrow = Path()
                arrow.move(to: CGPoint(x: at.x - 11, y: at.y - 14))
                arrow.addLine(to: CGPoint(x: at.x + 11, y: at.y - 14))
                arrow.addLine(to: CGPoint(x: at.x, y: at.y))
                arrow.closeSubpath()
                ctx.fill(arrow, with: .color(.white))
                ctx.stroke(arrow, with: .color(.black.opacity(0.6)), lineWidth: 1.5)
            }
            for label in model.setLabels.sorted(by: { $0.lit == .no && $1.lit != .no }) {
                // The one it's going to is bright, more when you pushed; the rest stay faint.
                let (fg, bg): (Color, Color) = switch label.lit {
                case .pushed: (.black, .white)
                case .auto: (.black, .white.opacity(0.7))
                case .no: (.white.opacity(label.live ? 0.8 : 0.45), .black.opacity(label.live ? 0.35 : 0.2))
                }
                pill(ctx, label.text, at: label.at, size: label.lit == .no ? 13 : 15, fg: fg, bg: bg, padX: 8, padY: 3)
            }
            if let sr = model.serveReady {
                // Pre-toss serve cue right where the toss will peak so the player sees the timing
                // spot before pressing to toss.
                let inner: CGFloat = 26
                let outerSize = inner + 14 + 12 * CGFloat(sr.pulse)
                let core = CGRect(x: sr.at.x - inner / 2, y: sr.at.y - inner / 2, width: inner, height: inner)
                let halo = CGRect(x: sr.at.x - outerSize / 2, y: sr.at.y - outerSize / 2, width: outerSize, height: outerSize)
                ctx.fill(Path(ellipseIn: core), with: .color(HUDStyle.gold.opacity(0.18)))
                ctx.stroke(Path(ellipseIn: core), with: .color(.black.opacity(0.45)), lineWidth: 4)
                ctx.stroke(Path(ellipseIn: core), with: .color(HUDStyle.gold.opacity(0.85)), lineWidth: 2)
                ctx.stroke(Path(ellipseIn: halo), with: .color(HUDStyle.gold.opacity(0.45 * (1 - 0.35 * sr.pulse))),
                           style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                let labelY = max(sr.at.y - 30, HUDLayout.topBand + 36)
                pill(ctx, sr.label, at: CGPoint(x: sr.at.x, y: labelY), size: 11, fg: .black, bg: HUDStyle.gold.opacity(0.92),
                     padX: 8, padY: 3)
            }
            if let ring = model.ring, ring.opacity > 0 {
                // High-contrast target ring + decelerating approach ring: closes briskly from wide
                // out, eases gently into the target circle, and pops bright green in the sweet spot.
                let inner: CGFloat = 26
                let size = HUDModel.RingState.easedDiameter(progress: ring.progress, inner: inner, span: 88)
                let outer = CGRect(x: ring.center.x - size / 2, y: ring.center.y - size / 2, width: size, height: size)
                let core = CGRect(x: ring.center.x - inner / 2, y: ring.center.y - inner / 2, width: inner, height: inner)
                var faded = ctx
                faded.opacity = ring.opacity
                faded.fill(Path(ellipseIn: core), with: .color(ring.perfect ? HUDStyle.perfect.opacity(0.32)
                                                                             : .white.opacity(HUDStyle.ringDisc)))
                faded.stroke(Path(ellipseIn: core), with: .color(.black.opacity(0.45)), lineWidth: 4.5)
                faded.stroke(Path(ellipseIn: core), with: .color(ring.perfect ? HUDStyle.perfect : .white.opacity(0.82)),
                             lineWidth: ring.perfect ? 3 : 2)
                if ring.perfect {
                    faded.stroke(Path(ellipseIn: outer), with: .color(HUDStyle.perfect.opacity(0.36)), lineWidth: 9)
                }
                faded.stroke(Path(ellipseIn: outer), with: .color(.black.opacity(0.48)), lineWidth: ring.perfect ? 6 : 5)
                faded.stroke(Path(ellipseIn: outer), with: .color(ring.perfect ? HUDStyle.perfect.opacity(HUDStyle.ringPerfect)
                                                                              : .white.opacity(HUDStyle.ringStroke)),
                             lineWidth: ring.perfect ? 3.5 : 3)
            }
            for flash in model.flashes {
                let text = ctx.resolve(Text(flash.text).font(.system(size: flash.dime ? 26 : 18, weight: .black).italic())
                    .foregroundStyle(flash.dime ? HUDStyle.gold : flash.perfect ? HUDStyle.perfect : .white))
                var shadow = ctx
                shadow.opacity = flash.opacity
                shadow.addFilter(.shadow(color: .black, radius: 2))
                shadow.draw(text, at: flash.at)
            }
        }
    }

    private func pill(_ ctx: GraphicsContext, _ s: String, at p: CGPoint, size: CGFloat, fg: Color, bg: Color,
                      padX: CGFloat = 6, padY: CGFloat = 2.5) {
        let text = ctx.resolve(Text(s).font(.system(size: size, weight: .heavy)).foregroundStyle(fg))
        let m = text.measure(in: CGSize(width: 300, height: 100))
        let r = CGRect(x: p.x - m.width / 2 - padX, y: p.y - m.height / 2 - padY, width: m.width + 2 * padX,
                       height: m.height + 2 * padY)
        ctx.fill(Path(roundedRect: r, cornerRadius: r.height / 2), with: .color(bg))
        ctx.draw(text, at: p)
    }
}
