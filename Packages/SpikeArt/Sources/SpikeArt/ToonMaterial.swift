import CoreGraphics
import Foundation
import Metal
import RealityKit
import simd

/// The cel-shaded look: flat albedo times a 3-band light ramp, plus an ink outline.
///
/// Two paths, picked once per `ArtStyle`:
/// - **Custom:** a `CustomMaterial` running `ToonShaderSource`, unlit, banding by the world-space
///   normal against `ArtStyle.lightDirection`. Bands follow the limbs as they move.
/// - **Banded fallback:** where `CustomMaterial` can't be built (no Metal device, a simulator
///   that refuses it), each mesh is split per face into three `UnlitMaterial`s by its rest-pose
///   normal. Bands are baked, so they turn with the part, which is fine for placeholder art.
///
/// The outline is an inverted hull: the mesh pushed out along smoothed normals, drawn black with
/// front faces culled, so only the rim behind the silhouette shows.
@MainActor
public enum ToonMaterial {
    /// Which path a style resolves to.
    public enum Path: Sendable, Equatable { case custom, bandedFallback }

    private static var compiledShader: CustomMaterial.SurfaceShader?
    private static var shaderFailed = false
    private static var ramps: [ArtStyle: TextureResource] = [:]
    private static var white: TextureResource?
    /// The plain-colored materials made so far: making one takes a while, and they're all alike.
    private static var plain: [PlainKey: CustomMaterial] = [:]

    private struct PlainKey: Hashable {
        var color: SIMD3<Float>
        var style: ArtStyle
        var light: SIMD3<Float>
    }

    /// The path `style` uses on this device.
    public static func path(for style: ArtStyle) -> Path {
        if style.shading == .bandedFallback { return .bandedFallback }
        return surfaceShader() != nil && (try? customMaterial(color: [1, 1, 1], texture: nil, style: style)) != nil
            ? .custom : .bandedFallback
    }

    /// A toon `CustomMaterial`, or `nil` when the custom path isn't available.
    public static func custom(color: SIMD3<Float>, texture: TextureResource? = nil,
                              style: ArtStyle = .placeholder) -> CustomMaterial? {
        guard style.shading == .automatic else { return nil }
        guard texture == nil else { return try? customMaterial(color: color, texture: texture, style: style) }
        let key = PlainKey(color: color, style: style, light: style.lightDirection)
        if let made = plain[key] { return made }
        let made = try? customMaterial(color: color, texture: nil, style: style)
        plain[key] = made
        return made
    }

    /// The three fallback band materials, lit to shadow, indexed by `ArtStyle.band(forNormal:)`.
    public static func banded(color: SIMD3<Float>, texture: TextureResource? = nil,
                              style: ArtStyle = .placeholder) -> [UnlitMaterial] {
        (0..<3).map { band in
            var m = UnlitMaterial(color: Palette.color(style.shade(color, band: band)))
            if let texture { m.color = .init(tint: Palette.color(style.shade(color, band: band)), texture: .init(texture)) }
            return m
        }
    }

    /// The ink outline material: unlit, front faces culled.
    public static func outline(style: ArtStyle = .placeholder) -> UnlitMaterial {
        var m = UnlitMaterial(color: Palette.color(style.outlineColor))
        m.faceCulling = .front
        return m
    }

    // A split ink line on the athletes. The same hull carries deep ink on one side and
    // a sliver of stadium light on the other, even on devices without custom materials.
    private static var rimTextures: [SIMD3<Float>: TextureResource] = [:]

    static func playerOutline(_ hull: inout LowPolyMesh, style: ArtStyle) -> UnlitMaterial {
        let ink = style.outlineColor
        if rimTextures[ink] == nil {
            rimTextures[ink] = try? colorStrip(width: 64) { t in
                t < 0.75 ? ink : [1, 0.93, 0.85]
            }
        }
        guard let texture = rimTextures[ink] else { return outline(style: style) }
        // Local-space light keeps the accent locked to the cutout as the player swings.
        let light = simd_normalize(SIMD3<Float>(-0.78, 0.62, 0))
        hull.uvs = hull.normals.map { [0.5 + 0.49 * simd_dot($0, light), 0.5] }
        var m = UnlitMaterial()
        m.color = .init(tint: .white, texture: .init(texture))
        m.faceCulling = .front
        return m
    }

    /// Printed colors are already in display space. Preserve paper white on the
    /// ball and lines rather than rolling off the highlights a second time.
    public static func flat(_ color: SIMD3<Float>, alpha: Float = 1) -> UnlitMaterial {
        var m = UnlitMaterial(color: Palette.color(color, alpha: alpha), applyPostProcessToneMap: false)
        if alpha < 1 { m.blending = .transparent(opacity: .init(floatLiteral: alpha)) }
        return m
    }

    // MARK: Internals

    static func surfaceShader() -> CustomMaterial.SurfaceShader? {
        if let compiledShader { return compiledShader }
        if shaderFailed { return nil }
        guard let device = MTLCreateSystemDefaultDevice(),
              let library = try? device.makeLibrary(source: ToonShaderSource.source, options: nil)
        else {
            shaderFailed = true
            return nil
        }
        let shader = CustomMaterial.SurfaceShader(named: ToonShaderSource.functionName, in: library)
        compiledShader = shader
        return shader
    }

    static func customMaterial(color: SIMD3<Float>, texture: TextureResource?, style: ArtStyle) throws -> CustomMaterial {
        guard let shader = surfaceShader() else { throw ToonError.shaderUnavailable }
        var m = try CustomMaterial(surfaceShader: shader, lightingModel: .unlit)
        let tex = try texture ?? whiteTexture()
        m.baseColor = .init(tint: Palette.color(color), texture: .init(tex))
        let l = simd_normalize(style.lightDirection)
        m.custom = .init(value: SIMD4(l, 0), texture: .init(try ramp(for: style)))
        return m
    }

    /// The 256×1 ramp: band multipliers indexed by `n · l` remapped to 0...1.
    static func ramp(for style: ArtStyle) throws -> TextureResource {
        if let r = ramps[style] { return r }
        let r = try colorStrip(width: 256) { t in
            let ndotl = t * 2 - 1
            let band = ndotl >= style.litThreshold ? 0 : (ndotl >= style.shadowThreshold ? 1 : 2)
            return style.shade([1, 1, 1], band: band)
        }
        ramps[style] = r
        return r
    }

    private static func colorStrip(width: Int, sample: (Float) -> SIMD3<Float>) throws -> TextureResource {
        var px = [UInt8](repeating: 255, count: width * 4)
        for i in 0..<width {
            let c = simd_clamp(sample(Float(i) / Float(width - 1)), .zero, .one)
            for channel in 0..<3 { px[i * 4 + channel] = UInt8(c[channel] * 255) }
        }
        let image = try rgbaImage(px, width: width, height: 1)
        return try TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .none))
    }

    static func whiteTexture() throws -> TextureResource {
        if let white { return white }
        let image = try rgbaImage([UInt8](repeating: 255, count: 4 * 4 * 4), width: 4, height: 4)
        let t = try TextureResource(image: image, options: .init(semantic: .color))
        white = t
        return t
    }

    static func rgbaImage(_ px: [UInt8], width: Int, height: Int) throws -> CGImage {
        guard let provider = CGDataProvider(data: Data(px) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw ToonError.imageFailed }
        return image
    }

    enum ToonError: Error { case shaderUnavailable, imageFailed }
}

extension ArtStyle: Hashable {
    public func hash(into h: inout Hasher) {
        h.combine(litThreshold); h.combine(shadowThreshold)
        h.combine(bandLevels.x); h.combine(bandLevels.y); h.combine(bandLevels.z)
        h.combine(shadowTint.x); h.combine(shadowTint.y); h.combine(shadowTint.z); h.combine(shadowTintAmount)
    }
}

/// Builds cel-shaded `ModelEntity`s from `LowPolyMesh`es on whichever path the style resolves to.
@MainActor
public enum ToonModel {
    /// A model of `mesh` in `color` (times `texture`), with an ink outline child named "outline"
    /// unless `outlineWidth` is 0.
    public static func make(_ mesh: LowPolyMesh, color: SIMD3<Float>, texture: TextureResource? = nil,
                            outlineWidth: Float, style: ArtStyle = .placeholder,
                            name: String = "part", rimLight: Bool = false) -> ModelEntity {
        let entity: ModelEntity
        if let custom = ToonMaterial.custom(color: color, texture: texture, style: style),
           let res = try? MeshResource.generate(from: [mesh.descriptor(name: name)]) {
            entity = ModelEntity(mesh: res, materials: [custom])
        } else {
            let faces = (0..<mesh.triangleCount).map { UInt32(style.band(forNormal: mesh.faceNormal($0))) }
            let res = (try? MeshResource.generate(from: [mesh.descriptor(name: name, faceMaterials: faces)]))
                ?? MeshResource.generateBox(size: 0.01)
            entity = ModelEntity(mesh: res, materials: ToonMaterial.banded(color: color, texture: texture, style: style))
        }
        entity.name = name
        if outlineWidth > 0 {
            var hull = mesh.outlineHull(width: outlineWidth)
            let ink = rimLight ? ToonMaterial.playerOutline(&hull, style: style) : ToonMaterial.outline(style: style)
            guard let resource = try? MeshResource.generate(from: [hull.descriptor(name: name + "-outline")]) else { return entity }
            let o = ModelEntity(mesh: resource, materials: [ink])
            o.name = "outline"
            entity.addChild(o)
        }
        return entity
    }
}
