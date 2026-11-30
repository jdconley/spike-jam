import CoreGraphics
import simd
import SpikeCore

/// The camera as drawn this frame and the view it fills: world points to screen points, for the
/// HUD. Screen points are UIKit's: origin top left, y down, in the court view's own coordinates.
struct ScreenProjector: Equatable, Sendable {
    var shot: CameraShot
    var size: CGSize

    var aspect: Float { Float(size.width / max(size.height, 1)) }

    /// Where `p` is drawn; nil when it's behind the camera or the view has no size.
    func point(_ p: SIMD3<Float>) -> CGPoint? {
        guard size.width > 0, size.height > 0, let n = shot.project(p, aspect: aspect) else { return nil }
        return CGPoint(x: (CGFloat(n.x) + 1) / 2 * size.width, y: (1 - CGFloat(n.y)) / 2 * size.height)
    }

    func point(_ p: Vec3) -> CGPoint? { point([p.x, p.y, p.z]) }

    /// `v` on the floor, raised to `height`.
    func point(_ v: Vec2, height: Float) -> CGPoint? { point([v.x, height, v.z]) }
}
