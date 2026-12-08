import CoreGraphics
import SwiftUI

/// Where the HUD's fixed pieces sit for a view size.
/// - Top band holds the menu button, the prompt (+ active shot badge) and the score.
/// - New-player control tips sit in a slim strip directly under the top band (`tipRect`), never
///   underneath where thumbs rest.
/// - Nothing—no text, no tips, no badges—is ever placed inside the lower-left or lower-right
///   thumb zones (`thumbZones`) during a rally.
/// - During the huddle (no rally thumb sticks), the countdown drains along the top edge and the
///   READY action button floats ergonomically in the open bottom-right corner within easy right-thumb
///   reach.
struct HUDLayout: Equatable {
    var size: CGSize
    /// The safe area: the Dynamic Island side and the home indicator in landscape.
    var insets: EdgeInsets = EdgeInsets()

    /// The thumbs' room under the court you aim on.
    static let thumbRoom: CGFloat = 56
    /// Slim top-band strip for new-player control tips, safely above the court & thumbs.
    static let tipBand: CGFloat = 24
    static let edge: CGFloat = 8
    /// The top band's height: the menu button, the prompt and the score.
    static let topBand: CGFloat = 44
    static let menuSize: CGFloat = 40
    static let scoreWidth: CGFloat = 176
    static let readyWidth: CGFloat = 138
    static let readyHeight: CGFloat = 48

    var leading: CGFloat { max(insets.leading, Self.edge + 4) }
    var trailing: CGFloat { max(insets.trailing, Self.edge + 4) }

    /// The top of the thumbs' room, above the home indicator.
    var courtBottom: CGFloat {
        size.height - max(insets.bottom, Self.edge) - Self.thumbRoom
    }

    /// Bottom-left and bottom-right thumb exclusion zones during rallies: no text, tips, flashes
    /// or banners may ever be placed here.
    var thumbZones: [CGRect] {
        guard size.width > 0, size.height > 0 else { return [] }
        let w = size.width * 0.34
        let h = max(size.height * 0.36, 128)
        let y = size.height - h
        return [
            CGRect(x: 0, y: y, width: w, height: h),
            CGRect(x: size.width - w, y: y, width: w, height: h),
        ]
    }

    /// Top edge of the thumb exclusion zones.
    var thumbZoneTop: CGFloat {
        guard size.height > 0 else { return 0 }
        return size.height - max(size.height * 0.36, 128)
    }

    var menuRect: CGRect {
        CGRect(x: leading, y: (Self.topBand - Self.menuSize) / 2, width: Self.menuSize, height: Self.menuSize)
    }

    var scoreRect: CGRect {
        CGRect(x: size.width - trailing - Self.scoreWidth, y: 6, width: Self.scoreWidth, height: Self.topBand - 12)
    }

    /// The prompt's place, between the menu button and the score.
    var promptRect: CGRect {
        let x0 = menuRect.maxX + 10, x1 = scoreRect.minX - 10
        return CGRect(x: x0, y: 6, width: max(x1 - x0, 0), height: Self.topBand - 12)
    }

    /// New-player control tips strip: tucked right below the top bar, never under thumbs.
    var tipRect: CGRect {
        let x0 = leading, x1 = size.width - trailing
        return CGRect(x: x0, y: Self.topBand + 4, width: max(x1 - x0, 0), height: Self.tipBand)
    }

    /// READY, in the huddle: floating cleanly in the open bottom-right corner at natural thumb reach.
    var readyRect: CGRect {
        let x = size.width - trailing - Self.readyWidth - 4
        let y = size.height - max(insets.bottom, Self.edge) - Self.readyHeight - 8
        return CGRect(x: x, y: y, width: Self.readyWidth, height: Self.readyHeight)
    }

    /// The huddle's countdown: a thin bar along the top edge.
    var countdownRect: CGRect {
        CGRect(x: leading, y: 0, width: max(size.width - leading - trailing, 0), height: 4)
    }

    /// Everything fixed on screen during a rally.
    var fixedRects: [CGRect] { [menuRect, promptRect, scoreRect] }

    /// The camera's NDC limits: the court you aim on stays below the top band and above the
    /// thumbs' room.
    var aimBands: CameraDirector.AimBands {
        guard size.height > 0 else { return CameraDirector.AimBands() }
        let h = Float(size.height)
        func up(_ y: CGFloat) -> Float { 1 - 2 * Float(y) / h }
        return CameraDirector.AimBands(top: up(Self.topBand + 4), bottom: -up(courtBottom - 2),
                                       thumbs: -up(courtBottom - 4))
    }
}
