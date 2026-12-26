import AppKit
import SwiftUI

/// The coral of the logo's center key and sound waves (#FF7952), from
/// art/logo-source.png. Everything else uses system colors.
extension Color {
    static let thockCoral = Paint.coral.color
}

/// A color by its parts, 0 to 1, so that how it stands out from another
/// can be worked out.
struct Paint: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    var color: Color { Color(red: red, green: green, blue: blue) }

    static let coral = Paint(red: 1, green: 0.475, blue: 0.322)
    /// The same hue, darker: 5.5 to 1 against white, where coral is 2.6.
    static let deepCoral = Paint(red: 0.72, green: 0.26, blue: 0.13)

    /// The charts' bars. Coral, except on a light background with Increase
    /// Contrast on (System Settings › Accessibility › Display): there
    /// coral is under the 3 to 1 a shape needs to be made out, and the
    /// setting asks for more than that. On a dark background coral is
    /// about 5 to 1 as it is.
    static func bars(moreContrast: Bool, dark: Bool) -> Paint {
        moreContrast && !dark ? deepCoral : coral
    }

    /// How bright the color is to the eye, 0 for black to 1 for white, as
    /// the Web Content Accessibility Guidelines work it out.
    var luminance: Double {
        func linear(_ part: Double) -> Double {
            part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// From 1 (the same) to 21 (black on white).
    func contrast(with other: Paint) -> Double {
        let lighter = max(luminance, other.luminance), darker = min(luminance, other.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

/// The menu bar icon: the logo's three keycaps on a diagonal with sound
/// waves, drawn as a template image so macOS tints it for light and dark
/// menu bars. When sounds are off the waves go away.
enum MenuBarIcon {
    static let on = make(soundsOn: true)
    static let off = make(soundsOn: false)
    /// The off icon at reduced opacity, for "Dim the icon while sounds are
    /// off or muted". A template image keeps its alpha, so the menu bar
    /// draws it fainter in both light and dark menu bars.
    static let offDimmed = make(soundsOn: false, alpha: 0.4)

    /// The icon for the menu bar: on only while keys make a sound, and
    /// otherwise the off icon, dimmed if the user wants that. With Increase
    /// Contrast on it's never dimmed: at 40% it is hard to find at all, and
    /// the missing waves still tell it from the on icon.
    static func image(playing: Bool, dimWhenOff: Bool, moreContrast: Bool = false) -> NSImage {
        playing ? on : dimWhenOff && !moreContrast ? offDimmed : off
    }

    private static func make(soundsOn: Bool, alpha: CGFloat = 1) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let transform = NSAffineTransform()
            transform.translateX(by: center.x, yBy: center.y)
            transform.rotate(byDegrees: 35)
            transform.concat()

            NSColor.black.withAlphaComponent(alpha).set()
            let key = NSSize(width: 3.6, height: 3.2)
            for offset in [-5.0, 0, 5.0] as [CGFloat] {
                let keyRect = NSRect(x: offset - key.width / 2, y: -key.height / 2,
                                     width: key.width, height: key.height)
                NSBezierPath(roundedRect: keyRect, xRadius: 0.8, yRadius: 0.8).fill()
            }
            if soundsOn {
                for (radius, sweep) in [(5.4, 30.0), (8.1, 26.0)] as [(CGFloat, CGFloat)] {
                    for start in [90.0, 270.0] as [CGFloat] {
                        let arc = NSBezierPath()
                        arc.appendArc(withCenter: .zero, radius: radius,
                                      startAngle: start - sweep, endAngle: start + sweep)
                        arc.lineWidth = 1.2
                        arc.lineCapStyle = .round
                        arc.stroke()
                    }
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = soundsOn ? "ThockBox, sounds on" : "ThockBox, sounds off or muted"
        return image
    }
}
