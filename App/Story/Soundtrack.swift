import AVFoundation
import QuartzCore
import SpikeCore

/// The story's music: short loops synthesized at launch like the rest of the sound, and off with the
/// "Music" switch. Quiet, low and built around the crowd's own stomp and clap.
@MainActor
final class Soundtrack {
    enum Loop: String, CaseIterable, Sendable {
        /// An empty gym at night: a slow chord and a few far-off notes.
        case night
        /// The clubhouse: the same tune, with a pulse.
        case home
        /// Stomp, stomp, clap.
        case stomp
        /// Sloane's across the net.
        case showdown
    }

    let engine = AVAudioEngine()
    private let nodes = [AVAudioPlayerNode(), AVAudioPlayerNode()]
    private var front = 0
    private(set) var playing: Loop?
    private var wanted: Loop?
    /// Started, and not stopped since: iOS may have stopped the engine meanwhile (`Sounds.keepUp`).
    private var isWanted = false
    private var isRunning: Bool { isWanted && engine.isRunning }
    private var triedAt = -Double.infinity
    private var fade: Task<Void, Never>?
    nonisolated static let level: Float = 0.5

    /// Rendered once a launch, off the main thread.
    private static let rendered: Task<[Loop: [Float]], Never> = Task.detached(priority: .utility) {
        Dictionary(uniqueKeysWithValues: Loop.allCases.map { ($0, Score.render($0)) })
    }

    func start() {
        guard !isWanted else { return }
        isWanted = true
        let format = AVAudioFormat(standardFormatWithSampleRate: Synth.rate, channels: 1)!
        for n in nodes where n.engine == nil {
            engine.attach(n)
            engine.connect(n, to: engine.mainMixerNode, format: format)
            n.volume = 0
        }
        run()
    }

    private func run() {
        triedAt = CACurrentMediaTime()
        try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard (try? engine.start()) != nil else { return }
        refreshVolume()
        if let wanted { play(wanted) }
    }

    /// Starts the music again after a call, or when headphones came or went.
    func keepUp() {
        guard isWanted, !engine.isRunning, CACurrentMediaTime() - triedAt >= 1 else { return }
        fade?.cancel()
        for n in nodes { n.stop() }
        playing = nil
        run()
    }

    func stop() {
        fade?.cancel()
        for n in nodes { n.stop() }
        engine.stop()
        isWanted = false
        playing = nil
    }

    /// Crosses over to `loop`.
    func play(_ loop: Loop) {
        wanted = loop
        guard isRunning, playing != loop else { return }
        playing = loop
        fade?.cancel()
        fade = Task { [weak self] in
            let all = await Self.rendered.value
            guard let samples = all[loop], !Task.isCancelled else { return }
            await self?.cross(to: samples)
        }
    }

    /// `samples` on `node`, round and round.
    private func loop(_ samples: [Float], on node: AVAudioPlayerNode) {
        let format = AVAudioFormat(standardFormatWithSampleRate: Synth.rate, channels: 1)!
        guard isRunning, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        b.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        node.stop()
        node.scheduleBuffer(b, at: nil, options: .loops)
        node.play()
    }

    private func cross(to samples: [Float]) async {
        let old = nodes[front]
        front = 1 - front
        let new = nodes[front]
        loop(samples, on: new)
        let from = old.volume
        for i in 1...20 {
            do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
            let k = Float(i) / 20
            new.volume = Self.level * k
            old.volume = from * (1 - k)
        }
        old.stop()
    }

    /// The volume and the switch, read now.
    func refreshVolume() {
        let v = FeelSettings.isOn(.music) ? FeelSettings.effectiveVolume() : 0
        if engine.mainMixerNode.outputVolume != v { engine.mainMixerNode.outputVolume = v }
    }
}

/// The loops as samples. Every sound that runs past the end comes round again at the start, so they
/// loop without a seam.
enum Score {
    static func render(_ loop: Soundtrack.Loop) -> [Float] {
        switch loop {
        case .night: return night(pulse: false)
        case .home: return night(pulse: true)
        case .stomp: return groove(bpm: 94, bass: [(0, 33), (1.5, 33), (3, 36), (4, 38), (5.5, 38), (7, 31)],
                                   tune: [(0, 69), (0.5, 72), (1.5, 74), (2.5, 72), (4, 69), (4.5, 67), (5.5, 69), (6.5, 64)], drive: 0.6)
        case .showdown: return groove(bpm: 106, bass: [(0, 33), (0.5, 33), (1.5, 33), (2, 34), (3, 33), (4, 33), (4.5, 33), (5.5, 33), (6, 31), (7, 32)],
                                      tune: [(0, 57), (3.5, 58), (4, 57), (7, 56)], drive: 1)
        }
    }

    private static func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

    private static func mix(_ out: inout [Double], at seconds: Double, length: Double, _ f: (Double) -> Double) {
        let n = out.count, start = Int(seconds * Synth.rate), count = Int(length * Synth.rate)
        for i in 0..<count {
            let tail = min(1, Double(count - i) / 400)
            out[(start + i) % n] += f(Double(i) / Synth.rate) * tail
        }
    }

    private static func finished(_ x: [Double], peak: Float) -> [Float] {
        // A pass of the filter first, so its start matches its end.
        var lp = Synth.LowPass(3200)
        for v in x.suffix(4000) { _ = lp(v) }
        return Synth.normalized(x.map { Float(tanh(lp($0))) }, peak: peak)
    }

    /// Am9, Fmaj7: sixteen slow beats, with a music-box line far away.
    private static func night(pulse: Bool) -> [Float] {
        let beat = 60.0 / 80, seconds = 16 * beat
        var out = [Double](repeating: 0, count: Int(seconds * Synth.rate))
        let chords: [[Double]] = [[45, 52, 59, 60, 64], [41, 48, 55, 57, 64]]
        for (i, chord) in chords.enumerated() {
            for (k, midi) in chord.enumerated() {
                let f = hz(midi)
                mix(&out, at: Double(i) * 8 * beat, length: 10 * beat) { t in
                    let swell = min(t / 1.8, 1) * min(max(10 * beat - t, 0) / 2.2, 1)
                    return 0.09 * swell * (sin(2 * .pi * f * t) + 0.35 * sin(2 * .pi * f * 2.003 * t)) * (0.85 + 0.15 * sin(2 * .pi * 0.21 * t + Double(k)))
                }
            }
        }
        for (b, midi) in [(2.0, 76.0), (3, 79), (5, 74), (9.5, 72), (11, 76), (13, 71)] {
            mix(&out, at: b * beat, length: 2.4) { t in
                0.07 * (sin(2 * .pi * hz(midi) * t) + 0.3 * sin(2 * .pi * hz(midi) * 3.01 * t) * exp(-6 * t)) * exp(-2.1 * t)
            }
        }
        if pulse {
            for b in 0..<16 {
                if b.isMultiple(of: 2) { mix(&out, at: Double(b) * beat, length: 0.3) { 0.42 * Synth.thump($0, from: 110, to: 48, decay: 12) } }
                let root = b < 8 ? 45.0 : 41
                for off in [0.0, 0.5] {
                    mix(&out, at: (Double(b) + off) * beat, length: 0.28) { t in
                        0.10 * sin(2 * .pi * hz(root - (off == 0 ? 0 : -12)) * t) * exp(-9 * t)
                    }
                }
            }
        }
        return finished(out, peak: 0.55)
    }

    /// Two bars of the stands: stomp, stomp, clap, under a bass and a short tune.
    private static func groove(bpm: Double, bass: [(Double, Double)], tune: [(Double, Double)], drive: Double) -> [Float] {
        let beat = 60 / bpm
        var out = [Double](repeating: 0, count: Int(8 * beat * Synth.rate))
        for bar in 0..<4 {
            let at = Double(bar) * 2
            for b in [0, 0.5] { mix(&out, at: (at + b) * beat, length: 0.36) { 0.95 * Synth.thump($0, from: 120, to: 46, decay: 11) } }
            for k in 0..<4 {
                // A few pairs of hands, not quite together.
                var noise = Synth.Noise(seed: UInt64(bar * 7 + k + 3))
                var lp = Synth.LowPass(2100), hp = Synth.LowPass(650)
                mix(&out, at: (at + 1) * beat + Double(k) * 0.009, length: 0.2) { t in
                    let x = lp(noise.next())
                    return 0.75 * (x - hp(x)) * exp(-26 * t)
                }
            }
        }
        for (b, midi) in bass {
            mix(&out, at: b * beat, length: 0.5) { t in
                let f = hz(midi)
                var s = 0.0
                for h in 1...5 { s += sin(2 * .pi * f * Double(h) * t) / Double(h) }
                return 0.30 * s * min(t / 0.005, 1) * exp(-(4.5 - drive) * t)
            }
        }
        for (b, midi) in tune {
            mix(&out, at: b * beat, length: 0.7) { t in
                let f = hz(midi)
                return 0.13 * (sin(2 * .pi * f * t) + 0.5 * sin(4 * .pi * f * t) + 0.25 * sin(6 * .pi * f * t)) * min(t / 0.004, 1) * exp(-5 * t)
            }
        }
        return finished(out, peak: 0.62)
    }
}
