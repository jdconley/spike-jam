#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// An analytic ball flight under constant gravity, with optional spin curve
/// (quadratic Magnus bend that preserves endpoints) and float wobble. Times are
/// absolute match seconds.
public struct Flight: Codable, Equatable, Sendable {
    public var p0: Vec3
    public var v0: Vec3
    public var startTime: Double
    public var duration: Double
    /// Mid-flight arc offset (at u = 0.5) multiplied by 4·u·(1 − u): exact 0 at
    /// launch and landing, constant acceleration −8·curve/d² throughout.
    public var curve: Vec3
    /// Lateral S-wave flutter amplitude in metres (float serves), 0 at launch
    /// and landing.
    public var wobble: Float

    public init(p0: Vec3, v0: Vec3, startTime: Double, duration: Double,
                curve: Vec3 = Vec3(x: 0, y: 0, z: 0), wobble: Float = 0) {
        self.p0 = p0
        self.v0 = v0
        self.startTime = startTime
        self.duration = duration
        self.curve = curve
        self.wobble = wobble
    }

    public var endTime: Double { startTime + duration }

    static let g = Vec3(x: 0, y: Tuning.gravity, z: 0)

    /// The flight that leaves `from` at `startTime` and reaches `to` after
    /// `duration` seconds.
    public static func make(from: Vec3, to: Vec3, duration: Double, startTime: Double,
                            curve: Vec3 = Vec3(x: 0, y: 0, z: 0), wobble: Float = 0) -> Flight {
        let d = Float(duration)
        let v = (to - from - g * (0.5 * d * d)) * (1 / d)
        return Flight(p0: from, v0: v, startTime: startTime, duration: duration, curve: curve, wobble: wobble)
    }

    /// Like `make`, but if the flight crosses the net below `netClearance`
    /// it is lengthened (same endpoints) until it crosses at exactly that
    /// height. With fixed gravity the endpoints and duration fix the arc, so
    /// more time is the only way to a higher peak.
    public static func makeClearing(from: Vec3, to: Vec3, duration: Double, startTime: Double, netClearance: Float,
                                    curve: Vec3 = Vec3(x: 0, y: 0, z: 0), wobble: Float = 0) -> Flight {
        let f = make(from: from, to: to, duration: duration, startTime: startTime, curve: curve, wobble: wobble)
        guard let y = f.heightAtNet(), y < netClearance else { return f }
        // Crossing fraction k of the way along: y = y0 + Δy·k − ½g·d²·k(1−k) + 4·curve.y·k(1−k).
        let k = -from.x / (to.x - from.x)
        let need = netClearance - from.y - (to.y - from.y) * k - 4 * curve.y * k * (1 - k)
        guard need > 0 else { return f }
        let d2 = need / (-0.5 * Tuning.gravity * k * (1 - k))
        return make(from: from, to: to, duration: max(duration, Double(d2.squareRoot())), startTime: startTime,
                    curve: curve, wobble: wobble)
    }

    public func position(at t: Double) -> Vec3 {
        let s = Float(t - startTime)
        var p = p0 + v0 * s + Flight.g * (0.5 * s * s)
        let d = Float(duration)
        if d > 1e-6 {
            let u = s / d
            if curve.x != 0 || curve.y != 0 || curve.z != 0 {
                p = p + curve * (4 * u * (1 - u))
            }
            if wobble != 0 {
                p.z += wobble * sinf(2 * .pi * u) * sinf(.pi * u)
            }
        }
        return p
    }

    public func velocity(at t: Double) -> Vec3 {
        let s = Float(t - startTime)
        var v = v0 + Flight.g * s
        let d = Float(duration)
        if d > 1e-6 {
            let u = s / d
            if curve.x != 0 || curve.y != 0 || curve.z != 0 {
                v = v + curve * (4 * (1 - 2 * u) / d)
            }
            if wobble != 0 {
                let pi = Float.pi
                let du = pi * (2 * cosf(2 * pi * u) * sinf(pi * u) + sinf(2 * pi * u) * cosf(pi * u))
                v.z += wobble * du / d
            }
        }
        return v
    }

    /// The ball's height where it crosses x = 0 during the flight, or nil if
    /// it never does.
    public func heightAtNet() -> Float? {
        guard abs(v0.x) > 1e-6 else { return nil }
        let s = -p0.x / v0.x
        guard s >= 0 && Double(s) <= duration else { return nil }
        return position(at: startTime + Double(s)).y
    }

    /// The absolute time the ball passes height `y` on its way down, or nil
    /// if it never does after the start.
    public func timeDescending(through y: Float) -> Double? {
        let d = Float(duration)
        let cy = d > 1e-6 ? curve.y : 0
        let a = 0.5 * Tuning.gravity - (d > 1e-6 ? 4 * cy / (d * d) : 0)
        let b = v0.y + (d > 1e-6 ? 4 * cy / d : 0)
        let c = p0.y - y
        let disc = b * b - 4 * a * c
        guard disc >= 0 else { return nil }
        let r = disc.squareRoot()
        let s = max((-b - r) / (2 * a), (-b + r) / (2 * a))
        return s > 0 ? startTime + Double(s) : nil
    }
}
