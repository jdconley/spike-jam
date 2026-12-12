import Foundation
import simd

#if canImport(UIKit)
import UIKit
public typealias PlatformColor = UIColor
#elseif canImport(AppKit)
import AppKit
public typealias PlatformColor = NSColor
#endif

/// Which side a player is on. Mirrors SpikeCore's `TeamSide` without depending on it.
public enum ArtTeam: Int, Sendable, Hashable, CaseIterable {
    case home, away
}

/// Poster inks and the supporting match palette. Values are sRGB.
public enum Palette {
    public static let navy: SIMD3<Float> = [0.04, 0.045, 0.20]
    public static let cobalt: SIMD3<Float> = [0.045, 0.16, 0.95]
    public static let mint: SIMD3<Float> = [0.48, 0.98, 0.90]
    public static let pink: SIMD3<Float> = [1, 0.28, 0.48]
    public static let paper: SIMD3<Float> = [1, 1, 1]

    /// Warm skin tones, light to dark. The cool arena stays behind exposed limbs.
    public static let skin: [SIMD3<Float>] = [
        [1.00, 0.88, 0.78], [1.00, 0.80, 0.67], [0.99, 0.72, 0.56],
        [0.94, 0.64, 0.46], [0.87, 0.55, 0.37], [0.78, 0.45, 0.31],
        [0.68, 0.36, 0.24], [0.56, 0.28, 0.20], [0.45, 0.21, 0.16],
        [0.34, 0.14, 0.12],
    ]

    /// Bleachers sit outside the spotlights. Even the foam sticks stay below the
    /// brightness of the playing surface, with no team colors behind the net.
    enum Crowd {
        static let shirts: [SIMD3<Float>] = [
            [0.27, 0.44, 0.70], [0.49, 0.32, 0.64], [0.21, 0.33, 0.64], [0.34, 0.40, 0.77],
        ]
        static let faces: [SIMD3<Float>] = [[0.60, 0.48, 0.65], [0.44, 0.34, 0.55]]
        static let ink: SIMD3<Float> = [0.14, 0.17, 0.43]
        static let sticks: SIMD3<Float> = [0.43, 0.57, 0.87]
    }

    public static let homeJersey = pink
    public static let awayJersey = mint
    public static let homeLibero = paper
    public static let awayLibero = navy

    public static let hair: [SIMD3<Float>] = [
        [0.10, 0.06, 0.12], [0.21, 0.11, 0.13], [0.38, 0.19, 0.13],
        [0.99, 0.76, 0.44], [0.63, 0.23, 0.12], [0.87, 0.82, 0.80],
    ]
    public static let shoes: [SIMD3<Float>] = [paper, navy, mint, cobalt, pink]
    public static let gearDark = navy
    public static let gearLight = paper

    /// Officials keep the yellow warning card as a rule signal.
    public enum Official {
        public static let shirt: SIMD3<Float> = [0.97, 0.97, 0.97]
        /// The polo's collar and placket.
        public static let collar: SIMD3<Float> = [0.9, 0.9, 0.92]
        /// Skills Camp coach polo: cobalt with mint collar trim.
        public static let coachShirt: SIMD3<Float> = Palette.cobalt
        public static let coachCollar: SIMD3<Float> = Palette.mint
        public static let trousers: SIMD3<Float> = Palette.navy
        public static let shoes: SIMD3<Float> = [0.05, 0.05, 0.06]
        public static let belt: SIMD3<Float> = [0.12, 0.1, 0.1]
        /// The lanyard's two colors, alternating along the cord.
        public static let lanyard: (SIMD3<Float>, SIMD3<Float>) = ([0.06, 0.06, 0.07], [0.97, 0.97, 0.97])
        public static let whistle: SIMD3<Float> = [0.12, 0.12, 0.14]
        public static let flagRed: SIMD3<Float> = Palette.pink
        public static let flagYellow: SIMD3<Float> = Palette.paper
        public static let flagStick: SIMD3<Float> = [0.15, 0.15, 0.17]
        /// The referee's yellow card (a warning).
        public static let yellowCard: SIMD3<Float> = [1.0, 0.86, 0.05]
        /// The first referee's stand: a painted steel frame and a dark platform.
        public static let standFrame: SIMD3<Float> = [0.75, 0.78, 0.85]
        public static let standPad: SIMD3<Float> = Palette.cobalt
    }

    public static func jersey(_ team: ArtTeam, libero: Bool) -> SIMD3<Float> {
        switch (team, libero) {
        case (.home, false): homeJersey
        case (.away, false): awayJersey
        case (.home, true): homeLibero
        case (.away, true): awayLibero
        }
    }

    /// Shorts: a deep shade that reads against both jersey and court.
    public static func shorts(_ team: ArtTeam, libero: Bool) -> SIMD3<Float> {
        team == .home ? navy : [0.09, 0.08, 0.36]
    }

    /// Reverse the ink on light jerseys so the number stays legible across the net.
    public static func numberInk(_ team: ArtTeam, libero: Bool) -> SIMD3<Float> {
        (team == .home) == libero ? navy : paper
    }

    /// CIE L* (0...100) of an sRGB color: the order `skin` is sorted by.
    public static func lightness(_ c: SIMD3<Float>) -> Float {
        func lin(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
        let y = 0.2126 * lin(c.x) + 0.7152 * lin(c.y) + 0.0722 * lin(c.z)
        return y > 216.0 / 24389.0 ? 116 * cbrtf(y) - 16 : y * 24389.0 / 27.0
    }

    public static func color(_ c: SIMD3<Float>, alpha: Float = 1) -> PlatformColor {
        PlatformColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(alpha))
    }

    static func cgColor(_ c: SIMD3<Float>, alpha: Float = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(alpha))
    }
}
