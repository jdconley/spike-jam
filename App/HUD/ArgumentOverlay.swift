import SpikeCore
import SwiftUI

/// The argument's speech bubbles over the court, projected from the speakers' heads like the
/// huddle's tags, and the "tap to skip" hint.
@MainActor
@Observable
final class ArgumentHUD {
    struct Bubble: Equatable, Identifiable {
        var id: Int
        var text: String
        /// The tip of the bubble's tail, over the speaker's head.
        var at: CGPoint
        var scale: CGFloat
        /// A slight wobble, in degrees.
        var tilt: Double
        var grawlix: Bool
        /// An official speaking (a different color).
        var official: Bool
        /// How far the bubble sits to the side of its tail, away from whoever it's arguing with.
        var lean: CGFloat = 0
        /// The referee is showing a yellow card.
        var card = false
    }

    private(set) var bubble: Bubble?
    private(set) var hint = false

    /// Bubbles keep this far inside the screen's edges.
    static let margin = CGSize(width: 120, height: 90)

    /// Takes the frame of the scene (nil: no argument on), the drawn state, and where things land
    /// on screen. `canSkip`: a human here hasn't tapped to skip yet.
    func update(_ f: ArgumentPlayer.Frame?, drawn: GameState, view: ScreenProjector?, canSkip: Bool) {
        guard let f, let beat = f.beat, let index = f.index, let view else {
            if bubble != nil { bubble = nil }
            let h = f != nil && canSkip
            if hint != h { hint = h }
            return
        }
        let age = f.elapsed - beat.start
        // Over the card when it's up, so the card shows.
        let lift: Float = beat.refPose == .yellowCard ? 1.2 : 0.35
        let at = Self.anchor(beat.speaker, f.dispute, drawn: drawn, view: view, lift: lift)
        // The bubble leans away from the other side of the argument, so it never hides them.
        let other = Self.anchor(beat.speaker == .referee ? .player : .referee, f.dispute, drawn: drawn, view: view, lift: 0.35)
        var lean: CGFloat = min(max((at.x - other.x) * 0.9, -130), 130)
        // And never off the screen: the bubble is up to ~300 points wide.
        let body = min(max(at.x + lean, 155), max(view.size.width - 155, 155))
        lean = body - at.x
        // The tail stays under the bubble: a short line makes a narrow bubble.
        let half = min(288, CGFloat(beat.text.count) * 10 + 28) / 2 - 26
        lean = min(max(lean, -half), half)
        let next = Bubble(id: index, text: beat.text, at: at, scale: Self.pop(age), tilt: 2.5 * sin(age * 7),
                          grawlix: beat.isGrawlix,
                          official: Argument.official(for: beat.speaker, hasTeammate: f.dispute.joiner != nil) != nil,
                          lean: lean, card: beat.refPose == .yellowCard)
        if bubble != next { bubble = next }
        // The hint shows after the first bubble, until this phone has tapped.
        let h = canSkip && f.elapsed >= (f.beats.first?.end ?? 0)
        if hint != h { hint = h }
    }

    /// The bubble's size as it pops in: up past full size, then settling.
    static func pop(_ age: Double) -> CGFloat {
        if age < 0.12 { return 0.4 + 0.75 * age / 0.12 }
        if age < 0.22 { return 1.15 - 0.15 * (age - 0.12) / 0.1 }
        return 1
    }

    /// Over the speaker's head, on screen, kept inside the edges.
    static func anchor(_ speaker: Argument.Speaker, _ d: Dispute, drawn: GameState, view: ScreenProjector,
                       lift: Float = 0.35) -> CGPoint {
        let head: SIMD3<Float>
        func athlete(_ id: AthleteID) -> SIMD3<Float> {
            let p = drawn.motion[id]?.pos ?? Vec2(x: 0, z: 0)
            return [p.x, drawn.rosters[id.team.rawValue][id].heightM + lift, p.z]
        }
        func official(_ o: Officiating.Official) -> SIMD3<Float> {
            let p = Officiating.post(o, netHeight: SceneMapping.netHeight(drawn.settings)).position
            return p + [0, Officiating.height(o) + lift, 0]
        }
        switch speaker {
        case .player: head = athlete(d.arguer)
        case .teammate: head = d.joiner.map(athlete) ?? official(.lineA)
        case .referee: head = official(.first)
        case .secondReferee: head = official(.second)
        case .lineJudge: head = official(.lineA)
        }
        let p = view.point(head) ?? CGPoint(x: view.size.width / 2, y: view.size.height / 3)
        return CGPoint(x: min(max(p.x, margin.width), view.size.width - margin.width),
                       y: min(max(p.y, margin.height), view.size.height - 40))
    }
}

/// The bubble and the hint, drawn over the court.
struct ArgumentOverlay: View {
    let model: ArgumentHUD
    let size: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let b = model.bubble {
                SpeechBubble(text: b.text, grawlix: b.grawlix, official: b.official, lean: b.lean, card: b.card)
                    .scaleEffect(b.scale, anchor: .bottom)
                    .rotationEffect(.degrees(b.tilt), anchor: .bottom)
                    .fixedSize()
                    // A point-sized frame the bubble grows up out of: the tail's tip on the anchor.
                    .frame(width: 1, height: 1, alignment: .bottom)
                    .position(x: b.at.x, y: b.at.y)
                    .id(b.id)
                    .accessibilityIdentifier("argumentBubble")
            }
            if model.hint {
                Text("TAP TO SKIP")
                    .font(.system(size: 11, weight: .heavy)).tracking(1.5)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.black.opacity(0.35), in: Capsule())
                    .position(x: size.width / 2, y: size.height - 26)
                    .accessibilityIdentifier("tapToSkip")
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

/// A comic-book speech bubble: white, thick ink outline, a tail pointing down at the speaker.
/// Fake cursing comes out red and jagged.
private struct SpeechBubble: View {
    let text: String
    let grawlix: Bool
    let official: Bool
    var lean: CGFloat = 0
    var card = false

    var body: some View {
        VStack(spacing: -3) {
            HStack(spacing: 8) {
                if card {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(red: 1, green: 0.86, blue: 0.05))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(.black, lineWidth: 2))
                        .frame(width: 18, height: 25)
                        .rotationEffect(.degrees(-10))
                }
                Text(text)
                .font(.system(size: grawlix ? 19 : 17, weight: .black).italic())
                .foregroundStyle(grawlix ? Color(red: 0.85, green: 0.1, blue: 0.1) : .black)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .frame(maxWidth: 260)
                .fixedSize(horizontal: false, vertical: true)
            }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(official ? Color(red: 0.93, green: 0.96, blue: 1) : .white)
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.black, lineWidth: 3))
                        .shadow(color: .black.opacity(0.35), radius: 0, x: 3, y: 3)
                }
            Tail()
                .fill(official ? Color(red: 0.93, green: 0.96, blue: 1) : .white)
                .overlay(Tail().stroke(.black, style: StrokeStyle(lineWidth: 3, lineJoin: .round)))
                .frame(width: 22, height: 16)
                .offset(x: -lean)
        }
        .offset(x: lean)
    }
}

/// The bubble's tail, open at the top where it joins the bubble.
private struct Tail: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX - 2, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}
