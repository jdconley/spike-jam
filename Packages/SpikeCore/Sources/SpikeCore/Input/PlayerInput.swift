/// One person playing (spec §4.1). Up to a few per match; the raw value is
/// theirs for the whole match.
public struct HumanID: Codable, Hashable, Sendable {
    public let raw: UInt8

    public init(raw: UInt8) {
        self.raw = raw
    }
}

/// Every contact of the ball the rally schedules (spec §5.3), numbered from 1
/// in the order they're scheduled. A touch input names the contact it's for,
/// so an input that arrives late can never count for the next one.
public struct ContactID: Codable, Hashable, Comparable, Sendable {
    public let raw: UInt32

    public init(raw: UInt32) {
        self.raw = raw
    }

    /// Not yet numbered: a contact gets its number as its flight starts.
    public static let none = ContactID(raw: 0)

    public static func < (a: ContactID, b: ContactID) -> Bool { a.raw < b.raw }
}

/// Who a human plays (spec §4.1): one athlete, or "ball", whoever on their
/// side touches the ball next.
public enum Pick: Codable, Hashable, Sendable {
    case ball
    case athlete(AthleteID)
}

/// How a serve or an attack is struck.
public enum Shot: UInt8, Codable, Sendable {
    /// A full swing, or a jump topspin serve.
    case power
    /// Short, behind the block.
    case tip
    /// A soft ball over the block to mid-court.
    case roll
    /// Off the block's hands and out.
    case tool
    /// A curving jump serve that breaks to the server's left.
    case curveLeft
    /// A curving jump serve that breaks to the server's right.
    case curveRight
    /// A float serve: off-speed, wobbles unpredictably in flight.
    case float
    /// A firm open-hand push-tip over and past the block.
    case powerTip
    /// A controlled topspin down ball: safer against blocks and fewer errors.
    case downBall
}

/// What a human did. Touch actions name the contact they're for (from the
/// `window` event); the rest act on the huddle, the switch strip or the
/// defensive read.
public enum InputAction: Codable, Equatable, Sendable {
    /// A thumb down: the serve toss starts, or an attack starts aiming.
    case press(contact: ContactID)
    /// The serve or attack is struck as `shot`, at `aim` (a world point on
    /// the floor of the other court) if given. On a serve, any shot but
    /// `.power` is a float.
    case release(contact: ContactID, aim: Vec2?, shot: Shot)
    /// A pass or dig; also a set left to the AI's choice of hitter.
    case tap(contact: ContactID)
    /// A set to `hitter`.
    case setTo(contact: ContactID, hitter: AthleteID)
    /// The setter plays the second ball over, at `aim` if given: a strike of a
    /// set contact. Where a dump isn't allowed (`AimPad.canDump`) it's a set
    /// left to the AI's choice.
    case dump(contact: ContactID, aim: Vec2?)
    /// The block jump, which starts at once.
    case block(contact: ContactID)
    /// The defensive read: the hitter this human expects the other side to set.
    case read(hitter: AthleteID)
    /// The huddle pick.
    case pick(Pick)
    /// A huddle play call for one of the human's team's hitters.
    case call(AthleteID, PlayCall)
    /// A huddle combination call.
    case combo(Combo)
    /// The switch strip: play this athlete (or the ball) until the next huddle.
    case switchTo(Pick)
    /// Done in the huddle: once every human is, the huddle ends.
    case ready
    /// The team's system and starting rotation, accepted only in the huddle
    /// before the first serve.
    case teamSettings(TeamSettings)
}

/// One input, stamped with the real step it happened in (`GameState.step`)
/// and how far into that step (spec §5.2). Its time is `tick × dt + offset`,
/// in real time: slow time never touches it.
public struct PlayerInput: Codable, Equatable, Sendable {
    public var human: HumanID
    /// The real step.
    public var tick: Int
    /// Seconds into the step, 0..<dt.
    public var offset: Float
    public var action: InputAction

    public init(human: HumanID, tick: Int, offset: Float = 0, action: InputAction) {
        self.human = human
        self.tick = tick
        self.offset = offset
        self.action = action
    }

    /// The input with what no honest client sends put right: an offset is
    /// within its step, and an aim that isn't a place is none.
    var sane: PlayerInput {
        var i = self
        i.offset = offset.isFinite ? min(max(offset, 0), Float(Tuning.dt).nextDown) : 0
        switch action {
        case .release(let c, let aim, let shot): i.action = .release(contact: c, aim: HumanTouch.usable(aim), shot: shot)
        case .dump(let c, let aim): i.action = .dump(contact: c, aim: HumanTouch.usable(aim))
        default: break
        }
        return i
    }

    /// As it comes from a peer or a file: `sane`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        human = try c.decode(HumanID.self, forKey: .human)
        tick = try c.decode(Int.self, forKey: .tick)
        offset = try c.decode(Float.self, forKey: .offset)
        action = try c.decode(InputAction.self, forKey: .action)
        self = sane
    }

    /// Real time in seconds (`GameState.realTime`).
    public var time: Double { Double(tick) * Tuning.dt + Double(offset) }

    /// The contact a touch action is for; nil for the others.
    public var contact: ContactID? {
        switch action {
        case .press(let c), .release(let c, _, _), .tap(let c), .setTo(let c, _), .dump(let c, _), .block(let c): c
        default: nil
        }
    }
}
