import SpikeCore

/// The effects a big play can get (thumb controls spec §3, "Random effects").
enum EffectID: String, CaseIterable, Sendable {
    case crater, comet, comic, floorCam, confetti
    case feather, paperPlane, sneaky, bubble
    case pinball, wobble, ricochet
    case brickWall, giantHands, gate, underNetCam
    case sparks, glass
    case lightning, bullseye, dizzy, campfire
    case skid, echo, ripple, ballCam, pancake
    case goldenDrip, halo, gem, ribbon

    /// Never drawn with Reduce Motion: it's a camera's flight, or (the gate) stands between the ball and the
    /// camera behind your team.
    var needsCamera: Bool { movesCamera || self == .gate }

    /// The word goes under the ball: its picture is up over it.
    var wordBelow: Bool { self == .dizzy }

    /// It is a camera's flight, or needs one.
    var movesCamera: Bool {
        switch self {
        case .comet, .floorCam, .underNetCam, .ballCam, .gem: true
        default: false
        }
    }
}

extension EffectID {
    /// Its sound goes with the slowing down, not with the ball landing.
    var soundsAtStart: Bool {
        switch self {
        case .comet, .feather, .paperPlane, .sneaky, .pinball, .wobble, .ricochet, .brickWall, .giantHands, .gate, .underNetCam: true
        default: false
        }
    }
}

enum BigPlayEffects {
    /// What a play of `pool` draws from. (The campfire and the pancake go with their words.)
    static func effects(_ pool: BigPlay.Kind.Pool) -> [EffectID] {
        switch pool {
        case .power: [.crater, .comet, .comic, .floorCam, .confetti]
        case .soft: [.feather, .paperPlane, .sneaky, .bubble]
        case .tool: [.pinball, .wobble, .ricochet]
        case .stuff: [.brickWall, .giantHands, .gate, .underNetCam]
        case .touch: [.sparks, .glass]
        case .ace: [.lightning, .bullseye, .dizzy]
        case .dig: [.skid, .echo, .ripple, .ballCam]
        case .butter: [.goldenDrip, .halo, .gem, .ribbon]
        }
    }

    /// The effect `p` gets, the same on every phone (but one with Reduce Motion leaves out the ones that
    /// need it to move). Two plays in a row from one pool never get the same one: the shared match rolls
    /// so (`BigPlay.effectRoll`), and it knows the last one even on a phone that has just rejoined.
    static func pick(_ p: BigPlay, reduceMotion: Bool = false) -> EffectID {
        switch BigPlayWords.word(p) {
        case BigPlayWords.campfire: return .campfire
        case BigPlayWords.pancake: return .pancake
        default: break
        }
        let pool = effects(p.kind.pool).filter { !reduceMotion || !$0.needsCamera }
        return pool[p.effectRoll % pool.count]
    }
}
