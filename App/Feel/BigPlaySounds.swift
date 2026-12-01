import Foundation

/// The big plays' sounds, synthesized like the rest: a low whoosh as time slows, a short thump, and one
/// sound of its own for each effect. Short, round and tuned: nothing scratches or hisses.
extension Synth {
    static let whooshName = "bigWhoosh"
    static let boomName = "bigBoom"
    static let smackName = "bigSmack"
    static let flyName = "bigFly"

    static func name(_ e: EffectID) -> String { "big-\(e.rawValue)" }

    /// All of them by name. Made off the main thread, as a match starts.
    static func bigPlays() -> [String: [Float]] {
        var out = [whooshName: whoosh(), boomName: boom(), smackName: smack(), flyName: fly()]
        for e in EffectID.allCases { out[name(e)] = effect(e) }
        return out
    }

    // MARK: Pieces

    /// A note: a sine with a little of its octave and fifth above, struck and dying away.
    private static func bell(_ t: Double, _ f: Double, _ decay: Double) -> Double {
        guard t >= 0 else { return 0 }
        let a = min(t / 0.004, 1)
        return a * exp(-decay * t) * (sin(2 * .pi * f * t) + 0.3 * sin(2 * .pi * 2 * f * t) * exp(-decay * t) + 0.12 * sin(2 * .pi * 3 * f * t) * exp(-2 * decay * t))
    }

    /// A wooden bar, rounder than a bell.
    private static func wood(_ t: Double, _ f: Double) -> Double {
        guard t >= 0 else { return 0 }
        return min(t / 0.003, 1) * (sin(2 * .pi * f * t) * exp(-9 * t) + 0.25 * sin(2 * .pi * 3.9 * f * t) * exp(-40 * t))
    }

    /// A plucked string.
    private static func pluck(_ t: Double, _ f: Double, _ decay: Double = 7) -> Double {
        guard t >= 0 else { return 0 }
        var s = 0.0
        for k in 1...5 {
            let n = Double(k)
            s += sin(2 * .pi * f * n * t) / n * exp(-decay * n * 0.6 * t)
        }
        return 0.6 * s * min(t / 0.004, 1)
    }

    /// A sine gliding from `a` to `b` Hz over `seconds`, its phase running on smoothly.
    private static func glide(_ seconds: Double, _ a: Double, _ b: Double, level: (Double) -> Double, wobble: (Double) -> Double = { _ in 0 }) -> [Float] {
        var phase = 0.0
        return render(seconds) { t in
            let k = min(t / seconds, 1)
            phase += 2 * .pi * a * pow(b / a, k) * (1 + wobble(t)) / rate
            return level(k) * (sin(phase) + 0.18 * sin(2 * phase))
        }
    }

    /// Soft air: noise through low-passes whose corner follows `hz`.
    private static func air(_ seconds: Double, seed: UInt64, hz: (Double) -> Double, level: (Double) -> Double) -> [Float] {
        var noise = Noise(seed: seed)
        var y1 = 0.0, y2 = 0.0, y3 = 0.0
        return render(seconds) { t in
            let a = pole(hz(t))
            y1 += a * (noise.next() - y1)
            y2 += a * (y1 - y2)
            y3 += a * (y2 - y3)
            return 4 * y3 * level(t / seconds)
        }
    }

    private static func mix(_ a: [Float], _ b: [Float], _ level: Float = 1) -> [Float] {
        (0..<max(a.count, b.count)).map { i in (i < a.count ? a[i] : 0) + level * (i < b.count ? b[i] : 0) }
    }

    /// Rises and falls.
    private static func hump(_ k: Double, peak: Double = 0.5) -> Double {
        let x = k < peak ? k / peak : (1 - k) / (1 - peak)
        return x * x * (3 - 2 * x)
    }

    private static func low(_ x: [Float], _ hz: Double) -> [Float] {
        var a = LowPass(hz), b = LowPass(hz)
        return x.map { Float(b(a(Double($0)))) }
    }

    // MARK: Every play's

    /// Time slowing down: low air and a low note, sinking.
    static func whoosh() -> [Float] {
        let breath = air(0.75, seed: 401, hz: { 620 - 480 * min($0 / 0.75, 1) }, level: { hump($0, peak: 0.3) })
        let note = glide(0.75, 190, 62, level: { 0.5 * hump($0, peak: 0.22) })
        return normalized(mix(breath, note), peak: 0.55)
    }

    /// The thump.
    static func boom() -> [Float] {
        normalized(render(0.4) { t in thump(t, from: 130, to: 52, decay: 9) + 0.4 * thump(t, from: 240, to: 110, decay: 26) }, peak: 0.75)
    }

    /// A rubber ball flat on a wooden floor: a deep thump, and the rubber giving.
    static func smack() -> [Float] {
        let rubber = glide(0.22, 320, 120, level: { 0.5 * min($0 / 0.03, 1) * (1 - $0) * (1 - $0) }, wobble: { 0.1 * sin(2 * .pi * 18 * $0) })
        return normalized(mix(render(0.34) { t in thump(t, from: 210, to: 62, decay: 13) + 0.35 * thump(t, from: 520, to: 260, decay: 45) }, rubber), peak: 0.78)
    }

    /// Off it goes: up and away.
    static func fly() -> [Float] {
        let body = glide(0.55, 170, 640, level: { 0.5 * hump($0, peak: 0.18) * (1 - 0.3 * $0) })
        return normalized(mix(body, air(0.55, seed: 733, hz: { 900 - 600 * min($0 / 0.55, 1) }, level: { hump($0, peak: 0.15) }), 0.7), peak: 0.6)
    }

    // MARK: The effects'

    static func effect(_ e: EffectID) -> [Float] {
        let x: [Float] = switch e {
        case .crater:
            // A rumble with rocks in it.
            mix(air(0.9, seed: 7, hz: { 260 - 170 * min($0, 0.9) }, level: { exp(-3.2 * $0) }),
                render(0.9) { t in
                    [0.02, 0.16, 0.27, 0.44].reduce(0.0) { $0 + (t > $1 ? 0.5 * thump(t - $1, from: 150, to: 70, decay: 22) : 0) }
                })
        case .comet:
            // Fire going by.
            mix(air(0.85, seed: 12, hz: { 300 + 700 * hump(min($0 / 0.85, 1), peak: 0.4) }, level: { hump($0, peak: 0.4) }),
                glide(0.85, 260, 110, level: { 0.25 * hump($0, peak: 0.35) }))
        case .comic:
            // A brassy POW.
            low(render(0.45) { t in
                let f = 196 * (1 + 0.12 * exp(-t * 22))
                let stack = (1...6).reduce(0.0) { $0 + sin(2 * .pi * f * Double($1) * t) / Double($1) }
                return 0.45 * stack * min(t / 0.008, 1) * exp(-7 * t) + thump(t, from: 170, to: 70, decay: 16)
            }, 1800)
        case .floorCam:
            glide(0.6, 520, 70, level: { 0.8 * hump($0, peak: 0.25) })
        case .confetti:
            // Two pops and a flutter of bells.
            render(0.95) { t in
                let pops = thump(t, from: 420, to: 160, decay: 30) + (t > 0.09 ? 0.8 * thump(t - 0.09, from: 480, to: 180, decay: 30) : 0)
                let notes = [784.0, 988, 1175, 1319, 1568].enumerated().reduce(0.0) { $0 + 0.16 * bell(t - 0.16 - 0.075 * Double($1.offset), $1.element, 8) }
                return pops + notes
            }
        case .feather:
            // High and soft, drifting down.
            render(1.1) { t in [1047.0, 880, 784, 659, 587].enumerated().reduce(0.0) { $0 + 0.32 * bell(t - 0.13 * Double($1.offset), $1.element, 5) } }
        case .paperPlane:
            // Up, over and down, like a slide whistle.
            glide(0.95, 420, 520, level: { 0.5 * min($0 / 0.06, 1) * min((1 - $0) / 0.15, 1) }, wobble: { 0.55 * sin(2 * .pi * ($0 / 0.95) * 1.5) })
        case .sneaky:
            // Tiptoe: plucked, up and back.
            render(0.95) { t in [147.0, 175, 208, 175, 294].enumerated().reduce(0.0) { $0 + pluck(t - 0.15 * Double($1.offset), $1.element, 9) } }
        case .bubble:
            bubbles([(0, 360), (0.13, 520), (0.22, 430), (0.33, 640), (0.42, 560), (0.55, 800)], seconds: 0.8)
        case .pinball:
            render(0.9) { t in
                [(0.0, 1047.0), (0.1, 1319), (0.2, 1047), (0.3, 1568), (0.42, 1319), (0.52, 2093)].reduce(0.0) { $0 + 0.4 * bell(t - $1.0, $1.1, 13) }
            }
        case .wobble:
            // Boing.
            glide(0.85, 210, 130, level: { 0.8 * min($0 / 0.02, 1) * (1 - $0) * (1 - $0) }, wobble: { 0.28 * sin(2 * .pi * 9.5 * $0) })
        case .ricochet:
            render(0.65) { t in
                [(0.0, 880.0), (0.07, 660), (0.14, 990), (0.21, 740), (0.28, 1108), (0.35, 831)].reduce(0.0) { $0 + 0.4 * bell(t - $1.0, $1.1 * (1 - 0.15 * max(t - $1.0, 0)), 14) }
            }
        case .brickWall:
            // Bricks down one after another, and the ball off them.
            render(0.75) { t in
                [(0.0, 150.0), (0.09, 165), (0.18, 180), (0.27, 196)].reduce(0.0) { $0 + (t >= $1.0 ? 0.7 * wood(t - $1.0, $1.1) : 0) }
                    + (t > 0.4 ? 1.1 * thump(t - 0.4, from: 220, to: 70, decay: 14) : 0)
            }
        case .giantHands:
            // Blown up like a balloon, and a pat.
            mix(glide(0.5, 130, 430, level: { 0.6 * min($0 / 0.08, 1) * min((1 - $0) / 0.1, 1) }, wobble: { 0.03 * sin(2 * .pi * 22 * $0) }),
                render(0.75) { t in t > 0.5 ? 0.9 * thump(t - 0.5, from: 300, to: 120, decay: 20) : 0 })
        case .gate:
            // A big door, not a clang.
            low(render(0.75) { t in
                let t = t - 0.16
                guard t > 0 else { return 0.12 * sin(2 * .pi * 90 * (t + 0.16)) * (0.5 + 0.5 * sin(2 * .pi * 30 * t)) }
                let ring = [98.0, 163, 247, 361].enumerated().reduce(0.0) { $0 + sin(2 * .pi * $1.element * t) * exp(-(6 + 4 * Double($1.offset)) * t) / Double($1.offset + 1) }
                return 0.7 * ring + thump(t, from: 150, to: 60, decay: 12)
            }, 1400)
        case .underNetCam:
            // A door shut upstairs: low, then a happy third.
            render(0.8) { t in thump(t, from: 120, to: 50, decay: 8) + 0.3 * (wood(t - 0.18, 392) + wood(t - 0.3, 494)) }
        case .sparks:
            render(0.7) { t in [1319.0, 1760, 1568, 2093, 1760].enumerated().reduce(0.0) { $0 + 0.26 * bell(t - 0.06 * Double($1.offset), $1.element, 12) } }
        case .glass:
            // Wet glasses, rung.
            render(0.95) { t in
                [(0.0, 1245.0), (0.05, 1661), (0.16, 1397), (0.3, 1865)].reduce(0.0) { $0 + 0.3 * bell(t - $1.0, $1.1, 6) * (1 + 0.1 * sin(2 * .pi * 6 * t)) }
            }
        case .lightning:
            // A crack, kept low, and thunder rolling off.
            mix(render(0.25) { t in thump(t, from: 500, to: 90, decay: 20) },
                air(1.1, seed: 77, hz: { 420 - 300 * min($0 / 1.1, 1) }, level: { min($0 / 0.03, 1) * exp(-3 * $0) * (0.75 + 0.25 * sin(20 * $0)) }), 1.2)
        case .bullseye:
            render(0.8) { t in wood(t, 523) + wood(t - 0.13, 659) + 1.1 * wood(t - 0.26, 784) + 0.5 * bell(t - 0.4, 1047, 6) }
        case .dizzy:
            // Round and round.
            render(0.95) { t in
                let f = 780 + 190 * sin(2 * .pi * 4.2 * t)
                return 0.4 * sin(2 * .pi * 780 * t + (190 / 4.2) * -cos(2 * .pi * 4.2 * t)) * min(t / 0.05, 1) * min((0.95 - t) / 0.2, 1) * (f > 0 ? 1 : 0)
            }
        case .campfire:
            // A ukulele chord, strummed.
            render(1.15) { t in [392.0, 494, 587, 784].enumerated().reduce(0.0) { $0 + 0.6 * pluck(t - 0.045 * Double($1.offset), $1.element, 3.2) } }
        case .skid:
            // Sliding to a stop.
            mix(glide(0.5, 620, 240, level: { 0.45 * hump($0, peak: 0.2) }, wobble: { 0.02 * sin(2 * .pi * 34 * $0) }),
                air(0.6, seed: 91, hz: { 900 - 900 * min($0 / 0.7, 0.8) }, level: { hump($0, peak: 0.25) }), 0.6)
        case .echo:
            render(1.0) { t in (0..<4).reduce(0.0) { $0 + pow(0.6, Double($1)) * bell(t - 0.17 * Double($1), 587 - 30 * Double($1), 9) } }
        case .ripple:
            bubbles([(0, 300), (0.16, 420), (0.34, 340)], seconds: 0.75)
        case .ballCam:
            mix(glide(0.6, 240, 760, level: { 0.5 * hump($0, peak: 0.45) }), air(0.6, seed: 55, hz: { 400 + 500 * $0 }, level: { hump($0, peak: 0.4) }), 0.5)
        case .pancake:
            // A flop, and a wobble.
            mix(render(0.3) { t in thump(t, from: 210, to: 80, decay: 16) + 0.5 * thump(t, from: 420, to: 200, decay: 40) },
                glide(0.5, 180, 140, level: { 0.5 * max(0, $0 - 0.1) * (1 - $0) * 4 }, wobble: { 0.2 * sin(2 * .pi * 11 * $0) }), 0.6)
        case .goldenDrip:
            mix(bubbles([(0.08, 220), (0.34, 260)], seconds: 0.8), render(0.9) { t in [330.0, 415, 494, 659].enumerated().reduce(0.0) { $0 + 0.4 * pluck(t - 0.07 * Double($1.offset), $1.element, 4) } })
        case .halo:
            // A soft choir.
            low(render(1.1) { t in
                let env = min(t / 0.16, 1) * min((1.1 - t) / 0.45, 1)
                let notes = [392.0, 494, 587, 784]
                return 0.22 * env * notes.reduce(0.0) { s, f in
                    s + sin(2 * .pi * f * t + 2.2 * sin(2 * .pi * 5.2 * t) * f / 2000) + 0.3 * sin(2 * .pi * 2 * f * t)
                }
            }, 2200)
        case .gem:
            render(0.95) { t in [1047.0, 1319, 1568, 2093].enumerated().reduce(0.0) { $0 + 0.3 * bell(t - 0.09 * Double($1.offset), $1.element, 5.5) } }
        case .ribbon:
            // A run up a harp.
            render(1.0) { t in
                [392.0, 440, 494, 587, 659, 784, 880, 988, 1175].enumerated().reduce(0.0) { $0 + 0.35 * pluck(t - 0.045 * Double($1.offset), $1.element, 5) }
            }
        }
        return normalized(x, peak: 0.6)
    }

    /// Drops and pops: each a sine jumping up as it goes.
    private static func bubbles(_ at: [(Double, Double)], seconds: Double) -> [Float] {
        render(seconds) { t in
            at.reduce(0.0) { sum, b in
                let x = t - b.0
                guard x > 0, x < 0.16 else { return sum }
                let phase = 2 * .pi * (b.1 * x + b.1 * 3.2 * x * x)
                return sum + 0.7 * sin(phase) * min(x / 0.006, 1) * exp(-16 * x)
            }
        }
    }
}
