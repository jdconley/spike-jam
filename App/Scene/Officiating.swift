import Foundation
import simd
import SpikeArt
import SpikeCore

/// The match officials' calls and when they make them: pure, from the `GameEvent`s and states the
/// phone draws. SpikeCore knows nothing of them, so every phone (host or guest) works them out for
/// itself and the wire never changes.
///
/// After FIVB Rules 22–28, the FIVB Official Hand Signals and Line Judge Flag Signals:
/// - the rally ends on the first referee's whistle; they show the team to serve, then the nature
///   of the fault; the second referee mirrors the team to serve;
/// - a fault the second referee whistles (a player's net touch, the center line) is theirs to
///   show first, and the first referee then shows only the team to serve;
/// - the line judges flag balls landing near their own lines: in (flag down), out (flag up),
///   touched (flag up, palm on top);
/// - the first referee whistles and waves each serve in, from the serving side toward the court.
struct Officiating {
    enum Official: Int, CaseIterable, Sendable {
        /// Up on the stand at the post away from the scorer's table.
        case first
        /// On the floor at the other post.
        case second
        /// At the home end, on the first referee's side: the home end line and the z = −4.5 sideline.
        case lineA
        /// At the away end, on the second referee's side: the away end line and the z = +4.5 sideline.
        case lineB
    }

    /// What an official signals.
    enum Signal: Equatable, Sendable {
        /// Authorization to serve, for the serving team.
        case authorizeServe(TeamSide)
        case teamToServe(TeamSide)
        /// The ball landed in `TeamSide`'s court.
        case ballIn(TeamSide)
        case ballOut
        case ballTouched
        /// The net on `TeamSide`'s side: a served ball that didn't cross.
        case net(TeamSide)
        /// A player of `TeamSide` touched the net (the second referee's call).
        case netTouch(TeamSide)
        /// A player of `TeamSide` crossed the center line (the second referee's call).
        case centerLine(TeamSide)
        case doubleContact
        case endOfMatch
        case flagIn, flagOut, flagTouched
    }

    /// What the line judges saw.
    enum Verdict: Equatable, Sendable { case `in`, out, touched }

    /// How a rally ended, as the officials call it.
    struct Call: Equatable, Sendable {
        var winner: TeamSide
        /// The fault's signal, shown after the team to serve.
        var fault: Signal
        /// The second referee whistled it and shows it.
        var bySecond: Bool
        /// For the line judges; nil when the ball didn't come down near a line's worth of play.
        var verdict: Verdict?
    }

    /// One signal held by one official from `start` to `end` (match time).
    struct Cue: Equatable, Sendable {
        var official: Official
        var signal: Signal
        var start: Double
        var end: Double
    }

    /// An official's pose this frame.
    struct Action: Equatable, Sendable {
        var pose: OfficialPose
        var phase: Float
        /// The left-handed version (a side signal toward the official's left).
        var mirrored: Bool
    }

    /// Where an official stands (on the floor, or on the stand's platform) and which way they face.
    struct Post: Equatable, Sendable {
        var position: SIMD3<Float>
        var yaw: Float
    }

    // MARK: Places

    /// The heights the officials are drawn at.
    static func height(_ o: Official) -> Float {
        switch o {
        case .first: 1.8
        case .second: 1.76
        case .lineA: 1.72
        case .lineB: 1.82
        }
    }

    static func role(_ o: Official) -> OfficialLook.Role {
        switch o {
        case .first: .firstReferee
        case .second: .secondReferee
        case .lineA, .lineB: .lineJudge
        }
    }

    /// The first referee's stand, centered this far out along z from the net's middle (the post
    /// is at −5.5, on the side away from the scorer's table at +7.6).
    static let standZ: Float = -6.05
    /// The second referee stands between the other post (+5.5) and the scorer's table.
    static let secondZ: Float = 6.6
    /// Line judges stand this far out from their corner, on the diagonal (FIVB: 1 to 2 m).
    static let lineJudgeOut: Float = 2.0

    /// The stand's platform: the first referee's eyes about 50 cm above the tape.
    static func platformHeight(netHeight: Float) -> Float {
        netHeight + 0.5 - PlayerRig.eyeHeight(forHeight: height(.first))
    }

    static func post(_ o: Official, netHeight: Float) -> Post {
        let corner = lineJudgeOut / Float(2).squareRoot()
        return switch o {
        case .first: Post(position: [0, platformHeight(netHeight: netHeight), standZ], yaw: 0)
        case .second: Post(position: [0, 0, secondZ], yaw: .pi)
        case .lineA: Post(position: [-Court.halfLength - corner, 0, -Court.halfWidth - corner], yaw: .pi / 4)
        case .lineB: Post(position: [Court.halfLength + corner, 0, Court.halfWidth + corner], yaw: -3 * .pi / 4)
        }
    }

    /// Whether `o` uses the left arm to point at `side`'s half of the court. Built facing +z with
    /// the left toward +x, an official turned by `yaw` has their left along (cos yaw, 0, −sin yaw).
    static func usesLeftArm(_ o: Official, toward side: TeamSide) -> Bool {
        let yaw = post(o, netHeight: 2.43).yaw
        let left = SIMD2<Float>(cosf(yaw), -sinf(yaw))
        let toward = SIMD2<Float>(side == .home ? -1 : 1, 0)
        return simd_dot(left, toward) > 0
    }

    /// The official's turn toward the ball in play: up to `maxTurn` either way off their post's.
    static let maxTurn: Float = 0.5
    static func trackingYaw(_ o: Official, ball: SIMD3<Float>, netHeight: Float, maxTurn: Float = maxTurn) -> Float {
        let p = post(o, netHeight: netHeight)
        let to = SIMD2<Float>(ball.x - p.position.x, ball.z - p.position.z)
        guard simd_length(to) > 0.5 else { return p.yaw }
        let want = atan2f(to.x, to.y)
        var d = want - p.yaw
        d = atan2f(sinf(d), cosf(d))
        return p.yaw + min(max(d, -maxTurn), maxTurn)
    }

    // MARK: Calls

    /// The call for a rally `winner` won for `reason`, after `error` (the rally's last touch
    /// error, with the erring team), with the ball coming down at `landing`.
    static func call(winner: TeamSide, reason: PointReason, error: (kind: TouchKind, team: TeamSide, error: TouchError)?,
                     landing: Vec2?) -> Call {
        /// The court the ball came down in: where it landed, else the loser's.
        func side(_ fallback: TeamSide) -> TeamSide {
            guard let l = landing, abs(l.x) > 0.2 else { return fallback }
            return l.x < 0 ? .home : .away
        }
        if let e = error {
            switch e.error {
            case .net where e.kind == .serve:
                return Call(winner: winner, fault: .net(e.team), bySecond: false, verdict: nil)
            case .net:
                // An attack into the net drops on the hitter's own side.
                return Call(winner: winner, fault: .ballIn(e.team), bySecond: false, verdict: .in)
            case .out:
                return Call(winner: winner, fault: .ballOut, bySecond: false, verdict: .out)
            case .shank, .tooled:
                return Call(winner: winner, fault: .ballTouched, bySecond: false, verdict: .touched)
            case .doubleContact:
                return Call(winner: winner, fault: .doubleContact, bySecond: false, verdict: nil)
            case .blockedStuff:
                return Call(winner: winner, fault: .ballIn(side(e.team)), bySecond: false, verdict: .in)
            default:
                // An overpass isn't a fault: what happened after it is.
                break
            }
        }
        return Call(winner: winner, fault: .ballIn(side(winner.other)), bySecond: false, verdict: .in)
    }

    /// The call in words, for the screen: what the ball came off when it landed out and still scored, which error
    /// it was, or that a close one was in. nil when the ball coming down in the court says it all.
    static func words(winner: TeamSide, reason: PointReason, error: (kind: TouchKind, team: TeamSide, error: TouchError)?,
                      landing: Vec3?) -> String? {
        let spot = landing?.xz
        switch call(winner: winner, reason: reason, error: error, landing: spot).fault {
        case .ballTouched:
            guard let spot, !Court.isIn(spot) else { return nil }
            return switch error?.kind {
            case .block: "OFF THE BLOCK AND OUT"
            case .dig: "OFF THE DIG AND OUT"
            case .receive: "OFF THE PASS AND OUT"
            default: "TOUCHED AND OUT"
            }
        case .ballOut: return spot.map(Court.isIn) == true ? nil : "OUT"
        case .doubleContact: return "DOUBLE CONTACT"
        case .net: return "INTO THE NET"
        case .ballIn:
            if error?.error == .net, reason == .attackError { return "INTO THE NET" }
            guard let spot, Court.isIn(spot), reason == .kill || reason == .ace else { return nil }
            let inside = min(Court.halfLength - abs(spot.x), Court.halfWidth - abs(spot.z))
            return inside <= Disputes.closeToLine ? "JUST IN" : nil
        default: return nil
        }
    }

    /// A line judge's flag for a ball coming down at `landing`, or nil when it isn't theirs: in,
    /// within a metre inside their end line or sideline; out or touched, past one of them.
    static func lineSignal(_ judge: Official, verdict: Verdict, landing: Vec2) -> Signal? {
        let s: Float
        switch judge {
        case .lineA: s = -1
        case .lineB: s = 1
        default: return nil
        }
        let along = s * landing.x, across = s * landing.z
        switch verdict {
        case .in:
            let nearEnd = along >= Court.halfLength - 1 && along <= Court.halfLength + 0.15
            let nearSide = across >= Court.halfWidth - 1 && across <= Court.halfWidth + 0.15
            return nearEnd || nearSide ? .flagIn : nil
        case .out, .touched:
            guard along > Court.halfLength || across > Court.halfWidth else { return nil }
            return verdict == .out ? .flagOut : .flagTouched
        }
    }

    /// The pose for `signal` by `o`.
    static func action(_ signal: Signal, by o: Official, progress: Float) -> Action {
        switch signal {
        case .authorizeServe(let t): Action(pose: .authorizeServe, phase: progress, mirrored: usesLeftArm(o, toward: t))
        case .teamToServe(let t): Action(pose: .teamToServe, phase: progress, mirrored: usesLeftArm(o, toward: t))
        case .ballIn(let t): Action(pose: .ballIn, phase: progress, mirrored: usesLeftArm(o, toward: t))
        case .ballOut: Action(pose: .ballOut, phase: progress, mirrored: false)
        case .ballTouched: Action(pose: .ballTouched, phase: progress, mirrored: false)
        case .net(let t), .netTouch(let t): Action(pose: .netSide, phase: progress, mirrored: usesLeftArm(o, toward: t))
        case .centerLine(let t): Action(pose: .centerLine, phase: progress, mirrored: usesLeftArm(o, toward: t))
        case .doubleContact: Action(pose: .doubleContact, phase: progress, mirrored: false)
        case .endOfMatch: Action(pose: .endOfSet, phase: progress, mirrored: false)
        case .flagIn: Action(pose: .flagIn, phase: progress, mirrored: false)
        case .flagOut: Action(pose: .flagOut, phase: progress, mirrored: false)
        case .flagTouched: Action(pose: .flagTouched, phase: progress, mirrored: false)
        }
    }

    // MARK: Timeline

    /// How long each signal is held.
    static let hold = 1.1
    /// The whistle to the first signal.
    static let lead = 0.2
    /// The line judges hold their flags this long from the landing.
    static let flagHold = 1.4
    /// The serve is waved in at least this long before the line-ups' time is up.
    static let serveLead = 0.25

    private(set) var cues: [Cue] = []
    private var lastError: (kind: TouchKind, team: TeamSide, error: TouchError)?
    /// The serve being waved in: the line-ups' deadline tick, the serving team, and when.
    private var authorizing: (until: Int, team: TeamSide, at: Double)?
    private var authorized: Int?

    /// Takes the drawn `events` of state `s` at match time `time`. Returns true when the first
    /// referee whistles a serve in now.
    mutating func observe(_ events: [FeltEvent], in s: GameState, at time: Double) -> Bool {
        for (i, e) in events.enumerated() {
            switch e.event {
            case .served:
                lastError = nil
                authorizing = nil
            case .touched:
                lastError = nil
            case .erred(let kind, let id, let error):
                lastError = (kind, id.team, error)
            case .point(let winner, let reason):
                let landing = e.incoming.map { f -> Vec2 in
                    let p = f.position(at: f.endTime)
                    return Vec2(x: p.x, z: p.z)
                }
                let over = events[i...].contains { if case .matchWon = $0.event { true } else { false } }
                schedule(Self.call(winner: winner, reason: reason, error: lastError, landing: landing), landing: landing,
                         matchOver: over, at: time)
                lastError = nil
            default:
                break
            }
        }
        cues.removeAll { $0.end < time - 5 }
        return authorize(s, at: time)
    }

    /// Lays out the signals for `call`, whistled at `t`.
    mutating func schedule(_ call: Call, landing: Vec2?, matchOver: Bool, at t: Double) {
        cues.removeAll { $0.start >= t }
        let next: Signal = matchOver ? .endOfMatch : .teamToServe(call.winner)
        if call.bySecond {
            cues.append(Cue(official: .second, signal: call.fault, start: t + Self.lead, end: t + Self.lead + Self.hold))
            cues.append(Cue(official: .second, signal: next, start: t + Self.lead + Self.hold,
                            end: t + Self.lead + 2 * Self.hold))
            cues.append(Cue(official: .first, signal: next, start: t + Self.lead + 0.3, end: t + Self.lead + 0.3 + 1.6 * Self.hold))
        } else {
            let first: [Signal] = matchOver ? [call.fault, .endOfMatch] : [.teamToServe(call.winner), call.fault]
            for (k, signal) in first.enumerated() {
                let start = t + Self.lead + Double(k) * Self.hold
                cues.append(Cue(official: .first, signal: signal, start: start,
                                end: start + Self.hold * (matchOver && k == 1 ? 2 : 1)))
            }
            if !matchOver {
                cues.append(Cue(official: .second, signal: next, start: t + Self.lead + 0.15, end: t + Self.lead + 0.15 + Self.hold))
            }
        }
        if let landing, let verdict = call.verdict {
            for judge in [Official.lineA, .lineB] {
                if let flag = Self.lineSignal(judge, verdict: verdict, landing: landing) {
                    cues.append(Cue(official: judge, signal: flag, start: t, end: t + Self.flagHold))
                }
            }
        }
    }

    /// Waves the serve in once the line-ups form, after the last signal, before the toss.
    private mutating func authorize(_ s: GameState, at time: Double) -> Bool {
        if case .preServe(let until) = s.phase, authorized != until, authorizing?.until != until {
            let deadline = Double(until) * Tuning.dt - Self.serveLead
            let busy = cues.filter { $0.official == .first }.map(\.end).max() ?? time
            authorizing = (until, s.score.serving, min(max(time, busy), deadline))
        }
        guard let a = authorizing else { return false }
        let waiting = if case .preServe = s.phase { true } else { s.pending?.kind == .serve && s.serveToss == nil }
        guard waiting else {
            authorizing = nil
            return false
        }
        guard time >= a.at else { return false }
        for i in cues.indices where cues[i].official == .first && cues[i].end > time { cues[i].end = time }
        cues.append(Cue(official: .first, signal: .authorizeServe(a.team), start: time, end: time + 1.0))
        authorized = a.until
        authorizing = nil
        return true
    }

    /// What `o` does at `time` in the drawn state `s`: the signal they hold, else their stance.
    func action(_ o: Official, in s: GameState, at time: Double) -> Action {
        if let c = cues.last(where: { $0.official == o && $0.start <= time && time < $0.end }) {
            let progress = Float((time - c.start) / max(c.end - c.start, 1e-3))
            return Self.action(c.signal, by: o, progress: progress)
        }
        let inPlay = s.phase == .rally && s.ball != nil
        switch o {
        case .first:
            // A slow bob, about once a second, while the ball is live.
            let bob = Float((time * 0.9).truncatingRemainder(dividingBy: 1))
            return inPlay ? Action(pose: .watch, phase: bob, mirrored: false) : Action(pose: .stand, phase: 0, mirrored: false)
        case .second:
            return Action(pose: .handsBehind, phase: 0, mirrored: false)
        case .lineA, .lineB:
            return Action(pose: inPlay ? .crouch : .stand, phase: 0, mirrored: false)
        }
    }

    mutating func reset() {
        self = Officiating()
    }
}
