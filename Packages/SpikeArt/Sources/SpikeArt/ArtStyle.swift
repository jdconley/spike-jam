import simd

/// Hard cut-paper lighting and arena inks shared by both rendering paths.
///
/// Colors are sRGB components in 0...1.
public struct ArtStyle: Sendable, Equatable {
    /// How a ramp band is picked: `n · l` (−1...1) at or above `litThreshold` is lit,
    /// at or above `shadowThreshold` is mid, anything lower is shadow.
    public var litThreshold: Float
    public var shadowThreshold: Float
    /// Brightness multipliers of the three bands, lit to shadow.
    public var bandLevels: SIMD3<Float>
    /// Hue shift mixed into the shadow band (anime shadows lean cool), and how much of it.
    public var shadowTint: SIMD3<Float>
    public var shadowTintAmount: Float
    /// World-space direction toward the key light. Normalized on use.
    public var lightDirection: SIMD3<Float>
    /// Ink outline thickness for players, in meters at the 1.9 m reference height.
    public var outlineWidth: Float
    /// Ink outline thickness for court props (posts, antennas, referee stand).
    public var propOutlineWidth: Float
    public var outlineColor: SIMD3<Float>
    /// `.automatic` uses `CustomMaterial` where it builds, else the banded `UnlitMaterial`.
    public var shading: Shading

    // Court and arena colors.
    public var courtColor: SIMD3<Float>
    public var freeZoneColor: SIMD3<Float>
    public var arenaFloorColor: SIMD3<Float>
    public var lineColor: SIMD3<Float>
    public var netColor: SIMD3<Float>
    public var background: SIMD3<Float>

    public enum Shading: Sendable, Equatable {
        /// `CustomMaterial` with the toon surface shader, else the banded fallback.
        case automatic
        /// Always the `UnlitMaterial` banded fallback (per-face bands baked at build time).
        case bandedFallback
    }

    public init(
        litThreshold: Float = 0.24,
        shadowThreshold: Float = -0.08,
        bandLevels: SIMD3<Float> = [1.0, 0.95, 0.82],
        shadowTint: SIMD3<Float> = [0.49, 0.39, 0.55],
        shadowTintAmount: Float = 0.65,
        lightDirection: SIMD3<Float> = [-0.45, 0.85, 0.35],
        outlineWidth: Float = 0.017,
        propOutlineWidth: Float = 0.025,
        outlineColor: SIMD3<Float> = Palette.navy,
        shading: Shading = .automatic,
        courtColor: SIMD3<Float> = [0.29, 0.755, 1.0],
        freeZoneColor: SIMD3<Float> = [0.16, 0.40, 0.92],
        arenaFloorColor: SIMD3<Float> = [0.17, 0.255, 0.62],
        lineColor: SIMD3<Float> = [1, 1, 1],
        netColor: SIMD3<Float> = Palette.navy,
        background: SIMD3<Float> = [0.36, 0.82, 1]
    ) {
        self.litThreshold = litThreshold
        self.shadowThreshold = shadowThreshold
        self.bandLevels = bandLevels
        self.shadowTint = shadowTint
        self.shadowTintAmount = shadowTintAmount
        self.lightDirection = lightDirection
        self.outlineWidth = outlineWidth
        self.propOutlineWidth = propOutlineWidth
        self.outlineColor = outlineColor
        self.shading = shading
        self.courtColor = courtColor
        self.freeZoneColor = freeZoneColor
        self.arenaFloorColor = arenaFloorColor
        self.lineColor = lineColor
        self.netColor = netColor
        self.background = background
    }

    /// Default style, retaining the original public name for package clients.
    public static let placeholder = ArtStyle()

    /// The band (0 lit, 1 mid, 2 shadow) for a normal, the same rule the shader uses.
    public func band(forNormal n: SIMD3<Float>) -> Int {
        let ndotl = simd_dot(simd_normalize(n), simd_normalize(lightDirection))
        if ndotl >= litThreshold { return 0 }
        if ndotl >= shadowThreshold { return 1 }
        return 2
    }

    /// The color of `base` in `band`, the same math the shader uses.
    public func shade(_ base: SIMD3<Float>, band: Int) -> SIMD3<Float> {
        let level = bandLevels[min(max(band, 0), 2)]
        var c = base * level
        if band == 2 { c = simd_mix(c, c * shadowTint * 2, SIMD3(repeating: shadowTintAmount)) }
        return simd_clamp(c, .zero, .one)
    }
}
