import SpikeCore
import SwiftUI

/// Skills Camp hub: teaches one volleyball skill and position at a time across five classic
/// practice stations (Basic -> Club -> Pro) with persisted checkmarks and instant quick-practice.
struct SkillsCampScreen: View {
    let back: () -> Void
    let startDrill: (DrillID, GameType) -> Void

    var progress: CampProgress = .shared
    @AppStorage("start.gameType") private var gameType: GameType = .mens
    @State private var lockHint: String?

    private var recommended: DrillID { progress.nextRecommended() }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 12) {
                header
                stationList
            }
            .padding(.horizontal, max(geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing, 20))
            .padding(.top, max(geo.safeAreaInsets.top, 12))
            .padding(.bottom, max(geo.safeAreaInsets.bottom, 10))
            .overlay(alignment: .bottom) {
                if let lockHint {
                    Text(lockHint)
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.black.opacity(0.82), in: SlashPanel())
                        .overlay(SlashPanel().strokeBorder(.white.opacity(0.2), lineWidth: 1))
                        .padding(.bottom, 12)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
        .background(StartBackground())
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("Back")
            .accessibilityIdentifier("campBack")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("SKILLS CAMP")
                        .font(.system(size: 26, weight: .black).width(.condensed).italic())
                        .foregroundStyle(.white)
                    Text(progress.rankTitle)
                        .font(.system(size: 10, weight: .black))
                        .tracking(1.2)
                        .foregroundStyle(HUDStyle.navy)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(HUDStyle.mint, in: SlashPanel())
                }
                HStack(spacing: 8) {
                    progressBar
                        .frame(width: 120, height: 6)
                    Text("\(progress.masteredCount) / \(progress.totalCount) MASTERED")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }

            Spacer(minLength: 8)

            // Quick Men's / Women's toggle matching StartScreen so drills mirror their preferred net.
            Button {
                gameType = gameType == .mens ? .womens : .mens
            } label: {
                Text(StartChoices.name(gameType))
                    .font(.system(size: 11, weight: .black))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(.white.opacity(0.14), in: SlashPanel())
            }
            .accessibilityIdentifier("campGameType")

            Button {
                startDrill(recommended, gameType)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .black))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(progress.masteredCount == progress.totalCount ? "QUICK WARMUP" : "NEXT DRILL")
                            .font(.system(size: 9, weight: .heavy))
                            .tracking(1)
                            .opacity(0.75)
                        Text(DrillSpec.spec(for: recommended).name.uppercased())
                            .font(.system(size: 13, weight: .black).width(.condensed).italic())
                    }
                }
                .foregroundStyle(HUDStyle.navy)
                .padding(.horizontal, 16).padding(.vertical, 7)
                .background {
                    SlashPanel().fill(HUDStyle.mint)
                        .shadow(color: HUDStyle.pink, radius: 0, x: 2, y: 3)
                }
            }
            .accessibilityIdentifier("campNextDrill")
        }
    }

    private var progressBar: some View {
        GeometryReader { bar in
            let fraction = CGFloat(progress.masteredCount) / CGFloat(max(progress.totalCount, 1))
            ZStack(alignment: .leading) {
                SlashPanel().fill(.white.opacity(0.16))
                SlashPanel()
                    .fill(LinearGradient(colors: [HUDStyle.pink,
                                                  HUDStyle.mint],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(bar.size.width * fraction, fraction > 0 ? 8 : 0))
            }
        }
    }

    private var stationList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                ForEach(DrillStation.allCases) { station in
                    stationCard(station)
                }
            }
            .padding(.bottom, 6)
        }
    }

    private func stationCard(_ station: DrillStation) -> some View {
        let mastered = progress.masteredCount(for: station)
        let bestStreak = progress.bestStreak(for: station)

        return HStack(spacing: 14) {
            // Left: station emblem & description
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(stationColor(station).opacity(0.2))
                        .frame(width: 44, height: 44)
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(stationColor(station).opacity(0.55), lineWidth: 1.5))
                    Image(systemName: stationIcon(station))
                        .font(.system(size: 19, weight: .black))
                        .foregroundStyle(stationColor(station))
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(station.title)
                            .font(.system(size: 15, weight: .black).width(.condensed).italic())
                            .foregroundStyle(.white)
                        if mastered == 3 {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(HUDStyle.mint)
                        }
                        if bestStreak >= 3 {
                            HStack(spacing: 2) {
                                Image(systemName: "flame.fill")
                                    .font(.system(size: 10))
                                Text("\(bestStreak)")
                                    .font(.system(size: 10, weight: .black))
                            }
                            .foregroundStyle(HUDStyle.pink)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(HUDStyle.pink.opacity(0.18), in: SlashPanel())
                        }
                    }
                    Text(station.positionRole)
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(1.1)
                        .foregroundStyle(stationColor(station).opacity(0.95))
                    Text(station.summary)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Right: 3 progressive tiers (Basic -> Club -> Pro)
            HStack(spacing: 8) {
                ForEach(DrillTier.allCases) { tier in
                    tierButton(DrillID(station, tier))
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
            .strokeBorder(mastered == 3 ? HUDStyle.mint.opacity(0.45) : .white.opacity(0.12),
                          lineWidth: 1.2))
    }

    private func tierButton(_ id: DrillID) -> some View {
        let mastered = progress.isMastered(id)
        let unlocked = progress.isUnlocked(id)
        let isNext = id == recommended && !mastered
        let spec = DrillSpec.spec(for: id)

        return Button {
            if unlocked {
                startDrill(id, gameType)
            } else if let prev = id.tier.previous {
                showHint("Master \(prev.title) \(id.station.title.lowercased()) first to unlock \(id.tier.title)!")
            }
        } label: {
            VStack(spacing: 2) {
                HStack(spacing: 4) {
                    if mastered {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .black))
                            .foregroundStyle(HUDStyle.mint)
                    } else if !unlocked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    Text(id.tier.title)
                        .font(.system(size: 12, weight: .black))
                        .foregroundStyle(isNext ? .black : (unlocked ? .white : .white.opacity(0.66)))
                }
                Text(spec.name)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isNext ? .black.opacity(0.75) : (unlocked ? .white.opacity(0.68) : .white.opacity(0.58)))
                    .lineLimit(1)
            }
            .frame(width: 96, height: 42)
            .background {
                if isNext {
                    SlashPanel()
                        .fill(HUDStyle.mint)
                        .shadow(color: HUDStyle.pink, radius: 0, y: 3)
                } else if mastered {
                    SlashPanel()
                        .fill(HUDStyle.cobalt.opacity(0.72))
                        .overlay(SlashPanel()
                            .strokeBorder(HUDStyle.mint.opacity(0.6), lineWidth: 1.2))
                } else if unlocked {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(.white.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(.white.opacity(0.24), lineWidth: 1))
                } else {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(.white.opacity(0.05))
                }
            }
        }
        .accessibilityIdentifier("drill_\(id.id)")
    }

    private func showHint(_ message: String) {
        withAnimation(.snappy(duration: 0.2)) { lockHint = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            if lockHint == message {
                withAnimation(.easeOut(duration: 0.2)) { lockHint = nil }
            }
        }
    }

    private func stationIcon(_ station: DrillStation) -> String {
        switch station {
        case .passing: "hands.and.sparkles.fill"
        case .serving: "scope"
        case .setting: "arrow.triangle.branch"
        case .hitting: "bolt.fill"
        case .blocking: "shield.lefthalf.filled"
        }
    }

    private func stationColor(_ station: DrillStation) -> Color {
        switch station {
        case .passing: HUDStyle.mint
        case .serving: Color(red: 0.36, green: 0.78, blue: 1.0)
        case .setting: Color(red: 0.78, green: 0.55, blue: 1.0)
        case .hitting: HUDStyle.pink
        case .blocking: Color.white
        }
    }
}
