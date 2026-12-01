import SpikeCore

/// `-bigplay <kind> [effect]`: a real match, played headless until that big play comes, and shown from a
/// moment before it. The play is the match's own, slow motion and all; only its effect can be picked.
struct BigPlayStaging {
    /// How long before the play it's shown from, in real steps, at least.
    static let lead = 100
    /// Matches looked through.
    static let matches = 60

    var kind: BigPlay.Kind
    /// Where to start, and what the human did from there.
    var state: GameState
    var inputs: [Int: [PlayerInput]]

    /// Matches looked through for one by a given team before one by the other will do.
    static let choosy = 10

    /// The first play of `kind` in matches with these settings, by `team` if it's given (or if that's rare, by
    /// the other). A kill is one that slams, as most do, or with `slams` false one that doesn't.
    static func find(_ kind: BigPlay.Kind, settings: MatchSettings, team: TeamSide? = .home, human side: TeamSide = .home,
                     skill: Float = 0.92, slams: Bool = true, matches: Int = matches) -> BigPlayStaging? {
        var other: BigPlayStaging?
        for seed in UInt64(1)...UInt64(matches) {
            if seed > choosy, let other { return other }
            var settings = settings
            settings.seed = seed
            settings.bigPlays = .all
            var sim = SimHuman(id: HumanID(raw: 1), team: side, skill: skill, seed: seed)
            var s = GameState(settings: settings, humans: [sim.slot])
            // The states every `lead` steps, the newest two, and what was done since the older.
            var kept = [s], done: [Int: [PlayerInput]] = [:]
            for _ in 0..<(30 * 60 * Tuning.stepsPerSecond) where s.phase != .matchOver {
                if s.step - kept.last!.step >= lead {
                    kept = [kept.last!, s]
                    done = done.filter { $0.key >= kept[0].step }
                }
                let inputs = sim.inputs(for: s)
                if !inputs.isEmpty { done[s.step] = inputs }
                _ = step(&s, inputs: inputs)
                if let p = s.bigPlay, p.startStep == s.step, p.kind == kind, kind != .kill || p.slams == slams {
                    let wanted = team == nil || p.athlete.team == team
                    guard wanted || other == nil else { continue }
                    // Through its end, as the match went.
                    var on = s
                    for _ in 0..<(p.steps + p.returnSteps) {
                        let inputs = sim.inputs(for: on)
                        if !inputs.isEmpty { done[on.step] = inputs }
                        _ = step(&on, inputs: inputs)
                    }
                    let found = BigPlayStaging(kind: kind, state: kept[0], inputs: done)
                    if wanted { return found }
                    other = found
                    // `done` runs on past here now, and `sim` with it: the rest of this match isn't the same one.
                    break
                }
            }
        }
        return other
    }

    /// A match played on from there: as it went as far as that's known, and then by whoever's here. With
    /// `effect`, the play's word goes with it.
    @MainActor
    func client(for effect: EffectID? = nil) -> LocalClientLoop {
        let inputs = inputs, last = inputs.keys.max() ?? 0
        return LocalClientLoop(state: state) { s, mine in
            let events = step(&s, inputs: s.step <= last ? inputs[s.step] ?? [] : mine)
            // Its first word.
            if effect == .campfire, s.bigPlays.newest?.kind == .campfireAce { s.bigPlays.newest!.bits &= 0xFFFF }
            return events
        }
    }
}
