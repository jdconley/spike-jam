import SpikeCore
import SwiftUI

/// What the start screen lets you pick, and the `MatchSettings` it makes.
struct StartChoices: Equatable, Sendable {
    var gameType: GameType = .mens
    var tempo: Tempo = .faster
    var difficulty: Difficulty = .medium
    /// The "Team" section (spec §4.1): tucked away, with the 5-1 and rotation 1 as defaults.
    var system: OffenseSystem = .fiveOne
    var startingRotation = 1
    /// "Big-play slow-mo", from the settings sheet.
    var bigPlays: BigPlayMode = .all

    /// A solo match: you (and your AI teammates) on the home side against the AI. The "Team"
    /// picks are your team's; the AI's team plays the default 5-1 from rotation 1.
    func matchSettings(seed: UInt64) -> MatchSettings {
        var s = MatchSettings()
        s.gameType = gameType
        s.tempo = tempo
        s.difficulty = difficulty
        s.seed = seed
        s.humanSides = [.home]
        s.bigPlays = bigPlays
        s.teams[TeamSide.home.rawValue] = TeamSettings(system: system, startingRotation: min(max(startingRotation, 1), 6))
        return s
    }

    func arcadeSettings(seed: UInt64) -> MatchSettings {
        var settings = matchSettings(seed: seed)
        settings.pointsToWin = 5
        settings.winBy = 1
        settings.difficulty = .easy
        settings.tempo = .fast
        settings.comboFire = Tuning.comboFire
        return settings
    }

    static func name(_ g: GameType) -> String {
        switch g {
        case .mens: "MEN'S"
        case .womens: "WOMEN'S"
        }
    }

    static func name(_ t: Tempo) -> String {
        switch t {
        case .fast: "FAST"
        case .faster: "FASTER"
        case .stupidFast: "STUPID FAST"
        }
    }

    static func name(_ d: Difficulty) -> String {
        switch d {
        case .easy: "EASY"
        case .medium: "MEDIUM"
        case .hard: "HARD"
        }
    }

    static func name(_ b: BigPlayMode) -> String {
        switch b {
        case .all: "ALL"
        case .pointsOnly: "POINTS ONLY"
        case .off: "OFF"
        }
    }

    /// The choice as the room's header says it.
    static func slowMo(_ b: BigPlayMode) -> String {
        switch b {
        case .all: "BIG-PLAY SLOW-MO"
        case .pointsOnly: "SLOW-MO ON POINTS"
        case .off: "NO SLOW-MO"
        }
    }

    static func name(_ s: OffenseSystem) -> String {
        switch s {
        case .fiveOne: "5-1"
        case .sixTwo: "6-2"
        }
    }
}

/// Free play, outside the story: Play solo, with the game type, speed and level, and a "Team" section for the
/// 5-1 or 6-2 and the starting rotation. The picks are remembered between launches.
struct StartScreen: View {
    /// Starts a solo match with these settings.
    let play: (MatchMode) -> Void
    /// Opens an all-bot match to watch.
    let watch: () -> Void
    /// Opens "Play together (same Wi-Fi)".
    var together: () -> Void = {}
    /// Opens Skills Camp tutorial & practice hub.
    var camp: () -> Void = {}
    /// Opens with the settings sheet up (`-settings`, for screenshots).
    var startInSettings = false
    var campProgress: CampProgress = .shared
    /// Classic and Skills Camp are open: beat chapter 3 of the story.
    var classicUnlocked = true
    /// Back to the clubhouse.
    var back: (() -> Void)?

    @AppStorage("start.gameType") private var gameType: GameType = .mens
    @AppStorage("start.tempo") private var tempo: Tempo = .faster
    @AppStorage("start.difficulty") private var difficulty: Difficulty = .medium
    @AppStorage("start.system") private var system: OffenseSystem = .fiveOne
    @AppStorage("start.rotation") private var rotation = 1
    @AppStorage(FeelSettings.bigPlaysKey) private var bigPlays: BigPlayMode = .all
    @AppStorage("start.arcade") private var arcade = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showTeam = false
    @State private var showSettings = false
    @State private var starting: MatchMode?

    var choices: StartChoices {
        StartChoices(gameType: gameType, tempo: tempo, difficulty: difficulty, system: system, startingRotation: rotation,
                     bigPlays: bigPlays)
    }

    private let mint = HUDStyle.mint
    private let pink = HUDStyle.pink
    private let paper = Color.white
    private let ink = HUDStyle.navy

    var body: some View {
        GeometryReader { geo in
            let stacked = geo.size.width < 580
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            let compact = geo.size.height < 370
            layout {
                cover
                    .frame(width: stacked ? nil : geo.size.width * 0.49,
                           height: stacked ? geo.size.height * 0.36 : nil)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: compact ? 6 : 12) {
                        HStack(spacing: 12) {
                            if let back {
                                Button(action: back) {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 18, weight: .black))
                                        .frame(width: 40, height: 40).contentShape(Rectangle())
                                }
                                .accessibilityLabel("Back to the clubhouse")
                                .accessibilityIdentifier("backToStory")
                                .padding(.trailing, -8)
                            }
                            ForEach([true, false], id: \.self) { quick in
                                Button { arcade = quick } label: {
                                    HStack(spacing: 4) {
                                        Text(quick ? "ARCADE" : "CLASSIC").lineLimit(1).fixedSize()
                                        if !quick, !classicUnlocked { Image(systemName: "lock.fill").font(.system(size: 12, weight: .black)) }
                                    }
                                        .font(.system(size: 25, weight: .black).width(.condensed).italic())
                                        .foregroundStyle(arcade == quick ? mint : paper.opacity(0.65))
                                        .padding(.vertical, 6)
                                        .overlay(alignment: .bottom) {
                                            Rectangle().fill(arcade == quick ? mint : .clear).frame(height: 3)
                                        }
                                }
                                .accessibilityAddTraits(arcade == quick ? .isSelected : [])
                            }
                            Spacer()
                            Button { showSettings = true } label: {
                                Image(systemName: "slider.horizontal.3").frame(width: 40, height: 40)
                            }
                            .accessibilityLabel("Settings")
                            .accessibilityIdentifier("settings")
                        }
                        HStack(spacing: 6) {
                            ForEach(GameType.allCases, id: \.self) { game in
                                Button {
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { gameType = game }
                                } label: {
                                    Text(StartChoices.name(game))
                                        .font(.system(size: 16, weight: .black).width(.condensed).italic())
                                        .frame(maxWidth: .infinity, minHeight: 37)
                                        .foregroundStyle(gameType == game ? ink : paper)
                                        .background(gameType == game ? paper : paper.opacity(0.10), in: SlashPanel())
                                }
                                .accessibilityAddTraits(gameType == game ? .isSelected : [])
                            }
                        }
                        if arcade {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("FIRST TO 5")
                                    .font(.system(size: 24, weight: .black).width(.condensed).italic())
                                Text("Tap when the ring turns green. \(Tuning.comboFire) clean touches in a row set your team on fire.")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(paper.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, compact ? 2 : 6)
                        } else if classicUnlocked {
                            options
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("TWO THUMBS. FULL RULES.")
                                    .font(.system(size: 24, weight: .black).width(.condensed).italic())
                                Text("Aim with one, pick your shot with the other. Beat Mint Condition in chapter 3 to unlock it.")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(paper.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, compact ? 2 : 6)
                        }
                        Button {
                            let seed = UInt64.random(in: 1...UInt64.max)
                            starting = arcade ? .arcade(choices.arcadeSettings(seed: seed)) : .solo(choices.matchSettings(seed: seed))
                        } label: {
                            HStack {
                                if starting != nil {
                                    ProgressView().tint(ink)
                                    Text("LOADING COURT")
                                    Spacer()
                                } else {
                                    Image(systemName: "bolt.fill")
                                    Text(arcade ? "PLAY ARCADE" : "PLAY SOLO")
                                    Spacer()
                                    Image(systemName: "arrow.right")
                                }
                            }
                            .font(.system(size: 22, weight: .black).width(.condensed).italic())
                            .foregroundStyle(ink)
                            .padding(.horizontal, 18)
                            .frame(height: compact ? 44 : 52)
                            .background {
                                SlashPanel().fill(mint)
                                    .shadow(color: pink, radius: 0, x: -1, y: 4)
                            }
                        }
                        .accessibilityIdentifier(arcade ? "playArcade" : "playSolo")
                        .disabled(!arcade && !classicUnlocked)
                        .opacity(!arcade && !classicUnlocked ? 0.35 : 1)
                        HStack(spacing: 8) {
                            modeButton("SKILLS CAMP", subtitle: classicUnlocked ? campSubtitle : "UNLOCKS WITH CLASSIC",
                                       icon: classicUnlocked ? "figure.volleyball" : "lock.fill", action: camp)
                                .accessibilityIdentifier("skillsCamp")
                                .disabled(!classicUnlocked)
                                .opacity(classicUnlocked ? 1 : 0.55)
                            modeButton("PLAY TOGETHER", subtitle: "SAME WI-FI", icon: "wifi", action: together)
                                .accessibilityIdentifier("playTogether")
                        }
                        .padding(.top, 4)
                        Button(action: watch) {
                            Label("WATCH A BOT MATCH", systemImage: "play.rectangle")
                                .font(.system(size: 11, weight: .heavy)).tracking(0.7)
                                .foregroundStyle(paper.opacity(0.80))
                                .frame(maxWidth: .infinity, minHeight: 28)
                        }
                    }
                    .padding(.horizontal, geo.size.width > 1000 ? 32 : 16)
                    .padding(.vertical, compact ? 8 : 14)
                    .frame(maxWidth: 540, minHeight: stacked ? nil : geo.size.height)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .allowsHitTesting(starting == nil)
        .task(id: starting != nil) {
            guard let starting else { return }
            // Present the launch state before RealityKit starts building the arena on the main thread.
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            play(starting)
        }
        .foregroundStyle(paper)
        .ignoresSafeArea(.container, edges: [.leading, .bottom])
        .background(LinearGradient(colors: [Color(red: 0.06, green: 0.10, blue: 0.31), ink],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .buttonStyle(Press())
        .sheet(isPresented: $showSettings) { SettingsSheet() }
        .onAppear { if startInSettings { showSettings = true } }
    }

    private var cover: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                Image(gameType == .mens ? "ArcadeMen" : "ArcadeWomen")
                    .resizable()
                    .frame(width: geo.size.width, height: geo.size.width)
                    .overlay(alignment: .bottom) {
                        if geo.size.height > geo.size.width {
                            LinearGradient(colors: [.clear, ink], startPoint: .top, endPoint: .bottom)
                                .frame(height: geo.size.width * 0.25)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                    .background(ink)
                    .clipped()
                    .accessibilityHidden(true)
                    .id(gameType)
                    .transition(.opacity)
                LinearGradient(stops: [.init(color: .clear, location: 0.65),
                                       .init(color: ink.opacity(0.96), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                HStack(spacing: 8) {
                    Text("SPIKE").foregroundStyle(paper)
                    Text("JAM").foregroundStyle(mint)
                }
                .font(.system(size: min(geo.size.width * 0.25, geo.size.height * 0.26), weight: .black).width(.compressed).italic())
                .tracking(-3).lineLimit(1).minimumScaleFactor(0.6)
                .shadow(color: ink, radius: 0, x: 3, y: 4)
                .shadow(color: pink, radius: 0, x: 1, y: 3)
                .rotationEffect(.degrees(-5))
                .padding(.horizontal, 20).padding(.bottom, 18)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Spike Jam")
            }
            .overlay(alignment: .trailing) { Rectangle().fill(mint).frame(width: 3) }
        }
    }

    private func modeButton(_ title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(mint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .black).width(.condensed))
                    Text(subtitle).font(.system(size: 9, weight: .bold)).foregroundStyle(paper.opacity(0.7))
                }
                .lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(paper.opacity(0.08))
        }
        .foregroundStyle(paper)
    }

    private var campSubtitle: String {
        if campProgress.masteredCount == 0 { return "LEARN THE CONTROLS" }
        if campProgress.masteredCount >= campProgress.totalCount { return "QUICK PRACTICE" }
        return "\(campProgress.masteredCount)/\(campProgress.totalCount) MASTERED · PRACTICE"
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 6) {
            OptionRow(label: "SPEED", options: Tempo.allCases, selection: $tempo, name: StartChoices.name)
            OptionRow(label: "LEVEL", options: Difficulty.allCases, selection: $difficulty, name: StartChoices.name)
            Button {
                withAnimation(.snappy(duration: 0.2)) { showTeam.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text("TEAM")
                        .font(.system(size: 12, weight: .heavy)).tracking(1.5)
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: optionLabelWidth, alignment: .leading)
                    Text("\(StartChoices.name(system)) · ROTATION \(rotation)")
                        .font(.system(size: 14, weight: .black))
                        .foregroundStyle(.white)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .black))
                        .foregroundStyle(.white.opacity(0.7))
                        .rotationEffect(.degrees(showTeam ? 90 : 0))
                }
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("teamSection")
            if showTeam {
                VStack(alignment: .leading, spacing: 12) {
                    OptionRow(label: "SYSTEM", options: [OffenseSystem.fiveOne, .sixTwo], selection: $system,
                              name: StartChoices.name)
                    OptionRow(label: "START IN", options: Array(1...6), selection: $rotation, name: { "\($0)" })
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.25)).frame(width: 2)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SlashPanel: InsettableShape {
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> SlashPanel { SlashPanel(inset: inset + amount) }

    func path(in bounds: CGRect) -> Path {
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let cut = min(rect.width / 4, rect.height * 0.18)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// A label and a row of choices.
let optionLabelWidth: CGFloat = 52

struct OptionRow<Option: Hashable>: View {

    let label: String
    let options: [Option]
    @Binding var selection: Option
    let name: (Option) -> String

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .heavy)).tracking(1.5)
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: optionLabelWidth, alignment: .leading)
            ForEach(options, id: \.self) { option in
                let picked = option == selection
                Button {
                    selection = option
                } label: {
                    Text(name(option))
                        .font(.system(size: 13, weight: .black).width(.condensed))
                        .lineLimit(1).minimumScaleFactor(0.72)
                        .foregroundStyle(picked ? HUDStyle.navy : .white)
                        .padding(.horizontal, 3)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(picked ? HUDStyle.mint : Color.white.opacity(0.10), in: SlashPanel())
                }
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
        }
    }
}

/// The sweeping ribbon and angled net from the covers, kept behind the menu copy.
struct StartBackground: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(HUDStyle.navy))
            func sweep(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ color: Color) {
                var curve = Path()
                curve.move(to: CGPoint(x: -w * 0.1, y: h * y))
                curve.addQuadCurve(to: CGPoint(x: x * w, y: -h * 0.2),
                                   control: CGPoint(x: w * 0.84, y: h * (y - 0.14)))
                ctx.stroke(curve, with: .color(color), lineWidth: width)
            }
            sweep(1.20, 1.16, h * 0.56, HUDStyle.cobalt.opacity(0.28))
            sweep(1.13, 1.21, h * 0.055, HUDStyle.mint.opacity(0.13))
            sweep(1.16, 1.31, h * 0.025, HUDStyle.pink.opacity(0.26))
            var grid = Path()
            let pitch = max(30, h * 0.085)
            for i in 0...12 {
                let x = w - CGFloat(i) * pitch
                let y = h * 0.75 + CGFloat(i) * pitch * 0.24
                grid.move(to: CGPoint(x: x, y: y))
                grid.addLine(to: CGPoint(x: x - pitch, y: y + h * 0.3))
                grid.move(to: CGPoint(x: w, y: h * 0.75 + CGFloat(i) * pitch))
                grid.addLine(to: CGPoint(x: 0, y: h * 0.75 + CGFloat(i) * pitch + w * 0.24))
            }
            ctx.stroke(grid, with: .color(.white.opacity(0.09)), lineWidth: 2)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
