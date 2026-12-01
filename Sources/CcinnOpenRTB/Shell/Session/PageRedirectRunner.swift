import CcinnOpenRTBKit
import Foundation
import RTBKit
import WebKit

/// Somewhere a page tried to go.
struct PageRedirect: Equatable, Sendable {
    var url: String
    /// "POST" for a form it submits.
    var method: String
}

/// Runs a page a click-through ended on, for where it redirects itself (`PageRedirectRunner`; tests use a fake).
@MainActor
protocol PageRedirectRunning: AnyObject {
    /// Runs `document` as `device`'s browser. `onRedirect` gets each place it tries to go, in order, until it returns `true`
    /// (taken); `onEnd` is called once when none was: the page stays. Nothing is called after `stop()`.
    func run(_ document: NavigationDocument, on device: DeviceProfile, onRedirect: @escaping (PageRedirect) -> Bool, onEnd: @escaping () -> Void)
    func stop()
}

/// Runs the page in a hidden, non-persistent web view that can reach nothing: content rules block every load but the main
/// document (which is the HTML already received, never requested again: a click server would count a second click), WebRTC
/// and WebTransport are removed, and every navigation is caught and cancelled. Without those rules it does not run. Its
/// process ends with it.
@MainActor
final class PageRedirectRunner: NSObject, PageRedirectRunning {
    /// How long a page may take to redirect itself.
    static let limit: Duration = .seconds(5)
    /// How many places a page may try before it is left alone.
    static let maxAttempts = 8

    private let limit: Duration
    /// The page's view, while it runs.
    private(set) var webView: WKWebView?
    private var work: Task<Void, Never>?
    private var pageURL: URL?
    private var startedDocument = false
    private var attempts = 0
    private var onRedirect: ((PageRedirect) -> Bool)?
    private var onEnd: (() -> Void)?

    init(limit: Duration = PageRedirectRunner.limit) {
        self.limit = limit
    }

    func run(_ document: NavigationDocument, on device: DeviceProfile, onRedirect: @escaping (PageRedirect) -> Bool, onEnd: @escaping () -> Void) {
        stop()
        guard let url = URLText.requestURL(document.url) else {
            onEnd()
            return
        }
        self.onRedirect = onRedirect
        self.onEnd = onEnd
        pageURL = url
        work = Task { [weak self, limit] in
            guard let rules = try? await CreativeContentRules.isolatedPage() else {
                self?.end()
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.load(document.html, url: url, device: device, rules: rules)
            do { try await Task.sleep(for: limit) } catch { return }
            self.end()
        }
    }

    func stop() {
        onRedirect = nil
        onEnd = nil
        tearDown()
    }

    private func load(_ html: String, url: URL, device: DeviceProfile, rules: WKContentRuleList) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // It is in no window and is to run all the same.
        configuration.preferences.inactiveSchedulingPolicy = .none
        configuration.userContentController.add(rules)
        configuration.userContentController.addUserScript(WKUserScript(source: Self.isolation, injectionTime: .atDocumentStart,
                                                                       forMainFrameOnly: false, in: .page))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: CGFloat(device.screenWidth), height: CGFloat(device.screenHeight)), configuration: configuration)
        view.customUserAgent = device.userAgent
        view.navigationDelegate = self
        webView = view
        view.loadHTMLString(html, baseURL: url)
    }

    /// What content rules do not see: WebRTC and WebTransport, and the connection WebKit opens ahead of following a link a
    /// script clicks (assigning `location` opens none): the click runs while the link has no `href`, then the page goes there.
    private static let isolation = """
    (function () {
      ['RTCPeerConnection', 'webkitRTCPeerConnection', 'WebTransport'].forEach(function (name) {
        try { Object.defineProperty(window, name, { value: undefined, writable: false, configurable: false }); } catch (e) {}
      });
      var click = HTMLElement.prototype.click, dispatch = EventTarget.prototype.dispatchEvent;
      var get = Element.prototype.getAttribute, set = Element.prototype.setAttribute, remove = Element.prototype.removeAttribute;
      var add = EventTarget.prototype.addEventListener, drop = EventTarget.prototype.removeEventListener;
      function linkOf(node) {
        var link = node && node.closest ? node.closest('a[href], area[href]') : null;
        return link && /^https?:/i.test(link.href) ? link : null;
      }
      function follow(link, action) {
        var target = link.href, href = get.call(link, 'href'), seen = null, result;
        function see(event) { seen = event; }
        add.call(window, 'click', see, true);
        remove.call(link, 'href');
        try { result = action(); } finally {
          set.call(link, 'href', href);
          drop.call(window, 'click', see, true);
        }
        if (!(seen && seen.defaultPrevented)) { window.location.href = target; }
        return result;
      }
      HTMLElement.prototype.click = function () {
        var element = this, link = linkOf(element);
        return link ? follow(link, function () { return click.call(element); }) : click.call(element);
      };
      EventTarget.prototype.dispatchEvent = function (event) {
        var target = this, link = event && event.type === 'click' ? linkOf(target) : null;
        return link ? follow(link, function () { return dispatch.call(target, event); }) : dispatch.call(target, event);
      };
    })();
    """

    /// The page goes nowhere: it stays.
    private func end() {
        guard let onEnd else { return }
        stop()
        onEnd()
    }

    private func tearDown() {
        work?.cancel()
        work = nil
        if let webView {
            webView.navigationDelegate = nil
            webView.stopLoading()
            // A page in an endless loop would go on without its view.
            WebContentProcess.end(of: webView)
        }
        webView = nil
        pageURL = nil
        startedDocument = false
        attempts = 0
    }

    /// Whether the main frame may go on: only the page itself, once.
    private func decide(_ url: URL?, method: String, isMainFrame: Bool) -> WKNavigationActionPolicy {
        guard isMainFrame, onRedirect != nil else { return .cancel }
        guard startedDocument else {
            startedDocument = true
            return .allow
        }
        guard let url, let pageURL, url.scheme != "about" else { return .cancel }
        // An anchor on the page goes nowhere.
        if url.fragment != nil, Self.withoutFragment(url) == Self.withoutFragment(pageURL) { return .cancel }
        attempts += 1
        if onRedirect?(PageRedirect(url: url.absoluteString, method: method.uppercased())) == true {
            stop()
        } else if attempts >= Self.maxAttempts {
            end()
        }
        return .cancel
    }

    private static func withoutFragment(_ url: URL) -> String {
        url.absoluteString.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
    }
}

extension PageRedirectRunner: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard webView === self.webView else { return .cancel }
        return decide(navigationAction.request.url, method: navigationAction.request.httpMethod ?? "GET",
                      isMainFrame: navigationAction.targetFrame?.isMainFrame ?? false)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView { end() }
    }
}
