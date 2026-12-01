import CoreGraphics

/// Where the simulated device is in its window. Window points, from the window's top-left corner.
struct DeviceGeometry: Equatable, Sendable {
    /// The window, title bar included.
    var window: CGSize
    /// The part of the canvas that shows.
    var viewport: CGRect
    /// The device's outer frame, also where it is scrolled out of the viewport.
    var device: CGRect
    /// Window points per device point.
    var scale: CGFloat
    var outline: DeviceOutline
    /// The canvas behind the device.
    var canvasColor: RecordingColor
}

/// sRGB.
struct RecordingColor: Equatable, Sendable {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat

    static let white = RecordingColor(red: 1, green: 1, blue: 1)
    static let black = RecordingColor(red: 0, green: 0, blue: 0)
}

/// The device's silhouette, in device points from its outer frame's top-left corner.
struct DeviceOutline: Equatable, Sendable {
    struct Piece: Equatable, Sendable {
        var frame: CGRect
        var radius: CGFloat
    }

    var pieces: [Piece]

    init(pieces: [Piece]) {
        self.pieces = pieces
    }

    /// As `DeviceBodyView` draws it: the body, its buttons, a television's stand.
    init(style: DeviceFrameStyle) {
        pieces = [Piece(frame: style.bodyFrame, radius: style.bodyCornerRadius)] + style.buttons.map { Piece(frame: $0.frame, radius: 1.5) }
        if let neck = style.standNeck { pieces.append(Piece(frame: neck, radius: 0)) }
        if let base = style.standBase { pieces.append(Piece(frame: base, radius: base.height / 2)) }
    }
}

/// A picture's size in pixels: even (H.264's 4:2:0) and bounded.
struct PixelSize: Equatable, Sendable {
    static let longestSide = 2160
    static let shortestSide = 16

    var width: Int
    var height: Int

    var size: CGSize { CGSize(width: width, height: height) }

    /// `size`, scaled down to fit the bounds when needed, each side even.
    init(fitting size: CGSize) {
        let longest = max(size.width, size.height)
        let ratio = longest.isFinite && longest > CGFloat(Self.longestSide) ? CGFloat(Self.longestSide) / longest : 1
        width = Self.even(size.width * ratio)
        height = Self.even(size.height * ratio)
    }

    private static func even(_ value: CGFloat) -> Int {
        guard value.isFinite else { return shortestSide }
        let whole = Int(min(CGFloat(longestSide), max(CGFloat(shortestSide), value.rounded())))
        return whole + whole % 2
    }
}

/// What part of the window the picture shows, and where in the picture.
enum RecordingFraming {
    /// Around the device, in device points: its shadow is 16 pt wide.
    static let margin: CGFloat = 24

    /// The device and its margin, as far as it shows (window points). A device larger than the viewport: what shows of it.
    static func region(of geometry: DeviceGeometry, area: RecordingOptions.Area = .device) -> CGRect {
        let window = CGRect(origin: .zero, size: geometry.window)
        switch area {
        case .window:
            return window
        case .device:
            let margin = margin * max(0, geometry.scale)
            let region = geometry.device.insetBy(dx: -margin, dy: -margin).intersection(geometry.viewport).intersection(window)
            // Nothing of the device shows: the viewport stays in the picture.
            return region.isNull || region.width < 1 || region.height < 1 ? geometry.viewport.intersection(window) : region
        }
    }

    /// The picture for `region` at `pixelsPerPoint`.
    static func canvas(for region: CGRect, pixelsPerPoint: CGFloat, shape: RecordingOptions.Shape) -> PixelSize {
        let scale = pixelsPerPoint.isFinite && pixelsPerPoint > 0 ? pixelsPerPoint : 1
        var size = CGSize(width: max(1, region.width) * scale, height: max(1, region.height) * scale)
        switch shape {
        case .device:
            break
        case .square:
            let side = max(size.width, size.height)
            size = CGSize(width: side, height: side)
        case .wide:
            size.width = max(size.width, size.height * 16 / 9)
            size.height = size.width * 9 / 16
        }
        return PixelSize(fitting: size)
    }

    /// `size` in the middle of `canvas`, whole, at whole pixels. A pixel more or less (even sizes) is not worth resampling.
    static func placement(of size: CGSize, in canvas: PixelSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        var scale = min(CGFloat(canvas.width) / size.width, CGFloat(canvas.height) / size.height)
        if !scale.isFinite || abs(scale - 1) < 0.01 { scale = 1 }
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: ((CGFloat(canvas.width) - fitted.width) / 2).rounded(), y: ((CGFloat(canvas.height) - fitted.height) / 2).rounded(),
                      width: fitted.width, height: fitted.height)
    }
}

/// How window points map to the pixels of a captured frame, and those to the pixels of the picture. Pixels count from the
/// top-left corner.
struct PictureMapping: Equatable, Sendable {
    /// The captured pixels shown, whole.
    let source: CGRect
    /// Where they go in the picture.
    let destination: CGRect
    let scale: CGFloat
    private let origin: CGPoint
    private let pixelsPerPoint: CGFloat

    init(region: CGRect, contentOrigin: CGPoint, pixelsPerPoint: CGFloat, canvas: PixelSize) {
        origin = contentOrigin
        self.pixelsPerPoint = pixelsPerPoint
        let exact = CGRect(x: contentOrigin.x + region.minX * pixelsPerPoint, y: contentOrigin.y + region.minY * pixelsPerPoint,
                           width: region.width * pixelsPerPoint, height: region.height * pixelsPerPoint)
        // Rounded, not enlarged: a still device never flickers between two sizes.
        source = CGRect(x: exact.minX.rounded(), y: exact.minY.rounded(), width: max(1, exact.width.rounded()), height: max(1, exact.height.rounded()))
        destination = RecordingFraming.placement(of: source.size, in: canvas)
        scale = source.width > 0 ? destination.width / source.width : 1
    }

    /// Picture pixels per window point.
    var pictureScale: CGFloat { pixelsPerPoint * scale }

    /// A window point in the picture.
    func picture(_ point: CGPoint) -> CGPoint {
        CGPoint(x: destination.minX + (origin.x + point.x * pixelsPerPoint - source.minX) * scale,
                y: destination.minY + (origin.y + point.y * pixelsPerPoint - source.minY) * scale)
    }

    func picture(_ rect: CGRect) -> CGRect {
        CGRect(origin: picture(rect.origin), size: CGSize(width: rect.width * pictureScale, height: rect.height * pictureScale))
    }
}

/// The device's place over the last moments: a frame shows the place the window had when it was drawn, not where it is now.
struct GeometryTrack: Sendable {
    static let capacity = 64
    /// A layout reaches the screen with the next frame or two.
    static let displayDelay = 0.02

    private var entries: [(time: Double, geometry: DeviceGeometry)] = []

    var latest: DeviceGeometry? { entries.last?.geometry }
    var count: Int { entries.count }

    mutating func record(_ geometry: DeviceGeometry, at time: Double) {
        guard geometry != entries.last?.geometry else { return }
        entries.append((time, geometry))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    /// What a frame shown at `time` shows.
    func geometry(shownAt time: Double) -> DeviceGeometry? {
        (entries.last { $0.time <= time - Self.displayDelay } ?? entries.first)?.geometry
    }
}
