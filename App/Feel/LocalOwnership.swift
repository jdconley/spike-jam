import SpikeCore

/// What the local player is aiming right now: the serve or an attack. The camera keeps the other team's court in view for
/// both (spec §4.4).
enum AimWindow: Equatable, Sendable {
    case serve
    case attack
}

/// The seam between the app and "who is the local human, and what do they own right now". The
/// camera, haptics and sound read it; `HumanOwnership` is the real one.
@MainActor
protocol LocalOwnership {
    /// The local human's team; nil when nobody is playing (`-demo autoplay`).
    var localSide: TeamSide? { get }
    /// The aimed touch the local human owns in `s`, if any.
    func aimWindow(in s: GameState) -> AimWindow?
    /// Whether `athlete`'s touch around `s` is the local human's own (for haptics).
    func owns(_ athlete: AthleteID, in s: GameState) -> Bool
}

extension LocalOwnership {
    func isAiming(in s: GameState) -> Bool { aimWindow(in: s) != nil }
}

/// A touch the local human owns (spec §4.1: decided as the flight toward it starts): opened by its
/// `.window` event or, without one, by the state, which it follows.
struct OwnedWindow: Equatable, Sendable {
    var id: ContactID
    var kind: TouchKind
    /// The contact's real step, as the state has it now: the serve clock, then the toss's top once
    /// tossed; the attack's for a block.
    var contactStep: Int
    /// Who makes the touch: the contact's athlete, or the block window's blocker.
    var athlete: AthleteID?
    /// The real step the window first opened on.
    var openedStep: Int
    /// A serve whose toss is up (its window came again with the toss's top).
    var tossed = false
    /// The real step it closed on; nil while open.
    var closedStep: Int?

    var contactTime: Double { Double(contactStep) * Tuning.dt }
    var openedTime: Double { Double(openedStep) * Tuning.dt }

    /// When the thumb should act for the touch to be on time: the contact itself, except a block,
    /// whose jump peaks half a jump after the tap.
    var actTime: Double {
        kind == .block ? contactTime - Double(Tuning.blockJumpTicks / 2) * Tuning.dt : contactTime
    }
}

/// The real ownership (spec §4.1, §5.3): the local human, the windows open for them
/// (from `GameEvent.window` and the state), and who they control (`controlled(by:)`).
/// Fed the live client loop's events each frame with `observe`.
@MainActor
final class HumanOwnership: LocalOwnership {
    let human: HumanID?
    let localSide: TeamSide?
    /// Open windows by contact.
    private(set) var open: [ContactID: OwnedWindow] = [:]
    /// Windows closed in the last couple of seconds, newest last: the drawn match can run up to
    /// `Presentation.maxLag` behind, and haptics follow the drawn moment.
    private(set) var recent: [OwnedWindow] = []
    /// The local human's grades, by contact, for the recent windows.
    private(set) var grades: [ContactID: Grade] = [:]

    static let recentSeconds = 2.0

    init(human: HumanID?, side: TeamSide?) {
        self.human = human
        localSide = human == nil ? nil : side
    }

    /// Nobody playing (`-demo autoplay`).
    static let nobody = HumanOwnership(human: nil, side: nil)

    /// Takes a step's (or a frame's) events and the state they led to.
    func observe(_ events: [GameEvent], in s: GameState) {
        guard let human else { return }
        for e in events {
            switch e {
            case .window(let id, let kind, let owner, let step) where owner == human:
                if var w = open[id], w.kind == kind {
                    w.tossed = w.tossed || (kind == .serve && step != w.contactStep)
                    w.contactStep = step
                    open[id] = w
                } else {
                    open[id] = OwnedWindow(id: id, kind: kind, contactStep: step, athlete: Self.athlete(for: id, s),
                                           openedStep: s.step)
                }
            case .judged(let id, let grade) where open[id] != nil || recent.contains(where: { $0.id == id }):
                grades[id] = grade
            default:
                break
            }
        }
        follow(s, human)
        let keep = s.step - Int(Self.recentSeconds * Double(Tuning.stepsPerSecond))
        // A guest's step can slip back a few; a new match's starts over.
        recent.removeAll { ($0.closedStep ?? s.step) < keep || $0.closedStep! > s.step + Tuning.stepsPerSecond }
        let known = Set(open.keys).union(recent.map(\.id))
        grades = grades.filter { known.contains($0.key) }
    }

    /// Makes the open windows the ones `s` has for this human, as a guest's corrected prediction can move
    /// them without an event: a contact's number goes to another touch, or to nobody's (a shank); its
    /// athlete or its time changes; or it opens again after a teammate's guessed touch was taken back, and
    /// the networked loop doesn't always have the event.
    private func follow(_ s: GameState, _ human: HumanID) {
        let mine = Self.contacts(of: human, in: s)
        for (id, w) in open where !mine.contains(where: { $0.id == id && $0.kind == w.kind }) {
            var closed = w
            closed.closedStep = s.step
            recent.append(closed)
            open[id] = nil
        }
        for c in mine {
            if open[c.id] != nil {
                open[c.id]!.contactStep = c.step
                open[c.id]!.athlete = c.athlete
            } else if !c.held {
                let before = recent.last { $0.id == c.id && $0.kind == c.kind }
                recent.removeAll { $0.id == c.id }
                open[c.id] = OwnedWindow(id: c.id, kind: c.kind, contactStep: c.step, athlete: c.athlete,
                                         openedStep: before?.openedStep ?? s.step, tossed: c.kind == .serve && s.serveToss != nil)
            }
        }
    }

    /// A contact `human` has still to play.
    private struct Coming {
        var id: ContactID
        var kind: TouchKind
        var step: Int
        var athlete: AthleteID?
        /// Behind a block: its window isn't open yet.
        var held: Bool
    }

    /// Those in `s`: the block window, the pending touch and the dig held behind a block.
    private static func contacts(of human: HumanID, in s: GameState) -> [Coming] {
        var out: [Coming] = []
        if let w = s.notes.block, w.owner == human, w.id != .none {
            out.append(Coming(id: w.id, kind: .block, step: s.slow.realStep(ofTick: w.attackTick), athlete: w.athlete, held: false))
        }
        for (c, held) in [(s.pending, false), (s.notes.afterBlock, true)] {
            guard let c, let kind = c.kind, c.owner == human, c.id != .none, !out.contains(where: { $0.id == c.id }) else { continue }
            // A block's own contact is its window's, above.
            let step = s.contactStep(of: c.id) ?? s.contactStep(c)
            out.append(Coming(id: c.id, kind: kind, step: step, athlete: c.athlete, held: held || kind == .block || s.phase != .rally))
        }
        return out
    }

    /// Forgets everything, as at the start of a new match.
    func reset() {
        open = [:]
        recent = []
        grades = [:]
    }

    static func athlete(for id: ContactID, _ s: GameState) -> AthleteID? {
        if let w = s.notes.block, w.id == id { return w.athlete }
        if let c = s.pending, c.id == id { return c.athlete }
        if let c = s.notes.afterBlock, c.id == id { return c.athlete }
        return nil
    }

    /// The open window the thumb acts on next: the earliest to act on.
    var next: OwnedWindow? {
        open.values.min { ($0.actTime, $0.id) < ($1.actTime, $1.id) }
    }

    /// An open or recently closed window.
    func window(_ id: ContactID) -> OwnedWindow? {
        open[id] ?? recent.last { $0.id == id }
    }

    func isOpen(_ id: ContactID) -> Bool { open[id] != nil }

    /// Who the local human controls in `s` (the white arrow).
    func controlled(in s: GameState) -> AthleteID? {
        human.flatMap { SpikeCore.controlled(by: $0, s) }
    }

    // MARK: LocalOwnership

    /// The serve or attack the local human owns in `s`: the contact coming next is theirs.
    func aimWindow(in s: GameState) -> AimWindow? {
        guard let human, let p = s.pending, p.owner == human else { return nil }
        switch p.kind {
        case .serve?: return .serve
        case .attack?: return .attack
        default: return nil
        }
    }

    func owns(_ athlete: AthleteID, in s: GameState) -> Bool {
        guard human != nil else { return false }
        if open.values.contains(where: { $0.athlete == athlete }) { return true }
        return recent.contains { $0.athlete == athlete }
    }
}
