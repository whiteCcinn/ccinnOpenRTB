import CoreGraphics
import SwiftUI
import RTBKit

/// The ad's OM geometry from what the simulator draws (pure): the screen is the viewport, the ad's frame is where its
/// placement puts it, and the part in view follows the simulator's own exposed fraction (`percentageInView` rounded
/// down), so OM never reports more in view than the viewability timers count. What hides the rest depends on the placement:
///
/// | Placement | Out of view by | Reason |
/// |---|---|---|
/// | In-feed | the feed's scroll position | `viewport` |
/// | Inline banner | its slot (the banner slides out) | `clipped` |
/// | Interstitial, rewarded, CTV | the sheet over the bottom of the screen | `obstructed`, with the covered part as an obstruction |
/// | any, after a jump | another app (`backgrounded`) or a screen of the publisher app (the in-app browser: `obstructed`) | |
enum OMGeometryReader {
    struct Inputs {
        var placement: Placement
        var layout: ScreenLayout
        var adSize: CGSize
        var bannerPosition: BannerPosition
        var feed: FeedGeometry
        var feedOffset: CGFloat
        /// The simulator's exposed fraction (0 while a jump covers the app).
        var exposedFraction: Double
        var foreground: DeviceForeground?
        /// Home, the lock screen or a call: the publisher app is in the background.
        var isBackgrounded = false
    }

    static func geometry(_ inputs: Inputs) -> OMGeometry {
        let screen = inputs.layout.contentFrame.size
        let ad = adFrame(inputs)
        let fraction = inputs.exposedFraction.isFinite ? min(1, max(0, inputs.exposedFraction)) : 0
        let percentage = percentage(of: fraction)
        func make(_ visible: CGRect, reasons: [OMReason], obstructions: [CGRect] = []) -> OMGeometry {
            OMGeometry(viewportWidth: screen.width, viewportHeight: screen.height, ad: rect(ad), onScreen: rect(visible), percentageInView: percentage,
                       reasons: reasons, obstructions: obstructions.map(rect))
        }
        if inputs.isBackgrounded { return make(.zero, reasons: [.backgrounded]) }
        if let foreground = inputs.foreground {
            return foreground.jumpedToAnotherApp
                ? make(.zero, reasons: [.backgrounded])
                : make(.zero, reasons: [.obstructed], obstructions: [ad])
        }
        guard fraction < 1 else { return make(ad, reasons: []) }
        let shown = ad.height * fraction
        switch inputs.placement {
        case .inFeed:
            let viewport = inputs.feed.viewport
            let visible = ad.intersection(viewport)
            return make(visible.isNull ? .zero : visible, reasons: [.viewport])
        case .inlineBanner:
            // A top banner slides up (its top is cut), a bottom banner down (its bottom is).
            let top = inputs.bannerPosition == .top ? ad.maxY - shown : ad.minY
            return make(CGRect(x: ad.minX, y: top, width: ad.width, height: shown), reasons: [.clipped])
        case .interstitial, .rewarded, .ctvInstream:
            let visible = CGRect(x: ad.minX, y: ad.minY, width: ad.width, height: shown)
            let covered = CGRect(x: ad.minX, y: ad.minY + shown, width: ad.width, height: ad.height - shown)
            return make(visible, reasons: [.obstructed], obstructions: [covered])
        }
    }

    /// `percentageInView` for a fraction in view: rounded down (by a hair of tolerance for floating point), so OM never
    /// reports more than the viewability rules see — 49.5% is 49, not the 50 that counts as viewable — and 100 means all of it.
    static func percentage(of fraction: Double) -> Int {
        guard fraction.isFinite else { return 0 }
        let clamped: Double = min(1, max(0, fraction))
        let scaled: Double = clamped * 100 + 1e-9
        return Int(scaled.rounded(.down))
    }

    /// Where the ad is on the screen, in points.
    static func adFrame(_ inputs: Inputs) -> CGRect {
        let layout = inputs.layout
        let screen = layout.contentFrame.size
        let size = inputs.adSize
        switch inputs.placement {
        case .inFeed:
            let feed = inputs.feed
            let x = feed.viewport.minX + (feed.viewport.width - feed.columnWidth) / 2 + feed.adFrame.minX
            return CGRect(x: x, y: feed.viewport.minY + feed.adFrame.minY - feed.clamped(inputs.feedOffset), width: feed.adFrame.width,
                          height: feed.adFrame.height)
        case .inlineBanner:
            let insets = layout.safeArea
            let x = (screen.width - size.width) / 2
            let y = inputs.bannerPosition == .top
                ? CGFloat(insets.top) + FeedGeometry.appBarHeight + NewsArticleApp<EmptyView>.slotPadding
                : screen.height - CGFloat(insets.bottom) - FeedGeometry.tabBarHeight - NewsArticleApp<EmptyView>.slotPadding - size.height
            return CGRect(x: x, y: y, width: size.width, height: size.height)
        case .interstitial, .rewarded, .ctvInstream:
            return AdSizing.slotFrame(placement: inputs.placement, adSize: size, layout: layout)
        }
    }

    private static func rect(_ frame: CGRect) -> OMRect {
        OMRect(x: Double(frame.minX), y: Double(frame.minY), width: Double(frame.width), height: Double(frame.height))
    }
}
