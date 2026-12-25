import SpikeArt
import SpikeCore
import SwiftUI

/// The poster inks, shared with the court and kits. Reserve green for a playable timing cue.
enum HUDStyle {
    private static func swatch(_ value: SIMD3<Float>) -> Color {
        Color(.sRGB, red: Double(value.x), green: Double(value.y), blue: Double(value.z))
    }

    static let navy = swatch(Palette.navy)
    static let cobalt = swatch(Palette.cobalt)
    static let mint = swatch(Palette.mint)
    static let pink = swatch(Palette.pink)
    static let ink = navy.opacity(0.88)
    static let perfect = Color(red: 0.23, green: 1, blue: 0.38)
    static let fire = pink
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
    /// The button in the corner stops the match, instead of leaving it.
    var pauses = false
    let menu: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let k = layout.scale
        return ZStack(alignment: .topLeading) {
            HUDCanvas(model: model)
                .allowsHitTesting(false)
            Button(action: menu) {
                Image(systemName: pauses ? "pause.fill" : "xmark")
                    .font(.system(size: 15, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: layout.menuSize / k, height: layout.menuSize / k)
                    .background(HUDStyle.ink, in: Circle())
            }
            .buttonStyle(Press())
            .accessibilityLabel(pauses ? "Time out" : "Leave")
            .placed(in: layout.menuRect, scale: k)
            if let prompt = model.prompt {
                HStack(spacing: 6) {
                    if model.arcade {
                        let tint = model.tapNow ? HUDStyle.perfect : HUDStyle.mint
                        let active = model.tapNow || model.serveReady != nil
                        Label(prompt, systemImage: active ? "hand.tap.fill" : "scope")
                            .font(.system(size: 16, weight: .black).width(.condensed).italic())
                            .lineLimit(1).minimumScaleFactor(0.65)
                            .foregroundStyle(active ? .black : .white)
                            .padding(.horizontal, 14).frame(height: 32)
                            .background(active ? tint : HUDStyle.navy.opacity(0.92), in: SlashPanel())
                            .accessibilityIdentifier("prompt")
                    } else {
                        Text(prompt)
                            .font(HUDStyle.font(14)).italic()
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(HUDStyle.ink, in: SlashPanel())
                            .accessibilityIdentifier("prompt")
                    }
                    if let badge = model.shotBadge {
                        ShotPill(badge: badge)
                    }
                }
                .placed(in: layout.promptRect, scale: k, alignment: .leading)
                .allowsHitTesting(false)
            }
            if !isDrill, let tip = model.tip {
                ControlTipBar(tip: tip)
                    .placed(in: layout.tipRect, scale: k)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if model.arcade {
                ArcadeScore(score: model.score)
                    .placed(in: layout.scoreRect, scale: k)
                    .allowsHitTesting(false)
                if model.combo.current >= 2 {
                    ComboPill(count: model.combo.current, fireAt: model.fireAt, hot: model.isHot)
                        .id(model.combo.current)
                        .transition(reduceMotion ? .opacity : .scale(scale: 1.35).combined(with: .opacity))
                        .scaleEffect(k)
                        .position(x: layout.scoreRect.maxX - 60 * k, y: layout.tipRect.midY + 3 * k)
                        .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.65), value: model.combo.current)
                        .allowsHitTesting(false)
                }
            } else if !isDrill {
                ScoreChip(score: model.score, autoplay: autoplay, you: model.ownership.localSide ?? .home, ball: model.followsBall)
                    .placed(in: layout.scoreRect, scale: k)
                    .allowsHitTesting(false)
            }
            if let b = model.banner {
                BannerText(banner: b)
                    .scaleEffect(k)
                    .position(x: layout.size.width / 2, y: layout.size.height * 0.42)
                    .id(b.serial)
                    .transition(.scale(scale: 2.2).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
            if let c = model.call {
                CallText(text: c.text)
                    .position(x: layout.size.width / 2, y: HUDModel.callY(under: c.word, layout.size))
                    .id(c.serial)
                    .transition(.opacity)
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
        .animation(.easeOut(duration: 0.15), value: model.call?.serial)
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
            .background(badge.active ? tint : HUDStyle.ink, in: SlashPanel())
            .overlay(SlashPanel().stroke(tint.opacity(badge.active ? 1 : 0.7), lineWidth: 1.5))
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
                    .background(HUDStyle.navy.opacity(0.42), in: SlashPanel())
            }
            ForEach(tip.items) { item in
                Text(item.text)
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(item.active ? .black : .white.opacity(0.82))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(item.active ? HUDStyle.mint : HUDStyle.navy.opacity(0.42), in: SlashPanel())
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
        case .power: HUDStyle.mint
        case .curveLeft, .curveRight: Color(red: 0.35, green: 0.88, blue: 1)
        case .float: Color(red: 0.82, green: 0.95, blue: 1)
        case .powerTip: Color(red: 0.4, green: 0.9, blue: 1)
        case .tip, .roll: Color(red: 0.75, green: 0.92, blue: 1)
        case .downBall: HUDStyle.fire
        case .tool: Color(red: 0.7, green: 0.55, blue: 1)
        }
    }
}

/// The race to five stays visible even between points.
private struct ArcadeScore: View {
    let score: ScoreLine

    var body: some View {
        HStack(spacing: 7) {
            team("YOU", score.home, HUDStyle.pink)
            Rectangle().fill(.white.opacity(0.35)).frame(width: 1, height: 19)
            team("CPU", score.away, HUDStyle.mint)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HUDStyle.navy.opacity(0.96), in: SlashPanel())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You \(score.home), opponent \(score.away). First to \(score.pointsToWin).")
        .accessibilityIdentifier("score")
    }

    private func team(_ name: String, _ points: Int, _ color: Color) -> some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 11, weight: .black).width(.condensed).italic())
                    .foregroundStyle(color)
                HStack(spacing: 2) {
                    ForEach(0..<score.pointsToWin, id: \.self) { i in
                        Rectangle().fill(i < points ? color : .white.opacity(0.3)).frame(width: 6, height: 4)
                    }
                }
            }
            Text("\(points)").font(.system(size: 22, weight: .black).width(.condensed).italic()).monospacedDigit()
        }
        .foregroundStyle(.white)
    }
}

/// Your run of clean touches: how far it is from setting your team on fire, and that it has.
struct ComboPill: View {
    let count: Int
    let fireAt: Int?
    let hot: Bool

    var body: some View {
        VStack(spacing: 5) {
            Label(hot ? "×\(count)  ON FIRE" : "×\(count)  COMBO", systemImage: hot ? "flame.fill" : "bolt.fill")
                .font(.system(size: 15, weight: .black).width(.condensed).italic())
                .foregroundStyle(HUDStyle.navy)
                .padding(.horizontal, 12).frame(height: 24)
                // Lit like the flames: white over pink.
                .background { SlashPanel().fill(hot ? .white : HUDStyle.mint).shadow(color: HUDStyle.pink, radius: 0, y: hot ? 4 : 3) }
            if let fireAt, !hot {
                HStack(spacing: 2) {
                    ForEach(0..<fireAt, id: \.self) { i in
                        Rectangle().fill(i < count ? HUDStyle.fire : .white.opacity(0.35)).frame(width: 8, height: 4)
                    }
                    Image(systemName: "flame.fill").font(.system(size: 9)).foregroundStyle(.white.opacity(0.7))
                }
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(HUDStyle.ink, in: SlashPanel())
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hot ? "On fire, combo \(count)" : fireAt.map { "Combo \(count). On fire at \($0)" } ?? "Combo \(count)")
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
            side(.home, score.home, serving: score.serving == .home)
            Text("–").foregroundStyle(.white.opacity(0.6))
            side(.away, score.away, serving: score.serving == .away)
            cards(.away)
        }
        .font(HUDStyle.font(13))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HUDStyle.ink, in: SlashPanel())
        .accessibilityIdentifier("score")
    }

    /// A small yellow card for each player warned this set, with their number.
    @ViewBuilder private func cards(_ side: TeamSide) -> some View {
        ForEach(Array(score.cards(side).enumerated()), id: \.offset) { _, number in
            Text("\(number)")
                .font(.system(size: 8, weight: .black)).monospacedDigit()
                .foregroundStyle(HUDStyle.navy)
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

    private func side(_ team: TeamSide, _ points: Int, serving: Bool) -> some View {
        let name = name(team)
        return HStack(spacing: 4) {
            Circle().fill(.white).frame(width: 6, height: 6).opacity(serving ? 1 : 0)
            if ball && !autoplay && name == "YOU" {
                Image(systemName: "volleyball.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                    .accessibilityLabel("Following the ball")
            }
            Text(name).font(HUDStyle.font(10)).foregroundStyle(team == .home ? HUDStyle.pink : HUDStyle.mint).fixedSize()
            Text("\(points)").font(HUDStyle.font(18)).monospacedDigit().fixedSize()
        }
    }
}

private struct BannerText: View {
    let banner: HUDModel.Banner

    var body: some View {
        Text(banner.text)
            .font(.system(size: 64, weight: .black).width(.condensed).italic())
            .foregroundStyle(banner.hot ? HUDStyle.mint : .white)
            .shadow(color: HUDStyle.navy, radius: 0, x: 3, y: 4)
            .shadow(color: HUDStyle.pink, radius: 0, x: 2, y: 3)
            .rotationEffect(.degrees(-6))
    }
}

/// The referee's call, in the HUD's ink: why the point was one.
private struct CallText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(HUDStyle.font(17))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(HUDStyle.ink, in: Capsule())
            .fixedSize()
            .accessibilityIdentifier("pointCall")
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
            ForEach(Array(Self.ink.enumerated()), id: \.offset) { _, o in letters.foregroundStyle(HUDStyle.navy).offset(o) }
            letters.foregroundStyle(accent).offset(x: 7, y: 9)
            letters.foregroundStyle(HUDStyle.navy).offset(x: 3, y: 4)
            letters.foregroundStyle(accent == HUDStyle.mint ? .white : HUDStyle.mint)
        }
        .frame(width: width)
        .rotationEffect(.degrees(word.tilt))
        .accessibilityElement()
        .accessibilityLabel(word.text)
        .accessibilityIdentifier("bigWord")
    }

    private var letters: some View {
        Text(word.text)
            .font(.system(size: HUDModel.wordSize, weight: .black).width(.condensed).italic())
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    private var accent: Color {
        switch word.pool {
        case .power, .stuff, .ace, .tool: HUDStyle.pink
        case .soft, .butter, .dig, .touch: HUDStyle.mint
        }
    }
}

/// The signals drawn over the court each frame, in one Canvas so 12 tags at 120 Hz stay cheap.
private struct HUDCanvas: View {
    let model: HUDModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let k = model.layout.scale, topBand = model.layout.topBand
        return Canvas { ctx, canvasSize in
            if !reduceMotion, model.spikeRush > 0 {
                // Short tapered streaks at the edges keep the ball and timing target clear.
                let strength = CGFloat(model.spikeRush)
                for i in 0..<24 {
                    let left = i.isMultiple(of: 2)
                    let x = left ? 0 : canvasSize.width
                    let y = canvasSize.height * (CGFloat(i) + 0.5) / 24
                    let span = CGFloat(4 + i * 7 % 13) * 0.01 * strength
                    let tip = CGPoint(x: x + (left ? 1 : -1) * canvasSize.width * span,
                                      y: y + (canvasSize.height * 0.5 - y) * span * 2)
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: y - 3))
                    line.addLine(to: tip)
                    line.addLine(to: CGPoint(x: x, y: y + 3))
                    line.closeSubpath()
                    let color: Color = i.isMultiple(of: 3) ? HUDStyle.pink : i.isMultiple(of: 2) ? HUDStyle.mint : .white
                    ctx.fill(line, with: .color(color.opacity(0.7 * strength)))
                }
            }
            if let arc = model.shotArc, arc.points.count >= 2 {
                // On-court visual preview of the ball's curve / float / arc so players never look at
                // their thumbs. Keep clear of the timing ring's center so it never competes with it.
                let ringOrigin = model.ring?.center ?? model.serveReady?.at
                let trimmed: [CGPoint] = if let origin = ringOrigin {
                    arc.points.filter { hypot($0.x - origin.x, $0.y - origin.y) >= 22 * k }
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
                let inner = 26 * k
                let outerSize = inner + (14 + 12 * CGFloat(sr.pulse)) * k
                let core = CGRect(x: sr.at.x - inner / 2, y: sr.at.y - inner / 2, width: inner, height: inner)
                let halo = CGRect(x: sr.at.x - outerSize / 2, y: sr.at.y - outerSize / 2, width: outerSize, height: outerSize)
                // The same cue crosses bright sky and dark stands during the camera pullback.
                ctx.fill(Path(ellipseIn: core), with: .color(HUDStyle.navy.opacity(0.34)))
                ctx.stroke(Path(ellipseIn: core), with: .color(HUDStyle.ink), lineWidth: 5)
                ctx.stroke(Path(ellipseIn: core), with: .color(HUDStyle.mint), lineWidth: 2.5)
                var orbit = ctx
                orbit.opacity = 1 - 0.35 * sr.pulse
                orbit.stroke(Path(ellipseIn: halo), with: .color(HUDStyle.navy.opacity(0.65)),
                             style: StrokeStyle(lineWidth: 4, dash: [6, 5]))
                orbit.stroke(Path(ellipseIn: halo), with: .color(HUDStyle.mint),
                             style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                if !model.arcade {
                    let labelY = max(sr.at.y - 30 * k, topBand + 36 * k)
                    pill(ctx, sr.label, at: CGPoint(x: sr.at.x, y: labelY), size: 11, fg: .black, bg: HUDStyle.mint.opacity(0.92),
                         padX: 8, padY: 3)
                }
            }
            if let ring = model.ring, ring.opacity > 0 {
                // High-contrast target ring + decelerating approach ring: closes briskly from wide
                // out, eases gently into the target circle, and pops bright green in the sweet spot.
                let inner = 26 * k
                let size = HUDModel.RingState.easedDiameter(progress: ring.progress, inner: inner, span: 88 * k)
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
                    if model.arcade {
                        let cue = CGPoint(x: min(max(ring.center.x, 32 * k), canvasSize.width - 32 * k),
                                          y: max(ring.center.y - 37 * k, topBand + 16 * k))
                        pill(ctx, "TAP!", at: cue, size: 14, fg: .black, bg: HUDStyle.perfect, padX: 8, padY: 3)
                    }
                    faded.stroke(Path(ellipseIn: outer), with: .color(HUDStyle.perfect.opacity(0.36)), lineWidth: 9)
                }
                faded.stroke(Path(ellipseIn: outer), with: .color(.black.opacity(0.48)), lineWidth: ring.perfect ? 6 : 5)
                faded.stroke(Path(ellipseIn: outer), with: .color(ring.perfect ? HUDStyle.perfect.opacity(HUDStyle.ringPerfect)
                                                                              : .white.opacity(HUDStyle.ringStroke)),
                             lineWidth: ring.perfect ? 3.5 : 3)
            }
            for flash in model.flashes {
                let text = ctx.resolve(Text(flash.text).font(.system(size: (flash.hot ? 32 : flash.dime ? 26 : 18) * k, weight: .black).width(.condensed).italic())
                    .foregroundStyle(flash.hot ? .white : flash.dime ? HUDStyle.mint : flash.perfect ? HUDStyle.perfect : .white))
                var shadow = ctx
                shadow.opacity = flash.opacity
                shadow.addFilter(.shadow(color: .black, radius: 2))
                if flash.hot {
                    let under = ctx.resolve(Text(flash.text).font(.system(size: 32 * k, weight: .black).width(.condensed).italic())
                        .foregroundStyle(HUDStyle.fire))
                    shadow.draw(under, at: CGPoint(x: flash.at.x + 2 * k, y: flash.at.y + 3 * k))
                }
                shadow.draw(text, at: flash.at)
            }
        }
    }

    private func pill(_ ctx: GraphicsContext, _ s: String, at p: CGPoint, size: CGFloat, fg: Color, bg: Color,
                      padX: CGFloat = 6, padY: CGFloat = 2.5) {
        let k = model.layout.scale, padX = padX * k, padY = padY * k
        let text = ctx.resolve(Text(s).font(.system(size: size * k, weight: .heavy)).foregroundStyle(fg))
        let m = text.measure(in: CGSize(width: 300 * k, height: 100 * k))
        let r = CGRect(x: p.x - m.width / 2 - padX, y: p.y - m.height / 2 - padY, width: m.width + 2 * padX,
                       height: m.height + 2 * padY)
        ctx.fill(SlashPanel().path(in: r), with: .color(bg))
        ctx.draw(text, at: p)
    }
}
