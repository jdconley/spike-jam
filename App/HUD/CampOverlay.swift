import Observation
import SpikeCore
import SwiftUI

/// Live observable state for an active Skills Camp drill HUD.
@MainActor
@Observable
final class CampHUD {
    var status: DrillStatus
    /// Newly unlocked tier (`.club` or `.pro`) when mastering this drill for the first time.
    var unlockedTier: DrillTier?

    init(status: DrillStatus) {
        self.status = status
    }
}

/// Thumb-safe in-drill coaching overlay:
/// - Top-right replaces `ScoreChip` with star progress + streak flame.
/// - Upper-center strip sits cleanly directly under the top band (well above `thumbZones`)
///   showing the drill title, coach cue / animated feedback, and checkable sub-goal pills.
/// - Never renders text or controls in the lower thumb zones.
struct CampOverlay: View {
    let camp: CampHUD
    let layout: HUDLayout

    private var status: DrillStatus { camp.status }
    private var spec: DrillSpec { status.spec }

    var body: some View {
        let k = layout.scale, chip = max(layout.scoreRect.width, 186 * k)
        return ZStack(alignment: .topLeading) {
            progressChip
                .placed(in: CGRect(x: layout.size.width - layout.trailing - chip, y: layout.scoreRect.minY,
                                   width: chip, height: layout.scoreRect.height), scale: k)

            coachStrip
                .frame(maxWidth: max((layout.size.width - layout.leading - layout.trailing) / k - 16, 200))
                .scaleEffect(k)
                .position(x: layout.size.width / 2, y: coachStripCenterY)
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .allowsHitTesting(false)
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: status.feedback?.id)
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: status.repsCompleted)
    }

    /// Safely tucked directly under the top band, well above `layout.thumbZoneTop`.
    private var coachStripCenterY: CGFloat {
        let hasSubs = !spec.subGoals.isEmpty
        return layout.topBand + (hasSubs ? 31 : 20) * layout.scale
    }

    private var progressChip: some View {
        HStack(spacing: 6) {
            if status.hasMastered {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 13, weight: .black))
                    .foregroundStyle(HUDStyle.mint)
                Text("MASTERED")
                    .font(.system(size: 11, weight: .black))
                    .foregroundStyle(HUDStyle.mint)
                Text("· \(status.repsCompleted)")
                    .font(.system(size: 12, weight: .black)).monospacedDigit()
                    .foregroundStyle(.white)
            } else {
                HStack(spacing: 3) {
                    ForEach(0..<spec.goalCount, id: \.self) { i in
                        let filled = i < status.repsCompleted
                        Image(systemName: filled ? "star.fill" : "star")
                            .font(.system(size: 11, weight: .black))
                            .foregroundStyle(filled ? HUDStyle.mint : .white.opacity(0.35))
                    }
                }
                Text("\(min(status.repsCompleted, spec.goalCount))/\(spec.goalCount)")
                    .font(.system(size: 12, weight: .black)).monospacedDigit()
                    .foregroundStyle(.white)
            }
            if status.streak >= 2 {
                HStack(spacing: 2) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 10, weight: .black))
                    Text("\(status.streak)")
                        .font(.system(size: 11, weight: .black)).monospacedDigit()
                }
                .foregroundStyle(HUDStyle.fire)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(HUDStyle.fire.opacity(0.22), in: SlashPanel())
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HUDStyle.ink, in: SlashPanel())
        .overlay(SlashPanel().strokeBorder(status.hasMastered ? HUDStyle.mint.opacity(0.55) : .white.opacity(0.16), lineWidth: 1))
        .accessibilityIdentifier("campProgress")
    }

    private var coachStrip: some View {
        VStack(spacing: 4) {
            if let fb = status.feedback {
                HStack(spacing: 7) {
                    Image(systemName: feedbackIcon(fb.tone))
                        .font(.system(size: 12, weight: .black))
                        .foregroundStyle(feedbackColor(fb.tone))
                    Text(fb.headline)
                        .font(.system(size: 12, weight: .black).width(.condensed).italic())
                        .foregroundStyle(feedbackColor(fb.tone))
                    Text("·")
                        .foregroundStyle(.white.opacity(0.45))
                    Text(fb.detail)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(HUDStyle.navy.opacity(0.68), in: SlashPanel())
                .overlay(SlashPanel().strokeBorder(feedbackColor(fb.tone).opacity(0.65), lineWidth: 1.2))
                .id(fb.id)
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            } else {
                HStack(spacing: 7) {
                    Text(spec.id.tier.title)
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(HUDStyle.navy)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(HUDStyle.mint, in: SlashPanel())
                    Text(spec.name.uppercased())
                        .font(.system(size: 11, weight: .black).width(.condensed).italic())
                        .foregroundStyle(.white)
                    Text("·")
                        .foregroundStyle(.white.opacity(0.45))
                    Text(spec.coachCue)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(HUDStyle.navy.opacity(0.58), in: SlashPanel())
                .overlay(SlashPanel().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            }

            if !spec.subGoals.isEmpty {
                HStack(spacing: 6) {
                    ForEach(spec.subGoals) { sub in
                        let done = status.checkedSubs.contains(sub.id)
                        HStack(spacing: 4) {
                            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 10, weight: .black))
                                .foregroundStyle(done ? HUDStyle.perfect : .white.opacity(0.5))
                            Text(sub.label)
                                .font(.system(size: 10, weight: .black))
                                .foregroundStyle(done ? .white : .white.opacity(0.8))
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(done ? HUDStyle.cobalt.opacity(0.82) : HUDStyle.navy.opacity(0.5),
                                    in: SlashPanel())
                        .overlay(SlashPanel().strokeBorder(done ? HUDStyle.perfect.opacity(0.7) : .white.opacity(0.16), lineWidth: 1))
                    }
                }
            } else if spec.minPerfects > 0 && !status.hasMastered {
                Text("PERFECTS: \(status.perfects)/\(spec.minPerfects) · \(spec.goalLine.uppercased())")
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(0.8)
                    .foregroundStyle(HUDStyle.perfect.opacity(0.9))
                    .padding(.horizontal, 9).padding(.vertical, 2)
                    .background(HUDStyle.navy.opacity(0.45), in: SlashPanel())
            }
        }
    }

    private func feedbackIcon(_ tone: CoachFeedback.Tone) -> String {
        switch tone {
        case .perfect: "sparkles"
        case .cheer: "checkmark.circle.fill"
        case .tip: "lightbulb.fill"
        }
    }

    private func feedbackColor(_ tone: CoachFeedback.Tone) -> Color {
        switch tone {
        case .perfect: HUDStyle.perfect
        case .cheer: HUDStyle.mint
        case .tip: HUDStyle.mint
        }
    }
}

/// Celebratory modal shown when the player masters a Skills Camp drill.
struct CampMasteryCard: View {
    let status: DrillStatus
    let unlockedTier: DrillTier?
    let nextDrill: () -> Void
    let practiceMore: () -> Void
    let campMenu: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 28, weight: .black))
                    .foregroundStyle(HUDStyle.mint)
                Text("SKILL MASTERED!")
                    .font(.system(size: 32, weight: .black).width(.condensed).italic())
                    .foregroundStyle(.white)
            }

            Text("\(status.spec.id.station.title) · \(status.spec.name.uppercased()) (\(status.spec.id.tier.title))")
                .font(.system(size: 12, weight: .heavy))
                .tracking(1.1)
                .foregroundStyle(.white.opacity(0.78))

            if let unlockedTier {
                HStack(spacing: 6) {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 12, weight: .black))
                    Text("\(unlockedTier.title) TIER UNLOCKED!")
                        .font(.system(size: 12, weight: .black))
                        .tracking(1.2)
                }
                .foregroundStyle(HUDStyle.navy)
                .padding(.horizontal, 14).padding(.vertical, 5)
                .background(HUDStyle.perfect, in: SlashPanel())
            }

            HStack(spacing: 18) {
                statPill("REPS", "\(status.repsCompleted)")
                statPill("PERFECTS", "\(status.perfects)")
                statPill("BEST STREAK", "\(status.bestStreak)")
            }
            .padding(.vertical, 4)

            HStack(spacing: 10) {
                Button(action: nextDrill) {
                    HStack(spacing: 6) {
                        Text("NEXT DRILL")
                        Image(systemName: "arrow.right")
                    }
                    .font(.system(size: 15, weight: .black).width(.condensed).italic())
                    .foregroundStyle(HUDStyle.navy)
                    .padding(.horizontal, 20).frame(minHeight: 44)
                    .background(HUDStyle.mint, in: SlashPanel())
                }
                .accessibilityIdentifier("campNextAfterMastery")

                Button(action: practiceMore) {
                    Text("PRACTICE MORE")
                        .font(.system(size: 14, weight: .black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(.white.opacity(0.18), in: SlashPanel())
                }
                .accessibilityIdentifier("campPracticeMore")

                Button(action: campMenu) {
                    Text("CAMP MENU")
                        .font(.system(size: 14, weight: .black))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(.white.opacity(0.1), in: SlashPanel())
                }
                .accessibilityIdentifier("campMenuAfterMastery")
            }
            .buttonStyle(Press())
        }
        .padding(.horizontal, 26).padding(.vertical, 22)
        .background(HUDStyle.navy.opacity(0.82), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
            .strokeBorder(HUDStyle.mint.opacity(0.55), lineWidth: 1.5))
    }

    private func statPill(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .black)).monospacedDigit()
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 9, weight: .heavy))
                .tracking(1)
                .foregroundStyle(.white.opacity(0.6))
        }
        .frame(minWidth: 74)
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
