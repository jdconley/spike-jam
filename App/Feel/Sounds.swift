import AVFoundation
import QuartzCore
import SpikeCore

/// Placeholder sound until plan 8's real audio: ball, net, floor and crowd cues and the referee's
/// whistle, synthesized at launch, and sneaker squeaks recorded in a gym (CC0, `App/Audio`, see
/// CREDITS.md), all played through `AVAudioEngine`. The session is `.ambient`, so it mixes with
/// the player's music and follows the silent switch.
///
/// While slow time runs, the hum, the ball and the crowd sound a little lower and softer (`dip`).
///
/// Nothing ambient is allowed to hiss: the crowd and the floor and net noises are low-passed, and a
/// test holds their high-frequency energy down (playtest 5 heard the old white-noise crowd bed as
/// scratching).
@MainActor
final class Sounds {
    /// The referee's whistle.
    enum Whistle: Equatable, Sendable {
        /// A short, sharp blast: the rally is over.
        case rallyEnd
        /// Authorization to serve.
        case serve
        /// A long blast: match point is won.
        case matchEnd
    }

    /// Who's babbling in an argument with the referee.
    enum Voice: String, CaseIterable, Sendable {
        /// The player who stormed over: high and fast.
        case player
        /// A teammate backing them up.
        case teammate
        /// The first referee: low and calm.
        case referee
        /// The second referee or a line judge.
        case official
    }

    /// One cue.
    enum Cue: Equatable, Sendable {
        /// A pass, dig, serve, attack or block, `power` 0...1.
        case ball(power: Float)
        /// A set: a soft, high touch.
        case set
        /// The ball into the net.
        case net
        /// The ball hitting the floor.
        case floor
        /// The crowd reacting, `level` 0...1.
        case crowd(level: Float)
        /// A bright ding: the local player timed a touch perfectly.
        case perfect
        case combo(Int)
        /// Your combo set your team on fire: flames catching.
        case ignite
        /// The first referee's whistle.
        case whistle(Whistle)
        /// A sneaker on the hardwood, `volume` 0...1 (`Squeaks.volume`).
        case squeak(volume: Float)
        /// Cartoon gibberish for one speech bubble.
        case babble(Voice)
        /// The censor bleep over fake cursing.
        case bleep
        /// The crowd going "ooooh" (a yellow card).
        case ooh
        /// A big play: time slowing down.
        case whoosh
        /// Its thump.
        case boom
        /// A slammed ball squashing on the floor, and flying off.
        case smack
        case fly
        /// Its effect's own sound.
        case effect(EffectID)

        /// It dips with slow time: the ball's, the floor's and the crowd's sounds. The referee's, the
        /// shoes', an argument's and the ding for a perfect touch don't.
        var dips: Bool {
            switch self {
            case .ball, .set, .net, .floor, .crowd, .ooh, .whoosh, .boom, .smack, .fly, .effect: true
            case .perfect, .combo, .ignite, .whistle, .squeak, .babble, .bleep: false
            }
        }

        /// The settings group that turns it on and off.
        var group: SoundGroup {
            switch self {
            case .ball, .set, .perfect, .combo, .ignite: .ball
            case .net, .floor: .netFloor
            case .crowd: .crowd
            case .whistle: .whistle
            case .squeak: .squeaks
            case .babble, .bleep: .argument
            case .ooh: .crowd
            case .whoosh, .boom, .smack, .fly, .effect: .bigPlays
            }
        }
    }

    /// `cues` without the groups the player turned off.
    static func filter(_ cues: [Cue], enabled: Set<SoundGroup>) -> [Cue] {
        cues.filter { enabled.contains($0.group) }
    }

    /// The cues `events` call for. With `ownership`, the local player's perfect touches ding.
    /// Every rally ends on the whistle; the one that wins the match ends on a long one.
    static func cues(for events: [FeltEvent], ownership: HumanOwnership? = nil) -> [Cue] {
        var out: [Cue] = []
        for e in events {
            switch e.event {
            case .judged(let id, .perfect) where ownership?.window(id) != nil:
                out.append(.perfect)
            case .served:
                out.append(.ball(power: TouchPower.of(.serve, incoming: e.incoming, outgoing: e.outgoing)))
            case .touched(let kind, _, _):
                out.append(kind == .set ? .set : .ball(power: TouchPower.of(kind, incoming: e.incoming, outgoing: e.outgoing)))
            case .erred(_, _, let error) where error == .net:
                out.append(.net)
            case .point(_, let reason):
                out.append(.floor)
                out.append(.whistle(.rallyEnd))
                let big = reason == .kill || reason == .ace || reason == .block
                out.append(.crowd(level: big ? 1 : 0.45))
            case .matchWon:
                if let i = out.lastIndex(of: .whistle(.rallyEnd)) {
                    out[i] = .whistle(.matchEnd)
                } else {
                    out.append(.whistle(.matchEnd))
                }
            default:
                break
            }
        }
        return out
    }

    /// How far down pitch and level go as time stops.
    nonisolated static let lowestPitch: Float = 0.84
    nonisolated static let lowestLevel: Float = 0.68

    /// The pitch (with the speed) and the level of what dips, with time running at `rate`.
    nonisolated static func dip(rate: Double) -> (pitch: Float, level: Float) {
        let slow = Float(1 - min(max(rate, 0), 1))
        return (1 - (1 - lowestPitch) * slow, 1 - (1 - lowestLevel) * slow)
    }

    static let sampleRate = Synth.rate
    /// Rubber chirps to pick from, so repeats don't sound the same.
    /// The recorded squeaks in the app bundle, picked at random so repeats differ.
    static let squeakFiles = ["squeak-1", "squeak-2", "squeak-3"]

    let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: Sounds.sampleRate, channels: 1)!
    private var voices: [AVAudioPlayerNode] = []
    private var nextVoice = 0
    /// What dips with slow time goes through these: the hum, the ball and the crowd.
    private var dipVoices: [AVAudioPlayerNode] = []
    private var nextDipVoice = 0
    private let dipMixer = AVAudioMixerNode()
    private let dipPitch = AVAudioUnitVarispeed()
    private let bed = AVAudioPlayerNode()
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var rng = SystemRandomNumberGenerator()
    /// Started, and not stopped since: iOS may have stopped the engine meanwhile.
    private var isWanted = false
    var isRunning: Bool { isWanted && engine.isRunning }
    private var triedAt = -Double.infinity

    /// Every cue but the big plays', made ready once for the whole app, off the main thread: the first screen
    /// doesn't wait for them.
    private static let samples = Task.detached(priority: .userInitiated) { synthesized }
    private static var made: [String: AVAudioPCMBuffer] = [:]

    init() {
        if Self.made.isEmpty {
            Task { [weak self] in
                let samples = await Self.samples.value
                if Self.made.isEmpty { Self.make(samples) }
                self?.takeMade()
            }
        } else {
            takeMade()
        }
    }

    /// Its cues are made.
    var isReady: Bool { Sounds.synthesized.keys.allSatisfy { buffers[$0] != nil } }

    private static func make(_ samples: [String: [Float]]) {
        for (name, x) in samples { made[name] = buffer(x) }
        for name in squeakFiles { made[name] = recording(name) }
    }

    private func takeMade() {
        buffers.merge(Self.made) { $1 }
        if isRunning { hum() }
    }

    /// Starts the engine and the crowd hum. Silent (and harmless) if audio isn't available.
    func start() {
        guard !isWanted else { return }
        isWanted = true
        if voices.isEmpty {
            engine.attach(dipMixer)
            engine.attach(dipPitch)
            engine.connect(dipMixer, to: dipPitch, format: format)
            engine.connect(dipPitch, to: engine.mainMixerNode, format: format)
            func voice(into mixer: AVAudioMixerNode) -> AVAudioPlayerNode {
                let node = AVAudioPlayerNode()
                engine.attach(node)
                engine.connect(node, to: mixer, format: format)
                return node
            }
            voices = (0..<8).map { _ in voice(into: engine.mainMixerNode) }
            dipVoices = (0..<8).map { _ in voice(into: dipMixer) }
            engine.attach(bed)
            engine.connect(bed, to: dipMixer, format: format)
        }
        run()
    }

    private func run() {
        triedAt = CACurrentMediaTime()
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        engine.mainMixerNode.outputVolume = FeelSettings.effectiveVolume()
        guard (try? engine.start()) != nil else { return }
        // A voice's first play takes a while: not in the middle of a rally.
        for v in voices + dipVoices { v.play() }
        hum()
    }

    /// The crowd between rallies, round and round.
    private func hum() {
        guard let b = buffers["bed"] else { return }
        bed.stop()
        bed.volume = FeelSettings.isOn(.crowd) ? 0.35 : 0
        bed.scheduleBuffer(b, at: nil, options: .loops)
        bed.play()
    }

    /// iOS stops the engine for a call, and when headphones come or go. Starts it again: true when there's
    /// sound. It tries once a second at most, as a try holds up the frame.
    @discardableResult
    func keepUp() -> Bool {
        guard isWanted else { return false }
        guard !engine.isRunning else { return true }
        guard CACurrentMediaTime() - triedAt >= 1 else { return false }
        for v in voices + dipVoices { v.stop() }
        run()
        return engine.isRunning
    }

    /// The big plays' sounds, made once for every match, while the first one's first serve is on its way.
    private static let bigPlaySamples = Task.detached(priority: .utility) { Synth.bigPlays() }
    private static var bigPlayBuffers: [String: AVAudioPCMBuffer] = [:]

    /// Has the big plays' sounds made ready.
    func prepareBigPlays() {
        guard buffers[Synth.boomName] == nil else { return }
        Task { [weak self] in
            for (name, samples) in await Self.bigPlaySamples.value {
                guard let self else { return }
                let b = Self.bigPlayBuffers[name] ?? Self.buffer(samples)
                Self.bigPlayBuffers[name] = b
                buffers[name] = b
            }
        }
    }

    func stop() {
        guard isWanted else { return }
        isWanted = false
        bed.stop()
        for v in voices + dipVoices { v.stop() }
        engine.stop()
    }

    /// What the dipping sounds play at now.
    var dipped: (pitch: Float, level: Float) { (dipPitch.rate, dipMixer.outputVolume) }

    /// Plays `cues`, less the groups turned off in the settings (read now, so a change mid-match
    /// takes at once), at the master volume. Time runs at `rate`.
    func play(_ cues: [Cue], rate: Double = 1) {
        guard keepUp() else { return }
        let enabled = FeelSettings.enabled()
        let volume = FeelSettings.effectiveVolume()
        if engine.mainMixerNode.outputVolume != volume { engine.mainMixerNode.outputVolume = volume }
        let hum: Float = enabled.contains(.crowd) ? 0.35 : 0
        if bed.volume != hum { bed.volume = hum }
        let dip = Self.dip(rate: rate)
        if dipPitch.rate != dip.pitch { dipPitch.rate = dip.pitch }
        if dipMixer.outputVolume != dip.level { dipMixer.outputVolume = dip.level }
        for cue in Self.filter(cues, enabled: enabled) {
            func voice(_ name: String, volume: Float) { self.voice(name, volume: volume, dips: cue.dips) }
            switch cue {
            case .ball(let power):
                voice(power > 0.55 ? "hitHard" : "hitSoft", volume: 0.45 + 0.55 * power)
            case .set:
                voice("set", volume: 0.6)
            case .net:
                voice("net", volume: 0.8)
            case .floor:
                voice("floor", volume: 0.75)
            case .crowd(let level):
                voice("crowd", volume: 0.3 + 0.55 * level)
            case .combo(let count):
                voice("combo-\(min(max(1, count), 6))", volume: 0.52)
            case .ignite:
                voice("ignite", volume: 0.7)
            case .perfect:
                voice("perfect", volume: 0.5)
            case .whistle(let w):
                switch w {
                case .rallyEnd: voice("whistleShort", volume: 0.42)
                case .serve: voice("whistleServe", volume: 0.36)
                case .matchEnd: voice("whistleLong", volume: 0.45)
                }
            case .squeak(let volume):
                guard volume > 0.01 else { continue }
                // Well under the ball (0.45...1).
                let name = Self.squeakFiles.randomElement(using: &rng) ?? "squeak-1"
                voice(name, volume: 0.4 * volume * Float.random(in: 0.85...1, using: &rng))
            case .babble(let v):
                voice("babble-\(v.rawValue)-\(Int.random(in: 0..<Synth.babbleVariants, using: &rng))", volume: 0.55)
            case .bleep:
                voice("bleep", volume: 0.3)
            case .ooh:
                voice("ooh", volume: 0.75)
            case .whoosh:
                voice(Synth.whooshName, volume: 0.6)
            case .boom:
                voice(Synth.boomName, volume: 0.8)
            case .smack:
                voice(Synth.smackName, volume: 0.85)
            case .fly:
                voice(Synth.flyName, volume: 0.6)
            case .effect(let e):
                voice(Synth.name(e), volume: 0.6)
            }
        }
    }

    private func voice(_ name: String, volume: Float, dips: Bool) {
        guard let b = buffers[name], !voices.isEmpty else { return }
        let node: AVAudioPlayerNode
        if dips {
            node = dipVoices[nextDipVoice]
            nextDipVoice = (nextDipVoice + 1) % dipVoices.count
        } else {
            node = voices[nextVoice]
            nextVoice = (nextVoice + 1) % voices.count
        }
        node.volume = volume
        node.scheduleBuffer(b, at: nil, options: .interrupts)
        node.play()
    }

    /// A recording from the app bundle, in the engine's format (mono, 44.1 kHz, float).
    static func recording(_ name: String) -> AVAudioPCMBuffer? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "caf"),
              let file = try? AVAudioFile(forReading: url),
              file.processingFormat.channelCount == 1, file.processingFormat.sampleRate == sampleRate,
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buf)) != nil
        else { return nil }
        return buf
    }

    private static func buffer(_ samples: [Float]) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buf.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return buf
    }

    // MARK: Synthesis

    /// Every cue's samples by name, rendered once per launch.
    nonisolated static let synthesized: [String: [Float]] = Synth.all()
}

/// The placeholder sounds, as plain sample arrays (mono, `Sounds.sampleRate`).
enum Synth {
    static let rate: Double = 44_100
    /// Takes of each argument voice, so two bubbles don't babble alike.
    static let babbleVariants = 3

    static func all() -> [String: [Float]] {
        var out: [String: [Float]] = [
            // The ball: unchanged since plan 5 (JD: "the ball noise is fine").
            "hitSoft": render(0.14) { t in thump(t, from: 150, to: 95, decay: 30) + 0.25 * click(t) },
            "hitHard": render(0.16) { t in thump(t, from: 190, to: 80, decay: 24) + 0.6 * click(t) },
            "perfect": render(0.22) { t in
                0.35 * (sin(2 * .pi * 1320 * t) + 0.5 * sin(2 * .pi * 1980 * t)) * exp(-16 * t)
            },
            "set": render(0.07) { t in 0.5 * sin(2 * .pi * 520 * t) * exp(-60 * t) + 0.15 * click(t) },
            "net": net(),
            "floor": floor(),
            "crowd": crowd(),
            "bed": bed(),
            "whistleShort": whistle(blast: 0.3),
            "whistleServe": whistle(blast: 0.42),
            "whistleLong": whistle(blast: 1.15),
            "bleep": render(0.38) { t in 0.5 * sin(2 * .pi * 1000 * t) * min(t / 0.01, 1) },
            "ooh": ooh(),
            "ignite": ignite(),
        ]
        // Climb a major pentatonic scale as the player strings touches together.
        for (index, frequency) in [440.0, 493.88, 554.37, 659.25, 739.99, 880.0].enumerated() {
            out["combo-\(index + 1)"] = render(0.25) { t in
                let phase = 2 * Double.pi * frequency * t
                let bell = sin(phase) + 0.38 * sin(2 * phase) + 0.18 * sin(3 * phase)
                return 0.45 * bell * exp(-15 * t)
            }
        }
        for v in Sounds.Voice.allCases {
            for k in 0..<babbleVariants { out["babble-\(v.rawValue)-\(k)"] = babble(v, seed: UInt64(k * 31 + v.rawValue.count)) }
        }
        return out
    }

    /// High-frequency energy: the power of the first difference over the power of the signal.
    /// About 2 for white noise, 0.5 for the old 4-sample-averaged crowd, (2πf/rate)² for a sine.
    static func hissiness(_ x: [Float]) -> Double {
        var diff = 0.0, power = 0.0
        for i in 1..<x.count {
            let d = Double(x[i] - x[i - 1])
            diff += d * d
            power += Double(x[i]) * Double(x[i])
        }
        return power > 0 ? diff / power : 0
    }

    // MARK: Building blocks

    /// `seconds` of `f(t)`, with a few milliseconds of fade at the end so nothing clicks off.
    static func render(_ seconds: Double, _ f: (Double) -> Double) -> [Float] {
        let n = Int(seconds * rate)
        let fade = Int(0.004 * rate)
        return (0..<n).map { i in
            let tail = min(1, Double(n - i) / Double(fade))
            return Float(max(-1, min(1, f(Double(i) / rate) * tail)))
        }
    }

    /// Scales `x` so its loudest sample is `peak`.
    static func normalized(_ x: [Float], peak: Float) -> [Float] {
        let m = x.map(abs).max() ?? 0
        guard m > 0 else { return x }
        return x.map { $0 * peak / m }
    }

    /// The coefficient of a one-pole low-pass at `hz`.
    static func pole(_ hz: Double) -> Double { 1 - exp(-2 * .pi * hz / rate) }

    /// A one-pole low-pass, run sample by sample.
    struct LowPass {
        var a: Double
        var y = 0.0
        init(_ hz: Double) { a = pole(hz) }
        mutating func callAsFunction(_ x: Double) -> Double {
            y += a * (x - y)
            return y
        }
    }

    /// A small deterministic noise source (SplitMix64).
    struct Noise {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        /// −1...1.
        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Double(z >> 11) / Double(1 << 52) - 1
        }
        mutating func range(_ r: ClosedRange<Double>) -> Double { r.lowerBound + (next() + 1) / 2 * (r.upperBound - r.lowerBound) }
    }

    /// A sine sweeping down from `from` to `to` Hz, decaying: the body of a hit.
    static func thump(_ t: Double, from: Double, to: Double, decay: Double) -> Double {
        let k = 25.0
        let phase = 2 * .pi * (to * t + (from - to) * (1 - exp(-k * t)) / k)
        return 0.8 * sin(phase) * exp(-decay * t)
    }

    /// A few milliseconds of noise: the slap of a hand on the ball.
    static func click(_ t: Double) -> Double { hash(t) * exp(-260 * t) }

    /// Repeatable white noise from the sample time (the ball hits' click).
    static func hash(_ t: Double) -> Double {
        var x = UInt64(truncatingIfNeeded: Int((t * rate).rounded())) &* 0x9E37_79B9_7F4A_7C15
        x ^= x >> 31
        x = x &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 29
        return Double(x % 20_001) / 10_000 - 1
    }

    // MARK: Ambient

    /// The ball off the hardwood: a low thump and a dull, low-passed slap.
    static func floor() -> [Float] {
        var noise = Noise(seed: 11)
        var lp1 = LowPass(1300), lp2 = LowPass(1300)
        let x = render(0.16) { t in
            let slap = lp2(lp1(noise.next())) * exp(-55 * t)
            return 0.75 * thump(t, from: 175, to: 105, decay: 28) + 1.6 * slap
        }
        return normalized(x, peak: 0.85)
    }

    /// Fire catching: a low "fwoomp" of air that swells and rolls off, with a fifth climbing over it.
    static func ignite() -> [Float] {
        var noise = Noise(seed: 41)
        var lp1 = LowPass(520), lp2 = LowPass(520)
        var phase = 0.0
        let x = render(0.75) { t in
            let swell = min(t / 0.09, 1) * exp(-4.2 * max(t - 0.09, 0))
            let roar = lp2(lp1(noise.next())) * (0.8 + 0.2 * sin(2 * .pi * 17 * t))
            phase += 2 * .pi * (330 + 330 * min(t / 0.22, 1)) / rate
            let climb = (sin(phase) + 0.5 * sin(1.5 * phase)) * min(t / 0.03, 1) * exp(-6 * t)
            return 3 * roar * swell + 0.28 * climb + 0.6 * thump(t, from: 120, to: 60, decay: 14)
        }
        return normalized(x, peak: 0.8)
    }

    /// The ball into the net: the mesh rustling (low-passed, wobbling at the cord's 38 Hz) over
    /// a low thud of the cable.
    static func net() -> [Float] {
        var noise = Noise(seed: 23)
        var lp1 = LowPass(750), lp2 = LowPass(750)
        let x = render(0.36) { t in
            let rustle = lp2(lp1(noise.next())) * (0.6 + 0.4 * sin(2 * .pi * 38 * t))
            return (2.2 * rustle + 0.35 * sin(2 * .pi * 70 * t)) * exp(-8 * t)
        }
        return normalized(x, peak: 0.8)
    }

    /// The crowd going up: a dozen voices shouting "yeah" (harmonic stacks shaped by an "ah"
    /// vowel's formants, pitches rising then falling), over the low roar of the rest of the
    /// arena. Everything sits below ~2 kHz: warm, no hiss.
    static func crowd() -> [Float] {
        let seconds = 1.6
        let n = Int(seconds * rate)
        var out = [Double](repeating: 0, count: n)
        var rng = Noise(seed: 97)
        /// The "ah" vowel: formants near 750 and 1150 Hz.
        func vowel(_ f: Double) -> Double {
            0.12 + exp(-pow((f - 750) / 260, 2)) + 0.6 * exp(-pow((f - 1150) / 300, 2))
        }
        for _ in 0..<12 {
            let f0 = rng.range(150...320)
            let onset = rng.range(0...0.14)
            let rise = rng.range(1.08...1.25)
            let vibRate = rng.range(4.5...6.5)
            let level = rng.range(0.6...1)
            var phase = 0.0
            let start = Int(onset * rate)
            for i in start..<n {
                let t = Double(i - start) / rate
                // Up over a quarter second, then sagging as the shout tails off.
                let contour = 1 + (rise - 1) * min(t / 0.25, 1) - 0.12 * max(t - 0.3, 0)
                let f = f0 * contour * (1 + 0.015 * sin(2 * .pi * vibRate * t))
                phase += 2 * .pi * f / rate
                let env = min(t / 0.07, 1) * exp(-1.9 * max(t - 0.25, 0))
                var s = 0.0
                for k in 1...8 {
                    s += vowel(Double(k) * f) / Double(k) * sin(Double(k) * phase)
                }
                out[i] += level * env * s
            }
        }
        // The rest of the arena: a low roar under the voices.
        var noise = Noise(seed: 5)
        var lp1 = LowPass(600), lp2 = LowPass(600), warm1 = LowPass(1900), warm2 = LowPass(1900)
        for i in 0..<n {
            let t = Double(i) / rate
            let swell = min(t / 0.15, 1) * exp(-1.6 * max(t - 0.15, 0))
            let roar = 9 * lp2(lp1(noise.next())) * swell
            out[i] = warm2(warm1(out[i] * 0.12 + roar))
        }
        let fade = Int(0.01 * rate)
        for i in (n - fade)..<n { out[i] *= Double(n - i) / Double(fade) }
        return normalized(out.map { Float($0) }, peak: 0.6)
    }

    /// The arena between rallies: a very soft, heavily low-passed hum of people, looping
    /// seamlessly (its last half second crossfades into its first). Nothing above a few hundred Hz.
    static func bed() -> [Float] {
        let loop = 4.0, overlap = 0.5
        var noise = Noise(seed: 41)
        var lp1 = LowPass(320), lp2 = LowPass(320), lp3 = LowPass(260)
        // Run the filters in before keeping anything.
        for _ in 0..<Int(0.2 * rate) { _ = lp3(lp2(lp1(noise.next()))) }
        let long = render(loop + overlap) { t in
            lp3(lp2(lp1(noise.next()))) * (0.8 + 0.2 * sin(2 * .pi * 0.5 * t))
        }
        let n = Int(loop * rate), m = Int(overlap * rate)
        var out = Array(long[0..<n])
        for i in 0..<m {
            let w = Double(i) / Double(m)
            out[i] = Float(Double(long[i]) * w + Double(long[i + n]) * (1 - w))
        }
        return normalized(out, peak: 0.25)
    }

    // MARK: Arguments

    /// Cartoon gibberish: quick pitched syllables through a vowel, like a game character talking.
    /// The player's is high, quick and rising; the referee's low and even.
    static func babble(_ voice: Sounds.Voice, seed: UInt64) -> [Float] {
        let (base, pace, rise): (Double, Double, Double) = switch voice {
        case .player: (330, 0.075, 0.5)
        case .teammate: (270, 0.085, 0.3)
        case .referee: (165, 0.11, -0.1)
        case .official: (215, 0.1, 0)
        }
        var rng = Noise(seed: 0xB0B + seed)
        let seconds = 1.5
        let n = Int(seconds * rate)
        var out = [Float](repeating: 0, count: n)
        /// Formants of a few vowels: ah, ee, oo, eh.
        let vowels: [(Double, Double)] = [(750, 1150), (300, 2200), (330, 870), (550, 1750)]
        var t0 = 0.0
        var phase = 0.0
        while t0 < seconds - 0.12 {
            let len = pace * rng.range(0.8...1.3)
            let f = base * rng.range(0.82...1.3) * (1 + rise * t0 / seconds)
            let (f1, f2) = vowels[Int(rng.range(0...3.99))]
            let start = Int(t0 * rate), count = Int(len * rate)
            for i in 0..<count where start + i < n {
                let t = Double(i) / rate
                // A little pitch bend through each syllable, like speech.
                phase += 2 * .pi * f * (1 + 0.12 * sin(.pi * t / len)) / rate
                var s = 0.0
                for k in 1...10 {
                    let fk = Double(k) * f
                    let w = exp(-pow((fk - f1) / 180, 2)) + 0.6 * exp(-pow((fk - f2) / 260, 2)) + 0.05
                    s += w / Double(k).squareRoot() * sin(Double(k) * phase)
                }
                let env = min(t / 0.008, 1) * min((len - t) / 0.025, 1)
                out[start + i] = Float(s * max(env, 0))
            }
            t0 += len + rng.range(0.01...0.05)
        }
        return normalized(out, peak: 0.7)
    }

    /// The crowd going "ooooh": voices on an "oo" sliding down, over a low murmur.
    static func ooh() -> [Float] {
        let seconds = 1.5
        let n = Int(seconds * rate)
        var out = [Double](repeating: 0, count: n)
        var rng = Noise(seed: 0x00F)
        for _ in 0..<14 {
            let f0 = rng.range(170...360)
            let onset = rng.range(0...0.12)
            var phase = 0.0
            for i in Int(onset * rate)..<n {
                let t = Double(i) / rate - onset
                let f = f0 * (1.06 - 0.16 * min(t / seconds, 1)) * (1 + 0.012 * sin(2 * .pi * 5.3 * t))
                phase += 2 * .pi * f / rate
                let env = min(t / 0.2, 1) * exp(-1.4 * max(t - 0.5, 0))
                var s = 0.0
                for k in 1...6 {
                    let fk = Double(k) * f
                    s += (exp(-pow((fk - 330) / 160, 2)) + 0.5 * exp(-pow((fk - 870) / 220, 2)) + 0.05) / Double(k) * sin(Double(k) * phase)
                }
                out[i] += env * s
            }
        }
        var lp1 = LowPass(1500), lp2 = LowPass(1500)
        let fade = Int(0.02 * rate)
        let x = out.enumerated().map { i, v in Float(lp2(lp1(v)) * min(1, Double(n - i) / Double(fade))) }
        return normalized(x, peak: 0.6)
    }

    // MARK: Officials

    /// A pea whistle: about 3 kHz, the pea's rattle wobbling its loudness and pitch at ~45 Hz,
    /// blown for `blast` seconds after a short breath.
    static func whistle(blast: Double) -> [Float] {
        let lead = 0.05
        var rattle = 0.0, phase = 0.0
        var noise = Noise(seed: 7)
        var breath = LowPass(4000)
        let x = render(lead + blast + 0.03) { t in
            let u = t - lead
            guard u >= 0 else { return 0 }
            // The pea's rate drifts: it's a ball bouncing in a chamber.
            rattle += 2 * .pi * (45 + 7 * sin(2 * .pi * 2.3 * u)) / rate
            let r = sin(rattle)
            // Pitch rises into the note as the breath builds.
            let f = 3050 * (1 - 0.05 * exp(-u / 0.025)) + 120 * r
            phase += 2 * .pi * f / rate
            let env = min(u / 0.012, 1) * min(max((blast - u) / 0.03, 0), 1) * (blast > 0.8 ? 0.85 + 0.15 * min(u / 0.3, 1) : 1)
            let tone = sin(phase) + 0.16 * sin(2 * phase) + 0.04 * sin(3 * phase)
            return env * ((0.7 + 0.3 * r) * tone + 0.05 * breath(noise.next()))
        }
        return normalized(x, peak: 0.7)
    }
}
