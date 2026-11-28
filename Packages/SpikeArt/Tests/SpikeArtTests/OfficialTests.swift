import Foundation
import RealityKit
import simd
import Testing
@testable import SpikeArt

@MainActor @Suite struct OfficialTests {
    static func all(_ root: Entity) -> [Entity] {
        var out: [Entity] = [root]
        var i = 0
        while i < out.count { out.append(contentsOf: out[i].children); i += 1 }
        return out
    }

    @Test(arguments: OfficialPose.allCases) func everyOfficialPoseBuilds(_ pose: OfficialPose) {
        for role in OfficialLook.Role.allCases {
            let rig = PlayerRig(official: OfficialLook(role: role, skinTone: 4, hair: .buzz), heightM: 1.8)
            for mirrored in [false, true] {
                for phase: Float in [0, 0.3, 0.6, 1, -1, 2, .nan] {
                    rig.pose(pose, phase: phase, mirrored: mirrored)
                    #expect(rig.currentOfficialPose == pose && rig.currentMirrored == mirrored)
                    for e in Self.all(rig.entity) {
                        let m = e.transform.matrix
                        let finite = [m.columns.0, m.columns.1, m.columns.2, m.columns.3].allSatisfy {
                            $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite
                        }
                        #expect(finite, "\(role) \(pose) \(phase): \(e.name) has a non-finite transform")
                    }
                    let lowest = rig.probes.map { $0.position(relativeTo: rig.entity).y }.min() ?? 1
                    #expect(abs(lowest) < 1e-3, "\(role) \(pose) \(phase) floats or sinks: \(lowest)")
                }
            }
        }
    }

    @Test func uniformAndKit() {
        let first = PlayerRig(official: OfficialLook(role: .firstReferee, skinTone: 2), heightM: 1.8)
        let line = PlayerRig(official: OfficialLook(role: .lineJudge, skinTone: 7), heightM: 1.75)
        let names = { (r: PlayerRig) in Set(Self.all(r.entity).map(\.name)) }
        #expect(names(first).contains("whistle") && names(first).contains("lanyard"))
        #expect(!names(first).contains("lineFlag"))
        #expect(names(line).contains("lineFlag") && !names(line).contains("whistle"))
        // No bare legs or socks on an official; a player keeps them.
        #expect(!names(first).contains("sock"))
        #expect(names(PlayerRig(look: .init(skinTone: 1, number: 3, team: .home), heightM: 1.9)).contains("sock"))
        #expect(first.official?.role == .firstReferee && first.look.number == 0)
    }

    /// Fingers show only for the finger signals: two for a double contact, an open hand pointing.
    @Test func fingers() {
        let rig = PlayerRig(official: OfficialLook(role: .firstReferee, skinTone: 2), heightM: 1.8)
        func shown(_ side: Int) -> Int { rig.fingers[side].filter(\.isEnabled).count }
        rig.pose(.stand, phase: 0, mirrored: false)
        #expect(shown(0) == 0 && shown(1) == 0)
        rig.pose(.doubleContact, phase: 0, mirrored: false)
        #expect(shown(1) == 2 && shown(0) == 0)
        rig.pose(.doubleContact, phase: 0, mirrored: true)
        #expect(shown(0) == 2 && shown(1) == 0)
        rig.pose(.ballOut, phase: 0, mirrored: false)
        #expect(shown(0) == 4 && shown(1) == 4)
    }

    /// Side signals point toward the official's right (−x, as built facing +z), mirrored to the left.
    @Test func sideSignalsPointTheRightWay() {
        let rig = PlayerRig(official: OfficialLook(role: .firstReferee, skinTone: 2), heightM: 1.9)
        func hand(_ side: Int) -> SIMD3<Float> {
            rig.elbow[side].convert(position: [0, -0.32, 0], to: rig.entity)
        }
        rig.pose(.teamToServe, phase: 0, mirrored: false)
        #expect(hand(1).x < -0.75 && hand(1).y > 1.3)
        rig.pose(.teamToServe, phase: 0, mirrored: true)
        #expect(hand(0).x > 0.75 && hand(0).y > 1.3)
        // Ball in: the hand low, out to that side.
        rig.pose(.ballIn, phase: 0, mirrored: false)
        #expect(hand(1).x < -0.5 && hand(1).y < 1.2)
        // Ball out: both hands up in front of the chest.
        rig.pose(.ballOut, phase: 0, mirrored: false)
        for side in 0..<2 {
            #expect(hand(side).z > 0.2 && hand(side).y > 1.5)
        }
    }

    /// The yellow card is palmed until the sanction signal shows it, high above the head.
    @Test func yellowCardOnlyWhenShown() {
        let rig = PlayerRig(official: OfficialLook(role: .firstReferee, skinTone: 2), heightM: 1.9)
        let card = try! #require(rig.card)
        #expect(!card.isEnabled)
        rig.pose(.yellowCard, phase: 0.5, mirrored: false)
        #expect(card.isEnabled)
        #expect(card.convert(position: .zero, to: rig.entity).y > 2.1)
        rig.pose(.fingerWag, phase: 0.2, mirrored: false)
        #expect(!card.isEnabled)
        #expect(PlayerRig(official: OfficialLook(role: .lineJudge, skinTone: 2), heightM: 1.9).card == nil)
    }

    @Test func reachPutsTheHandOnTarget() {
        let t = SIMD3<Float>(0.1, 0.4, 0.35)
        let arm = PoseLibrary.reach(left: true, to: t)
        let hand = PoseLibrary.shoulderL + PoseLibrary.upperArm * simd_normalize(arm.upper)
            + PoseLibrary.lowerArm * simd_normalize(arm.lower)
        #expect(simd_distance(hand, t) < 1e-3)
    }

    /// The line judge's touched signal: the flag stands up with the free palm on its top.
    @Test func touchedFlagUprightWithPalmOnTop() {
        let rig = PlayerRig(official: OfficialLook(role: .lineJudge, skinTone: 2), heightM: 1.9)
        rig.pose(.flagTouched, phase: 0, mirrored: false)
        let flag = try! #require(rig.flag)
        let grip = flag.convert(position: .zero, to: rig.entity)
        let top = flag.convert(position: [0, -LineFlag.handToTop, 0], to: rig.entity)
        #expect(top.y - grip.y > LineFlag.handToTop * 0.95)
        let palm = rig.elbow[0].convert(position: [0, -0.32, 0], to: rig.entity)
        #expect(simd_distance(palm, top) < 0.12)
        // Out: the flag points at the roof; in: at the floor.
        rig.pose(.flagOut, phase: 0, mirrored: false)
        #expect(flag.convert(position: [0, -LineFlag.handToTop, 0], to: rig.entity).y > 2.2)
        rig.pose(.flagIn, phase: 0, mirrored: false)
        let inGrip = flag.convert(position: .zero, to: rig.entity)
        let inTip = flag.convert(position: [0, -LineFlag.handToTop, 0], to: rig.entity)
        #expect(inTip.y < inGrip.y - 0.3 && inTip.z > inGrip.z)
    }

    @Test func standAndEyeLine() {
        let stand = RefereeStand.make(platformHeight: 1.2)
        let b = stand.visualBounds(relativeTo: nil)
        #expect(abs(b.max.y - (1.2 + RefereeStand.railHeight + 0.06)) < 0.05)
        #expect(b.min.y > -0.05)
        // A first referee's eyes ~50 cm over a men's net from a platform sized for it.
        let eye = PlayerRig.eyeHeight(forHeight: 1.8)
        #expect(eye > 1.6 && eye < 1.75)
    }
}
