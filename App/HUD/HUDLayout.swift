import CoreGraphics
import SwiftUI

/// Where the HUD's fixed pieces sit for a view size (spec §4.4; Review Focus 5). The top band
/// holds the menu button, the prompt and the score, and during the huddle the countdown along the
/// top edge and READY beside the score. Nothing sits along the bottom, ever (radial huddle
/// design) but, while a touch is yours, a faint word over each bottom corner (thumb controls
/// design). The camera keeps the court you aim on below the top band and above those hints
/// (`CameraDirector.aimBands`), so nothing covers where you aim and your thumbs have room.
struct HUDLayout: Equatable {
    var size: CGSize
    /// The safe area: the Dynamic Island side and the home indicator in landscape.
    var insets: EdgeInsets = EdgeInsets()

    /// The thumbs' room under the court you aim on.
    static let thumbRoom: CGFloat = 46
    /// The corner hints' height, right above the thumbs' room.
    static let hintBand: CGFloat = 22
    static let hintWidth: CGFloat = 110
    static let edge: CGFloat = 8
    /// The top band's height: the menu button, the prompt and the score.
    static let topBand: CGFloat = 44
    static let menuSize: CGFloat = 40
    static let scoreWidth: CGFloat = 176

    var leading: CGFloat { max(insets.leading, Self.edge + 4) }
    var trailing: CGFloat { max(insets.trailing, Self.edge + 4) }

    /// The top of the thumbs' room, above the home indicator.
    var courtBottom: CGFloat {
        size.height - max(insets.bottom, Self.edge) - Self.thumbRoom
    }

    /// The lowest the court you aim on reaches: the top of the corner hints.
    var hintTop: CGFloat { courtBottom - Self.hintBand }

    var menuRect: CGRect {
        CGRect(x: leading, y: (Self.topBand - Self.menuSize) / 2, width: Self.menuSize, height: Self.menuSize)
    }

    var scoreRect: CGRect {
        CGRect(x: size.width - trailing - Self.scoreWidth, y: 6, width: Self.scoreWidth, height: Self.topBand - 12)
    }

    /// A thumb's hint: a word right above its bottom corner.
    func hintRect(right: Bool) -> CGRect {
        let x = right ? size.width - trailing - Self.hintWidth : leading
        return CGRect(x: x, y: hintTop, width: Self.hintWidth, height: Self.hintBand)
    }

    /// The prompt's place, between the menu button and the score. It starts at the menu button, off
    /// the middle, where their back row's heads are.
    var promptRect: CGRect {
        let x0 = menuRect.maxX + 10, x1 = scoreRect.minX - 10
        return CGRect(x: x0, y: 6, width: max(x1 - x0, 0), height: Self.topBand - 12)
    }

    /// READY, in the huddle: in the top band beside the score (the prompt's place; there's no
    /// prompt in the huddle).
    var readyRect: CGRect {
        CGRect(x: scoreRect.minX - 10 - Self.readyWidth, y: 4, width: Self.readyWidth, height: Self.topBand - 8)
    }

    static let readyWidth: CGFloat = 104

    /// The huddle's countdown: a thin bar along the top edge.
    var countdownRect: CGRect {
        CGRect(x: leading, y: 0, width: max(size.width - leading - trailing, 0), height: 4)
    }

    /// Everything fixed on screen during a rally.
    var fixedRects: [CGRect] { [menuRect, promptRect, scoreRect] }

    /// The camera's NDC limits: the court you aim on stays below the top band and above the
    /// corner hints, and your server above the thumbs' room.
    var aimBands: CameraDirector.AimBands {
        guard size.height > 0 else { return CameraDirector.AimBands() }
        let h = Float(size.height)
        func up(_ y: CGFloat) -> Float { 1 - 2 * Float(y) / h }
        return CameraDirector.AimBands(top: up(Self.topBand + 2), bottom: -up(hintTop - 2), thumbs: -up(courtBottom - 4))
    }
}
