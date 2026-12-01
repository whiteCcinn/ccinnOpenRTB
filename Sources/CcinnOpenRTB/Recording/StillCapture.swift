import AppKit
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

/// A picture of the device now, as PNG.
enum StillCapture {
    /// Pixels per window point in a picture from a Retina display; the PNG says so and shows at the window's size.
    private static let dotsPerPoint = 72.0

    static func png(of frame: CapturedFrame, geometry: DeviceGeometry, options: RecordingOptions) throws -> Data {
        let region = RecordingFraming.region(of: geometry, area: options.area)
        let canvas = RecordingFraming.canvas(for: region, pixelsPerPoint: frame.pixelsPerPoint, shape: .device)
        let composer = FrameComposer(canvas: canvas, background: options.background, area: options.area)
        guard let image = composer.still(frame, geometry: geometry) else { throw RecordingError.imageFailed }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw RecordingError.imageFailed }
        let resolution = dotsPerPoint * Double(frame.pixelsPerPoint)
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyDPIWidth: resolution, kCGImagePropertyDPIHeight: resolution] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw RecordingError.imageFailed }
        return data as Data
    }

    /// The window as AppKit draws it, with the current video frames: where ScreenCaptureKit cannot run. Web content that is
    /// drawn on the graphics card may be missing.
    @MainActor
    static func drawnFrame(of window: NSWindow) async throws -> CapturedFrame {
        guard let data = await SnapshotTool.render(window), let image = NSBitmapImageRep(data: data)?.cgImage, window.frame.width > 0 else {
            throw RecordingError.imageFailed
        }
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made)
        guard let buffer = made, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw RecordingError.imageFailed }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw RecordingError.imageFailed }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return CapturedFrame(pixels: buffer, time: RecordingClock.now(), pixelsPerPoint: CGFloat(image.width) / window.frame.width)
    }
}
