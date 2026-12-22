import Foundation
import simd

/// One limb: the directions of its upper and lower segments.
/// Arms are in the torso's frame, legs in the pelvis's: +y up, +z forward, +x the player's left.
struct LimbSpec {
    var upper: SIMD3<Float>
    var lower: SIMD3<Float>

    /// The same limb on the other side.
    var mirrored: LimbSpec { LimbSpec(upper: upper * [-1, 1, 1], lower: lower * [-1, 1, 1]) }

    static func hanging(out: Float = 0.1) -> LimbSpec { LimbSpec(upper: [out, -1, 0.03], lower: [out * 0.6, -1, 0.2]) }

    /// A limb swung forward by `swing` radians (negative is back) in the sagittal plane, with the
    /// lower segment bent a further `bend` (forward for arms, back for legs with a negative bend).
    static func swing(_ swing: Float, bend: Float, out: Float = 0.08) -> LimbSpec {
        LimbSpec(upper: [out, -cosf(swing), sinf(swing)],
                 lower: [out * 0.5, -cosf(swing + bend), sinf(swing + bend)])
    }

    func mix(_ o: LimbSpec, _ t: Float) -> LimbSpec {
        LimbSpec(upper: simd_mix(upper, o.upper, SIMD3(repeating: t)), lower: simd_mix(lower, o.lower, SIMD3(repeating: t)))
    }
}

/// Every joint of a pose.
struct PoseSpec {
    var pelvisPitch: Float = 0   // whole body tips forward (dives)
    var forward: Float = 0       // pelvis shift forward, meters
    var spineLean: Float = 0.04  // forward bend
    var spineTwist: Float = 0    // + turns the chest to the player's left
    var headPitch: Float = 0     // + looks up
    var toePoint: Float = 0      // + tips the toes down
    var armL = LimbSpec.hanging()
    var armR = LimbSpec.hanging().mirrored
    var legL = LimbSpec(upper: [0.05, -1, 0.03], lower: [0.04, -1, -0.03])
    var legR = LimbSpec(upper: [-0.05, -1, 0.03], lower: [-0.04, -1, -0.03])
    /// Fingers shown on each hand (officials' rigs only): 0 is the plain hand.
    var fingersL = 0
    var fingersR = 0
    /// Where a line judge's flag points, in the torso's frame; nil is along the forearm.
    var flagDir: SIMD3<Float>?
    /// A referee's yellow card, in the right hand.
    var showCard = false

    /// The same pose with left and right swapped.
    var mirrored: PoseSpec {
        var m = self
        m.spineTwist = -spineTwist
        m.armL = armR.mirrored
        m.armR = armL.mirrored
        m.legL = legR.mirrored
        m.legR = legL.mirrored
        m.fingersL = fingersR
        m.fingersR = fingersL
        m.flagDir = flagDir.map { $0 * [-1, 1, 1] }
        // The card stays in the right hand.
        m.showCard = false
        return m
    }
}

enum PoseLibrary {
    static func spec(_ pose: Pose, phase raw: Float) -> PoseSpec {
        let p = raw.isFinite ? min(max(raw, 0), 1) : 0
        let cyc = sinf(2 * .pi * p)
        var s = PoseSpec()
        switch pose {
        case .stand:
            s.legL = .swing(0.06, bend: -0.12, out: 0.06)
            s.legR = LimbSpec.swing(0.06, bend: -0.12, out: 0.06).mirrored

        case .run:
            let a = 0.7 * cyc
            let kneeL = 0.35 + 1.0 * max(0, sinf(2 * .pi * p + 1.2))
            let kneeR = 0.35 + 1.0 * max(0, -sinf(2 * .pi * p + 1.2))
            s.legL = .swing(a, bend: -kneeL, out: 0.04)
            s.legR = LimbSpec.swing(-a, bend: -kneeR, out: 0.04).mirrored
            s.armL = .swing(-0.75 * cyc, bend: 1.45, out: 0.12)
            s.armR = LimbSpec.swing(0.75 * cyc, bend: 1.45, out: 0.12).mirrored
            s.spineLean = 0.28
            s.spineTwist = 0.18 * cyc
            s.toePoint = 0.2

        case .shuffle:
            // Athletic ready stance, feet stepping wide and back together.
            let step = 0.1 * cyc
            s.spineLean = 0.38
            s.legL = LimbSpec(upper: [0.36 + step, -0.82, 0.42], lower: [0.22 + step, -1, -0.2])
            s.legR = LimbSpec(upper: [0.36 - step, -0.82, 0.42], lower: [0.22 - step, -1, -0.2]).mirrored
            s.armL = LimbSpec(upper: [0.22, -0.55, 0.8], lower: [0.05, -0.15, 1])
            s.armR = s.armL.mirrored
            s.headPitch = 0.3

        case .approach:
            // The last two steps: arms swing from far back (0) to forward and up (1), hips loaded.
            let drive = p * p
            let load = sinf(.pi * p)
            let arms = -1.35 - 0.42 * load + 2.65 * drive
            s.spineLean = 0.45 + 0.32 * load - 0.31 * drive
            s.legL = .swing(0.68 + 0.48 * load - 0.37 * drive, bend: -0.88 - 0.57 * load, out: 0.08)
            s.legR = LimbSpec.swing(-0.25, bend: -1.1, out: 0.06).mirrored
            s.armL = .swing(arms, bend: 0.15, out: 0.14)
            s.armR = LimbSpec.swing(arms, bend: 0.15, out: 0.14).mirrored
            s.headPitch = 0.35

        case .jump:
            // Takeoff (0) to the top (1): arms drive up, legs tuck.
            let arms = 1.6 + 1.25 * p
            s.spineLean = 0.12 - 0.15 * p
            s.legL = .swing(0.2 + 0.4 * p, bend: -0.25 - 0.6 * p, out: 0.07)
            s.legR = LimbSpec.swing(0.15 + 0.3 * p, bend: -0.3 - 0.7 * p, out: 0.07).mirrored
            s.armL = .swing(arms, bend: 0.1, out: 0.16)
            s.armR = LimbSpec.swing(arms, bend: 0.1, out: 0.16).mirrored
            s.toePoint = 0.6
            s.headPitch = 0.3

        case .serve:
            // Present the ball on the left palm, toss, load, then snap the right arm through.
            let load = min(1, p / 0.36)
            let u = load * load * (3 - 2 * load)
            let hit = spec(.spikeSwing, phase: max(0, (p - 0.27) / 0.46))
            s.armL = LimbSpec(upper: [0.32, -0.94, 0.32], lower: [0.10, -0.23, 1]).mix(hit.armL, u)
            s.armR = LimbSpec(upper: [-0.7, -0.4, -0.5], lower: [-0.4, 1, 0.1]).mix(hit.armR, u)
            s.spineTwist = -0.18 + (hit.spineTwist + 0.18) * u
            s.spineLean = 0.03 + (hit.spineLean - 0.03) * u
            s.headPitch = 0.10 + hit.headPitch * u
            let jump = min(1, max(0, (p - 0.32) / 0.13))
            let bend = 0.09 + 0.38 * sinf(.pi * load)
            s.legL = LimbSpec.swing(bend + 0.14, bend: -2 * bend, out: 0.15).mix(hit.legL, jump)
            s.legR = LimbSpec.swing(bend - 0.14, bend: -2 * bend, out: 0.15).mirrored.mix(hit.legR, jump)
            s.toePoint = jump * hit.toePoint

        case .spikeSwing:
            // Cocked bow-and-arrow (0), contact high and in front (0.5), follow-through (1).
            let cocked = LimbSpec(upper: [-0.8, 0.55, -0.25], lower: [0.15, 0.7, -0.7])
            let contact = LimbSpec(upper: [-0.18, 0.95, 0.3], lower: [-0.12, 0.95, 0.35])
            let through = LimbSpec(upper: [0.25, -0.5, 0.85], lower: [0.35, -0.75, 0.55])
            // Hold the bow, whip over the top and decelerate across the chest.
            let wind = min(1, 2 * p)
            let release = max(0, 2 * p - 1)
            let whip = wind * wind * wind
            let brake = 1 - (1 - release) * (1 - release)
            let hit = p < 0.5 ? cocked.mix(contact, whip) : contact.mix(through, brake)
            s.armR = hit
            let reach = LimbSpec(upper: [0.25, 0.85, 0.5], lower: [0.15, 0.9, 0.45])
            let pulled = LimbSpec(upper: [0.35, -0.75, 0.4], lower: [0.15, -0.6, 0.8])
            s.armL = reach.mix(pulled, p)
            s.spineLean = -0.34 + 0.34 * whip + 0.57 * brake
            s.spineTwist = 0.76 - 0.62 * whip - 0.72 * brake
            s.headPitch = 0.4 - 0.4 * p
            s.legL = .swing(0.58 - 0.45 * brake, bend: -1.23 + 0.83 * brake, out: 0.11)
            s.legR = LimbSpec.swing(-0.19 + 0.55 * brake, bend: -0.84 + 0.42 * brake, out: 0.10).mirrored
            s.toePoint = 0.6

        case .block:
            // Hands up, then pressing over the net.
            s.armL = LimbSpec(upper: [0.16, 1, 0.08 + 0.35 * p], lower: [0.12, 1, 0.12 + 0.45 * p])
            s.armR = s.armL.mirrored
            s.spineLean = 0.02 + 0.1 * p
            s.legL = .swing(0.1, bend: -0.15, out: 0.08)
            s.legR = LimbSpec.swing(0.1, bend: -0.15, out: 0.08).mirrored
            s.headPitch = 0.2
            s.toePoint = 0.3 * p

        case .passPlatform:
            // Low and wide, arms straight together in a platform, sinking until they're under a ball at the knees.
            s.spineLean = 0.5 + 0.25 * p
            s.legL = LimbSpec(upper: [0.38, -0.65 + 0.4 * p, 0.75], lower: [0.16, -1, -0.12])
            s.legR = s.legL.mirrored
            // The lean tips them down too.
            s.armL = LimbSpec(upper: [-0.4, -0.6 + 0.55 * p, 0.75], lower: [-0.4, -0.6 + 0.55 * p, 0.75])
            s.armR = s.armL.mirrored
            s.headPitch = 0.45

        case .setHands:
            // Elbows out, hands shaping a window above the forehead.
            let push = p * p * p
            s.armL = LimbSpec(upper: [0.70 - 0.47 * push, 0.36 + 0.59 * push, 0.46], lower: [-0.52 + 0.36 * push, 0.82, 0.31 + 0.20 * push])
            s.armR = s.armL.mirrored
            s.spineLean = -0.06
            s.headPitch = 0.4
            s.legL = .swing(0.42 - 0.27 * push, bend: -0.72 + 0.47 * push, out: 0.07)
            s.legR = LimbSpec.swing(0.2, bend: -0.4, out: 0.07).mirrored

        case .dive:
            // Lunge (0) to laid out along the floor, arms reaching (1).
            s.pelvisPitch = 0.5 + 0.95 * p
            s.forward = 0.4 * p
            s.spineLean = 0.2 * (1 - p)
            s.headPitch = 0.6 + 0.4 * p
            s.armL = LimbSpec(upper: [0.28, 0.6 + 0.35 * p, 0.6], lower: [0.18, 0.7 + 0.3 * p, 0.6])
            s.armR = s.armL.mirrored
            s.legL = .swing(-0.15 * p, bend: -0.2, out: 0.1)
            s.legR = LimbSpec.swing(0.9 - 0.7 * p, bend: -1.2 + 0.6 * p, out: 0.12).mirrored
            s.toePoint = 0.8

        case .armWave:
            // Both arms flailing overhead, out of step with each other.
            let a = sinf(2 * .pi * p), b = sinf(2 * .pi * p + 2.1)
            s.armL = LimbSpec(upper: simd_normalize([0.55 + 0.35 * a, 0.75, 0.2 + 0.25 * b]),
                              lower: simd_normalize([0.2 + 0.6 * b, 0.9, 0.3]))
            s.armR = LimbSpec(upper: simd_normalize([0.55 + 0.35 * b, 0.75, 0.2 + 0.25 * a]),
                              lower: simd_normalize([0.2 + 0.6 * a, 0.9, 0.3])).mirrored
            s.spineLean = 0.1 + 0.08 * a
            s.spineTwist = 0.15 * b
            s.headPitch = 0.25
            s.legL = .swing(0.1, bend: -0.2, out: 0.12)
            s.legR = LimbSpec.swing(0.05, bend: -0.15, out: 0.12).mirrored

        case .stomp:
            // A knee up and down, fists pumping at the floor.
            let up = max(0, sinf(2 * .pi * p))
            s.legL = .swing(0.15 + 1.1 * up, bend: -0.3 - 1.2 * up, out: 0.08)
            s.legR = LimbSpec.swing(0.05, bend: -0.25, out: 0.08).mirrored
            let fists = LimbSpec(upper: simd_normalize([0.35, -0.45 - 0.3 * up, 0.5]), lower: simd_normalize([0.05, -0.8, 0.4]))
            s.armL = fists
            s.armR = fists.mirrored
            s.spineLean = 0.35 + 0.15 * up
            s.headPitch = 0.1

        case .pointDown:
            // Leaning in, jabbing a finger at the floor, the other fist on the hip.
            let jab = 0.08 * sinf(2 * .pi * 2 * p)
            s.armR = LimbSpec(upper: simd_normalize([-0.3, -0.55 - jab, 0.75]), lower: simd_normalize([-0.25, -0.9 - jab, 0.45]))
            s.armL = LimbSpec(upper: simd_normalize([0.8, -0.55, -0.1]), lower: simd_normalize([-0.6, 0.1, 0.3]))
            s.spineLean = 0.45
            s.spineTwist = -0.2
            s.headPitch = 0.55
            s.legL = .swing(0.35, bend: -0.45, out: 0.1)
            s.legR = LimbSpec.swing(-0.1, bend: -0.2, out: 0.1).mirrored

        case .handsOnHead:
            // Hands clamped on the head, swaying.
            let sway = 0.12 * sinf(2 * .pi * p)
            s.armL = LimbSpec(upper: simd_normalize([0.85, 0.5, 0.15]), lower: simd_normalize([-0.6, 0.75, 0.05]))
            s.armR = s.armL.mirrored
            s.spineLean = -0.2 + sway
            s.spineTwist = sway
            s.headPitch = 0.45
            s.legL = .swing(0.05, bend: -0.1, out: 0.1)
            s.legR = LimbSpec.swing(0.05, bend: -0.1, out: 0.1).mirrored

        case .kick:
            // A swing of the leg at the floor, arms flung back.
            let k = sinf(.pi * p)
            s.legR = LimbSpec.swing(-0.4 + 1.3 * k, bend: -0.6 + 0.5 * k, out: 0.08).mirrored
            s.legL = .swing(0.05, bend: -0.25, out: 0.08)
            s.armL = .swing(-0.6 * k, bend: 0.4, out: 0.3)
            s.armR = LimbSpec.swing(-0.6 * k, bend: 0.4, out: 0.3).mirrored
            s.spineLean = -0.1 + 0.2 * k

        case .idle:
            // Weight on one leg, breathing.
            let breath = sinf(2 * .pi * p)
            s.armL = LimbSpec(upper: simd_normalize([0.30 + 0.02 * breath, -1, 0.04]), lower: simd_normalize([0.02, -1, 0.34]))
            s.armR = LimbSpec(upper: simd_normalize([0.26 + 0.02 * breath, -1, 0.0]), lower: simd_normalize([0.04, -1, 0.28])).mirrored
            s.spineLean = 0.02 + 0.015 * breath
            s.spineTwist = 0.05
            s.headPitch = 0.02 * breath
            s.legL = .swing(0.10, bend: -0.16, out: 0.16)
            s.legR = LimbSpec.swing(0.0, bend: -0.03, out: 0.08).mirrored

        case .talk:
            // One hand making the point, the other helping.
            let a = sinf(2 * .pi * p), b = sinf(4 * .pi * p + 0.8)
            s.armR = LimbSpec(upper: simd_normalize([-0.42, -0.72 + 0.1 * a, 0.42]), lower: simd_normalize([-0.18 + 0.22 * a, 0.42 + 0.22 * b, 0.82]))
            s.armL = LimbSpec(upper: simd_normalize([0.40, -0.86, 0.18]), lower: simd_normalize([-0.10 - 0.16 * b, -0.02 + 0.16 * a, 0.9]))
            s.spineLean = 0.05 + 0.03 * a
            s.spineTwist = 0.08 * b
            s.headPitch = 0.05 * a
            s.legL = .swing(0.08, bend: -0.12, out: 0.14)
            s.legR = LimbSpec.swing(0.0, bend: -0.04, out: 0.09).mirrored

        case .armsCrossed:
            // Not impressed.
            let breath = 0.02 * sinf(2 * .pi * p)
            s.armL = LimbSpec(upper: simd_normalize([0.34, -0.78 + breath, 0.46]), lower: simd_normalize([-0.94, 0.24, 0.26]))
            s.armR = LimbSpec(upper: simd_normalize([-0.34, -0.84 + breath, 0.42]), lower: simd_normalize([0.94, 0.10, 0.34]))
            s.spineLean = -0.06 + breath
            s.headPitch = 0.06
            s.legL = .swing(0.04, bend: -0.06, out: 0.17)
            s.legR = LimbSpec.swing(0.0, bend: -0.02, out: 0.13).mirrored

        case .mop:
            // Both hands on the handle, leaning into each push.
            let push = sinf(2 * .pi * p)
            s.armL = LimbSpec(upper: simd_normalize([0.16, -0.70 + 0.12 * push, 0.55 + 0.2 * push]), lower: simd_normalize([-0.36, -0.22, 0.85]))
            s.armR = LimbSpec(upper: simd_normalize([-0.16, -0.42 + 0.12 * push, 0.62 + 0.2 * push]), lower: simd_normalize([0.34, 0.12, 0.85]))
            s.spineLean = 0.24 + 0.10 * push
            s.headPitch = -0.28
            s.legL = .swing(0.34 + 0.08 * push, bend: -0.38, out: 0.10)
            s.legR = LimbSpec.swing(-0.18, bend: -0.18, out: 0.09).mirrored

        case .celebrate:
            // Fists up in a V, bouncing.
            let bounce = 0.5 + 0.5 * cyc
            s.armL = LimbSpec(upper: [0.62, 0.78, 0.12], lower: [0.5, 0.86, 0.08 + 0.2 * bounce])
            s.armR = s.armL.mirrored
            s.spineLean = -0.12
            s.headPitch = 0.35
            s.legL = .swing(0.12 + 0.2 * bounce, bend: -0.25 - 0.35 * bounce, out: 0.1)
            s.legR = LimbSpec.swing(0.12 + 0.2 * bounce, bend: -0.25 - 0.35 * bounce, out: 0.1).mirrored
        }
        return s
    }
}
