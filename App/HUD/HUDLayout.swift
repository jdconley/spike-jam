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
    var tipBand: CGFloat { 24 * scale }
    static let edge: CGFloat = 8
    /// The top band's height: the menu button, the prompt and the score.
    var topBand: CGFloat { 44 * scale }
    var menuSize: CGFloat { 40 * scale }
    var scoreWidth: CGFloat { 176 * scale }
    var readyWidth: CGFloat { 138 * scale }
    var readyHeight: CGFloat { 48 * scale }

    /// How much bigger than a phone's everything with text is: an iPad is held, or stood up, farther away.
    var scale: CGFloat { Self.scale(for: size) }

    static func scale(for size: CGSize) -> CGFloat { min(max(min(size.width, size.height) / 620, 1), 1.6) }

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
        CGRect(x: leading, y: (topBand - menuSize) / 2, width: menuSize, height: menuSize)
    }

    var scoreRect: CGRect {
        CGRect(x: size.width - trailing - scoreWidth, y: 6 * scale, width: scoreWidth, height: topBand - 12 * scale)
    }

    /// The prompt's place, between the menu button and the score.
    var promptRect: CGRect {
        let x0 = menuRect.maxX + 10, x1 = scoreRect.minX - 10
        return CGRect(x: x0, y: 6 * scale, width: max(x1 - x0, 0), height: topBand - 12 * scale)
    }

    /// New-player control tips strip: tucked right below the top bar, never under thumbs.
    var tipRect: CGRect {
        let x0 = leading, x1 = size.width - trailing
        return CGRect(x: x0, y: topBand + 4, width: max(x1 - x0, 0), height: tipBand)
    }

    /// READY, in the huddle: floating cleanly in the open bottom-right corner at natural thumb reach.
    var readyRect: CGRect {
        let x = size.width - trailing - readyWidth - 4
        let y = size.height - max(insets.bottom, Self.edge) - readyHeight - 8
        return CGRect(x: x, y: y, width: readyWidth, height: readyHeight)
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
        return CameraDirector.AimBands(top: up(topBand + 4), bottom: -up(courtBottom - 2),
                                       thumbs: -up(courtBottom - 4))
    }
}

extension View {
    /// Fills `rect`, with everything in it `scale` times as big as on a phone.
    func placed(in rect: CGRect, scale: CGFloat, alignment: Alignment = .center) -> some View {
        frame(width: rect.width / scale, height: rect.height / scale, alignment: alignment)
            .scaleEffect(scale)
            .position(x: rect.midX, y: rect.midY)
    }

    /// A whole screen laid out as on a phone and drawn bigger on an iPad.
    func phoneSized() -> some View { modifier(PhoneSized()) }
}

private struct PhoneSized: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { geo in
            // The same views at every scale, so that resizing an iPad's window keeps what's in them.
            let scale = HUDLayout.scale(for: geo.size)
            content
                .environment(\.phoneScale, scale)
                .frame(width: geo.size.width / scale, height: geo.size.height / scale)
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

extension EnvironmentValues {
    /// How much bigger than laid out this is drawn (`phoneSized`).
    @Entry var phoneScale: CGFloat = 1
}
