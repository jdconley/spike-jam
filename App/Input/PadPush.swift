import Foundation
import SpikeCore

/// A stick's push as one of eight directions (or four cardinal directions when
/// `fourWay` is true), steady at the boundaries: past the dead zone to start,
/// and a direction holds until the push is `hysteresis` past its edge (or most
/// of the way back to the center). Thumbs on glass, sticks and d-pads all go
/// through it, in their own units.
struct PadPush {
    /// Degrees past its slice edge a direction still holds.
    static let hysteresis = 8.0
    /// How much of the dead zone a push comes back inside to be no push.
    static let letGo = 0.7

    let deadZone: Double
    let fourWay: Bool
    private(set) var direction: PadDirection?

    init(deadZone: Double, fourWay: Bool = false) {
        self.deadZone = deadZone
        self.fourWay = fourWay
    }

    /// Where the stick is from its center, `right` and `up` positive. True when the direction changed.
    mutating func move(right: Double, up: Double) -> Bool {
        let next = pick(right, up)
        defer { direction = next }
        return next != direction
    }

    private func pick(_ right: Double, _ up: Double) -> PadDirection? {
        let m = hypot(right, up)
        guard m > deadZone * (direction == nil ? 1 : Self.letGo) else { return nil }
        // Clockwise from up.
        let angle = atan2(right, up) * 180 / .pi
        let halfSlice = fourWay ? 45.0 : 22.5
        if let direction {
            let off = abs((angle - Double(direction.rawValue) * 45).remainder(dividingBy: 360))
            if off <= halfSlice + Self.hysteresis { return direction }
        }
        if fourWay {
            let quadrant = (Int((angle / 90).rounded()) + 4) % 4
            return PadDirection(rawValue: UInt8(quadrant * 2))
        }
        return PadDirection(rawValue: UInt8((Int((angle / 45).rounded()) + 8) % 8))
    }
}
