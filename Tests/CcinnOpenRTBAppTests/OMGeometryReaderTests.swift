import CoreGraphics
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// The ad's OM geometry from what the simulator draws: the percentage in view is the session's exposed fraction, and the
/// reason follows what hides the ad in each placement.
@Suite("OM geometry")
struct OMGeometryReaderTests {
    private let layout = ScreenLayout(device: RendererFixtures.phone, landscape: false, folded: false, spanned: false)
    private let banner = CGSize(width: 320, height: 50)

    private func inputs(_ placement: Placement, size: CGSize? = nil, fraction: Double, position: BannerPosition = .bottom, offset: CGFloat = 0,
                        foreground: DeviceForeground? = nil) -> OMGeometryReader.Inputs {
        let adSize = size ?? banner
        return OMGeometryReader.Inputs(placement: placement, layout: layout, adSize: adSize, bannerPosition: position,
                                       feed: FeedGeometry(layout: layout, adSize: adSize, captioned: true), feedOffset: offset, exposedFraction: fraction,
                                       foreground: foreground)
    }

    @Test func fullyInViewHasNoReasonAndTheWholeAdOnScreen() {
        let geometry = OMGeometryReader.geometry(inputs(.inlineBanner, fraction: 1))
        #expect(geometry.percentageInView == 100)
        #expect(geometry.reasons.isEmpty)
        #expect(geometry.onScreen == geometry.ad)
        #expect(geometry.ad.width == 320 && geometry.ad.height == 50)
        #expect(geometry.viewportWidth == Double(layout.contentFrame.width) && geometry.viewportHeight == Double(layout.contentFrame.height))
        // A bottom banner sits above the tab bar, a top one below the app bar.
        let top = OMGeometryReader.geometry(inputs(.inlineBanner, fraction: 1, position: .top))
        #expect(top.ad.y < geometry.ad.y)
        #expect(geometry.ad.y + geometry.ad.height <= Double(layout.contentFrame.height))
    }

    @Test func aBannerHalfOutOfItsSlotIsClipped() {
        let bottom = OMGeometryReader.geometry(inputs(.inlineBanner, fraction: 0.5))
        #expect(bottom.percentageInView == 50)
        #expect(bottom.reasons == [.clipped])
        #expect(bottom.onScreen == OMRect(x: bottom.ad.x, y: bottom.ad.y, width: 320, height: 25))
        let top = OMGeometryReader.geometry(inputs(.inlineBanner, fraction: 0.5, position: .top))
        #expect(top.onScreen == OMRect(x: top.ad.x, y: top.ad.y + 25, width: 320, height: 25))
    }

    @Test func aFeedAdScrolledHalfOutIsOutsideTheViewport() {
        let size = CGSize(width: 300, height: 250)
        let feed = FeedGeometry(layout: layout, adSize: size, captioned: true)
        let offset = feed.offset(forVisibleFraction: 0.5)
        let fraction = feed.visibleFraction(offset: offset)
        let geometry = OMGeometryReader.geometry(inputs(.inFeed, size: size, fraction: fraction, offset: offset))
        #expect(geometry.reasons == [.viewport])
        #expect(geometry.percentageInView == OMGeometryReader.percentage(of: fraction))
        #expect(abs(geometry.onScreen.height - geometry.ad.height * fraction) <= 1)
        #expect(geometry.onScreen.y + geometry.onScreen.height <= Double(feed.viewport.maxY) + 0.5)
    }

    @Test func aFullScreenAdUnderTheSheetIsObstructed() {
        let size = CGSize(width: 390, height: 700)
        let geometry = OMGeometryReader.geometry(inputs(.interstitial, size: size, fraction: 0.3))
        #expect(geometry.reasons == [.obstructed])
        #expect(geometry.percentageInView == 30)
        #expect(geometry.onScreen.height == (geometry.ad.height * 0.3).rounded())
        #expect(geometry.obstructions.count == 1)
        #expect(geometry.obstructions.first?.y == geometry.onScreen.y + geometry.onScreen.height)
    }

    @Test func aJumpBackgroundsTheAppOrCoversIt() {
        let app = DeviceForeground(screen: .app(ThirdPartyApp(name: "Lazada", identifier: "lazada:", link: "lazada://p", route: "p", parameters: [])),
                                   platform: .apple, usedFallback: false, openedOnMac: false)
        let jumped = OMGeometryReader.geometry(inputs(.inlineBanner, fraction: 0, foreground: app))
        #expect(jumped.percentageInView == 0 && jumped.reasons == [.backgrounded] && jumped.onScreen == .zero)
        let browser = DeviceForeground(screen: .browser(WebPage(url: "https://a.example", host: "a.example", parameters: [])), platform: .apple,
                                       usedFallback: false, openedOnMac: false)
        let covered = OMGeometryReader.geometry(inputs(.inlineBanner, fraction: 0, foreground: browser))
        #expect(covered.reasons == [.obstructed] && covered.obstructions == [covered.ad])
    }

    @Test func thePercentageNeverClaimsMoreThanTheViewabilityRules() {
        #expect(OMGeometryReader.percentage(of: 0.495) == 49, "49.5% is not the 50% MRC counts as viewable")
        #expect(OMGeometryReader.percentage(of: 0.5) == 50)
        #expect(OMGeometryReader.percentage(of: 0.29) == 29, "floating point never costs a point")
        #expect(OMGeometryReader.percentage(of: 0.996) == 99, "100 means all of it")
        #expect(OMGeometryReader.percentage(of: 1) == 100)
        #expect(OMGeometryReader.percentage(of: 7) == 100 && OMGeometryReader.percentage(of: -1) == 0 && OMGeometryReader.percentage(of: .infinity) == 0)
    }

    @Test func nothingInViewHasNoOnScreenArea() {
        let geometry = OMGeometryReader.geometry(inputs(.inlineBanner, fraction: 0))
        #expect(geometry.percentageInView == 0)
        #expect(geometry.onScreen.width * geometry.onScreen.height == 0)
        #expect(OMGeometryReader.geometry(inputs(.inlineBanner, fraction: .nan)).percentageInView == 0)
    }
}
