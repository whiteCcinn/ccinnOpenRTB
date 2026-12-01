import AppKit
import SwiftUI

/// A Preview-style canvas: the device is laid out at 1 pt = 1 device point and zoomed by a SwiftUI scale effect inside an
/// `NSScrollView` (fit or fixed levels, pinch to zoom, a two-finger double tap between Fit and 100 %).
///
/// Not by the scroll view's own magnification: inside a magnified (bounds-scaled) clip view, clicks land where things would
/// be without the zoom — SwiftUI controls, AppKit views and web content alike (macOS 27; `ZoomableCanvasTests`). Under a
/// scale effect all three are exact.
struct ZoomableCanvas<Content: View>: NSViewRepresentable {
    let contentSize: CGSize
    @Binding var zoom: ZoomSetting
    /// The magnification actually applied (fit resolves to a number), reported after layout.
    var onMagnification: (Double) -> Void
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> CanvasScrollView {
        let scrollView = CanvasScrollView(root: AnyView(content()))
        update(scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: CanvasScrollView, context: Context) {
        update(scrollView)
    }

    private func update(_ scrollView: CanvasScrollView) {
        let zoom = $zoom
        scrollView.onMagnification = onMagnification
        // Pinched: after the gesture, not inside SwiftUI's update.
        scrollView.onZoom = { zoom.wrappedValue = $0 }
        scrollView.show(AnyView(content()), size: contentSize, zoom: self.zoom)
    }
}

enum ZoomableCanvasLayout {
    /// Around the device, in device points.
    static let padding: CGFloat = 48
}

/// The zoom of the canvas's content.
@MainActor
@Observable
final class CanvasScale {
    var value: CGFloat = 1
}

/// The device and its margin, scaled.
private struct ScaledCanvas: View {
    let scale: CanvasScale
    let size: CGSize
    let content: AnyView

    var body: some View {
        content
            .padding(ZoomableCanvasLayout.padding)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .scaleEffect(scale.value, anchor: .topLeading)
            .frame(width: size.width * scale.value, height: size.height * scale.value, alignment: .topLeading)
    }
}

final class CanvasHostingView: NSHostingView<AnyView> {
    /// Tests: the app is never active there, and AppKit spends the first click on activating it.
    var takesFirstClick = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { takesFirstClick || super.acceptsFirstMouse(for: event) }
}

/// The canvas scroll view: re-fits on resize while zoom is Fit; pinching keeps what is under the pointer in place.
final class CanvasScrollView: NSScrollView {
    private(set) var zoom: ZoomSetting = .fit
    var onMagnification: ((Double) -> Void)?
    var onZoom: ((ZoomSetting) -> Void)?
    let hosting: CanvasHostingView
    private let scale = CanvasScale()
    private var documentSize = CGSize.zero
    private var isPinching = false
    private var reported: Double?

    init(root: AnyView) {
        hosting = CanvasHostingView(rootView: root)
        super.init(frame: .zero)
        hasHorizontalScroller = true
        hasVerticalScroller = true
        autohidesScrollers = true
        backgroundColor = .underPageBackgroundColor
        drawsBackground = true
        let clipView = CenteringClipView()
        clipView.drawsBackground = false
        contentView = clipView
        hosting.sizingOptions = []
        documentView = hosting
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    /// The scale applied now.
    var appliedScale: CGFloat { scale.value }

    func show(_ content: AnyView, size: CGSize, zoom: ZoomSetting) {
        let padding = ZoomableCanvasLayout.padding * 2
        let newSize = CGSize(width: size.width + padding, height: size.height + padding)
        let sizeChanged = newSize != documentSize
        documentSize = newSize
        hosting.rootView = AnyView(ScaledCanvas(scale: scale, size: newSize, content: content))
        guard sizeChanged || (self.zoom != zoom && !isPinching) else { return }
        self.zoom = zoom
        applyZoom(force: sizeChanged)
    }

    override func layout() {
        super.layout()
        if zoom == .fit { applyZoom() }
    }

    private func applyZoom(force: Bool = false) {
        guard !isPinching, documentSize.width > 0, documentSize.height > 0 else { return }
        let fit = ZoomSetting.fitScale(content: documentSize, available: bounds.size, margin: 0)
        let visible = documentVisibleRect
        set(CGFloat(zoom.magnification(fitting: fit)), keeping: CGPoint(x: visible.midX, y: visible.midY), force: force)
    }

    /// Applies `target`, keeping the document point `anchor` (document coordinates) where it is in the viewport.
    private func set(_ target: CGFloat, keeping anchor: CGPoint, force: Bool = false) {
        let old = scale.value
        if force || abs(old - target) > 0.0005 {
            let origin = documentVisibleRect.origin
            scale.value = target
            hosting.setFrameSize(CGSize(width: documentSize.width * target, height: documentSize.height * target))
            let ratio = old > 0 ? target / old : 1
            let moved = CGPoint(x: anchor.x * ratio - (anchor.x - origin.x), y: anchor.y * ratio - (anchor.y - origin.y))
            contentView.scroll(to: contentView.constrainBoundsRect(NSRect(origin: moved, size: contentView.bounds.size)).origin)
            reflectScrolledClipView(contentView)
        }
        report()
    }

    private func report() {
        let applied = Double(scale.value)
        guard reported.map({ abs($0 - applied) > 0.0005 }) ?? true else { return }
        reported = applied
        let callback = onMagnification
        // Reported asynchronously: this runs inside SwiftUI's update pass.
        DispatchQueue.main.async { callback?(applied) }
    }

    // MARK: Trackpad zoom

    override func magnify(with event: NSEvent) {
        guard documentSize.width > 0, event.magnification.isFinite else { return }
        isPinching = event.phase != .ended && event.phase != .cancelled
        let target = CGFloat(ZoomSetting.clamped(Double(scale.value * (1 + event.magnification))))
        zoom = .scale(Double(target))
        set(target, keeping: hosting.convert(event.locationInWindow, from: nil))
        if !isPinching { onZoom?(zoom) }
    }

    override func smartMagnify(with event: NSEvent) {
        zoom = zoom == .fit ? .scale(1) : .fit
        let fit = ZoomSetting.fitScale(content: documentSize, available: bounds.size, margin: 0)
        set(CGFloat(zoom.magnification(fitting: fit)), keeping: hosting.convert(event.locationInWindow, from: nil))
        onZoom?(zoom)
    }
}

/// Keeps a document smaller than the viewport centred.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return rect }
        let document = documentView.frame
        if rect.width > document.width { rect.origin.x = document.minX - (rect.width - document.width) / 2 }
        if rect.height > document.height { rect.origin.y = document.minY - (rect.height - document.height) / 2 }
        return rect
    }
}

/// Scrolls the mock feed with the trackpad or mouse wheel anywhere over the app (also over the ad, as on a phone).
/// It never takes clicks: hit-testing passes through to the app and the creative.
struct FeedScrollCapture: NSViewRepresentable {
    let session: AdSession

    func makeNSView(context: Context) -> ScrollCaptureView { ScrollCaptureView() }

    func updateNSView(_ view: ScrollCaptureView, context: Context) {
        let scroll: (CGFloat) -> Void = { [weak session] (delta: CGFloat) -> Void in session?.scrollFeed(by: delta) }
        view.onScroll = scroll
    }
}

final class ScrollCaptureView: NSView {
    var onScroll: ((CGFloat) -> Void)?
    private var monitor: Any?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // Local monitors run on the main thread.
            let consumed = MainActor.assumeIsolated { self?.consume(event) ?? false }
            return consumed ? nil : event
        }
    }

    override func removeFromSuperview() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        super.removeFromSuperview()
    }

    /// Consumes vertical scrolls over this view; everything else passes on.
    private func consume(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return false }
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point), abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) else { return false }
        // Window points → device points (the canvas magnification), line scrolls → points.
        let scale = abs(convert(NSSize(width: 0, height: 1), from: nil).height)
        let lines: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        onScroll?(event.scrollingDeltaY * lines * (scale.isFinite && scale > 0 ? scale : 1))
        return true
    }
}
