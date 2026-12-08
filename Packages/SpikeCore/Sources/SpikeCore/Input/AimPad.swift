/// A thumb's push, one of eight, clockwise from up, as seen from behind your
/// team: up is over the net.
public enum PadDirection: UInt8, Codable, CaseIterable, Sendable {
    case up, upRight, right, downRight, down, downLeft, left, upLeft

    /// Eighths of a turn between two directions, 0...4.
    func eighths(to o: PadDirection) -> Int {
        let d = abs(Int(rawValue) - Int(o.rawValue))
        return min(d, 8 - d)
    }

    /// -1 left, 0 middle, 1 right.
    var across: Int {
        switch self {
        case .upLeft, .left, .downLeft: -1
        case .up, .down: 0
        case .upRight, .right, .downRight: 1
        }
    }

    /// 1 over the net, 0 level, -1 back.
    var along: Int {
        switch self {
        case .upLeft, .up, .upRight: 1
        case .left, .right: 0
        case .downLeft, .down, .downRight: -1
        }
    }

    /// The same direction seen from the other side of the net.
    var mirrored: PadDirection { PadDirection(rawValue: (8 - rawValue) % 8)! }
}

/// Left thumb aims (direction for serve/set/attack/block); right thumb selects
/// the shot and times the touch (or mirrored via Swap Thumbs).
public enum PadThumb: UInt8, Codable, Sendable { case aim, action }

/// What a push aims at: a world spot on the other court's floor, and how the
/// ball is struck.
public struct PadAim: Equatable, Sendable {
    public var spot: Vec2
    public var shot: Shot

    public init(spot: Vec2, shot: Shot) {
        self.spot = spot
        self.shot = shot
    }
}

/// What each thumb push means: the left thumb picks the zone on the other court
/// (or a hitter for sets and block reads), and the right thumb picks the shot
/// type (serve spin/float, attack shot, or setter dump).
public enum AimPad {
    // MARK: Shot selection (right thumb)

    /// Serve shot from the right thumb's push: neutral or up is jump topspin,
    /// left/right curve that way, and down is a float.
    public static func serveShot(_ d: PadDirection?) -> Shot {
        switch d {
        case nil, .up: .power
        case .left, .upLeft, .downLeft: .curveLeft
        case .right, .upRight, .downRight: .curveRight
        case .down: .float
        }
    }

    /// Attack shot from the right thumb's push: neutral is a full spike, up is
    /// a power tip, down is a soft tip, and either side is a down ball.
    public static func attackShot(_ d: PadDirection?) -> Shot {
        switch d {
        case nil: .power
        case .up: .powerTip
        case .down: .tip
        case .left, .right, .upLeft, .upRight, .downLeft, .downRight: .downBall
        }
    }

    /// Whether the right thumb's push requests a setter dump.
    public static func wantsDump(_ d: PadDirection?) -> Bool {
        switch d {
        case .down, .downLeft, .downRight: true
        default: false
        }
    }

    // MARK: Zones (left thumb)

    /// The spot a left-thumb push aims a serve, attack or dump (`.set`, `.tip`)
    /// at, given `shot`; nil without a push (`AutoAim` picks) and for touches
    /// that aren't aimed.
    public static func aim(_ kind: TouchKind, shot: Shot, _ d: PadDirection?, side: TeamSide, _ s: GameState) -> PadAim? {
        guard let d else { return nil }
        func at(_ depth: Float, _ l: Float, _ shot: Shot) -> PadAim { PadAim(spot: over(depth, l, side), shot: shot) }
        let x = Float(d.across)
        switch kind {
        case .serve:
            return switch d {
            case .up: at(7.6, 0, shot)
            case .upLeft, .upRight: at(7.4, 3.2 * x, shot)
            case .left, .right, .downLeft, .downRight: at(3.8, 3.4 * x, shot)
            case .down: at(4.9, 0, shot)
            }
        case .attack:
            switch shot {
            case .power, .downBall:
                return switch d {
                case .up: at(7.6, 0, shot)
                case .upLeft, .upRight: at(7.4, 3.2 * x, shot)
                case .left, .right, .downLeft, .downRight: at(2.8, 3.4 * x, shot)
                case .down: at(4.9, 0, shot)
                }
            case .powerTip:
                return switch d {
                case .up: at(5.0, 0, .powerTip)
                case .upLeft, .upRight: at(5.0, 2.8 * x, .powerTip)
                case .left, .right, .downLeft, .downRight: at(3.7, 2.8 * x, .powerTip)
                case .down: at(3.7, 0, .powerTip)
                }
            case .tip:
                return switch d {
                case .up: at(2.6, 0, .tip)
                case .upLeft, .upRight: at(2.5, 2.5 * x, .tip)
                case .left, .right, .downLeft, .downRight: at(1.9, 2.6 * x, .tip)
                case .down: at(2.0, 0, .tip)
                }
            case .roll:
                return switch d {
                case .up: at(4.7, 0, .roll)
                case .upLeft, .upRight, .left, .right, .downLeft, .downRight: at(4.7, 2.2 * x, .roll)
                case .down: at(4.7, 0, .roll)
                }
            case .tool:
                return at(8.4, ballAcross(side, s), .tool)
            default:
                return nil
            }
        case .set where shot == .tip:
            return switch d {
            case .down: AutoAim.tip(contact(.set, side, s), side: side, s)
            case .left, .right, .downLeft, .downRight: at(1.8, 3 * x, .tip)
            case .up: at(1.8, 0, .tip)
            case .upLeft, .upRight: at(7.4, 3.4 * x, .tip)
            }
        default:
            return nil
        }
    }

    /// Every zone the left thumb can light for this touch and `shot`, each once,
    /// with the direction that means it.
    public static func zones(_ kind: TouchKind, shot: Shot, side: TeamSide, _ s: GameState) -> [(PadDirection, PadAim)] {
        if kind == .attack && shot == .tool {
            return aim(kind, shot: shot, .down, side: side, s).map { [(.down, $0)] } ?? []
        }
        return [PadDirection.up, .upRight, .right, .down, .left, .upLeft].compactMap { d in
            aim(kind, shot: shot, d, side: side, s).map { (d, $0) }
        }
    }

    /// The world spot `depth` past the net and `l` across as `side` sees it
    /// (negative is its left).
    static func over(_ depth: Float, _ l: Float, _ side: TeamSide) -> Vec2 {
        LocalFrame.toWorld(LocalSpot(d: -depth, l: l), team: side)
    }

    /// `side`'s pending `kind` contact, if that's what is coming.
    static func contact(_ kind: TouchKind, _ side: TeamSide, _ s: GameState) -> ContactID {
        if let c = s.pending, c.kind == kind, c.team == side { return c.id }
        return .none
    }

    /// Where along the net, as `side` sees it, its coming touch meets the
    /// ball: in from the sidelines, so a ball struck straight stays in.
    static func ballAcross(_ side: TeamSide, _ s: GameState) -> Float {
        guard let c = s.pending, c.team == side, let ball = s.ball else { return 0 }
        return min(max(LocalFrame.toLocal(ball.position(at: ball.endTime).xz, team: side).l, -3.6), 3.6)
    }

    // MARK: Hitters

    /// The hitters a set can go to, by the push that means them. Each is on
    /// one direction: their approach's side, or the nearest free one when
    /// another hitter's approach ends nearer that side.
    public static func hitters(_ s: GameState, team: TeamSide) -> [PadDirection: AthleteID] {
        let t = TeamView(s, team)
        // Whoever is setting, bailing out the setter say, can't set themselves.
        let setting = s.pending.flatMap { $0.kind == .set && $0.team == team ? $0.athlete : nil }
        let live = t.live(s).filter { $0.1 != .dump && $0.0 != setting }
            .map { (id: $0.0, home: direction(PlayBook.spec($0.1).lane), l: t.takeoff($0.1, s).l) }
        var map: [PadDirection: AthleteID] = [:]
        var moved: [(id: AthleteID, home: PadDirection, l: Float)] = []
        for d in PadDirection.allCases {
            // How far the approach ends from the direction's own side.
            func off(_ l: Float) -> Float { d.across == 0 ? abs(l) : -Float(d.across) * l }
            let here = live.filter { $0.home == d }
            guard let keeps = here.min(by: { off($0.l) < off($1.l) }) else { continue }
            map[d] = keeps.id
            moved += here.filter { $0.id != keeps.id }
        }
        for h in moved {
            // Ties go up for a front-row hitter and back for a back-row one,
            // then to the side their approach ends on.
            func cost(_ d: PadDirection) -> (Int, Int, Int) {
                (d.eighths(to: h.home), h.home.along < 0 ? d.along : -d.along, h.l < 0 ? d.across : -d.across)
            }
            let free = PadDirection.allCases.filter { map[$0] == nil }
            if let d = free.min(by: { cost($0) < cost($1) }) { map[d] = h.id }
        }
        return map
    }

    /// `team`'s hitters as the side across the net sees them, for its block:
    /// their left is your right.
    public static func reads(_ s: GameState, against team: TeamSide) -> [PadDirection: AthleteID] {
        Dictionary(uniqueKeysWithValues: hitters(s, team: team).map { ($0.key.mirrored, $0.value) })
    }

    /// The hitter a push means: the one on that direction, else the nearest by
    /// angle (a diagonal goes to its side before up or down).
    public static func pick(_ d: PadDirection, _ map: [PadDirection: AthleteID]) -> AthleteID? {
        func cost(_ o: PadDirection) -> (Int, Int) { (o.eighths(to: d), -o.across * d.across) }
        return PadDirection.allCases.filter { map[$0] != nil }.min { cost($0) < cost($1) }.flatMap { map[$0] }
    }

    static func direction(_ lane: AttackLane) -> PadDirection {
        switch lane {
        case .left: .left
        case .middle: .up
        case .right: .right
        case .backLeft: .downLeft
        case .backMiddle: .down
        case .backRight: .downRight
        }
    }

    // MARK: Dump

    /// Whether the pending set `contact` can be dumped: by the front-row
    /// setter of a 5-1, off a good enough pass, never by a teammate bailing
    /// them out.
    public static func canDump(_ s: GameState, contact: ContactID) -> Bool {
        guard let c = s.pending, c.id == contact, c.kind == .set, let setter = c.athlete else { return false }
        return canDump(s, setter: setter)
    }

    static func canDump(_ s: GameState, setter: AthleteID) -> Bool {
        liveCalls(s, team: setter.team, passQuality: s.notes.passQuality).contains { $0.0 == setter && $0.1 == .dump }
    }
}
