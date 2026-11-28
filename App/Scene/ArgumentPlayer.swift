import Foundation
import simd
import SpikeArt
import SpikeCore

/// Plays the argument (`Argument`) over the drawn match: what the arguers and the officials do
/// this frame, the sounds as each bubble pops, and the bubbles themselves. It reads only the
/// drawn state and its clock, so both phones play it the same.
struct ArgumentPlayer {
    /// One frame of the scene.
    struct Frame: Equatable {
        var dispute: Dispute
        /// Seconds into the scene.
        var elapsed: Double
        var beats: [Argument.Beat]
        /// The bubble up now, and its index.
        var beat: Argument.Beat?
        var index: Int?
        /// Poses for the arguers, once they're at the stand.
        var players: [AthleteID: SceneMapping.PoseChoice]
        /// Poses for the officials in the scene.
        var officials: [Officiating.Official: Officiating.Action]
    }

    private var lastIndex: (start: Int, index: Int)?

    /// The scene in `s` at match time `time`, and the sounds of the bubbles that just popped.
    mutating func frame(_ s: GameState, at time: Double) -> (Frame?, [Sounds.Cue]) {
        guard case .dispute = s.phase, let d = s.disputes.current else { return (nil, []) }
        let jersey = s.rosters[d.arguer.team.rawValue][d.arguer].number
        let beats = Argument.beats(for: d, jersey: jersey, seed: s.settings.seed)
        let elapsed = max(0, time - Double(d.startTick) * Tuning.dt)
        let index = beats.lastIndex { $0.start <= elapsed && elapsed < $0.end }
        let beat = index.map { beats[$0] }
        var cues: [Sounds.Cue] = []
        if let i = index, lastIndex.map({ $0.start != d.startTick || $0.index != i }) ?? true {
            lastIndex = (d.startTick, i)
            let b = beats[i]
            cues.append(.babble(Self.voice(b.speaker)))
            if b.isGrawlix { cues.append(.bleep) }
            if b.whistle { cues.append(.whistle(.rallyEnd)) }
            if b.ooh { cues.append(.ooh) }
            if b.kick { cues.append(.squeak(volume: 0.9)) }
        }
        let cycle = Float((elapsed * 1.3).truncatingRemainder(dividingBy: 1))
        var players: [AthleteID: SceneMapping.PoseChoice] = [:]
        // The scene's last seconds are the walk back: SpikeCore moves them, the run pose shows it.
        let walkingBack = elapsed >= Tuning.disputeSeconds - Tuning.disputeWalkBack
        if !walkingBack || beat?.kick == true {
            let talking = beat?.speaker == .player
            players[d.arguer] = SceneMapping.PoseChoice(pose: talking ? beat!.playerPose : .stand,
                                                        phase: beat?.kick == true ? Float(min((elapsed - beat!.start) / 0.6, 1)) : cycle)
            if let j = d.joiner {
                let theirs = beat?.speaker == .teammate
                players[j] = SceneMapping.PoseChoice(pose: theirs ? beat!.playerPose : talking ? .armWave : .stand,
                                                     phase: (cycle + 0.4).truncatingRemainder(dividingBy: 1))
            }
        }
        var officials: [Officiating.Official: Officiating.Action] = [.first: Officiating.Action(pose: .stand, phase: 0, mirrored: false)]
        if let b = beat, let o = Argument.official(for: b.speaker, hasTeammate: d.joiner != nil) {
            let pose: OfficialPose = o == .first ? b.refPose : .pointEyes
            let progress = Float(min(max((elapsed - b.start) / (b.end - b.start), 0), 1))
            let phase = pose == .fingerWag ? cycle : progress
            // The referee has turned to the player; the card is in the right hand.
            officials[o] = Officiating.Action(pose: pose, phase: phase, mirrored: false)
        }
        return (Frame(dispute: d, elapsed: elapsed, beats: beats, beat: beat, index: index, players: players,
                      officials: officials), cues)
    }

    static func voice(_ s: Argument.Speaker) -> Sounds.Voice {
        switch s {
        case .player: .player
        case .teammate: .teammate
        case .referee: .referee
        case .secondReferee, .lineJudge: .official
        }
    }
}
