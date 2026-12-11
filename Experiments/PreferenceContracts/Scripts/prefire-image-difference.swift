import CoreGraphics
import Foundation
import ImageIO

enum DifferenceError: Error, CustomStringConvertible {
    case usage
    case unreadable(String)
    case differentDimensions
    case contextCreation
    case outputCreation

    var description: String {
        switch self {
        case .usage:
            "Usage: prefire-image-difference <reference.png> <actual.png> <difference.png>"
        case let .unreadable(path):
            "Could not decode image at \(path)"
        case .differentDimensions:
            "Reference and actual images have different dimensions"
        case .contextCreation:
            "Could not create an sRGB bitmap context"
        case .outputCreation:
            "Could not create the difference PNG"
        }
    }
}

struct RGBAImage {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init(path: String) throws {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw DifferenceError.unreadable(path)
        }
        let imageWidth = image.width
        let imageHeight = image.height
        width = imageWidth
        height = imageHeight
        let rowBytes = imageWidth * 4
        var buffer = [UInt8](repeating: 0, count: imageHeight * rowBytes)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        )
        let rendered = buffer.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: imageWidth,
                height: imageHeight,
                bitsPerComponent: 8,
                bytesPerRow: rowBytes,
                space: colorSpace,
                bitmapInfo: bitmapInfo.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
            return true
        }
        guard rendered else { throw DifferenceError.contextCreation }
        pixels = buffer
    }
}

func difference(_ reference: RGBAImage, _ actual: RGBAImage) throws -> [UInt8] {
    guard reference.width == actual.width, reference.height == actual.height else {
        throw DifferenceError.differentDimensions
    }
    var output = [UInt8](repeating: 255, count: reference.pixels.count)
    for offset in stride(from: 0, to: output.count, by: 4) {
        output[offset] = UInt8(abs(Int(reference.pixels[offset]) - Int(actual.pixels[offset])))
        output[offset + 1] = UInt8(abs(Int(reference.pixels[offset + 1]) - Int(actual.pixels[offset + 1])))
        output[offset + 2] = UInt8(abs(Int(reference.pixels[offset + 2]) - Int(actual.pixels[offset + 2])))
    }
    return output
}

func writePNG(_ pixels: [UInt8], width: Int, height: Int, to path: String) throws {
    let rowBytes = width * 4
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
        CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
    )
    let image = pixels.withUnsafeBytes { bytes -> CGImage? in
        guard let context = CGContext(
            data: UnsafeMutableRawPointer(mutating: bytes.baseAddress),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: rowBytes,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else { return nil }
        return context.makeImage()
    }
    guard let image,
          let destination = CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: path) as CFURL,
            "public.png" as CFString,
            1,
            nil
          ) else { throw DifferenceError.outputCreation }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw DifferenceError.outputCreation }
}

do {
    guard CommandLine.arguments.count == 4 else { throw DifferenceError.usage }
    let reference = try RGBAImage(path: CommandLine.arguments[1])
    let actual = try RGBAImage(path: CommandLine.arguments[2])
    let pixels = try difference(reference, actual)
    try writePNG(pixels, width: reference.width, height: reference.height, to: CommandLine.arguments[3])
} catch {
    fputs("\(error)\n", stderr)
    exit(EXIT_FAILURE)
}
