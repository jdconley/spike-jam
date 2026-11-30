import SpikeCore

/// `-bigplay <kind> [effect]`: a real match, played headless until that big play comes, and shown from a
/// moment before it. The play is the match's own, slow motion and all; only its effect can be picked.
struct BigPlayStaging {
    /// How long before the play it's shown from, in real steps, at least.
    static let lead = 100
    /// Matches looked through.
    static let matches = 60

    /// Where to start, and what the human did from there.
    var state: GameState
    var inputs: [Int: [PlayerInput]]

    /// The first play of `kind` in matches with these settings, by `team` if it's given.
    static func find(_ kind: BigPlay.Kind, settings: MatchSettings, team: TeamSide? = .home, human side: TeamSide = .home,
                     skill: Float = 0.92, matches: Int = matches) -> BigPlayStaging? {
        for seed in UInt64(1)...UInt64(matches) {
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
                if let p = s.bigPlay, p.startStep == s.step, p.kind == kind, team == nil || p.athlete.team == team {
                    // Through its end, as the match went.
                    var on = s
                    for _ in 0..<(p.steps + p.returnSteps) {
                        let inputs = sim.inputs(for: on)
                        if !inputs.isEmpty { done[on.step] = inputs }
                        _ = step(&on, inputs: inputs)
                    }
                    return BigPlayStaging(state: kept[0], inputs: done)
                }
            }
        }
        return nil
    }

    /// A match played on from there: as it went as far as that's known, and then by whoever's here.
    @MainActor
    var client: LocalClientLoop {
        let inputs = inputs, last = inputs.keys.max() ?? 0
        return LocalClientLoop(state: state) { s, mine in
            step(&s, inputs: s.step <= last ? inputs[s.step] ?? [] : mine)
        }
    }
}
