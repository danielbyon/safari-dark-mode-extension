import Foundation

/// Defines the editor range and neutral value for each appearance adjustment.
struct AppearanceSliderScale: Equatable {
    let range: ClosedRange<Double>
    let neutral: Double

    static let brightness = Self(range: 0 ... 200, neutral: 100)
    static let contrast = Self(range: 0 ... 200, neutral: 100)
    static let saturation = Self(range: 0 ... 200, neutral: 100)
    static let warmth = Self(range: 0 ... 100, neutral: 0)
    static let imageDimming = Self(range: 0 ... 100, neutral: 0)

    static func scale(for field: String) -> Self? {
        switch field {
        case "brightness":
            .brightness
        case "contrast":
            .contrast
        case "saturation":
            .saturation
        case "warmth":
            .warmth
        case "imageDimming":
            .imageDimming
        default:
            nil
        }
    }
}
