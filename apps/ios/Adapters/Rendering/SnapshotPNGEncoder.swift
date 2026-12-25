import CoreGraphics
import Foundation
import ImageIO
import BlueBandMapCore

struct SnapshotPNGOutput: Sendable {
    let data: Data
    let profile: SnapshotPaletteProfile
    let colorCount: Int
    let pixelBlockSize: Int
    let durationMilliseconds: Int
}

enum SnapshotPNGEncoder {
    enum Error: Swift.Error, Equatable {
        case unsupportedImage
        case imageCreationFailed
        case destinationCreationFailed
        case encodingFailed
        case payloadTooLarge(Int)
    }

    static func encode(
        _ image: CGImage,
        profiles: [SnapshotPaletteProfile] = SnapshotPaletteProfile.allCases,
        blockSizes: [Int] = [1],
        isLight: Bool = false
    ) throws -> SnapshotPNGOutput {
        let cell = image.width == image.height && [128, 256].contains(image.width)
        let width = cell ? 128 : RenderProtocol.viewportWidth
        let height = cell ? 128 : RenderProtocol.viewportHeight
        guard (image.width == width && image.height == height) ||
              (image.width == width * 2 && image.height == height * 2),
              !profiles.isEmpty, !blockSizes.isEmpty,
              blockSizes.allSatisfy({ $0 > 0 }) else { throw Error.unsupportedImage }
        let started = nowMilliseconds()
        let pixels = try rgbaPixels(image, width: width, height: height)
        var lastSize = 0
        for profile in profiles {
            let palette = isLight ? lightPalette : palette(for: profile)
            let indices = quantize(pixels, palette: palette)
            for blockSize in blockSizes {
                let reduced = blockSize == 1 ? indices : IndexedPixelPacking.blocked(
                    indices, width: width, height: height, blockSize: blockSize
                )
                let data = try encodeIndexed(reduced, width: width, height: height, palette: palette)
                lastSize = data.count
                if data.count <= RenderProtocol.maximumPayloadBytes {
                    return SnapshotPNGOutput(
                        data: data,
                        profile: profile,
                        colorCount: palette.count,
                        pixelBlockSize: blockSize,
                        durationMilliseconds: max(0, nowMilliseconds() - started)
                    )
                }
            }
        }
        throw Error.payloadTooLarge(lastSize)
    }

    private static func rgbaPixels(_ image: CGImage, width: Int, height: Int) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw Error.unsupportedImage }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }

    private static func quantize(_ pixels: [UInt8], palette: [(UInt8, UInt8, UInt8)]) -> [UInt8] {
        var lookup = [UInt8](repeating: 0, count: 32 * 32 * 32)
        for red in 0..<32 {
            for green in 0..<32 {
                for blue in 0..<32 {
                    let sourceRed = red * 255 / 31, sourceGreen = green * 255 / 31, sourceBlue = blue * 255 / 31
                    var best = 0, bestDistance = Int.max
                    for (index, color) in palette.enumerated() {
                        let dr = sourceRed - Int(color.0), dg = sourceGreen - Int(color.1), db = sourceBlue - Int(color.2)
                        let distance = dr * dr + dg * dg + db * db
                        if distance < bestDistance { best = index; bestDistance = distance }
                    }
                    lookup[(red << 10) | (green << 5) | blue] = UInt8(best)
                }
            }
        }
        var result = [UInt8]()
        result.reserveCapacity(pixels.count / 4)
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let key = (Int(pixels[offset] >> 3) << 10) |
                (Int(pixels[offset + 1] >> 3) << 5) | Int(pixels[offset + 2] >> 3)
            result.append(lookup[key])
        }
        return result
    }

    private static func encodeIndexed(
        _ indices: [UInt8],
        width: Int,
        height: Int,
        palette: [(UInt8, UInt8, UInt8)]
    ) throws -> Data {
        let fourBit = palette.count <= 16
        let pixels = fourBit ? IndexedPixelPacking.fourBit(indices, width: width, height: height) : indices
        let bitsPerPixel = fourBit ? 4 : 8
        let bytesPerRow = fourBit ? (width + 1) / 2 : width
        guard pixels.count == bytesPerRow * height else { throw Error.imageCreationFailed }
        let table = palette.flatMap { [$0.0, $0.1, $0.2] }
        let colorSpace = table.withUnsafeBufferPointer {
            CGColorSpace(indexedBaseSpace: CGColorSpaceCreateDeviceRGB(), last: palette.count - 1, colorTable: $0.baseAddress!)
        }
        guard let colorSpace,
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let indexedImage = CGImage(
                width: width, height: height, bitsPerComponent: bitsPerPixel, bitsPerPixel: bitsPerPixel,
                bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: 0),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else { throw Error.imageCreationFailed }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            throw Error.destinationCreationFailed
        }
        CGImageDestinationAddImage(destination, indexedImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw Error.encodingFailed }
        return output as Data
    }

    /// For the colours of `VietmapLightStyle`, with two greys that smooth the edges of letters.
    static let lightPalette: [(UInt8, UInt8, UInt8)] = [
        (243, 241, 236), (235, 233, 226), (220, 217, 210), (207, 204, 196),
        (207, 232, 201), (169, 211, 232), (241, 223, 220), (255, 224, 138),
        (255, 255, 255), (31, 116, 238), (11, 79, 168), (139, 148, 165),
        (143, 182, 245), (58, 63, 69), (106, 111, 117), (164, 167, 170),
    ]

    private static func palette(for profile: SnapshotPaletteProfile) -> [(UInt8, UInt8, UInt8)] {
        let base: [(UInt8, UInt8, UInt8)] = [
            (5, 14, 22), (16, 28, 35), (28, 43, 50), (43, 58, 62),
            (58, 75, 75), (76, 92, 86), (96, 111, 98), (119, 132, 111),
            (142, 151, 124), (164, 169, 140), (184, 185, 157), (201, 200, 176),
            (218, 216, 194), (232, 230, 211), (244, 243, 229), (255, 255, 255),
            (0, 79, 110), (0, 119, 150), (0, 163, 190), (0, 229, 255),
            (32, 98, 57), (58, 130, 75), (91, 159, 96), (135, 186, 124),
            (91, 62, 45), (130, 91, 65), (171, 126, 91), (209, 165, 119),
            (118, 41, 54), (166, 57, 72), (211, 91, 99), (244, 139, 132),
        ]
        let compact: [(UInt8, UInt8, UInt8)] = [
            (5, 14, 22), (16, 28, 35), (28, 43, 50), (40, 52, 63),
            (37, 48, 74), (22, 61, 43), (0, 79, 110), (34, 48, 71),
            (47, 64, 87), (70, 90, 116), (96, 115, 143), (216, 214, 194),
            (255, 255, 255), (22, 140, 255), (65, 81, 107), (102, 255, 122),
        ]
        return profile.colorCount == 32 ? base : compact
    }

    private static func nowMilliseconds() -> Int { Int(Date().timeIntervalSince1970 * 1_000) }
}
