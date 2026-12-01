import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes an animated GIF (GIF89a) picture by picture, so a long one needs no more memory than one picture.
///
/// ImageIO makes every picture's 256 colours and compresses it, each with a palette of its own; what it cannot do — its
/// animations keep every picture in memory and are written whole — is here: only the rectangle that changed is written,
/// and a picture that is (almost) the last one only makes that one stay longer.
final class GIFWriter {
    enum Failure: Error {
        case notWritable, notEncodable
    }

    /// A channel's difference nobody sees in 256 colours; compared with what the GIF shows, so it does not add up.
    static let tolerance = 6
    private static let longestDelay = 65_535

    let width: Int
    let height: Int
    private(set) var pictures = 0
    private let file: FileHandle
    private let loops: Bool
    /// What the GIF shows so far (RGBX rows).
    private var shown: [UInt8]
    /// The last picture's blocks, held back until its delay is known.
    private var pending: (blocks: Data, shownAt: Int)?

    init(file url: URL, width: Int, height: Int, loops: Bool = true) throws {
        guard (1...4_096).contains(width), (1...4_096).contains(height) else { throw Failure.notWritable }
        self.width = width
        self.height = height
        self.loops = loops
        shown = [UInt8](repeating: 0, count: width * height * 4)
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let file = try? FileHandle(forWritingTo: url) else {
            throw Failure.notWritable
        }
        self.file = file
        var header = Data("GIF89a".utf8)
        header.append(littleEndian: width)
        header.append(littleEndian: height)
        header.append(contentsOf: [0x70, 0, 0])  // No global palette, 8 bits of colour, square pixels.
        if loops {
            header.append(contentsOf: [0x21, 0xFF, 11])
            header.append(Data("NETSCAPE2.0".utf8))
            header.append(contentsOf: [3, 1, 0, 0, 0])
        }
        try file.write(contentsOf: header)
    }

    /// Shows `image` from `time` on, hundredths of a second (a GIF's unit).
    func append(_ image: CGImage, at time: Int) throws {
        guard let pixels = rows(of: image) else { throw Failure.notEncodable }
        guard let changed = pictures == 0 ? CGRect(x: 0, y: 0, width: width, height: height) : difference(to: pixels) else { return }
        let blocks = try encoded(pixels, in: changed)
        try writePending(until: time)
        pending = (blocks, time)
        shown = merged(pixels, in: changed)
        pictures += 1
    }

    /// Ends the animation at `time`, hundredths of a second.
    func finish(at time: Int) throws {
        try writePending(until: time)
        try file.write(contentsOf: Data([0x3B]))
        try file.close()
    }

    private func writePending(until time: Int) throws {
        guard let pending else { return }
        self.pending = nil
        // Players show shorter delays than 2 as 10.
        let delay = min(Self.longestDelay, max(2, time - pending.shownAt))
        var control = Data([0x21, 0xF9, 4, 0x04])  // The picture stays under the next one.
        control.append(littleEndian: delay)
        control.append(contentsOf: [0, 0])
        try file.write(contentsOf: control)
        try file.write(contentsOf: pending.blocks)
    }

    // MARK: Pixels

    private func rows(of image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// The rectangle that looks different, rows from the top; `nil` when nothing does.
    private func difference(to pixels: [UInt8]) -> CGRect? {
        var left = width, right = -1, top = height, bottom = -1
        shown.withUnsafeBufferPointer { old in
            pixels.withUnsafeBufferPointer { new in
                guard old.count == new.count, old.count >= width * height * 4 else { return }
                for y in 0..<height {
                    let row = y * width * 4
                    for x in 0..<width {
                        let at = row + x * 4
                        guard abs(Int(old[at]) - Int(new[at])) > Self.tolerance || abs(Int(old[at + 1]) - Int(new[at + 1])) > Self.tolerance
                            || abs(Int(old[at + 2]) - Int(new[at + 2])) > Self.tolerance else { continue }
                        left = min(left, x)
                        right = max(right, x)
                        top = min(top, y)
                        bottom = y
                    }
                }
            }
        }
        guard right >= left, bottom >= top else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    private func merged(_ pixels: [UInt8], in rect: CGRect) -> [UInt8] {
        var result = shown
        let rowBytes = Int(rect.width) * 4
        for y in Int(rect.minY)..<Int(rect.maxY) {
            let start = (y * width + Int(rect.minX)) * 4
            result.replaceSubrange(start..<(start + rowBytes), with: pixels[start..<(start + rowBytes)])
        }
        return result
    }

    // MARK: One picture

    /// ImageIO's GIF of the rectangle, as the blocks of one picture of the animation.
    private func encoded(_ pixels: [UInt8], in rect: CGRect) throws -> Data {
        let image: CGImage? = pixels.withUnsafeBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                           shouldInterpolate: false, intent: .defaultIntent)?.cropping(to: rect)
        }
        let data = NSMutableData()
        guard let image, let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil) else { throw Failure.notEncodable }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination), let picture = GIFPicture(single: data as Data) else { throw Failure.notEncodable }
        var blocks = Data([0x2C])
        blocks.append(littleEndian: Int(rect.minX))
        blocks.append(littleEndian: Int(rect.minY))
        blocks.append(littleEndian: picture.width)
        blocks.append(littleEndian: picture.height)
        blocks.append(0x80 | (picture.isInterlaced ? 0x40 : 0) | picture.paletteSize)
        blocks.append(picture.palette)
        blocks.append(picture.compressed)
        return blocks
    }
}

/// The only picture of a GIF: its palette and compressed pixels as they are in the file.
struct GIFPicture {
    let width: Int
    let height: Int
    let isInterlaced: Bool
    /// The palette has 2^(paletteSize + 1) colours.
    let paletteSize: UInt8
    let palette: Data
    /// The code size and the sub-blocks, with their terminator.
    let compressed: Data

    init?(single data: Data) {
        let bytes = [UInt8](data)
        func byte(_ index: Int) -> UInt8? { bytes.indices.contains(index) ? bytes[index] : nil }
        func word(_ index: Int) -> Int? {
            guard let low = byte(index), let high = byte(index + 1) else { return nil }
            return Int(low) | Int(high) << 8
        }
        func slice(_ start: Int, _ count: Int) -> Data? {
            guard start >= 0, count >= 0, start + count <= bytes.count else { return nil }
            return Data(bytes[start..<(start + count)])
        }
        /// The end of the sub-blocks that start at `index`.
        func end(ofSubBlocks index: Int) -> Int? {
            var index = index
            while let length = byte(index) {
                index += 1 + Int(length)
                if length == 0 { return index }
            }
            return nil
        }

        guard bytes.count > 13, bytes.starts(with: Array("GIF8".utf8)), let flags = byte(10) else { return nil }
        var globalPalette: (size: UInt8, colors: Data)?
        var index = 13
        if flags & 0x80 != 0 {
            let count = 3 << (Int(flags & 7) + 1)
            guard let colors = slice(index, count) else { return nil }
            globalPalette = (flags & 7, colors)
            index += count
        }
        while let introducer = byte(index) {
            switch introducer {
            case 0x21:
                guard let end = end(ofSubBlocks: index + 2) else { return nil }
                index = end
            case 0x2C:
                guard let width = word(index + 5), let height = word(index + 7), let flags = byte(index + 9) else { return nil }
                var palette = globalPalette
                var start = index + 10
                if flags & 0x80 != 0 {
                    let count = 3 << (Int(flags & 7) + 1)
                    guard let colors = slice(start, count) else { return nil }
                    palette = (flags & 7, colors)
                    start += count
                }
                guard let palette, let end = end(ofSubBlocks: start + 1), let compressed = slice(start, end - start) else { return nil }
                self.width = width
                self.height = height
                isInterlaced = flags & 0x40 != 0
                paletteSize = palette.size
                self.palette = palette.colors
                self.compressed = compressed
                return
            default:
                return nil
            }
        }
        return nil
    }
}

private extension Data {
    mutating func append(littleEndian value: Int) {
        let word = UInt16(clamping: value)
        append(contentsOf: [UInt8(word & 0xFF), UInt8(word >> 8)])
    }
}
