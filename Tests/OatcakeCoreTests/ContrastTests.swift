import Foundation
@testable import OatcakeCore
import Testing

@Suite struct ContrastTests {
    private static func hex(_ value: Int) -> SRGB {
        SRGB(Double(value >> 16) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// macOS's accent colours (System Settings › Appearance), as macOS 27.3 gives them in light and
    /// in dark. Multicolour is blue.
    private static let accents: [(name: String, light: SRGB, dark: SRGB)] = [
        ("blue", hex(0x007AFF), hex(0x007AFF)),
        ("purple", hex(0x953D96), hex(0xA550A7)),
        ("pink", hex(0xF74F9E), hex(0xF74F9E)),
        ("red", hex(0xE0383E), hex(0xFF5257)),
        ("orange", hex(0xF7821B), hex(0xF7821B)),
        ("yellow", hex(0xFFC726), hex(0xFFC600)),
        ("green", hex(0x62BA46), hex(0x62BA46)),
        ("graphite", hex(0x989898), hex(0x8C8C8C)),
    ]

    /// The windows text is drawn on: macOS 26's and 15's, light and dark.
    private static let lightWindows = [hex(0xFFFFFF), hex(0xECECEC)]
    private static let darkWindows = [hex(0x1E1E1E), hex(0x323232)]

    @Test func ratiosAreWCAGs() {
        #expect(abs(contrastRatio(.black, .white) - 21) < 1e-9)
        #expect(abs(contrastRatio(.white, .black) - 21) < 1e-9)
        #expect(contrastRatio(Self.hex(0x777777), Self.hex(0x777777)) == 1)
        // The plain accent as a summary's times had it: under 4.5:1 in light and in dark.
        #expect(abs(contrastRatio(Self.hex(0x007AFF), .white) - 4.02) < 0.01)
        #expect(abs(contrastRatio(Self.hex(0x007AFF), Self.hex(0x1E1E1E)) - 4.15) < 0.01)
    }

    /// Every accent, light and dark, with Increase Contrast and without, reaches 4.5:1 on its own tint
    /// over every window, and on the window alone (a link).
    @Test func accentTextReachesAAWithEveryAccent() {
        for accent in Self.accents {
            for (dark, windows) in [(false, Self.lightWindows), (true, Self.darkWindows)] {
                let colour = dark ? accent.dark : accent.light
                for increased in [false, true] {
                    let text = accentAsText(colour, dark: dark, increasedContrast: increased)
                    for window in windows {
                        let tint = window.mixed(0.12, with: colour)
                        #expect(contrastRatio(text, tint) >= 4.5, "\(accent.name), \(dark ? "dark" : "light")\(increased ? ", Increase Contrast" : ""), on its tint")
                        #expect(contrastRatio(text, window) >= 4.5, "\(accent.name), \(dark ? "dark" : "light")\(increased ? ", Increase Contrast" : ""), on the window")
                    }
                }
            }
        }
    }

    /// The set amount, where that's enough: blue keeps the colour its chips had.
    @Test func accentTextGoesNoFurtherThanItNeeds() {
        let blue = Self.hex(0x007AFF)
        #expect(accentAsText(blue, dark: false) == blue.mixed(0.5, with: .black))
        #expect(accentAsText(blue, dark: true) == blue.mixed(0.4, with: .white))
        #expect(accentAsText(blue, dark: false, increasedContrast: true) == blue.mixed(0.65, with: .black))
    }

    /// An accent lighter than any of macOS's own, which the set amount leaves under 4.5:1 in light,
    /// is taken further towards black, but only as far as it needs: it's still a colour.
    @Test func accentTextGoesFurtherForALightAccent() {
        let lemon = Self.hex(0xFFFF00)
        let tint = Self.hex(0xECECEC).mixed(0.12, with: lemon)
        #expect(contrastRatio(lemon.mixed(0.5, with: .black), tint) < 4.5)
        let text = accentAsText(lemon, dark: false)
        #expect(contrastRatio(text, tint) >= 4.5)
        #expect(text != .black && text.red > 0.3)
    }

    /// oklch's own reference points: black, white, and sRGB's red, green and blue as CSS Color 4 gives
    /// them. A colour sRGB can't show is brought to its edge.
    @Test func oklchIsSRGBs() {
        func close(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Bool {
            abs(a.0 - b.0) < 0.002 && abs(a.1 - b.1) < 0.002 && abs(a.2 - b.2) < 0.002
        }
        #expect(close(oklchRGB(0, 0, 0), (0, 0, 0)) && close(oklchRGB(1, 0, 0), (1, 1, 1)))
        #expect(close(oklchRGB(0.62796, 0.25768, 29.234), (1, 0, 0)))
        #expect(close(oklchRGB(0.86644, 0.29483, 142.495), (0, 1, 0)))
        #expect(close(oklchRGB(0.45201, 0.31321, 264.052), (0, 0, 1)))
        let beyond = oklchRGB(0.7, 0.4, 145)
        #expect([beyond.0, beyond.1, beyond.2].allSatisfy { (0...1).contains($0) })
    }

    /// A name written in its person's colour, in each of the palette's hues, at the lightness and
    /// chroma the app draws one with (nameColor, Format.swift): 4.5:1 against every window.
    @Test func everyHueReachesAAAsAName() {
        for swatch in SwatchColour.allCases {
            let light = oklchRGB(0.47, 0.15, swatch.hue), dark = oklchRGB(0.78, 0.12, swatch.hue)
            for window in Self.lightWindows { #expect(contrastRatio(SRGB(light.0, light.1, light.2), window) >= 4.5, "\(swatch) in light") }
            for window in Self.darkWindows { #expect(contrastRatio(SRGB(dark.0, dark.1, dark.2), window) >= 4.5, "\(swatch) in dark") }
        }
    }
}
