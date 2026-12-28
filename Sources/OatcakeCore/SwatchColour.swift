import Foundation

/// The shared People and Calendars palette. Keep the order: People settings store palette indices.
public enum SwatchColour: String, Codable, CaseIterable, Sendable {
    case indigo, red, green, magenta, sky, orange, purple, leaf, blue, raspberry, mustard, teal

    public var title: String { rawValue.capitalized }

    public var hue: Double {
        switch self {
        case .indigo: 265
        case .red: 25
        case .green: 160
        case .magenta: 330
        case .sky: 200
        case .orange: 60
        case .purple: 295
        case .leaf: 130
        case .blue: 230
        case .raspberry: 0
        case .mustard: 95
        case .teal: 180
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let name = try container.decode(String.self)
        // One this version doesn't know (from a newer version, or edited by hand) mustn't stop every
        // calendar from loading: it shows as the first colour until another is picked.
        self = Self(rawValue: name) ?? .indigo
    }
}

/// An oklch(L C h) colour, the hue in degrees, as sRGB's red, green and blue, each from 0 to 1.
public func oklchRGB(_ l: Double, _ c: Double, _ h: Double) -> (Double, Double, Double) {
    let a = c * cos(h * .pi / 180), b = c * sin(h * .pi / 180)
    let l_ = l + 0.3963377774 * a + 0.2158037573 * b
    let m_ = l - 0.1055613458 * a - 0.0638541728 * b
    let s_ = l - 0.0894841775 * a - 1.2914855480 * b
    let (L, M, S) = (l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_)
    let r = 4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S
    let g = -1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S
    let bl = -0.0041960863 * L - 0.7034186147 * M + 1.7076147010 * S
    func gamma(_ x: Double) -> Double {
        let v = max(0, min(1, x))
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }
    return (gamma(r), gamma(g), gamma(bl))
}
