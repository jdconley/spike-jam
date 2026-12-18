import SpikeCore
import SwiftUI

/// Settings, from the gear on the start screen: each group of sounds on or off, the master volume,
/// haptics, which thumb is which, and which big plays slow the match. Stored on this phone only (`FeelSettings`), and read live by `Sounds`,
/// `Haptics` and `ThumbSticks`.
struct SettingsSheet: View {
    var progress: SeasonProgress = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRestart = false
    @AppStorage(FeelSettings.volumeKey) private var volume = 1.0
    @AppStorage(FeelSettings.hapticsKey) private var haptics = true
    @AppStorage(FeelSettings.swapThumbsKey) private var swapThumbs = false
    @AppStorage(FeelSettings.bigPlaysKey) private var bigPlays: BigPlayMode = .all

    var body: some View {
        ZStack {
            StartBackground()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("SETTINGS")
                            .font(.system(size: 30, weight: .black).width(.condensed).italic())
                            .foregroundStyle(.white)
                            .shadow(color: HUDStyle.pink, radius: 0, x: 2, y: 3)
                        Spacer()
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 16, weight: .black))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(.white.opacity(0.16), in: Circle())
                        }
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("closeSettings")
                    }
                    HStack(alignment: .top, spacing: 28) {
                        section("SOUNDS") {
                            ForEach(SoundGroup.allCases, id: \.self) { group in
                                SoundToggle(group: group)
                            }
                        }
                        VStack(alignment: .leading, spacing: 18) {
                            section("VOLUME") {
                                HStack(spacing: 10) {
                                    Image(systemName: "speaker.fill")
                                    Slider(value: $volume, in: 0...1)
                                        .tint(HUDStyle.mint)
                                        .accessibilityIdentifier("volume")
                                    Image(systemName: "speaker.wave.3.fill")
                                }
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white.opacity(0.7))
                            }
                            section("FEEL") {
                                row("Haptics", isOn: $haptics, id: "feel.haptics")
                            }
                            section("BIG-PLAY SLOW-MO") {
                                HStack(spacing: 6) {
                                    ForEach(BigPlayMode.allCases, id: \.self) { mode in
                                        choice(StartChoices.name(mode), picked: bigPlays == mode) { bigPlays = mode }
                                            .accessibilityIdentifier("match.bigPlays.\(mode.rawValue)")
                                    }
                                }
                                Text(Self.meaning(bigPlays))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                            section("CONTROLS") {
                                row("Swap thumbs", isOn: $swapThumbs, id: FeelSettings.swapThumbsKey)
                                Text(swapThumbs ? "Right aims, left picks shot and times it." : "Left aims, right picks shot and times it.")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.6))
                                Button {
                                    FeelSettings.resetHints()
                                } label: {
                                    Text("Show control tips again")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(HUDStyle.mint)
                                        .padding(.top, 4)
                                }
                                .accessibilityIdentifier("controls.resetTips")
                            }
                            section("STORY") {
                                if !progress.classicUnlocked {
                                    link("Unlock Classic now", id: "story.unlockClassic") { progress.unlockClassic() }
                                }
                                link("Start the story over", id: "story.restart") { confirmRestart = true }
                            }
                        }
                    }
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 22)
            }
        }
        .preferredColorScheme(.dark)
        .confirmationDialog("Start the story over?", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Start over", role: .destructive) {
                progress.restart()
                dismiss()
            }
        } message: {
            Text("Your banners and goals come down, and you're back in the old gym. Classic stays unlocked.")
        }
    }

    private func link(_ title: String, id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(HUDStyle.mint)
                .frame(minHeight: 32)
        }
        .accessibilityIdentifier(id)
    }

    static func meaning(_ b: BigPlayMode) -> String {
        switch b {
        case .all: "Kills, aces and stuffs, and great digs, sets and block touches."
        case .pointsOnly: "Only plays that win the point."
        case .off: "The match never stops for one."
        }
    }

    private func choice(_ title: String, picked: Bool, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            Text(title)
                .font(.system(size: 13, weight: .black))
                .lineLimit(1).fixedSize()
                .foregroundStyle(picked ? HUDStyle.navy : .white)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(picked ? HUDStyle.mint : .white.opacity(0.12), in: SlashPanel())
        }
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .heavy)).tracking(1.5)
                .foregroundStyle(.white.opacity(0.6))
            VStack(alignment: .leading, spacing: 4) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    fileprivate func row(_ title: String, isOn: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
        }
        .tint(HUDStyle.mint)
        .accessibilityIdentifier(id)
    }
}

/// One sound group's switch, stored under its own key.
private struct SoundToggle: View {
    let group: SoundGroup
    @AppStorage private var isOn: Bool

    init(group: SoundGroup) {
        self.group = group
        _isOn = AppStorage(wrappedValue: true, group.key)
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(group.title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
        }
        .tint(HUDStyle.mint)
        .accessibilityIdentifier(group.key)
    }
}
