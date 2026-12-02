import CcinnOpenRTBKit
import Foundation
import Observation
import RTBKit
import WebKit

/// The page a click-through landed on, live in the in-app browser, as a phone's browser shows it: the HTML the click's
/// chain already received (the page is not requested again), with what it loads, its own redirects and the links the user
/// taps. Where it may go is the session's to say (`decide`); every load is recorded under the click. It ends with
/// `end()`, at once: the session calls it in the same turn as Back, a render, Reset, Lose, Offline or leaving Real mode.
@MainActor
@Observable
final class LandingPageBrowser {
    enum Status: Equatable {
        case loading
        case shown
        case failed(String)
    }

    /// The in-app browser screen it belongs to.
    let foregroundID: UUID
    private(set) var status: Status = .loading
    @ObservationIgnored let controller: CreativeWebController
    @ObservationIgnored private var decide: ((CreativeWebController.BrowserNavigation) -> Bool)?

    /// - Parameters:
    ///   - document: the page as the chain received it; `base` is its URL.
    ///   - parentID: the click's entry, which the page's loads hang under.
    ///   - decide: whether the page may go somewhere (`true`: in the browser).
    init(foregroundID: UUID, document: NavigationDocument, base: URL, host: any AdRenderingHost, parentID: UUID?,
         decide: @escaping (CreativeWebController.BrowserNavigation) -> Bool) {
        self.foregroundID = foregroundID
        self.decide = decide
        controller = CreativeWebController(host: host)
        controller.browsing = { [weak self] navigation in self?.decide?(navigation) ?? false }
        controller.onEvent = { [weak self] event in
            switch event {
            case .loaded: self?.status = .shown
            case let .failed(message): self?.status = .failed(message)
            case .click, .mraidOpen, .mraidState, .mraidCommand, .openMeasurement: break
            }
        }
        controller.load(CreativeWebController.Content(document: document.html, mraid: nil, screen: nil, blocksNetwork: false, disableScroll: false,
                                                      networkParentID: parentID, source: CreativeWebController.pageSource, baseURL: base,
                                                      isPage: true))
    }

    var webView: WKWebView { controller.webView }

    /// The page goes, and nothing it started goes on.
    func end() {
        decide = nil
        controller.teardown()
    }
}

/// The question Simulated mode asks before it shows the page a confirmed click landed on.
struct LandingConfirmation: Equatable, Identifiable {
    let id = UUID()
    /// The screen it is for: another one voids it.
    let foregroundID: UUID
    var host: String
}
