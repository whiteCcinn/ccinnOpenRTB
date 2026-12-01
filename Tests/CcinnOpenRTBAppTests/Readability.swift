import AppKit
@testable import CcinnOpenRTB
import Foundation
import Testing

/// What can be read in a picture: WCAG 2.2 contrast (§1.4.3) measured on its pixels.
struct Readability {
    let width: Int
    let height: Int
    /// sRGB, 8 bits each, row by row from the top.
    private let pixels: [UInt32]

    /// Read off the main actor, which other tests' web views wait for.
    @MainActor
    static func of(_ bitmap: NSBitmapImageRep) async throws -> Readability {
        let image = try #require(bitmap.cgImage)
        return try await Task.detached { try Readability(image) }.value
    }

    init(_ image: CGImage) throws {
        let width = image.width
        let height = image.height
        var pixels = [UInt32](repeating: 0, count: width * height)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        try #require(drawn)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    // MARK: Contrast

    static func contrast(_ first: NSColor, _ second: NSColor) -> Double {
        contrast(luminance(first), luminance(second))
    }

    private static func contrast(_ first: Double, _ second: Double) -> Double {
        (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    private static func luminance(_ color: NSColor) -> Double {
        guard let color = color.usingColorSpace(.sRGB) else { return 0 }
        func byte(_ component: CGFloat) -> UInt32 { UInt32(max(0, min(255, (component * 255).rounded()))) }
        return luminance(byte(color.redComponent) | byte(color.greenComponent) << 8 | byte(color.blueComponent) << 16)
    }

    private static func luminance(_ pixel: UInt32) -> Double {
        func linear(_ byte: UInt32) -> Double {
            let value = Double(byte & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(pixel) + 0.7152 * linear(pixel >> 8) + 0.0722 * linear(pixel >> 16)
    }

    // MARK: What is drawn

    private func bounds(_ rect: CGRect?) -> (x: Range<Int>, y: Range<Int>) {
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        let area = (rect ?? all).intersection(all)
        guard !area.isNull, area.width >= 1, area.height >= 1 else { return (0..<0, 0..<0) }
        return (Int(area.minX)..<Int(area.maxX), Int(area.minY)..<Int(area.maxY))
    }

    /// The most common colour.
    private func ground(_ x: Range<Int>, _ y: Range<Int>) -> UInt32 {
        var counts: [UInt32: Int] = [:]
        for row in stride(from: y.lowerBound, to: y.upperBound, by: 3) {
            for column in stride(from: x.lowerBound, to: x.upperBound, by: 3) { counts[pixels[row * width + column], default: 0] += 1 }
        }
        return counts.max { $0.value < $1.value }?.key ?? 0
    }

    /// The lines drawn in `rect` (pixels, top-left origin), top to bottom: for each run of rows that differ from the
    /// ground, the strongest contrast in it. A tinted badge or a hairline (under 2 : 1) starts no line, and ends none.
    func lines(in rect: CGRect? = nil) -> [Double] {
        let (x, y) = bounds(rect)
        let ground = ground(x, y)
        let groundLuminance = Self.luminance(ground)
        var contrasts: [UInt32: Double] = [:]
        var lines: [Double] = []
        let gap = 3
        var blank = gap
        for row in y {
            var strongest = 1.0
            var last = ground
            for column in x {
                let pixel = pixels[row * width + column]
                // Most of a picture is its ground, and neighbours are alike.
                if pixel == ground || pixel == last { continue }
                last = pixel
                let contrast = contrasts[pixel] ?? Self.contrast(Self.luminance(pixel), groundLuminance)
                contrasts[pixel] = contrast
                strongest = max(strongest, contrast)
            }
            if strongest < 2 {
                blank += 1
            } else {
                if blank >= gap { lines.append(strongest) } else if let index = lines.indices.last { lines[index] = max(lines[index], strongest) }
                blank = 0
            }
        }
        return lines
    }

    /// Whether two pictures are the same (in `rect`).
    func matches(_ other: Readability, in rect: CGRect? = nil) -> Bool {
        guard width == other.width, height == other.height else { return false }
        guard rect != nil else { return pixels == other.pixels }
        let (x, y) = bounds(rect)
        guard !x.isEmpty else { return false }
        return y.allSatisfy { row in
            let span = row * width + x.lowerBound..<row * width + x.upperBound
            return pixels[span] == other.pixels[span]
        }
    }
}
