import CoreGraphics
import Foundation
import ImageIO

/// A listing's picture, decoded (off the main actor) at no more than the size it is drawn at.
struct StoreImage: @unchecked Sendable, Equatable {
    /// The longest side kept.
    static let maxPixels = 1000
    static let maxBytes = 8 << 20
    /// A picture that claims more than this is not decoded.
    static let maxSourcePixels = 40_000_000
    /// What the stores serve (ImageIO would read documents too).
    private static let types: Set<String> = ["public.png", "public.jpeg", "org.webmproject.webp", "com.compuserve.gif", "public.heic", "public.avif"]

    /// Immutable, hence `@unchecked Sendable`.
    let cgImage: CGImage

    /// `nil`: not a picture, or too large.
    init?(data: Data) {
        guard !data.isEmpty, data.count <= Self.maxBytes, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?, Self.types.contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width >= 1, height >= 1, width * height <= Double(Self.maxSourcePixels) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: min(Double(Self.maxPixels), max(width, height)), kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        cgImage = image
    }

    var aspectRatio: CGFloat {
        cgImage.height > 0 ? CGFloat(cgImage.width) / CGFloat(cgImage.height) : 1
    }

    static func == (lhs: StoreImage, rhs: StoreImage) -> Bool { lhs.cgImage === rhs.cgImage }
}
