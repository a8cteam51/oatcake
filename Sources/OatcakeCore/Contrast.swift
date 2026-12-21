// WCAG 2's contrast between two colours, and the accent colour as text that reaches 4.5:1 with any
// accent. Worked out here, where the numbers can be tested; the app draws with the result.

import Foundation

/// A colour as sRGB's red, green and blue, each from 0 to 1: what contrast is reckoned in.
public struct SRGB: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let white = SRGB(1, 1, 1)
    public static let black = SRGB(0, 0, 0)

    /// WCAG 2's relative luminance: 0 for black, 1 for white.
    public var luminance: Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// `fraction` of the way from this colour to `other`: what `other` drawn over it at that opacity shows.
    public func mixed(_ fraction: Double, with other: SRGB) -> SRGB {
        SRGB(red + (other.red - red) * fraction, green + (other.green - green) * fraction, blue + (other.blue - blue) * fraction)
    }
}

/// WCAG 2's contrast ratio: 1 for two colours the same, 21 for black on white.
public func contrastRatio(_ a: SRGB, _ b: SRGB) -> Double {
    let (lighter, darker) = (max(a.luminance, b.luminance), min(a.luminance, b.luminance))
    return (lighter + 0.05) / (darker + 0.05)
}

/// The darkest light window (#ececec) and the lightest dark one (#323232) that text is drawn on.
/// Windows from macOS 26 on are lighter (white) and darker (#1e1e1e), which only adds contrast.
let darkestLightWindow = SRGB(236 / 255, 236 / 255, 236 / 255)
let lightestDarkWindow = SRGB(50 / 255, 50 / 255, 50 / 255)

/**
 * The accent as text: a time chip's digits on its own 12% tint, and a link. The accent alone is
 * under 4.5:1 on a window with most of macOS's accent colours (blue is 4:1 on white, yellow
 * 1.6:1), so it's taken towards black (light) or white (dark): by a set amount, more with Increase
 * Contrast, and further, 5% at a time, until it reaches 4.5:1 on its tint over the window it
 * stands out from least. Without the tint, or on a window further from it, it has more.
 */
public func accentAsText(_ accent: SRGB, dark: Bool, increasedContrast: Bool = false) -> SRGB {
    let towards: SRGB = dark ? .white : .black
    let tint = (dark ? lightestDarkWindow : darkestLightWindow).mixed(0.12, with: accent)
    var fraction = dark ? (increasedContrast ? 0.55 : 0.4) : (increasedContrast ? 0.65 : 0.5)
    var text = accent.mixed(fraction, with: towards)
    while contrastRatio(text, tint) < 4.5, fraction < 1 {
        fraction = min(1, fraction + 0.05)
        text = accent.mixed(fraction, with: towards)
    }
    return text
}
