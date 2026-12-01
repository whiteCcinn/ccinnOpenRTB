import AppKit
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

@Suite("Recording geometry")
struct RecordingGeometryTests {
    @Test(arguments: [CGSize(width: 101, height: 333), CGSize(width: 5_001, height: 2_001), CGSize(width: 2_161, height: 2_159), CGSize(width: 1, height: 0),
                      CGSize(width: CGFloat.infinity, height: 10), CGSize(width: CGFloat.nan, height: 10)])
    func picturesHaveEvenBoundedSizes(size: CGSize) {
        let pixels = PixelSize(fitting: size)
        #expect(pixels.width % 2 == 0 && pixels.height % 2 == 0)
        #expect((PixelSize.shortestSide...PixelSize.longestSide).contains(pixels.width))
        #expect((PixelSize.shortestSide...PixelSize.longestSide).contains(pixels.height))
    }

    @Test func aLargePictureKeepsItsShape() {
        let pixels = PixelSize(fitting: CGSize(width: 4_320, height: 2_160))
        #expect(pixels == PixelSize(fitting: CGSize(width: 2_160, height: 1_080)))
        #expect(pixels.width == 2_160 && pixels.height == 1_080)
    }

    @Test func theRegionIsTheDeviceAndAMarginInDevicePoints() {
        let geometry = RecordingPictures.geometry(scale: 0.5)
        #expect(RecordingFraming.region(of: geometry) == CGRect(x: 138, y: 38, width: 124, height: 224))
    }

    /// Zoomed in, the device is larger than the pane: the picture is what shows of it, never the window around the canvas.
    @Test func aDeviceLargerThanTheCanvasIsCutToTheCanvas() {
        let geometry = RecordingPictures.geometry(device: CGRect(x: -300, y: -100, width: 1_000, height: 2_000), scale: 2.5)
        #expect(RecordingFraming.region(of: geometry) == geometry.viewport)
    }

    @Test func aDeviceScrolledPartlyAwayIsCutThere() {
        let geometry = RecordingPictures.geometry(device: CGRect(x: 150, y: 200, width: 100, height: 200), scale: 0.5)
        #expect(RecordingFraming.region(of: geometry) == CGRect(x: 138, y: 188, width: 124, height: 112))
    }

    @Test func aDeviceOutOfSightLeavesTheCanvas() {
        let geometry = RecordingPictures.geometry(device: CGRect(x: 150, y: 900, width: 100, height: 200))
        #expect(RecordingFraming.region(of: geometry) == geometry.viewport)
    }

    @Test func theWholeWindowOnRequest() {
        #expect(RecordingFraming.region(of: RecordingPictures.geometry(), area: .window) == CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    @Test func shapes() {
        let region = CGRect(x: 0, y: 0, width: 100, height: 200)
        #expect(RecordingFraming.canvas(for: region, pixelsPerPoint: 2, shape: .device) == PixelSize(fitting: CGSize(width: 200, height: 400)))
        #expect(RecordingFraming.canvas(for: region, pixelsPerPoint: 2, shape: .square) == PixelSize(fitting: CGSize(width: 400, height: 400)))
        let wide = RecordingFraming.canvas(for: region, pixelsPerPoint: 2, shape: .wide)
        #expect(wide.height >= 400 && abs(Double(wide.width) / Double(wide.height) - 16.0 / 9) < 0.01)
        #expect(RecordingFraming.canvas(for: region, pixelsPerPoint: .nan, shape: .device) == PixelSize(fitting: CGSize(width: 100, height: 200)))
    }

    /// A device that turned is drawn whole, in the middle.
    @Test func aPictureOfAnotherShapeIsFittedInTheMiddle() {
        let place = RecordingFraming.placement(of: CGSize(width: 400, height: 200), in: PixelSize(fitting: CGSize(width: 200, height: 400)))
        #expect(place == CGRect(x: 0, y: 150, width: 200, height: 100))
        let same = RecordingFraming.placement(of: CGSize(width: 199, height: 399), in: PixelSize(fitting: CGSize(width: 200, height: 400)))
        #expect(same.size == CGSize(width: 199, height: 399), "a pixel is not worth resampling: \(same)")
    }

    @Test func windowPointsMapToThePicture() {
        let region = CGRect(x: 100, y: 50, width: 100, height: 200)
        let mapping = PictureMapping(region: region, contentOrigin: CGPoint(x: 10, y: 20), pixelsPerPoint: 2, canvas: PixelSize(fitting: CGSize(width: 200, height: 400)))
        #expect(mapping.source == CGRect(x: 210, y: 120, width: 200, height: 400))
        #expect(mapping.picture(CGPoint(x: 100, y: 50)) == .zero)
        #expect(mapping.picture(CGPoint(x: 150, y: 150)) == CGPoint(x: 100, y: 200))
        let half = PictureMapping(region: region, contentOrigin: .zero, pixelsPerPoint: 2, canvas: PixelSize(fitting: CGSize(width: 100, height: 200)))
        #expect(half.pictureScale == 1)
        #expect(half.picture(CGRect(x: 110, y: 60, width: 10, height: 20)) == CGRect(x: 10, y: 10, width: 10, height: 20))
    }

    /// A frame shows where the device was when it was drawn.
    @Test func aFrameIsCutWhereTheDeviceWasThen() {
        var track = GeometryTrack()
        let before = RecordingPictures.geometry(), after = RecordingPictures.geometry(device: CGRect(x: 10, y: 50, width: 100, height: 200))
        track.record(before, at: 1)
        track.record(before, at: 1.5)
        track.record(after, at: 2)
        #expect(track.count == 2, "only changes are kept")
        #expect(track.geometry(shownAt: 0) == before, "nothing earlier is known")
        #expect(track.geometry(shownAt: 1.9) == before)
        #expect(track.geometry(shownAt: 2.001) == before, "not on the screen yet")
        #expect(track.geometry(shownAt: 2.1) == after)
        for index in 0..<500 { track.record(RecordingPictures.geometry(scale: 0.1 + CGFloat(index) / 1_000), at: 3 + Double(index)) }
        #expect(track.count == GeometryTrack.capacity)
    }

    @Test func theOutlineHasTheDevicesParts() throws {
        let phone = DeviceFrameStyle(layout: ScreenLayout(device: DeviceCatalog.defaultDevice, landscape: false, folded: false, spanned: false))
        let outline = DeviceOutline(style: phone)
        #expect(outline.pieces.first == .init(frame: phone.bodyFrame, radius: phone.bodyCornerRadius))
        #expect(outline.pieces.count == 1 + phone.buttons.count)
        let television = try #require(DeviceCatalog.all.first { $0.family == .ctv })
        let stand = DeviceOutline(style: DeviceFrameStyle(layout: ScreenLayout(device: television, landscape: true, folded: false, spanned: false)))
        #expect(stand.pieces.count == 3, "panel, neck, base")
    }
}

@Suite("Recorded touches")
struct TouchTrackTests {
    @Test func aPressIsARingThatFadesAway() throws {
        var track = TouchTrack()
        track.press(at: CGPoint(x: 10, y: 20), time: 1)
        track.release(time: 1.02)
        #expect(track.rings(at: 0.9).isEmpty)
        let pressed = try #require(track.rings(at: 1.15).first)
        #expect(pressed == TouchTrack.Ring(center: CGPoint(x: 10, y: 20), size: 1, opacity: 1), "a quick click still shows")
        let fading = try #require(track.rings(at: 1 + TouchTrack.shortest + TouchTrack.fade / 2).first)
        #expect(fading.opacity < 0.6 && fading.opacity > 0.4 && fading.size > 1.2)
        #expect(track.rings(at: 1 + TouchTrack.shortest + TouchTrack.fade + 0.01).isEmpty)
    }

    @Test func aDragIsFollowed() throws {
        var track = TouchTrack()
        track.press(at: .zero, time: 0)
        track.drag(to: CGPoint(x: 50, y: 0), time: 0.5)
        track.drag(to: CGPoint(x: 90, y: 0), time: 1)
        #expect(track.rings(at: 0.4).first?.center == .zero)
        #expect(track.rings(at: 0.7).first?.center == CGPoint(x: 50, y: 0))
        #expect(track.rings(at: 60).first?.center == CGPoint(x: 90, y: 0), "held")
        track.release(time: 61)
        track.drag(to: CGPoint(x: 500, y: 0), time: 62)
        #expect(track.rings(at: 61.1).first?.center == CGPoint(x: 90, y: 0), "a move without a press is nobody's")
    }

    @Test func itIsBounded() {
        var track = TouchTrack()
        for index in 0..<500 { track.press(at: CGPoint(x: index, y: 0), time: Double(index)) }
        #expect(track.touches.count == TouchTrack.touchLimit)
        for index in 0..<2_000 { track.drag(to: CGPoint(x: index, y: 1), time: 500 + Double(index)) }
        #expect((track.touches.last?.places.count ?? 0) == TouchTrack.placeLimit)
        #expect(track.rings(at: 10_000).count == 1)
    }
}

/// Where the device is, from a window's real canvas.
@MainActor
@Suite("Device locator", .serialized)
struct DeviceLocatorTests {
    private struct Hosted: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    private static func canvas(in view: NSView) -> CanvasScrollView? {
        if let found = view as? CanvasScrollView { return found }
        return view.subviews.lazy.compactMap { canvas(in: $0) }.first
    }

    @Test(arguments: [ZoomSetting.fit, .scale(1), .scale(0.75), .scale(2)], [CGPoint.zero, CGPoint(x: 120, y: 260)])
    func itIsWhereTheDeviceIsDrawn(zoom: ZoomSetting, scroll: CGPoint) async throws {
        let layout = ScreenLayout(device: DeviceCatalog.defaultDevice, landscape: false, folded: false, spanned: false)
        let style = DeviceFrameStyle(layout: layout)
        // Drawn where the device is: what is found must be exactly this view.
        let device = NSView()
        let canvas = ZoomableCanvas(contentSize: style.outerSize, zoom: .constant(zoom), onMagnification: { _ in }) {
            Hosted(view: device).frame(width: style.outerSize.width, height: style.outerSize.height)
        }
        let host = ClickWindow(VStack(spacing: 0) { Color.gray.frame(height: 40); canvas }, size: CGSize(width: 700, height: 600))
        defer { host.close() }
        let content = try #require(host.window.contentView)
        #expect(await Wait.until(timeout: .seconds(60)) { device.window != nil && device.visibleRect.width > 0 && Self.canvas(in: content) != nil })
        let scrollView = try #require(Self.canvas(in: content))
        scrollView.layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: scrollView.contentView.constrainBoundsRect(NSRect(origin: scroll, size: scrollView.contentView.bounds.size)).origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)

        let locator = DeviceLocator(window: host.window) { layout }
        func drawn() -> CGRect {
            let rect = device.convert(device.bounds, to: nil)
            return CGRect(x: rect.minX, y: host.window.frame.height - rect.maxY, width: rect.width, height: rect.height)
        }
        #expect(await Wait.until(timeout: .seconds(60)) {
            guard let found = locator.locate()?.device else { return false }
            let expected = drawn()
            return abs(found.minX - expected.minX) < 0.6 && abs(found.minY - expected.minY) < 0.6 && abs(found.maxX - expected.maxX) < 0.6
                && abs(found.maxY - expected.maxY) < 0.6
        }, "found \(String(describing: locator.locate()?.device)), drawn \(drawn())")
        let geometry = try #require(locator.locate())
        #expect(geometry.window == host.window.frame.size)
        // The canvas, below the 40 points above it, title bar aside; without its scrollers, where they take room (a mouse).
        let clip = scrollView.contentView.frame.size
        #expect(clip.height > 500 && abs(geometry.viewport.height - clip.height) < 1, "\(geometry.viewport)")
        let below = scrollView.bounds.height - clip.height
        #expect(abs(geometry.viewport.maxY + below - host.window.frame.height) < 1, "\(geometry.viewport)")
        let corner = try #require(locator.windowPoint(ofScreenPoint: .zero))
        #expect(abs(corner.x - (geometry.device.minX + style.canvasOrigin.x * geometry.scale)) < 0.01)
        #expect(abs((host.window.frame.height - corner.y) - (geometry.device.minY + style.canvasOrigin.y * geometry.scale)) < 0.01)
    }

    @Test func aWindowWithoutACanvasHasNoDevice() {
        let host = ClickWindow(Color.gray, size: CGSize(width: 200, height: 200))
        defer { host.close() }
        #expect(DeviceLocator(window: host.window) { nil }.locate() == nil)
    }

    @Test func onlyPressesOnTheDeviceAreTouches() throws {
        let host = ClickWindow(Color.gray, size: CGSize(width: 200, height: 200))
        defer { host.close() }
        let other = ClickWindow(Color.gray, size: CGSize(width: 200, height: 200))
        defer { other.close() }
        let height = host.window.frame.height
        var seen: [TouchMonitor.Change] = []
        let monitor = TouchMonitor(window: host.window, device: { CGRect(x: 50, y: 50, width: 100, height: 100) }, report: { seen.append($0) })
        defer { monitor.stop() }
        func see(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, in window: NSWindow? = nil) throws {
            let event = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: height - y), modifierFlags: [], timestamp: 0,
                                                        windowNumber: (window ?? host.window).windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            monitor.see(event)
        }
        try see(.leftMouseDown, 20, 60)
        try see(.leftMouseUp, 20, 60)
        try see(.leftMouseDown, 60, 60, in: other.window)
        #expect(seen.isEmpty, "beside the device, and in another window")
        try see(.leftMouseDown, 60, 70)
        try see(.leftMouseDragged, 180, 70)
        try see(.leftMouseUp, 180, 70)
        try see(.leftMouseUp, 180, 70)
        #expect(seen == [.press(CGPoint(x: 60, y: 70)), .drag(CGPoint(x: 180, y: 70)), .release])
    }
}
