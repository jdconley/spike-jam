import Dispatch
@testable import SpikeCore

/// How an attack went, up to the next point or the ball being kept up.
struct AttackOutcome {
    /// The attack won the point outright.
    var scored = false
    /// The point went the other way.
    var lost = false
    /// What the block's touch made of it, if it touched.
    var block: BlockOutcome?
    /// Who on the block touched it.
    var blocker: AthleteID?
}

/// States as a set leaves home's setter for a human's front-row attack. With `blockedByHuman`,
/// away's block is a human's too. Only those `wanted`.
func setsInTheAir(_ game: GameType, count: Int, tempo: Tempo = .faster, catchUp: Bool = true, blockedByHuman: Bool = false,
                  where wanted: (GameState) -> Bool = { _ in true }) -> [GameState] {
    var out: [GameState] = []
    var seed: UInt64 = 500
    while out.count < count && seed < 900 {
        var settings = MatchSettings()
        settings.gameType = game
        settings.tempo = tempo
        settings.catchUp = catchUp
        settings.seed = seed
        seed += 1
        var humans = [HumanSlot(id: h1, team: .home)]
        if blockedByHuman { humans.append(HumanSlot(id: h2, team: .away)) }
        var s = GameState(settings: settings, humans: humans)
        for _ in 0..<(60 * 60 * 30) where s.phase != .matchOver && out.count < count {
            let before = s.pending?.id
            _ = step(&s, inputs: perfectInputs(h1, s) + (blockedByHuman ? perfectInputs(h2, s) : []))
            guard let c = s.pending, c.id != before, c.kind == .attack, c.team == .home, c.owner == h1,
                  (s.notes.block != nil) == blockedByHuman,
                  s.lineups[0].zone(of: c.athlete!, isServing: s.isServing(.home))?.isFrontRow == true, wanted(s) else { continue }
            out.append(s)
        }
    }
    return out
}

/// `state` (a set in the air) run to the attack's contact.
func atContact(_ state: GameState) -> GameState {
    var s = state
    while let c = s.pending, c.kind == .attack, s.tick < c.tick - 1 { _ = step(&s, inputs: []) }
    return s
}

/// Plays `state` (a set in the air) with dice `seed`: the attack struck `late` seconds off as
/// `shot` at `aim`, and a human's block jump peaking `jump` seconds off the attack (nil: none).
/// The rest of away is the AI's. With `grounded`, nobody on away leaves the floor.
func playAttack(_ state: GameState, _ shot: Shot, at aim: Vec2?, late: Double = 0, jump: Double? = nil, grounded: Bool = false,
                seed: UInt64) -> AttackOutcome {
    var s = state
    s.rng = SeededRNG(seed: seed)
    if let w = s.notes.block, let i = s.humans.firstIndex(where: { $0.id == w.owner }) {
        s.humans[i].switched = .athlete(w.athlete)
    }
    let c = s.pending!
    func stamp(_ t: Double, _ a: InputAction, _ h: HumanID) -> PlayerInput {
        let tick = Int((t / Tuning.dt + 1e-6).rounded(.down))
        return PlayerInput(human: h, tick: tick, offset: Float(max(0, t - Double(tick) * Tuning.dt)), action: a)
    }
    var waiting = [stamp(Double(s.contactStep(c)) * Tuning.dt + late, .release(contact: c.id, aim: aim, shot: shot), h1)]
    if let w = s.notes.block, let jump {
        let peak = Double(s.contactStep(of: w.id)!) * Tuning.dt + jump
        waiting.append(stamp(peak - Double(Tuning.blockJumpTicks / 2) * Tuning.dt, .block(contact: w.id), w.owner))
    }
    var out = AttackOutcome()
    for _ in 0..<600 {
        if grounded { for id in s.motion.keys where id.team == .away { s.motion[id]!.jump = nil } }
        // An input stamped before now (a jump peaking early off a quick set) comes at once.
        let due = waiting.filter { $0.tick <= s.step }
        waiting.removeAll { $0.tick <= s.step }
        for e in step(&s, inputs: due) {
            switch e {
            case .erred(.block, _, .tooled): out.block = .tool
            case .erred(.attack, _, .blockedStuff): out.block = .stuff
            case .touched(.block, let id, _):
                out.block = out.block ?? .soft
                out.blocker = id
            case .touched(.dig, _, let q) where q > 0: return out
            case .point(let w, let reason):
                out.scored = w == .home && reason == .kill
                out.lost = w == .away
                return out
            default: break
            }
        }
    }
    return out
}

/// The share of attacks from `states` that score, `rolls` dice each.
func scoreRate(_ states: [GameState], rolls: Int = 20, late: Double = 0, jump: Double? = nil, grounded: Bool = false,
               _ choose: @Sendable (GameState) -> PadAim) -> Double {
    let scored = Locked(0)
    DispatchQueue.concurrentPerform(iterations: states.count) { k in
        let aim = choose(states[k])
        let n = (0..<rolls).filter {
            playAttack(states[k], aim.shot, at: aim.spot, late: late, jump: jump, grounded: grounded,
                       seed: UInt64(k * rolls + $0) &* 0xD6E8_FEB8_6659_FD93).scored
        }.count
        scored.update { $0 += n }
    }
    return Double(scored.value) / Double(states.count * rolls)
}

/// The zones of home's attack struck as `shot`, emptiest first: by how far it is from each to the
/// nearest defender at contact. (For tips, the two pushed at; the third is the AI's spot.)
func openZones(_ state: GameState, _ shot: Shot = .power) -> [PadAim] {
    let s = atContact(state)
    let lineup = s.lineups[1]
    let defenders = Zone.allCases.compactMap { s.motion[lineup.occupant($0, isServing: s.isServing(.away))]?.pos }
    func gap(_ a: PadAim) -> Float { defenders.map { ($0 - a.spot).length }.min()! }
    return AimPad.zones(.attack, shot == .power ? .power : .soft, side: .home, s)
        .filter { $0.1.shot == shot && ($0.0 != .up || shot == .power) }.map(\.1).sorted { gap($0) > gap($1) }
}

func toolAim(_ s: GameState) -> PadAim { AimPad.aim(.attack, .soft, .down, side: .home, s)! }

/// Straight on over the blockers: the zone nearest the line of the ball, deep.
func overTheBlock(_ s: GameState) -> PadAim {
    let l = AimPad.ballAcross(.home, s)
    return AimPad.aim(.attack, .power, l < -1.6 ? .upLeft : l > 1.6 ? .upRight : .up, side: .home, s)!
}

/// Away blockers lined up on the ball at the attack.
func linedUp(_ state: GameState) -> Int {
    let s = atContact(state)
    return Rally.blockersAligned(s, at: s.ball!.position(at: s.ball!.endTime), defending: .away)
}

/// The human's blocker's front-row teammates within `reach` of the ball along the net at the attack.
func teammatesAtTheBall(_ state: GameState, within reach: Float) -> [AthleteID] {
    let s = atContact(state), lineup = s.lineups[1]
    let l = LocalFrame.toLocal(s.ball!.position(at: s.ball!.endTime).xz, team: .away).l
    return [Zone.z4, .z3, .z2].map { lineup.occupant($0, isServing: s.isServing(.away)) }.filter { id in
        guard id != s.notes.block?.athlete, let m = s.motion[id] else { return false }
        let p = LocalFrame.toLocal(m.pos, team: .away)
        return p.d <= 1.2 && abs(p.l - l) <= reach
    }
}
