import CoreGraphics
import CoreImage
import CoreVideo
import SwiftUI

/// Draws the picture of a recording from a captured window: the device, what is around it, and the touches.
///
/// No colour is converted: the captured pixels are sRGB, the picture's are, and the file says so (`RecordingColorSpace`).
/// Not thread-safe: one queue at a time.
final class FrameComposer {
    /// The resting ring's radius, device points: about a fingertip.
    static let ringRadius: CGFloat = 20

    private let canvas: PixelSize
    private let background: RecordingOptions.Background
    private let area: RecordingOptions.Area
    private let context: CIContext
    private let ring: CIImage?
    private var backdrop: Backdrop?

    /// What white and black need: the device cut out of its canvas, over its shadow. Drawn again only when it moves.
    private struct Backdrop {
        let mapping: PictureMapping
        let geometry: DeviceGeometry
        let image: CIImage
        let mask: CIImage
    }

    init(canvas: PixelSize, background: RecordingOptions.Background, area: RecordingOptions.Area) {
        self.canvas = canvas
        self.background = background
        self.area = area
        context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
        ring = Self.ringImage()
    }

    func mapping(of frame: CapturedFrame, geometry: DeviceGeometry) -> PictureMapping {
        PictureMapping(region: RecordingFraming.region(of: geometry, area: area), contentOrigin: frame.contentOrigin,
                       pixelsPerPoint: frame.pixelsPerPoint, canvas: canvas)
    }

    /// Draws `frame` into `buffer`, whose size is the canvas's.
    func draw(_ frame: CapturedFrame, geometry: DeviceGeometry, rings: [TouchTrack.Ring], into buffer: CVPixelBuffer) {
        let image = image(of: frame, geometry: geometry, rings: rings)
        context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: canvas.size), colorSpace: nil)
        RecordingColorSpace.tag(buffer)
    }

    /// The picture as a still.
    func still(_ frame: CapturedFrame, geometry: DeviceGeometry) -> CGImage? {
        let bounds = CGRect(origin: .zero, size: canvas.size)
        guard let drawn = context.createCGImage(image(of: frame, geometry: geometry, rings: []), from: bounds, format: .RGBA8, colorSpace: nil)
        else { return nil }
        return CGColorSpace(name: CGColorSpace.sRGB).flatMap(drawn.copy(colorSpace:)) ?? drawn
    }

    private func image(of frame: CapturedFrame, geometry: DeviceGeometry, rings: [TouchTrack.Ring]) -> CIImage {
        let mapping = mapping(of: frame, geometry: geometry)
        let bounds = CGRect(origin: .zero, size: canvas.size)
        let window = windowImage(frame, mapping: mapping)
        var picture: CIImage
        if background == .window || area == .window {
            picture = window.composited(over: Self.fill(geometry.canvasColor))
        } else {
            let backdrop = backdrop(for: mapping, geometry: geometry)
            picture = backdrop.image
            if let cut = CIFilter(name: "CIBlendWithMask", parameters: [kCIInputImageKey: window, kCIInputBackgroundImageKey: backdrop.image,
                                                                        kCIInputMaskImageKey: backdrop.mask])?.outputImage {
                picture = cut
            }
        }
        for ring in rings.prefix(TouchTrack.touchLimit) { picture = draw(ring, over: picture, mapping: mapping, geometry: geometry) }
        return picture.composited(over: Self.fill(.black)).cropped(to: bounds)
    }

    /// The captured pixels at their place in the picture (Core Image counts up from the bottom).
    private func windowImage(_ frame: CapturedFrame, mapping: PictureMapping) -> CIImage {
        let height = CGFloat(CVPixelBufferGetHeight(frame.pixels))
        let source = flipped(mapping.source, height: height)
        let destination = flipped(mapping.destination, height: CGFloat(canvas.height))
        return CIImage(cvPixelBuffer: frame.pixels, options: [.colorSpace: NSNull()])
            .cropped(to: source)
            .transformed(by: CGAffineTransform(translationX: -source.minX, y: -source.minY))
            .transformed(by: CGAffineTransform(scaleX: mapping.scale, y: mapping.scale), highQualityDownsample: mapping.scale < 1)
            .transformed(by: CGAffineTransform(translationX: destination.minX, y: destination.minY))
    }

    // MARK: Around the device

    private func backdrop(for mapping: PictureMapping, geometry: DeviceGeometry) -> Backdrop {
        if let backdrop, backdrop.mapping == mapping, backdrop.geometry == geometry { return backdrop }
        let color = background == .white ? RecordingColor.white : .black
        let outline = outlinePath(mapping: mapping, geometry: geometry)
        let shadow = 14 * geometry.scale * mapping.pictureScale
        let image = drawn(space: CGColorSpace(name: CGColorSpace.sRGB), info: CGImageAlphaInfo.premultipliedLast.rawValue) { context in
            context.setFillColor(CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1))
            context.fill(CGRect(origin: .zero, size: canvas.size))
            guard background == .white else { return }
            // The device's shadow, which went with its canvas.
            context.setShadow(offset: CGSize(width: 0, height: -shadow / 2), blur: shadow * 2, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.30))
            context.setFillColor(CGColor(srgbRed: 0.04, green: 0.04, blue: 0.04, alpha: 1))
            context.addPath(outline)
            context.fillPath()
        }
        let mask = drawn(space: CGColorSpaceCreateDeviceGray(), info: CGImageAlphaInfo.none.rawValue) { context in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(origin: .zero, size: canvas.size))
            context.setFillColor(gray: 1, alpha: 1)
            context.addPath(outline)
            context.fillPath()
        }
        let made = Backdrop(mapping: mapping, geometry: geometry, image: image ?? Self.fill(color), mask: mask ?? Self.fill(.white))
        backdrop = made
        return made
    }

    /// The device's silhouette in the picture, counted up from the bottom.
    private func outlinePath(mapping: PictureMapping, geometry: DeviceGeometry) -> CGPath {
        let path = CGMutablePath()
        let scale = geometry.scale * mapping.pictureScale
        for piece in geometry.outline.pieces {
            let place = CGRect(x: geometry.device.minX + piece.frame.minX * geometry.scale, y: geometry.device.minY + piece.frame.minY * geometry.scale,
                               width: piece.frame.width * geometry.scale, height: piece.frame.height * geometry.scale)
            let rect = flipped(mapping.picture(place), height: CGFloat(canvas.height))
            let radius = max(0, min(piece.radius * scale, min(rect.width, rect.height) / 2))
            path.addPath(Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath)
        }
        return path
    }

    private func drawn(space: CGColorSpace?, info: UInt32, _ draw: (CGContext) -> Void) -> CIImage? {
        guard let space, let context = CGContext(data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: space, bitmapInfo: info) else { return nil }
        draw(context)
        return context.makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]) }
    }

    // MARK: Touches

    private func draw(_ touch: TouchTrack.Ring, over picture: CIImage, mapping: PictureMapping, geometry: DeviceGeometry) -> CIImage {
        guard let ring, ring.extent.width > 0 else { return picture }
        let center = mapping.picture(touch.center)
        guard mapping.destination.insetBy(dx: -1, dy: -1).contains(center) else { return picture }
        let radius = Self.ringRadius * geometry.scale * mapping.pictureScale * touch.size
        // The ring fills 80 % of its image: the rest is its soft edge.
        let scale = radius / (ring.extent.width / 2 * 0.8)
        let side = ring.extent.width * scale
        let alpha = CIVector(x: 0, y: 0, z: 0, w: min(1, max(0, touch.opacity)))
        return ring
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": alpha])
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: center.x - side / 2, y: CGFloat(canvas.height) - center.y - side / 2))
            .composited(over: picture)
    }

    /// A translucent disc with a bright rim and a dark edge: seen on any picture.
    private static func ringImage() -> CIImage? {
        let side: CGFloat = 200
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let disc = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 0.1, dy: side * 0.1)
        context.setShadow(offset: .zero, blur: side * 0.08, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55))
        context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95))
        context.setLineWidth(side * 0.035)
        context.strokeEllipse(in: disc)
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setFillColor(CGColor(srgbRed: 0.55, green: 0.60, blue: 0.66, alpha: 0.45))
        context.fillEllipse(in: disc)
        return context.makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]) }
    }

    // MARK: Helpers

    private static func fill(_ color: RecordingColor) -> CIImage {
        CIImage(color: CIColor(red: color.red, green: color.green, blue: color.blue))
    }

    private func flipped(_ rect: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// What the numbers in a recording's pixels mean: sRGB, in the file as in the window. Tagged Rec. 709 (the usual default)
/// the picture would be shown lighter than the window.
enum RecordingColorSpace {
    static func tag(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }
}
