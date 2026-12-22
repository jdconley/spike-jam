import Observation
import QuartzCore
import RealityKit
import simd
import SpikeArt
import SpikeCore
import SwiftUI
import UIKit

/// Runs the story's stage: plays a scene beat by beat, has you swing, and stands the cast around in the
/// locker room and the clubhouse. The views over it draw what it says.
@MainActor
@Observable
final class StoryHost {
    enum Room: Equatable {
        case scene(Script)
        case locker
        case clubhouse
        case debrief(won: Bool)
    }

    // What the views show.
    private(set) var room: Room?
    private(set) var line: Line?
    /// How many characters of the line are out.
    private(set) var typed = 0
    private(set) var card: Card?
    private(set) var cardSerial = 0
    private(set) var light: Lighting = .dark
    private(set) var ring: HUDModel.RingState?
    private(set) var prompt: String?
    /// "PERFECT", "TOO EARLY"…
    private(set) var verdict: String?
    /// A white flash, 1 to 0.
    private(set) var flash = 0.0
    /// Where the lamp falls on the picture, 0...1 each way.
    private(set) var lamp = UnitPoint.center
    private(set) var isSwinging = false

    /// A scene has played out, or been skipped.
    @ObservationIgnored var onSceneEnd: () -> Void = {}
    /// A banner was tapped.
    @ObservationIgnored var onBanner: (Mission.ID) -> Void = { _ in }

    @ObservationIgnored private(set) var stage: StoryStage?
    @ObservationIgnored private var hero = Hero()
    @ObservationIgnored let sounds = Sounds()
    @ObservationIgnored let music = Soundtrack()
    @ObservationIgnored private var haptics: Haptics?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastFrame: Double?
    /// The story's own clock: it stands still while the app's away.
    @ObservationIgnored private(set) var now = 0.0
    @ObservationIgnored private var beats: [Beat] = []
    @ObservationIgnored private var index = 0
    @ObservationIgnored private var beatStart = 0.0
    @ObservationIgnored private var typedAt: Double?
    @ObservationIgnored private var shots: (CameraShot, CameraShot)?
    @ObservationIgnored private var ended = false
    @ObservationIgnored private var swing: Swing?
    @ObservationIgnored private var flashAt: Double?
    @ObservationIgnored private var cheerUntil: Double?
    @ObservationIgnored private var spunAt: Double?
    @ObservationIgnored private var size = CGSize.zero
    @ObservationIgnored private weak var view: CourtARView?

    /// Your toss and hit.
    struct Swing: Equatable {
        enum Phase: Equatable { case ready, toss, hit, missed }
        var phase = Phase.ready
        /// Seconds since the toss. Contact is at `StoryStage.tossSeconds`.
        var t = 0.0
        /// Time stops on green and waits for you.
        var waits: Bool
        var misses = 0
        var landed = false

        /// How a tap at `t` does. Nil: it's too soon after the toss to mean anything.
        static func judge(_ t: Double, waits: Bool) -> Grade? {
            let off = t - StoryStage.tossSeconds
            if waits { return abs(off) <= 0.1 ? .perfect : nil }
            if t < 0.7 { return nil }
            if abs(off) <= Tuning.perfectWindow { return .perfect }
            if abs(off) <= Tuning.goodWindow { return .good }
            return off < 0 ? .early : .late
        }

        /// How fast time runs.
        var rate: Double {
            guard waits, phase == .toss else { return 1 }
            let left = StoryStage.tossSeconds - t
            return left > 0.5 ? 1 : max(left / 0.5, 0.05)
        }

        /// After two misses you get the wait back.
        mutating func again() {
            misses += 1
            phase = .ready
            t = 0
            waits = misses >= 2
            landed = false
        }
    }

    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    // MARK: Life

    func attach(_ view: CourtARView, hero: Hero) {
        guard stage == nil else { return }
        self.view = view
        self.hero = hero
        let stage = StoryStage(arView: view, hero: hero)
        stage.reduceMotion = reduceMotion
        self.stage = stage
        view.onTouch = { [weak self] phase, p, t, _ in
            if phase == .began { self?.tap(p, at: t) }
        }
        haptics = Haptics()
        sounds.start()
        sounds.prepareBigPlays()
        music.start()
        let link = CADisplayLink(target: Tick(self), selector: #selector(Tick.fire))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        if let room { enter(room) }
    }

    /// The link holds this, not the host.
    private final class Tick: NSObject {
        weak var host: StoryHost?
        init(_ host: StoryHost) { self.host = host }
        @MainActor @objc func fire() { host?.frame() }
    }

    func stop() {
        link?.invalidate()
        link = nil
        sounds.stop()
        music.stop()
    }

    func pause() {
        link?.isPaused = true
        lastFrame = nil
        sounds.stop()
        music.stop()
    }

    func resume() {
        guard let link else { return }
        link.isPaused = false
        sounds.start()
        music.start()
        if let playing { music.play(playing) }
    }

    @ObservationIgnored private var playing: Soundtrack.Loop? {
        didSet { if let playing { music.play(playing) } }
    }

    // MARK: Rooms

    func play(_ script: Script, hero: Hero) {
        self.hero = hero
        show(.scene(script))
    }

    func showLocker(_ hero: Hero) {
        self.hero = hero
        show(.locker)
    }

    @ObservationIgnored private var hall: (states: [Mission.ID: BannerArt.State], arriving: Mission.ID?, light: Lighting) = ([:], nil, .lit)

    func showClubhouse(_ progress: SeasonProgress, arriving: Mission.ID?) {
        hero = progress.hero ?? Hero()
        var states: [Mission.ID: BannerArt.State] = [:]
        for id in Mission.ID.allCases { states[id] = progress.isComplete(id) ? .won : progress.isOpen(id) ? .next : .locked }
        // The gym fills up as you win.
        let light: Lighting = switch progress.completedCount {
        case 0: .lit
        case 1...2: .night(1)
        case 3...5: .night(2)
        case 6...7: .night(3)
        default: .night(4)
        }
        hall = (states, arriving, light)
        show(.clubhouse)
    }

    func showDebrief(won: Bool, light: Lighting, hero: Hero) {
        self.hero = hero
        self.light = light
        show(.debrief(won: won))
    }

    private func show(_ r: Room) {
        room = r
        if stage != nil { enter(r) }
    }

    private func enter(_ r: Room) {
        guard let stage else { return }
        line = nil
        card = nil
        ring = nil
        prompt = nil
        verdict = nil
        isSwinging = false
        swing = nil
        ended = false
        stage.swinging = false
        stage.subject = nil
        stage.ballAt = nil
        stage.heroTurn = 0
        stage.clear()
        stage.takeDownBanners()
        stage.setHero(hero)
        switch r {
        case .scene(let script):
            playing = script.music
            beats = script.beats
            index = -1
            next()
        case .locker:
            playing = .home
            set(.lit)
            stage.place([.hero: Mark(at: [-4, 0.8], look: .camera)], cut: true)
            spunAt = now
            let s = Self.portrait(x: -4, z: 0.8, height: 1.05, distance: 4.5, shift: 1.15)
            shots = (s, s)
        case .clubhouse:
            playing = .home
            set(hall.light)
            stage.hang(hall.states, number: hero.number, dropping: hall.arriving, time: now)
            stage.place([.hero: Mark(at: Self.homeSpot, look: .camera, act: .holdBall),
                         .pip: Mark(at: [-2.2, -1.5], look: .actor(.coach), act: .talk),
                         .coach: Mark(at: [-0.9, -1.5], look: .actor(.pip), act: .crossed)], cut: true)
            if hall.arriving != nil {
                stage.setAct(.cheer, of: .hero)
                cheerUntil = now + 3.4
                cue([.crowd(level: 0.9)], after: 0.1)
                cue([.boom], after: 1.0)
                stage.throwConfetti(at: now + 0.2)
            }
            let s = Self.hallShot
            shots = (s, s)
        case .debrief(let won):
            playing = won ? .stomp : .night
            set(light)
            stage.place([.hero: Mark(at: [-4, 0.8], look: .camera, act: won ? .cheer : .despair)], cut: true)
            if won { stage.throwConfetti(at: now) }
            let s = Self.portrait(x: -4, z: 0.8, height: 1.05, distance: 4.7, shift: 1.25)
            shots = (s, s)
        }
        beatStart = now
    }

    /// Where you stand in the clubhouse, clear of the words and the doors.
    static let homeSpot: SIMD2<Float> = [-3.75, 1.9]
    static let hallShot = CameraShot(position: [-4.5, 1.9, 8.0], target: [-4.5, 2.42, -2], fov: 41)

    /// Someone on the right of the picture, with room for words on the left.
    static func portrait(x: Float, z: Float, height: Float, distance: Float, shift: Float) -> CameraShot {
        CameraShot(position: [x - shift, height + 0.25, z + distance], target: [x - shift, height, z], fov: 30)
    }

    /// The hero changed in the locker room.
    func dress(_ h: Hero) {
        guard h != hero else { return }
        hero = h
        stage?.setHero(h)
        spunAt = now
        sounds.play([.set])
        haptics?.play([Haptics.Pulse(style: .light, intensity: 0.6)])
    }

    /// A sound and a tap for something the views did: a goal stamped, a button.
    func feel(_ cues: [Sounds.Cue], _ pulse: Haptics.Pulse? = Haptics.Pulse(style: .rigid, intensity: 0.8)) {
        sounds.play(cues)
        if let pulse { haptics?.play([pulse]) }
    }

    @ObservationIgnored private var later: [(at: Double, cues: [Sounds.Cue])] = []

    private func cue(_ cues: [Sounds.Cue], after: Double) { later.append((now + after, cues)) }

    private func set(_ l: Lighting) {
        if light != l { light = l }
        stage?.light(l)
    }

    // MARK: Beats

    private func next() {
        index += 1
        guard index < beats.count else { return end() }
        let beat = beats[index]
        beatStart = now
        typedAt = nil
        if let l = beat.light { set(l) }
        let cut = index == 0 || beat.play != nil
        stage?.place(beat.marks, cut: cut)
        shots = stage?.framing(beat.shot)
        stage?.subject = switch beat.shot {
        case .close(let a), .low(let a): a
        default: nil
        }
        if reduceMotion, let s = shots { shots = (s.1, s.1) }
        typed = 0
        line = beat.line
        card = beat.card
        if beat.card != nil { cardSerial += 1 }
        if let voice = beat.line?.speaker.voice { sounds.play([.babble(voice)]) }
        sounds.play(beat.cues)
        if beat.cues.contains(.boom) {
            haptics?.play([Haptics.Pulse(style: .heavy, intensity: 1)])
        }
        if beat.confetti { stage?.throwConfetti(at: now) }
        if let play = beat.play {
            swing = Swing(waits: play == .firstSwing || UIAccessibility.isVoiceOverRunning)
            isSwinging = true
            stage?.swinging = true
            // Once through the hit, to know where the ball will be met.
            stage?.swing(at: StoryStage.tossSeconds, hitting: false)
        } else {
            swing = nil
            isSwinging = false
            stage?.swinging = false
            stage?.ballAt = nil
            ring = nil
            prompt = nil
            verdict = nil
        }
        if beat.card == .title { strikeLights() }
    }

    private func end() {
        guard !ended else { return }
        ended = true
        onSceneEnd()
    }

    /// Straight to the end, or to the next time the scene needs you.
    func skip() {
        guard case .scene = room, !ended else { return }
        end()
    }

    /// Hurries what's being said, or moves on from it.
    func advance() {
        guard case .scene = room, !ended, swing == nil, let beat = beats[safe: index] else { return }
        if let line = beat.line {
            if typed < line.text(for: hero).count { typed = line.text(for: hero).count; typedAt = now } else { next() }
        } else if now - beatStart > 0.6 {
            next()
        }
    }

    private func strikeLights() {
        flashAt = now
        cue([.smack], after: 0.02)
    }

    static let charactersPerSecond = 42.0

    private func runBeat() {
        guard case .scene = room, !ended, swing == nil, let beat = beats[safe: index] else { return }
        let age = now - beatStart
        guard let line = beat.line else {
            if age > beat.seconds { next() }
            return
        }
        let text = line.text(for: hero)
        if typed < text.count {
            // VoiceOver reads the line itself.
            let out = UIAccessibility.isVoiceOverRunning ? text.count : min(Int(max(age - 0.1, 0) * Self.charactersPerSecond), text.count)
            if out != typed { typed = out }
        }
        if typed >= text.count {
            let since = typedAt ?? now
            typedAt = since
            if !UIAccessibility.isVoiceOverRunning, now - since > 1.3 + Double(text.count) * 0.028 { next() }
        }
    }

    // MARK: Your swing

    /// The player taps, at touch time `t`.
    func tap(_ p: CGPoint, at t: Double) {
        if swing != nil {
            let late = lastFrame.map { max(min(t - $0, 0.05), -0.05) } ?? 0
            return hit(late: late)
        }
        switch room {
        case .scene: advance()
        case .clubhouse: touchHall(p)
        default: break
        }
    }

    /// The button VoiceOver presses.
    func tapSwing() { hit(late: 0) }

    private func hit(late: Double) {
        guard var s = swing else { return }
        switch s.phase {
        case .ready:
            s.phase = .toss
            s.t = 0
            verdict = nil
            sounds.play([.set])
            haptics?.play([Haptics.Pulse(style: .soft, intensity: 0.6)])
        case .toss:
            guard let grade = Swing.judge(s.t + late * s.rate, waits: s.waits) else { return }
            switch grade {
            case .perfect, .good:
                s.phase = .hit
                s.t = StoryStage.tossSeconds
                verdict = HUDModel.name(grade)
                sounds.play([.smack, .ball(power: 1), .perfect])
                haptics?.play([Haptics.Pulse(style: .heavy, intensity: 1)])
            default:
                s.phase = .missed
                verdict = grade == .early ? "TOO EARLY" : "TOO LATE"
                haptics?.play([Haptics.Pulse(style: .soft, intensity: 0.5)])
            }
        case .hit, .missed:
            return
        }
        swing = s
    }

    private func runSwing(_ dt: Double) {
        guard var s = swing, let stage else { return }
        let T = StoryStage.tossSeconds
        switch s.phase {
        case .ready:
            s.t = 0
        case .toss:
            s.t += dt * s.rate
            if s.waits { s.t = min(s.t, T) } else if s.t > T + Tuning.earlyLateWindow {
                s.phase = .missed
                verdict = "TOO LATE"
            }
        case .hit:
            s.t += dt
            if !s.landed, s.t >= T + StoryStage.flightSeconds {
                s.landed = true
                stage.puff(at: StoryStage.swingLands, time: now)
                sounds.play([.boom, .floor])
                haptics?.play([Haptics.Pulse(style: .heavy, intensity: 1)])
            }
        case .missed:
            s.t += dt
            if s.t > T + 1.3 { s.again() }
        }
        stage.swing(at: s.t, hitting: s.phase == .hit)
        swing = s

        // The camera leans in on the toss and goes with the ball.
        let wide = stage.framing(.net).0
        let contact = stage.swingContact
        let tight = CameraShot(position: [contact.x - 2.6, 1.15, contact.z + 4.9], target: contact - [0.35, 0.75, 0], fov: 42)
        var shot = reduceMotion ? wide : wide.mixed(tight, Curve.smooth(s.t, 0.5, T))
        if s.phase == .hit, !reduceMotion {
            let follow = CameraShot(position: [-4.2, 1.9, 6.4], target: [1.9, 1.0, -0.4], fov: 54)
            shot = shot.mixed(follow, Curve.out(s.t - T, 0, 0.34))
            let since = s.t - T - StoryStage.flightSeconds
            if since > 0 { shot.target.y += sinf(Float(since) * 70) * 0.10 * expf(-Float(since) * 9) }
        }
        stage.apply(shot)

        let show = s.phase == .toss && s.t > 0.35
        if show, let at = ScreenProjector(shot: shot, size: size).point(contact) {
            let off = abs(T - s.t)
            let green = off <= (s.waits ? 0.1 : Tuning.perfectWindow)
            let r = HUDModel.RingState(center: at, progress: min(max((T - s.t) / HUDModel.ringLead, -0.25), 1), perfect: green,
                                       opacity: s.t <= T ? 1 : max(0, 1 - (s.t - T) / Tuning.earlyLateWindow))
            if ring != r { ring = r }
        } else if ring != nil {
            ring = nil
        }
        let words: String? = switch s.phase {
        case .ready: s.misses == 0 ? "TAP TO TOSS" : "TAP TO TOSS AGAIN"
        case .toss: s.waits ? (ring?.perfect == true ? "NOW. TAP!" : "WAIT FOR GREEN…") : s.t > 0.35 ? "TAP ON GREEN" : nil
        default: nil
        }
        if prompt != words { prompt = words }
        if s.phase == .hit, s.t > T + StoryStage.flightSeconds + 0.7 { next() }
    }

    // MARK: The clubhouse

    private func touchHall(_ p: CGPoint) {
        guard let stage else { return }
        let view = ScreenProjector(shot: stage.shot, size: size)
        for id in Mission.ID.allCases {
            let c = StoryStage.bannerSpot(id)
            let w = BannerArt.width / 2, h = BannerArt.height / 2
            guard let a = view.point(c + [-w, h, 0]), let b = view.point(c + [w, -h, 0]) else { continue }
            if CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).insetBy(dx: -4, dy: -6).contains(p) { return onBanner(id) }
        }
        if let head = view.point([Self.homeSpot.x, 1.9, Self.homeSpot.y]), let foot = view.point([Self.homeSpot.x, 0, Self.homeSpot.y]),
           CGRect(x: head.x - 46, y: head.y - 10, width: 92, height: foot.y - head.y + 20).contains(p) {
            stage.setAct(.cheer, of: .hero)
            cheerUntil = now + 1.3
            sounds.play([.crowd(level: 0.3)])
            haptics?.play([Haptics.Pulse(style: .medium, intensity: 0.7)])
        }
    }

    // MARK: Every frame

    private func frame() {
        let clock = CACurrentMediaTime()
        let dt = min(max(clock - (lastFrame ?? clock), 0), 0.1)
        lastFrame = clock
        now += dt
        sounds.keepUp()
        music.keepUp()
        guard let stage, let view else { return }
        if view.bounds.size != size { size = view.bounds.size }
        if !later.isEmpty {
            for l in later where l.at <= now { sounds.play(l.cues) }
            later.removeAll { $0.at <= now }
        }
        if let f = flashAt {
            let u = (now - f) / 0.5
            flash = u < 1 ? (reduceMotion ? 0.3 : 0.9) * (1 - u) : 0
            if u >= 1 { flashAt = nil }
        }
        if swing != nil {
            runSwing(dt)
        } else {
            runBeat()
            if let shots, swing == nil { stage.apply(drifting(shots)) }
        }
        if case .clubhouse = room, let until = cheerUntil, now > until {
            stage.setAct(.holdBall, of: .hero)
            cheerUntil = nil
        }
        if let spun = spunAt {
            // Round once, for the number on the back, and settle.
            let u = reduceMotion ? 1 : Curve.smooth(now - spun, 0, 1.5)
            stage.heroTurn = u * 2 * .pi
            if u >= 1 { spunAt = nil; stage.heroTurn = 0 }
        }
        stage.frame(time: now, dt: dt)
        if light == .dark, let p = stage.places[.hero], size.width > 0,
           let at = ScreenProjector(shot: stage.shot, size: size).point([p.x, 1.2, p.y]) {
            let u = UnitPoint(x: (at.x / size.width * 200).rounded() / 200, y: (at.y / size.height * 200).rounded() / 200)
            if u != lamp { lamp = u }
        }
    }

    /// A slow push in, or in a room, a slow sway.
    private func drifting(_ s: (CameraShot, CameraShot)) -> CameraShot {
        if case .scene = room {
            let u = Float(1 - exp(-(now - beatStart) / 3.2))
            return s.0.mixed(s.1, u)
        }
        guard !reduceMotion else { return s.0 }
        var shot = s.0
        let t = Float(now)
        shot.position += [sinf(t * 0.21) * 0.16, sinf(t * 0.17) * 0.05, 0]
        shot.target += [sinf(t * 0.13) * 0.05, 0, 0]
        return shot
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// The stage on screen.
struct StoryARView: UIViewRepresentable {
    let host: StoryHost
    let hero: Hero

    func makeUIView(context: Context) -> CourtARView {
        let view = CourtARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        host.attach(view, hero: hero)
        return view
    }

    func updateUIView(_ view: CourtARView, context: Context) {}
}
