import RTBKit
import SwiftUI

/// The store page a click-through opened, as the platform's store draws it, filled from the app's public listing.
struct StoreScreen: View {
    let page: StorePage
    /// `nil`: nothing is known but the link.
    let listing: StoreListingPage?
    let usedFallback: Bool
    /// A sheet in the publisher app has Done (or Back); the App Store app opened by `itms-apps:` has the status bar's ◀.
    let showsClose: Bool
    let insets: EdgeInsets
    let size: CGSize
    let onBack: () -> Void
    let onRetry: (() -> Void)?

    var body: some View {
        let content = StorePageContent(page: page, listing: listing, usedFallback: usedFallback)
        let metrics = StorePageMetrics(size: size, insets: insets)
        switch page.store {
        case .googlePlay:
            GooglePlayPage(content: content, metrics: metrics, showsBack: showsClose, onBack: onBack, onRetry: onRetry)
        case .appStore:
            AppStorePage(content: content, metrics: metrics, isSheet: showsClose, onDone: onBack, onRetry: onRetry)
        }
    }
}
