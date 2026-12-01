import AppKit
import SwiftUI
import Testing
import WebKit
@testable import CcinnOpenRTB

/// Clicks land where things are drawn, at every zoom: SwiftUI controls and gestures, and hosted AppKit and web views.
@MainActor
@Suite("Zoomable canvas (hit-testing)", .serialized)
struct ZoomableCanvasTests {
    @MainActor
    private final class Hits {
        var button = 0
        var tap = 0
    }

    private final class ProbeView: NSView {
        var clicks: [CGPoint] = []
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { clicks.append(convert(event.locationInWindow, from: nil)) }
    }

    private struct Hosted<Wrapped: NSView>: NSViewRepresentable {
        let view: Wrapped
        func makeNSView(context: Context) -> Wrapped { view }
        func updateNSView(_ view: Wrapped, context: Context) {}
    }

    private final class FirstMouseWebView: WKWebView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private static let contentSize = CGSize(width: 400, height: 400)

    private static func find<Found: NSView>(_ type: Found.Type, in view: NSView) -> Found? {
        if let found = view as? Found { return found }
        for child in view.subviews { if let found = find(type, in: child) { return found } }
        return nil
    }

    @Test(arguments: [ZoomSetting.fit, .scale(1), .scale(0.95), .scale(0.75), .scale(0.5), .scale(1.5), .scale(2)])
    func clicksLandWhereThingsAreDrawn(zoom: ZoomSetting) async throws {
        let hits = Hits(), probe = ProbeView(), web = FirstMouseWebView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        web.loadHTMLString("<body style='margin:0'><script>window.got=[];addEventListener('mousedown',function(e){got.push([Math.round(e.clientX),Math.round(e.clientY)])})</script>",
                           baseURL: nil)
        let content = ZStack(alignment: .topLeading) {
            Color.gray
            Button { hits.button += 1 } label: { Color.red.frame(width: 30, height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).offset(x: 94, y: 115)
            Color.green.frame(width: 30, height: 20).contentShape(Rectangle()).onTapGesture { hits.tap += 1 }.offset(x: 200, y: 60)
            Hosted(view: probe).frame(width: 80, height: 80).offset(x: 250, y: 250)
            Hosted(view: web).frame(width: 100, height: 100).offset(x: 100, y: 250)
        }
        .frame(width: Self.contentSize.width, height: Self.contentSize.height, alignment: .topLeading)
        let size = CGSize(width: 480, height: 440)
        var reported: Double?
        let window = ClickWindow(ZoomableCanvas(contentSize: Self.contentSize, zoom: .constant(zoom), onMagnification: { reported = $0 }) { content }, size: size)
        defer { window.close() }
        let root = try #require(window.window.contentView)
        try #require(await Wait.until(timeout: .seconds(60)) {
            reported != nil && !web.isLoading && web.window != nil && probe.window != nil && Self.find(CanvasScrollView.self, in: root) != nil
        })
        try await Task.sleep(for: .milliseconds(300))
        let scroll = try #require(Self.find(CanvasScrollView.self, in: root))
        let document = try #require(scroll.documentView)
        scroll.hosting.takesFirstClick = true
        let scale = CGFloat(try #require(reported))
        if case let .scale(value) = zoom { #expect(abs(scale - value) < 0.001) } else { #expect(scale < 1) }

        /// Scrolls to and clicks a point of the content.
        func click(_ x: CGFloat, _ y: CGFloat) async {
            let inset = ZoomableCanvasLayout.padding
            let point = CGPoint(x: (inset + x) * scale, y: (inset + y) * scale)
            let target = NSPoint(x: point.x, y: document.isFlipped ? point.y : document.bounds.height - point.y)
            document.scrollToVisible(NSRect(x: target.x - 30, y: target.y - 30, width: 60, height: 60))
            try? await Task.sleep(for: .milliseconds(60))
            let inWindow = document.convert(target, to: nil)
            // A press the runner stalled on is no tap to SwiftUI (`ClickWindow.certainTap`): sent again when nothing came of it.
            for _ in 0..<5 {
                let before = [hits.button, hits.tap, probe.clicks.count]
                let took = window.click(x: inWindow.x, y: size.height - inWindow.y)
                try? await Task.sleep(for: .milliseconds(100))
                if took < ClickWindow.certainTap || before != [hits.button, hits.tap, probe.clicks.count] { return }
            }
        }
        /// Clicks a control until it counts (a stalled runner loses taps); where nothing is drawn, no repeat would count.
        func hit(_ x: CGFloat, _ y: CGFloat, _ count: () -> Int) async {
            let before = count()
            for _ in 0..<5 {
                await click(x, y)
                if await Wait.until(timeout: .seconds(2), { count() > before }) { return }
            }
        }
        // The middle and just inside two corners, then just outside each side.
        for (x, y) in [(109, 125), (97, 118), (121, 132)] as [(CGFloat, CGFloat)] { await hit(x, y) { hits.button } }
        #expect(hits.button == 3, "button \(hits.button) of 3 at \(scale)")
        for (x, y) in [(215, 70), (203, 63), (227, 77)] as [(CGFloat, CGFloat)] { await hit(x, y) { hits.tap } }
        #expect(hits.tap == 3, "tap \(hits.tap) of 3 at \(scale)")
        for (x, y) in [(130, 125), (109, 141), (194, 70), (215, 86)] as [(CGFloat, CGFloat)] { await click(x, y) }
        #expect(hits.button == 3 && hits.tap == 3, "a click beside a control is nobody's at \(scale)")
        for (x, y) in [(290, 290), (255, 255), (325, 325)] as [(CGFloat, CGFloat)] { await hit(x, y) { probe.clicks.count } }
        let clicks = probe.clicks.map { CGPoint(x: $0.x.rounded(), y: $0.y.rounded()) }
        #expect(clicks == [CGPoint(x: 40, y: 40), CGPoint(x: 5, y: 5), CGPoint(x: 75, y: 75)], "AppKit \(probe.clicks) at \(scale)")
        // The page hears a click later, or not at all from a web process that was not up yet: then it is sent again.
        func heard() async -> [[Int]] { (try? await web.evaluateJavaScript("window.got") as? [[Int]]) ?? [] }
        for (index, point) in ([(150, 300), (110, 260), (190, 340)] as [(CGFloat, CGFloat)]).enumerated() {
            for _ in 0..<5 {
                await click(point.0, point.1)
                if await Wait.until(timeout: .seconds(4), { await heard().count > index }) { break }
            }
        }
        // `clientX` is a whole CSS pixel: one off at a fractional scale.
        let got = await heard()
        let wanted = [[50, 50], [10, 10], [90, 90]]
        let isNear = zip(got, wanted).allSatisfy { (heard: [Int], meant: [Int]) -> Bool in
            let dx = heard[0] - meant[0], dy = heard[1] - meant[1]
            return abs(dx) <= 1 && abs(dy) <= 1
        }
        #expect(got.count == wanted.count && isNear, "web \(got) at \(scale)")
    }

    private func canvas(_ zoom: ZoomSetting, content: CGSize = contentSize) -> CanvasScrollView {
        let scroll = CanvasScrollView(root: AnyView(Color.gray))
        scroll.frame = NSRect(x: 0, y: 0, width: 600, height: 500)
        scroll.layoutSubtreeIfNeeded()
        scroll.show(AnyView(Color.gray), size: content, zoom: zoom)
        scroll.layoutSubtreeIfNeeded()
        return scroll
    }

    /// Fit: the whole device and its margin, never beyond actual size, again on every resize.
    @Test func fitFollowsTheWindow() {
        let scroll = canvas(.fit, content: CGSize(width: 1000, height: 400))
        #expect(abs(scroll.appliedScale - 600 / 1096) < 0.001, "\(scroll.appliedScale)")
        scroll.setFrameSize(NSSize(width: 300, height: 500))
        scroll.layoutSubtreeIfNeeded()
        #expect(abs(scroll.appliedScale - 300 / 1096) < 0.001, "\(scroll.appliedScale)")
        scroll.setFrameSize(NSSize(width: 3000, height: 3000))
        scroll.layoutSubtreeIfNeeded()
        #expect(scroll.appliedScale == 1)
    }

    /// A fixed level stays on resize; the document is as large as what is drawn; a small one is centred.
    @Test func aFixedLevelStays() {
        let scroll = canvas(.scale(2))
        #expect(scroll.appliedScale == 2 && scroll.hosting.frame.size == CGSize(width: 992, height: 992))
        scroll.setFrameSize(NSSize(width: 900, height: 700))
        scroll.layoutSubtreeIfNeeded()
        #expect(scroll.appliedScale == 2)
        let small = canvas(.scale(0.5))
        #expect(small.hosting.frame.size == CGSize(width: 248, height: 248))
        #expect(small.documentVisibleRect.minX < -100 && small.documentVisibleRect.minY < -100, "centred \(small.documentVisibleRect)")
    }

    /// Zooming keeps the middle of what is shown in the middle.
    @Test func zoomingKeepsTheMiddle() {
        let scroll = canvas(.scale(2))
        scroll.contentView.scroll(to: NSPoint(x: 150, y: 220))
        let before = scroll.documentVisibleRect
        scroll.show(AnyView(Color.gray), size: Self.contentSize, zoom: .scale(1.5))
        let after = scroll.documentVisibleRect
        #expect(abs(after.midX / 1.5 - before.midX / 2) < 1 && abs(after.midY / 1.5 - before.midY / 2) < 1, "\(before) → \(after)")
    }

    /// Content that does not change its size or zoom does not move the canvas; hostile sizes do not trap.
    @Test func updatesLeaveThePositionAlone() {
        let scroll = canvas(.scale(2))
        scroll.contentView.scroll(to: NSPoint(x: 150, y: 220))
        scroll.show(AnyView(Color.red), size: Self.contentSize, zoom: .scale(2))
        #expect(scroll.documentVisibleRect.origin == CGPoint(x: 150, y: 220))
        for size in [CGSize.zero, CGSize(width: -100, height: -100), CGSize(width: 100_000, height: 1)] {
            scroll.show(AnyView(Color.red), size: size, zoom: .fit)
            scroll.layoutSubtreeIfNeeded()
            #expect(scroll.appliedScale.isFinite && scroll.appliedScale > 0)
        }
    }
}
