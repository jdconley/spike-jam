import SpikeCore
import UIKit

/// How a touch went, for the feel layer: the local player's timing grade when SpikeCore judged
/// it, else the touch quality it reports, banded the same way.
enum TouchGrade: Equatable, Sendable {
    case perfect, good, okay, poor

    init(quality q: Float) {
        self = q >= 0.85 ? .perfect : q >= 0.6 ? .good : q >= 0.3 ? .okay : .poor
    }

    init(_ g: Grade) {
        self = switch g {
        case .perfect: .perfect
        case .good: .good
        case .early, .late: .okay
        case .wayEarly, .wayLate, .miss: .poor
        }
    }
}

/// How hard the ball was moving for a touch, 0...1: the ball coming in for a pass, dig or block,
/// the ball going out for a serve or attack, and a soft constant for a set.
enum TouchPower {
    static func of(_ kind: TouchKind, incoming: Flight?, outgoing: Flight?) -> Float {
        switch kind {
        case .serve, .attack: speed(outgoing)
        case .receive, .dig, .block: speed(incoming)
        default: 0.2
        }
    }

    /// A flight's launch speed mapped to 0...1: a soft free ball is ~8 m/s, a big swing ~30.
    static func speed(_ f: Flight?) -> Float {
        guard let f else { return 0 }
        return min(max((f.v0.length - 8) / 22, 0), 1)
    }
}

/// The haptic per touch (spec §4.4: haptics on every touch, scaled by power and quality), and a
/// heavy hit for kills, stuffs, aces and the big plays in the middle of a rally.
@MainActor
final class Haptics {
    /// One haptic: the generator style and how hard.
    struct Pulse: Equatable, Sendable {
        enum Style: Equatable, Sendable { case light, soft, medium, rigid, heavy }
        var style: Style
        var intensity: Float
    }

    /// The grade picks the character (a crisp perfect, a mushy miss) and the power the strength.
    static func pulse(kind: TouchKind, power: Float, grade: TouchGrade) -> Pulse {
        let style: Pulse.Style = switch grade {
        case .perfect: .rigid
        case .good: .medium
        case .okay: .soft
        case .poor: .light
        }
        let base: Float = kind == .set ? 0.35 : 0.45
        let gradeBoost: Float = grade == .perfect ? 0.15 : 0
        return Pulse(style: style, intensity: min(1, base + 0.45 * power + gradeBoost))
    }

    /// The pulses `events` call for: one per touch the local player owns, graded by its timing
    /// (`judged`) when it was timed, a light one for their block jump, and a heavy one when a kill,
    /// a stuff or an ace ends a rally, or a big play starts in the middle of one (full strength when it's
    /// the local team's).
    static func pulses(for events: [FeltEvent], ownership: any LocalOwnership, in s: GameState) -> [Pulse] {
        guard let local = ownership.localSide else { return [] }
        let windows = ownership as? HumanOwnership
        var out: [Pulse] = []
        // A judged grade goes with the touch that follows it, by athlete.
        var judged: [AthleteID: Grade] = [:]
        for e in events {
            switch e.event {
            case .judged(let id, let grade):
                guard let w = windows?.window(id), let athlete = w.athlete else { break }
                if w.kind == .block {
                    out.append(pulse(kind: .block, power: 0.2, grade: TouchGrade(grade)))
                } else {
                    judged[athlete] = grade
                }
            case .served(let id) where ownership.owns(id, in: s):
                // As hard as it flies, graded by its timing.
                let power = TouchPower.of(.serve, incoming: e.incoming, outgoing: e.outgoing)
                out.append(pulse(kind: .serve, power: power, grade: judged.removeValue(forKey: id).map(TouchGrade.init) ?? .good))
            case .touched(let kind, let id, let quality) where ownership.owns(id, in: s):
                let power = TouchPower.of(kind, incoming: e.incoming, outgoing: e.outgoing)
                let grade = judged.removeValue(forKey: id).map(TouchGrade.init) ?? TouchGrade(quality: quality)
                out.append(pulse(kind: kind, power: power, grade: grade))
            case .point(let winner, let reason) where reason == .kill || reason == .block || reason == .ace:
                out.append(Pulse(style: .heavy, intensity: winner == local ? 1 : 0.7))
            case .bigPlay(let p) where !p.kind.endsPoint:
                out.append(Pulse(style: .heavy, intensity: p.athlete.team == local ? 1 : 0.7))
            default:
                break
            }
        }
        return out
    }

    /// A thumb's push picked a new direction.
    static let tick = Pulse(style: .light, intensity: 0.4)
    /// The ball leaving your hand to serve, as in the story's first scene.
    static let toss = Pulse(style: .soft, intensity: 0.6)

    /// Your team catching fire.
    static let ignite = Pulse(style: .heavy, intensity: 1)

    private var generators: [Pulse.Style: UIImpactFeedbackGenerator] = [:]

    init() {
        let styles: [Pulse.Style: UIImpactFeedbackGenerator.FeedbackStyle] = [
            .light: .light, .soft: .soft, .medium: .medium, .rigid: .rigid, .heavy: .heavy,
        ]
        for (style, feedback) in styles {
            let g = UIImpactFeedbackGenerator(style: feedback)
            g.prepare()
            generators[style] = g
        }
    }

    func play(_ pulses: [Pulse]) {
        guard !pulses.isEmpty, FeelSettings.hapticsOn() else { return }
        for p in pulses {
            guard let g = generators[p.style] else { continue }
            g.impactOccurred(intensity: CGFloat(p.intensity))
            g.prepare()
        }
    }
}
