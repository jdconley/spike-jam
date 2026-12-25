import SpikeCore
import SwiftUI

/// The chapter's goals during its match: the list between rallies, a stamp the moment one's done, and
/// a word from the bench. Out of the thumbs' corners, and gone while the ball's in the air.
struct ObjectiveOverlay: View {
    let tracker: MissionTracker
    let layout: HUDLayout
    /// Something bigger has the screen: a big play's word, or the huddle's players. A stamp still shows, and
    /// the bench waits.
    var quiet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let k = layout.scale, width = layout.size.width / k
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(tracker.mission.goals) { goal in
                    let stamped = tracker.stamped?.goal == goal
                    if (tracker.isResting && !quiet) || stamped { row(goal, stamped: stamped) }
                }
            }
            .padding(.leading, layout.leading / k)
            .padding(.top, (layout.topBand + layout.tipBand) / k + 12)
            if !quiet, let c = tracker.callout {
                HStack(spacing: 10) {
                    Text(c.speaker.name)
                        .font(.system(size: 12, weight: .black).width(.condensed).italic())
                        .foregroundStyle(c.speaker == .coach ? .white : HUDStyle.navy)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(c.speaker == .coach ? HUDStyle.cobalt : c.speaker.color, in: SlashPanel())
                    Text(c.text).font(.system(size: 16, weight: .heavy)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(.leading, 6).padding(.trailing, 18).padding(.vertical, 6)
                .background(HUDStyle.ink, in: SlashPanel())
                .frame(maxWidth: width * 0.66)
                .frame(width: width)
                .padding(.top, layout.topBand / k + 4)
                .id(c.serial)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityElement(children: .combine)
            }
        }
        .placed(in: CGRect(origin: .zero, size: layout.size), scale: k, alignment: .topLeading)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: tracker.isResting && !quiet)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.6), value: tracker.stamped?.serial)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: quiet ? nil : tracker.callout)
        .allowsHitTesting(false)
    }

    private func row(_ goal: Mission.Goal, stamped: Bool) -> some View {
        let done = tracker.isChecked(goal)
        return HStack(spacing: 8) {
            CheckBox(checked: done, size: stamped ? 20 : 15)
            Text(goal.text)
                .font(.system(size: stamped ? 17 : 13, weight: .heavy))
                .foregroundStyle(stamped ? HUDStyle.mint : .white.opacity(done ? 0.65 : 1))
            if let tally = tracker.tally(goal) {
                Text(tally).font(.system(size: 13, weight: .black)).monospacedDigit().foregroundStyle(HUDStyle.mint)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, stamped ? 6 : 4)
        .background(HUDStyle.ink, in: SlashPanel())
        .transition(.move(edge: .leading).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}
