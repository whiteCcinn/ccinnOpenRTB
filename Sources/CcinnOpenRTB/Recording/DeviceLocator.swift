import AppKit

/// Where the simulated device is in a window.
@MainActor
protocol DeviceLocating: AnyObject {
    /// `nil`: no device shows.
    func locate() -> DeviceGeometry?
}

/// Finds the device through the window's canvas (`CanvasScrollView`), at every zoom and scroll position.
@MainActor
final class DeviceLocator: DeviceLocating {
    private weak var window: NSWindow?
    private weak var canvas: CanvasScrollView?
    private let layout: @MainActor () -> ScreenLayout?

    init(window: NSWindow, layout: @escaping @MainActor () -> ScreenLayout?) {
        self.window = window
        self.layout = layout
    }

    func locate() -> DeviceGeometry? {
        guard let window, let layout = layout(), let canvas = foundCanvas(in: window) else { return nil }
        let scale = canvas.appliedScale
        guard scale.isFinite, scale > 0 else { return nil }
        let style = DeviceFrameStyle(layout: layout)
        let padding = ZoomableCanvasLayout.padding * scale
        let device = CGRect(x: padding, y: padding, width: style.outerSize.width * scale, height: style.outerSize.height * scale)
        let height = window.frame.height
        return DeviceGeometry(window: window.frame.size,
                              viewport: Self.topLeft(canvas.convert(canvas.contentView.frame, to: nil), height: height),
                              device: Self.topLeft(canvas.hosting.convert(Self.inView(device, of: canvas.hosting), to: nil), height: height),
                              scale: scale, outline: DeviceOutline(style: style), canvasColor: Self.color(of: canvas))
    }

    /// Where a point of the device's screens (`ScreenLayout` canvas) is in the window, in AppKit's window coordinates.
    func windowPoint(ofScreenPoint point: CGPoint) -> CGPoint? {
        guard let window, let layout = layout(), let geometry = locate() else { return nil }
        let style = DeviceFrameStyle(layout: layout)
        let x = geometry.device.minX + (style.canvasOrigin.x + point.x) * geometry.scale
        let y = geometry.device.minY + (style.canvasOrigin.y + point.y) * geometry.scale
        return CGPoint(x: x, y: window.frame.height - y)
    }

    /// Clicks of a script reach the device's controls also while another app is active.
    func takeFirstClicks() {
        guard let window else { return }
        foundCanvas(in: window)?.hosting.takesFirstClick = true
    }

    private func foundCanvas(in window: NSWindow) -> CanvasScrollView? {
        if let canvas, canvas.window === window { return canvas }
        canvas = window.contentView.flatMap(Self.canvas(in:))
        return canvas
    }

    private static func canvas(in view: NSView) -> CanvasScrollView? {
        if let found = view as? CanvasScrollView { return found }
        for child in view.subviews {
            if let found = canvas(in: child) { return found }
        }
        return nil
    }

    /// A rectangle counted from the top, in `view`'s own coordinates.
    private static func inView(_ rect: CGRect, of view: NSView) -> CGRect {
        view.isFlipped ? rect : topLeft(rect, height: view.bounds.height)
    }

    private static func topLeft(_ rect: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func color(of canvas: CanvasScrollView) -> RecordingColor {
        var color = RecordingColor.white
        canvas.effectiveAppearance.performAsCurrentDrawingAppearance {
            guard let srgb = canvas.backgroundColor.usingColorSpace(.sRGB) else { return }
            color = RecordingColor(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent)
        }
        return color
    }
}
