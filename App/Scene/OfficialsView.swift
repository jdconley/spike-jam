import Foundation
import RealityKit
import simd
import SpikeArt
import SpikeCore

/// Draws the match officials (`Officiating` decides what they do): the first referee up on the
/// stand, the second referee at the other post, and the two line judges with their flags. They
/// stand outside the court and every gameplay camera's view of it, and take no part in the match.
@MainActor
final class OfficialsView {
    let root = Entity()
    private(set) var rigs: [Officiating.Official: PlayerRig] = [:]
    private(set) var logic = Officiating()
    private let stand = Entity()
    private let style: ArtStyle
    private var netHeight: Float = 0
    private var yaws: [Officiating.Official: Float] = [:]
    private var lastTime: Double?

    init(style: ArtStyle = .placeholder) {
        self.style = style
        root.name = "Officials"
        stand.name = "refereeStandAnchor"
        root.addChild(stand)
        let looks: [Officiating.Official: OfficialLook] = [
            .first: OfficialLook(role: .firstReferee, skinTone: 3, hair: .buzz, hairColor: 5),
            .second: OfficialLook(role: .secondReferee, skinTone: 7, hair: .bun, hairColor: 0, build: .lean),
            .lineA: OfficialLook(role: .lineJudge, skinTone: 1, hair: .ponytail, hairColor: 3, build: .lean),
            .lineB: OfficialLook(role: .lineJudge, skinTone: 5, hair: .crop, hairColor: 1),
        ]
        for o in Officiating.Official.allCases {
            let rig = PlayerRig(official: looks[o]!, heightM: Officiating.height(o), style: style)
            root.addChild(rig.entity)
            rigs[o] = rig
        }
        place(netHeight: CourtModel.menNetHeight)
    }

    /// Puts everyone on their post; the stand is rebuilt for the net's height.
    private func place(netHeight: Float) {
        self.netHeight = netHeight
        for child in stand.children { child.removeFromParent() }
        let h = Officiating.platformHeight(netHeight: netHeight)
        let built = RefereeStand.make(platformHeight: h, style: style)
        built.position = [0, 0, Officiating.standZ]
        stand.addChild(built)
        for (o, rig) in rigs {
            let p = Officiating.post(o, netHeight: netHeight)
            rig.entity.position = p.position
            rig.entity.orientation = simd_quatf(angle: p.yaw, axis: [0, 1, 0])
            yaws[o] = p.yaw
        }
    }

    /// Takes the drawn frame: state `s` at match time `time`, its `events`, and where the ball is
    /// drawn. Returns true when the first referee whistles a serve in.
    /// `overrides` take over from the officials' own calls (an argument), and the referees turn
    /// to `focus` when there is one.
    func update(_ s: GameState, events: [FeltEvent], time: Double, ball: SIMD3<Float>?,
                overrides: [Officiating.Official: Officiating.Action] = [:], focus: SIMD3<Float>? = nil) -> Bool {
        if let last = lastTime, time < last - 1 { reset() }
        let dt = Float(min(max(time - (lastTime ?? time), 0), 0.1))
        lastTime = time
        let net = SceneMapping.netHeight(s.settings)
        if net != netHeight { place(netHeight: net) }
        let whistle = logic.observe(events, in: s, at: time)
        let inPlay = s.phase == .rally && s.ball != nil
        for (o, rig) in rigs {
            let a = overrides[o] ?? logic.action(o, in: s, at: time)
            if rig.currentOfficialPose != a.pose || rig.currentPhase != a.phase || rig.currentMirrored != a.mirrored {
                rig.pose(a.pose, phase: a.phase, mirrored: a.mirrored)
            }
            // The referees follow the ball in play with their eyes and shoulders.
            guard o == .first || o == .second else { continue }
            let home = Officiating.post(o, netHeight: net).yaw
            let look = focus ?? (inPlay ? ball : nil)
            // Face to face with a player arguing; just a glance at the ball in play.
            let turn: Float = focus == nil ? Officiating.maxTurn : 1.3
            let want = look.map { Officiating.trackingYaw(o, ball: $0, netHeight: net, maxTurn: turn) } ?? home
            let yaw = SceneMapping.lerpAngle(yaws[o] ?? home, want, min(1, dt * 5))
            yaws[o] = yaw
            rig.entity.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])
        }
        return whistle
    }

    func reset() {
        logic.reset()
        lastTime = nil
    }
}
