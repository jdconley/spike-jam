import Foundation
import simd

/// The officials' poses (`OfficialPose`), drawn from the FIVB Official Hand Signals and Line Judge
/// Flag Signals.
extension PoseLibrary {
    /// The left shoulder in the torso's frame at the reference build, and the arm's segment
    /// lengths to the middle of the hand, for `reach`.
    static let shoulderL = SIMD3<Float>(0.27, 0.5, 0)
    static let upperArm: Float = 0.3
    static let lowerArm: Float = 0.32

    /// The arm (`left` or right) that puts the hand on `target`, both in the torso's frame, with
    /// the elbow bending toward `pole`. Out of reach, the arm points straight at it.
    static func reach(left: Bool, to target: SIMD3<Float>, pole: SIMD3<Float> = [0, -1, -0.3]) -> LimbSpec {
        let s = left ? shoulderL : shoulderL * [-1, 1, 1]
        let toward = target - s
        let d = min(max(simd_length(toward), 0.05), upperArm + lowerArm - 0.002)
        let u = simd_normalize(toward)
        var v = pole - simd_dot(pole, u) * u
        if simd_length(v) < 1e-4 {
            let back = SIMD3<Float>(0, 0, -1)
            v = back - simd_dot(back, u) * u
        }
        v = simd_normalize(v)
        // Law of cosines: the angle at the shoulder between the reach and the upper arm.
        let c = (upperArm * upperArm + d * d - lowerArm * lowerArm) / (2 * upperArm * d)
        let a = acosf(min(max(c, -1), 1))
        let upper = cosf(a) * u + sinf(a) * v
        let elbow = s + upperArm * upper
        return LimbSpec(upper: upper, lower: simd_normalize(s + u * d - elbow))
    }

    static func official(_ pose: OfficialPose, phase raw: Float) -> PoseSpec {
        let p = raw.isFinite ? min(max(raw, 0), 1) : 0
        var s = PoseSpec()
        s.legL = .swing(0.04, bend: -0.08, out: 0.07)
        s.legR = LimbSpec.swing(0.04, bend: -0.08, out: 0.07).mirrored
        s.armL = .hanging(out: 0.12)
        s.armR = LimbSpec.hanging(out: 0.12).mirrored
        /// An arm held straight along `d`.
        func straight(_ d: SIMD3<Float>) -> LimbSpec {
            let n = simd_normalize(d)
            return LimbSpec(upper: n, lower: n)
        }
        switch pose {
        case .stand:
            break

        case .handsBehind:
            // Hands meeting at the small of the back.
            s.armL = reach(left: true, to: [0.04, 0.0, -0.19], pole: [1, -0.4, 0.3])
            s.armR = reach(left: false, to: [-0.04, 0.0, -0.2], pole: [-1, -0.4, 0.3])

        case .watch:
            // Leaning on the rail a touch, knees giving in time with the play.
            let bob = 0.5 + 0.5 * sinf(2 * .pi * p)
            s.spineLean = 0.14
            s.armL = reach(left: true, to: [0.22, 0.02, 0.32], pole: [1, -1, 0])
            s.armR = reach(left: false, to: [-0.22, 0.02, 0.32], pole: [-1, -1, 0])
            s.legL = .swing(0.08 + 0.08 * bob, bend: -0.16 - 0.16 * bob, out: 0.08)
            s.legR = LimbSpec.swing(0.08 + 0.08 * bob, bend: -0.16 - 0.16 * bob, out: 0.08).mirrored

        case .crouch:
            // Bent at the hips and knees, hands on the knees, eyes up on the line.
            s.spineLean = 0.85
            s.headPitch = 0.7
            s.legL = LimbSpec(upper: [0.14, -0.75, 0.62], lower: [0.06, -1, -0.12])
            s.legR = s.legL.mirrored
            s.armL = LimbSpec(upper: [0.14, -0.8, 0.45], lower: [0.0, -0.95, 0.2])
            s.armR = s.armL.mirrored

        case .authorizeServe:
            // From pointing at the server, out to the right, round to point down the court.
            let u = min(p / 0.6, 1)
            let e = u * u * (3 - 2 * u)
            let d = simd_normalize(simd_mix(SIMD3<Float>(-1, 0.15, 0.2), SIMD3<Float>(-0.25, 0.3, 1), SIMD3(repeating: e)))
            s.armR = LimbSpec(upper: d, lower: simd_normalize(d + [0.1, 0.1, 0.1]))
            s.fingersR = 4
            s.spineTwist = -0.15 * (1 - e)

        case .teamToServe:
            s.armR = straight([-1, 0.1, 0.12])
            s.fingersR = 4
            s.spineTwist = -0.12

        case .ballIn:
            s.armR = straight([-0.65, -0.68, 0.38])
            s.fingersR = 4
            s.spineLean = 0.12
            s.spineTwist = -0.15

        case .ballOut:
            s.armL = LimbSpec(upper: simd_normalize([0.3, -0.45, 0.85]), lower: simd_normalize([-0.02, 1, 0.06]))
            s.armR = s.armL.mirrored
            s.fingersL = 4
            s.fingersR = 4

        case .ballTouched:
            // Left hand up, fingers to the sky; the right hand's fingers brush over its top twice.
            s.armL = LimbSpec(upper: simd_normalize([0.0, -0.55, 0.85]), lower: simd_normalize([-0.2, 1, 0.1]))
            s.fingersL = 4
            let brush = 0.06 * sinf(2 * .pi * 2 * p)
            s.armR = reach(left: false, to: [0.17 + brush, 0.78, 0.33], pole: [-1, -0.6, -0.3])
            s.fingersR = 4

        case .netSide:
            // The open hand forward at the tape, on the right of it.
            s.armR = straight([-0.32, -0.22, 0.92])
            s.fingersR = 4
            s.spineLean = 0.12

        case .centerLine:
            s.armR = straight([-0.2, -0.78, 0.6])
            s.fingersR = 1
            s.spineLean = 0.2
            s.headPitch = -0.2

        case .doubleContact:
            s.armR = LimbSpec(upper: simd_normalize([-0.75, -0.15, 0.45]), lower: simd_normalize([0.05, 1, 0.08]))
            s.fingersR = 2

        case .endOfSet:
            // Forearms crossed at the chest, the left over the right.
            s.armL = reach(left: true, to: [-0.2, 0.32, 0.27], pole: [1, -1, 0.2])
            s.armR = reach(left: false, to: [0.2, 0.3, 0.22], pole: [-1, -1, 0.2])
            s.fingersL = 4
            s.fingersR = 4

        case .flagIn:
            s.armR = straight([-0.3, -0.72, 0.62])
            s.spineLean = 0.15

        case .flagOut:
            s.armR = straight([-0.12, 1, 0.06])
            s.headPitch = 0.1

        case .fingerWag:
            // A finger up by the face, wagging no; the other hand on the hip.
            let wag = 0.12 * sinf(2 * .pi * 2 * p)
            s.armR = reach(left: false, to: [-0.22 + wag, 0.72, 0.3], pole: [-1, -1, 0])
            s.fingersR = 1
            s.armL = LimbSpec(upper: simd_normalize([0.8, -0.55, -0.1]), lower: simd_normalize([-0.6, 0.1, 0.3]))
            s.headPitch = -0.05 + 0.5 * wag
            s.spineTwist = 0.6 * wag

        case .pointEyes:
            // Two fingers to the eyes, then out at the spot.
            if p < 0.5 {
                s.armR = reach(left: false, to: [-0.05, 0.8, 0.14], pole: [-1, -1, 0])
            } else {
                s.armR = straight([-0.4, -0.45, 0.8])
            }
            s.fingersR = 2
            s.headPitch = p < 0.5 ? 0.05 : -0.15

        case .yellowCard:
            // The card high in the right hand, the arm toward the player; a beat of stillness.
            s.armR = straight([-0.35, 0.9, 0.25])
            s.showCard = true
            s.headPitch = 0.05

        case .flagTouched:
            // The flag held up in front, the free palm flat on its top.
            let hand = SIMD3<Float>(-0.05, 0.36, 0.36)
            s.armR = reach(left: false, to: hand, pole: [-1, -1, 0])
            s.flagDir = [0, 1, 0]
            s.armL = reach(left: true, to: hand + [0.01, LineFlag.handToTop + 0.05, 0], pole: [1, -0.6, 0])
            s.fingersL = 4
        }
        return s
    }
}
