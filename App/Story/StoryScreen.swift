import SpikeCore
import StoreKit
import SwiftUI

/// The story between matches: the stage, filling the screen, with a scene, the locker room, a debrief or
/// the clubhouse played out on it.
struct StoryScreen: View {
    let journey: Journey
    let curtain: Curtain
    let freePlay: () -> Void
    let camp: () -> Void
    let together: () -> Void
    var startInSettings = false

    @State private var host = StoryHost()
    @State private var selected: Mission.ID = .walkOn
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview

    private var progress: SeasonProgress { journey.progress }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                StoryARView(host: host, hero: journey.hero)
                    .accessibilityHidden(true)
                Gloom(host: host)
                    .allowsHitTesting(false)
                overlay(geo.size).phoneSized()
                if host.flash > 0 {
                    Color.white.opacity(host.flash).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .background(Color.black)
        .sheet(isPresented: $showSettings) { SettingsSheet(progress: progress) }
        .onAppear {
            host.onSceneEnd = { [journey, curtain] in curtain.pass(title(after: journey.step)) { journey.sceneEnded() } }
            host.onBanner = { select($0) }
            enter(journey.step)
            if startInSettings { showSettings = true }
        }
        .onChange(of: journey.step) { _, step in enter(step) }
        .onDisappear { host.stop() }
        .onChange(of: showSettings) { host.music.refreshVolume() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { host.resume() } else { host.pause() }
        }
        // A settled moment at home, after a win that mattered.
        .task(id: journey.step) {
            guard case .clubhouse(let arriving) = journey.step else { return }
            do { try await Task.sleep(for: .seconds(arriving == nil ? 1.6 : 4.2)) } catch { return }
            guard !showSettings, !curtain.isClosed, progress.takeReview(version: Self.version) else { return }
            requestReview()
        }
    }

    private static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// What the curtain says while the match loads behind it.
    private func title(after step: Journey.Step) -> Curtain.Title? {
        if case .scene(.intro(let id)) = step { return Curtain.Title(mission: Mission(id)) }
        return nil
    }

    private func enter(_ step: Journey.Step) {
        switch step {
        case .scene(let id):
            let script: Script = switch id {
            case .prologue: .prologue
            case .intro(let m): .intro(m)
            case .outro(let m): .outro(m)
            }
            host.play(script, hero: journey.hero)
        case .locker:
            host.showLocker(journey.hero)
        case .clubhouse(let arriving):
            selected = progress.current ?? .theJam
            host.showClubhouse(progress, arriving: arriving)
        case .debrief(let o, _):
            host.showDebrief(won: o.won, light: Mission(o.mission).lighting, hero: journey.hero)
        case .match:
            break
        }
    }

    private func select(_ id: Mission.ID) {
        guard selected != id else { return }
        withAnimation(.snappy(duration: 0.22)) { selected = id }
        host.feel([.set], Haptics.tick)
    }

    @ViewBuilder private func overlay(_ size: CGSize) -> some View {
        switch journey.step {
        case .scene:
            SceneOverlay(host: host, hero: journey.hero, skip: host.skip)
        case .locker:
            LockerOverlay(hero: journey.hero, host: host) { hero in
                UserDefaults.standard.set(hero.gameType.rawValue, forKey: "start.gameType")
                curtain.pass { journey.dressed(as: hero) }
            }
        case .debrief(let o, let first):
            DebriefOverlay(outcome: o, first: first, progress: progress, host: host,
                           next: { curtain.pass { journey.debriefed() } },
                           again: { curtain.pass(Curtain.Title(mission: Mission(o.mission))) { journey.tryAgain() } })
                .id(journey.attempt)
        case .clubhouse:
            ClubhouseOverlay(progress: progress, hero: journey.hero, selected: selected, select: select, play: {
                host.feel([.combo(4)], Haptics.Pulse(style: .heavy, intensity: 0.9))
                let again = progress.losses(selected) > 0
                curtain.pass(again ? Curtain.Title(mission: Mission(selected)) : nil) { journey.play(selected) }
            }, freePlay: freePlay, camp: camp, together: together,
            locker: { curtain.pass { journey.changeJersey() } }, settings: { showSettings = true },
            size: CGSize(width: size.width / HUDLayout.scale(for: size), height: size.height / HUDLayout.scale(for: size)))
        case .match:
            EmptyView()
        }
    }
}

extension Mission {
    /// The gym, the day of this one.
    var lighting: Lighting {
        switch id {
        case .walkOn: .lit
        case .heatCheck: .night(1)
        case .nightGame, .firstStart: .night(3)
        case .theServe, .theAim, .theArsenal: .dawn
        case .theJam: .night(4)
        }
    }
}

// MARK: - Light

/// The light over the whole picture: the dark outside the lamp, or the color of the hour.
private struct Gloom: View {
    let host: StoryHost

    var body: some View {
        let shade = host.light.shade
        ZStack {
            if host.light == .dark {
                EllipticalGradient(stops: [.init(color: shade.color.opacity(0.10), location: 0), .init(color: shade.color.opacity(0.48), location: 0.27),
                                           .init(color: shade.color.opacity(shade.amount), location: 0.66)],
                                   center: host.lamp, startRadiusFraction: 0, endRadiusFraction: 0.85)
            } else {
                shade.color.opacity(shade.amount)
                EllipticalGradient(stops: [.init(color: .clear, location: 0.5), .init(color: HUDStyle.navy.opacity(0.62), location: 1)],
                                   center: .center, startRadiusFraction: 0, endRadiusFraction: 0.78)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Type

extension View {
    /// The game's big slanted letters.
    func poster(_ size: CGFloat, _ color: Color = .white, shadow: Color? = HUDStyle.navy) -> some View {
        font(.system(size: size, weight: .black).width(.condensed).italic())
            .foregroundStyle(color)
            .shadow(color: shadow ?? .clear, radius: 0, x: size * 0.035, y: size * 0.05)
    }
}

/// The one button that matters on a screen.
struct JamButton: View {
    let title: String
    var icon = "arrow.right"
    var color = HUDStyle.mint
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Text(title)
                Image(systemName: icon)
            }
            .font(.system(size: 23, weight: .black).width(.condensed).italic())
            .lineLimit(1)
            .foregroundStyle(HUDStyle.navy)
            .padding(.horizontal, 26)
            .frame(minHeight: 52)
            .background { SlashPanel().fill(color).shadow(color: HUDStyle.pink, radius: 0, x: -1, y: 4) }
        }
        .buttonStyle(Press())
    }
}

/// Gives under the thumb.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .offset(y: configuration.isPressed ? 2 : 0)
            .animation(.snappy(duration: 0.12), value: configuration.isPressed)
    }
}

/// A goal's box, and the tick that lands in it.
struct CheckBox: View {
    let checked: Bool
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            SlashPanel().fill(checked ? HUDStyle.mint : HUDStyle.navy.opacity(0.5))
            SlashPanel().strokeBorder(checked ? HUDStyle.mint : .white.opacity(0.65), lineWidth: 2)
            if checked {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.62, weight: .black))
                    .foregroundStyle(HUDStyle.navy)
                    .transition(.scale(scale: 2.6).combined(with: .opacity))
            }
        }
        .frame(width: size * 1.12, height: size)
    }
}

// MARK: - A scene

private struct SceneOverlay: View {
    let host: StoryHost
    let hero: Hero
    let skip: () -> Void
    @State private var framed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let bar: CGFloat = 30

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                Rectangle().fill(.black).frame(height: Self.bar).offset(y: framed ? 0 : -Self.bar)
                Spacer(minLength: 0)
                Rectangle().fill(.black).frame(height: Self.bar).offset(y: framed ? 0 : Self.bar)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            if let card = host.card {
                CardView(card: card, number: hero.number)
                    .id(host.cardSerial)
                    .allowsHitTesting(false)
            }
            if let line = host.line {
                Subtitle(line: line, text: line.text(for: hero), host: host)
                    .id(line)
                    .allowsHitTesting(false)
            }
            if host.isSwinging { SwingOverlay(host: host) }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: skip) {
                HStack(spacing: 5) {
                    Text("SKIP")
                    Image(systemName: "forward.end.fill").font(.system(size: 10, weight: .black))
                }
                .font(.system(size: 13, weight: .black).width(.condensed)).tracking(1)
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 14).frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .padding(.top, Self.bar - 2).padding(.trailing, 44)
            .accessibilityIdentifier("skipScene")
        }
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.7)) { framed = true } }
    }
}

/// What's being said, in the lower part of the picture.
private struct Subtitle: View {
    let line: Line
    let text: String
    let host: StoryHost

    var body: some View {
        VStack {
            Spacer()
            if line.speaker == .narrator {
                words
                    .font(.system(size: 30, weight: .black).width(.condensed).italic())
                    .multilineTextAlignment(.center)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(line.speaker.name)
                        .font(.system(size: 15, weight: .black).width(.condensed).italic())
                        .foregroundStyle(line.speaker == .coach ? .white : HUDStyle.navy)
                        .padding(.horizontal, 13).padding(.vertical, 4)
                        .background(line.speaker == .coach ? HUDStyle.cobalt : line.speaker.color, in: SlashPanel())
                        .padding(.leading, 14)
                    words
                        .font(.system(size: 21, weight: .heavy))
                        .frame(maxWidth: 600, alignment: .leading)
                        .padding(.horizontal, 22).padding(.vertical, 13)
                        .background(HUDStyle.navy.opacity(0.9), in: SlashPanel())
                        .overlay(alignment: .bottomTrailing) {
                            if host.typed >= text.count {
                                Image(systemName: "chevron.right.2")
                                    .font(.system(size: 12, weight: .black))
                                    .foregroundStyle(line.speaker == .coach ? HUDStyle.mint : line.speaker.color)
                                    .padding(.trailing, 20).padding(.bottom, 8)
                            }
                        }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 60)
        .padding(.bottom, SceneOverlay.bar + 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.speaker.name.isEmpty ? text : "\(line.speaker.name): \(text)")
        .accessibilityHint("Continues the scene")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { host.advance() }
        .accessibilityIdentifier("storyLine")
    }

    /// The letters still to come hold their places, so nothing jumps to a new row.
    private var words: some View {
        let n = min(host.typed, text.count)
        let i = text.index(text.startIndex, offsetBy: n)
        var s = AttributedString(String(text[..<i]))
        s.foregroundColor = .white
        var rest = AttributedString(String(text[i...]))
        rest.foregroundColor = .clear
        return Text(s + rest).shadow(color: .black.opacity(n == 0 ? 0 : 0.5), radius: 3)
    }
}

/// Big words over the picture.
private struct CardView: View {
    let card: Card
    let number: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch card {
            case .place(let title, let detail):
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).poster(38)
                    Text(detail)
                        .font(.system(size: 15, weight: .heavy)).tracking(2.4)
                        .foregroundStyle(HUDStyle.mint)
                        .shadow(color: .black.opacity(0.6), radius: 3)
                    Rectangle().fill(HUDStyle.pink).frame(width: shown ? 190 : 0, height: 4).padding(.top, 4)
                }
                .offset(x: shown ? 0 : -50)
                .opacity(shown ? 1 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 70).padding(.bottom, 62)
            case .title:
                HStack(spacing: 16) {
                    Text("SPIKE").poster(118, .white, shadow: HUDStyle.pink)
                    Text("JAM").poster(118, HUDStyle.mint, shadow: HUDStyle.pink)
                }
                .rotationEffect(.degrees(-5))
                .offset(y: -54)
                .scaleEffect(shown ? 1 : 2.4)
                .opacity(shown ? 1 : 0)
            case .unlocked:
                VStack(spacing: 2) {
                    Text("NEW WAY TO PLAY")
                        .font(.system(size: 16, weight: .heavy)).tracking(4).foregroundStyle(HUDStyle.mint)
                    Text("CLASSIC UNLOCKED").poster(72, .white, shadow: HUDStyle.pink)
                    HStack(spacing: 26) {
                        Label("AIM", systemImage: "l.circle.fill")
                        Label("SHOT + TIMING", systemImage: "r.circle.fill")
                    }
                    .font(.system(size: 20, weight: .black).width(.condensed).italic())
                    .foregroundStyle(.white)
                    .padding(.top, 8)
                }
                .scaleEffect(shown ? 1 : 1.7)
                .opacity(shown ? 1 : 0)
                .shadow(color: .black.opacity(0.5), radius: 14)
            case .champion:
                VStack(spacing: -6) {
                    Text("THE FLAMINGOS ARE").poster(34, HUDStyle.mint)
                    Text("JAM CHAMPIONS").poster(96, .white, shadow: HUDStyle.pink)
                }
                .rotationEffect(.degrees(-4))
                .scaleEffect(shown ? 1 : 2.2)
                .opacity(shown ? 1 : 0)
            }
        }
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.68)) { shown = true }
        }
    }
}

/// The ring, the word by it, and how it went.
private struct SwingOverlay: View {
    let host: StoryHost
    @Environment(\.phoneScale) private var scale

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                guard let ring = host.ring else { return }
                let inner: CGFloat = 34
                let d = HUDModel.RingState.easedDiameter(progress: ring.progress, inner: inner, span: 120)
                // The stage's point, in here.
                let x = ring.center.x / scale, y = ring.center.y / scale
                func circle(_ s: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s)) }
                var c = ctx
                c.opacity = ring.opacity
                c.fill(circle(inner), with: .color(ring.perfect ? HUDStyle.perfect.opacity(0.4) : .white.opacity(0.24)))
                c.stroke(circle(inner), with: .color(ring.perfect ? HUDStyle.perfect : .white), lineWidth: 3)
                if ring.perfect { c.stroke(circle(d), with: .color(HUDStyle.perfect.opacity(0.36)), lineWidth: 14) }
                c.stroke(circle(d), with: .color(.black.opacity(0.5)), lineWidth: 7)
                c.stroke(circle(d), with: .color(ring.perfect ? HUDStyle.perfect : .white), lineWidth: ring.perfect ? 5 : 4)
            }
            .allowsHitTesting(false)
            VStack(spacing: 10) {
                Spacer()
                if let verdict = host.verdict {
                    Text(verdict)
                        .poster(54, verdict.hasPrefix("TOO") ? .white : HUDStyle.perfect)
                        .transition(.scale(scale: 1.8).combined(with: .opacity))
                }
                if let prompt = host.prompt {
                    Text(prompt)
                        .poster(32, prompt.hasPrefix("NOW") ? HUDStyle.perfect : .white)
                        .shadow(color: .black.opacity(0.6), radius: 5)
                }
            }
            .padding(.bottom, SceneOverlay.bar + 20)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: host.verdict)
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(host.prompt ?? host.verdict ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { host.tapSwing() }
        .accessibilityIdentifier("storySwing")
    }
}

// MARK: - The locker room

private struct LockerOverlay: View {
    @State var hero: Hero
    let host: StoryHost
    let done: (Hero) -> Void

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("SUIT UP").poster(50, .white, shadow: HUDStyle.pink)
                HStack(spacing: 6) {
                    ForEach(GameType.allCases, id: \.self) { g in
                        Button { hero.gameType = g } label: {
                            Text(StartChoices.name(g))
                                .font(.system(size: 17, weight: .black).width(.condensed).italic())
                                .foregroundStyle(hero.gameType == g ? HUDStyle.navy : .white)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(hero.gameType == g ? Color.white : HUDStyle.navy.opacity(0.72), in: SlashPanel())
                        }
                        .accessibilityAddTraits(hero.gameType == g ? .isSelected : [])
                    }
                }
                stepper("PLAYER", value: "\(hero.style + 1)", spoken: "Player look") { hero.nextStyle($0) }
                stepper("NUMBER", value: "\(hero.number)", spoken: "Jersey number") { hero.nextNumber($0) }
                JamButton(title: "THAT'S ME", icon: "checkmark") { done(hero) }
                    .accessibilityIdentifier("lockerDone")
                    .padding(.top, 4)
            }
            .buttonStyle(Press())
            .frame(maxWidth: 330)
            Spacer()
        }
        .padding(.leading, 72)
        .frame(maxHeight: .infinity)
        .onChange(of: hero) { _, h in host.dress(h) }
    }

    private func stepper(_ label: String, value: String, spoken: String, change: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous \(spoken)", -1, change)
            VStack(spacing: -4) {
                Text(label).font(.system(size: 11, weight: .heavy)).tracking(2).foregroundStyle(HUDStyle.mint)
                Text(value).poster(40).monospacedDigit().contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(spoken) \(value)")
            arrow("chevron.right", "Next \(spoken)", 1, change)
        }
        .padding(.vertical, 2)
        .background(HUDStyle.navy.opacity(0.72), in: SlashPanel())
    }

    private func arrow(_ icon: String, _ label: String, _ by: Int, _ change: @escaping (Int) -> Void) -> some View {
        Button { withAnimation(.snappy(duration: 0.15)) { change(by) } } label: {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .black))
                .foregroundStyle(.white)
                .frame(width: 64, height: 56)
                .contentShape(Rectangle())
        }
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }
}

// MARK: - After a match

/// How it went: the goals get their ticks one at a time, and then how far you've come.
private struct DebriefOverlay: View {
    let outcome: Outcome
    let first: Bool
    let progress: SeasonProgress
    let host: StoryHost
    let next: () -> Void
    let again: () -> Void

    /// How many goals have had their moment.
    @State private var shown = 0
    @State private var showStats = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var mission: Mission { Mission(outcome.mission) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: -4) {
                    Text("CHAPTER \(mission.id.number) · \(mission.title)")
                        .font(.system(size: 13, weight: .heavy)).tracking(1.6).foregroundStyle(HUDStyle.mint)
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(headline).poster(54, .white, shadow: HUDStyle.pink)
                        if !mission.isDrill {
                            Text("\(outcome.home)–\(outcome.away)").poster(34, .white.opacity(0.85)).monospacedDigit()
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(mission.goals.enumerated()), id: \.element.id) { i, goal in
                        let done = progress.isChecked(mission.id, goal.id)
                        let fresh = outcome.fresh.contains(goal.id)
                        HStack(spacing: 12) {
                            CheckBox(checked: done && (i < shown || !fresh), size: 24)
                            Text(goal.text)
                                .font(.system(size: 19, weight: .heavy))
                                .foregroundStyle(.white.opacity(done ? 1 : 0.62))
                                .lineLimit(1).minimumScaleFactor(0.7)
                            if fresh, i < shown {
                                Text("NEW").font(.system(size: 11, weight: .black)).foregroundStyle(HUDStyle.navy)
                                    .padding(.horizontal, 7).padding(.vertical, 2).background(HUDStyle.mint, in: SlashPanel())
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(goal.text), \(done ? "done" : "not yet")")
                    }
                }
                .padding(.vertical, 4)
                stats.opacity(showStats ? 1 : 0).offset(y: showStats ? 0 : 10)
                HStack(spacing: 12) {
                    if first || outcome.won {
                        JamButton(title: "CONTINUE", action: next).accessibilityIdentifier("debriefContinue")
                    } else {
                        JamButton(title: "RUN IT BACK", icon: "arrow.counterclockwise", action: again).accessibilityIdentifier("debriefAgain")
                        Button(action: next) {
                            Text("LATER")
                                .font(.system(size: 17, weight: .black).width(.condensed).italic())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 22).frame(minHeight: 52)
                                .background(HUDStyle.navy.opacity(0.72), in: SlashPanel())
                        }
                        .buttonStyle(Press())
                    }
                }
                .opacity(showStats ? 1 : 0)
            }
            .frame(maxWidth: 440, alignment: .leading)
            Spacer()
        }
        .padding(.leading, 72)
        .frame(maxHeight: .infinity)
        .background(alignment: .leading) {
            LinearGradient(colors: [HUDStyle.navy.opacity(0.78), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 620).allowsHitTesting(false)
        }
        .task { await reveal() }
    }

    private var headline: String {
        if mission.isDrill { return "GOT IT" }
        return outcome.won ? "YOU WIN" : first ? "YOU PLAYED" : "SO CLOSE"
    }

    /// One thing you can feel in your thumbs, in numbers.
    private var stats: some View {
        HStack(spacing: 18) {
            if let up = progress.improvement, !mission.isDrill, outcome.touches >= SeasonProgress.enoughTouches {
                stat("CLEAN TOUCHES, FIRST MATCH", "\(up.from)%", .white.opacity(0.75))
                Image(systemName: "arrow.right").font(.system(size: 15, weight: .black)).foregroundStyle(HUDStyle.mint)
                stat("TONIGHT", "\(up.to)%", HUDStyle.mint)
            } else if let rate = outcome.cleanRate {
                stat("CLEAN TOUCHES", "\(Int((rate * 100).rounded()))%", .white)
            }
            if outcome.perfects > 0 { stat("PERFECT", "\(outcome.perfects)", .white) }
            if outcome.bestCombo > 1 { stat("BEST RUN", "×\(outcome.bestCombo)", .white) }
        }
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: -2) {
            Text(value).poster(30, color).monospacedDigit()
            Text(label).font(.system(size: 10, weight: .heavy)).tracking(0.8).foregroundStyle(.white.opacity(0.75))
        }
        .accessibilityElement(children: .combine)
    }

    private func reveal() async {
        do {
            try await Task.sleep(for: .milliseconds(650))
            var note = 1
            for (i, goal) in mission.goals.enumerated() {
                let fresh = outcome.fresh.contains(goal.id)
                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.55)) { shown = i + 1 }
                guard fresh else { continue }
                note += 1
                host.feel([.combo(note)], Haptics.Pulse(style: .heavy, intensity: 0.9))
                try await Task.sleep(for: .milliseconds(430))
            }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { showStats = true }
        } catch {}
    }
}

// MARK: - The clubhouse

private struct ClubhouseOverlay: View {
    let progress: SeasonProgress
    let hero: Hero
    let selected: Mission.ID
    let select: (Mission.ID) -> Void
    let play: () -> Void
    let freePlay: () -> Void
    let camp: () -> Void
    let together: () -> Void
    let locker: () -> Void
    let settings: () -> Void
    let size: CGSize

    /// An iPhone SE: less room between the banners and the floor, and no island to clear.
    private var compact: Bool { size.height < 390 }
    private var side: CGFloat { size.width < 760 ? 26 : 62 }

    private var mission: Mission { Mission(selected) }

    var body: some View {
        ZStack {
            // The words' side of the picture.
            LinearGradient(stops: [.init(color: HUDStyle.navy.opacity(0.86), location: 0), .init(color: .clear, location: 1)],
                           startPoint: .bottomLeading, endPoint: UnitPoint(x: 0.62, y: 0.28))
                .allowsHitTesting(false)
            chapter
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, side + 6).padding(.bottom, compact ? 14 : 24)
            doors
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, side).padding(.bottom, compact ? 14 : 24)
            standing
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(.trailing, side).padding(.top, 10)
        }
    }

    private var chapter: some View {
        let open = progress.isOpen(selected), done = progress.isComplete(selected)
        return VStack(alignment: .leading, spacing: compact ? 4 : 7) {
            HStack(spacing: 4) {
                page("chevron.left", "Previous chapter", by: -1)
                Text("CHAPTER \(selected.number) OF \(Mission.ID.allCases.count)")
                    .font(.system(size: 13, weight: .heavy)).tracking(1.6).foregroundStyle(HUDStyle.mint)
                page("chevron.right", "Next chapter", by: 1)
            }
            .padding(.leading, -14)
            .padding(.bottom, -12)
            Text(mission.title).poster(compact ? 42 : 52, .white, shadow: HUDStyle.pink).lineLimit(1)
            Text(open ? mission.pitch : "Finish chapter \(selected.number - 1) to get here.")
                .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 3)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if open {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(mission.goals) { goal in
                        HStack(spacing: 9) {
                            CheckBox(checked: progress.isChecked(selected, goal.id), size: 16)
                            Text(goal.text).font(.system(size: 14, weight: .heavy)).foregroundStyle(.white.opacity(0.92))
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(goal.text), \(progress.isChecked(selected, goal.id) ? "done" : "not yet")")
                    }
                }
                .padding(.vertical, 3)
                JamButton(title: done ? "PLAY AGAIN" : selected == .walkOn ? "LET'S GO" : "PLAY", icon: "bolt.fill", action: play)
                    .accessibilityIdentifier("storyPlay")
            } else {
                Label("LOCKED", systemImage: "lock.fill")
                    .font(.system(size: 18, weight: .black).width(.condensed).italic())
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(minHeight: 44)
            }
        }
        .frame(width: 350, alignment: .leading)
        .id(selected)
        .transition(.opacity)
    }

    private func page(_ icon: String, _ label: String, by: Int) -> some View {
        let all = Mission.ID.allCases, i = selected.number - 1 + by
        return Button { if let id = all[safe: i] { select(id) } } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .black))
                .foregroundStyle(.white.opacity(all.indices.contains(i) ? 1 : 0.2))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!all.indices.contains(i))
        .accessibilityLabel(label)
    }

    /// Who you are by now.
    private var standing: some View {
        VStack(alignment: .trailing, spacing: -3) {
            Text(progress.rank).poster(24, HUDStyle.mint)
            Text("#\(hero.number) · \(progress.checkedCount) OF \(SeasonProgress.goalCount) GOALS")
                .font(.system(size: 11, weight: .heavy)).tracking(1).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.7), radius: 2)
        }
        .accessibilityElement(children: .combine)
    }

    private var doors: some View {
        HStack(spacing: 6) {
            door("FREE PLAY", "figure.volleyball", "freePlay", freePlay)
            door("TOGETHER", "person.2.fill", "playTogether", together)
            if progress.classicUnlocked { door("CAMP", "target", "skillsCamp", camp) }
            door("LOCKER", "tshirt.fill", "locker", locker)
            door("SETTINGS", "slider.horizontal.3", "settings", settings)
        }
        .buttonStyle(Press())
    }

    private func door(_ title: String, _ icon: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17, weight: .black)).foregroundStyle(HUDStyle.mint).frame(height: 21)
                Text(title).font(.system(size: 11, weight: .black).width(.condensed).italic()).foregroundStyle(.white)
            }
            .lineLimit(1)
            .frame(width: 64, height: 50)
            .background(HUDStyle.navy.opacity(0.84), in: SlashPanel())
        }
        .accessibilityLabel(title.capitalized)
        .accessibilityIdentifier(id)
    }
}
