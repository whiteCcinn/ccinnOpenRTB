import CcinnOpenRTBKit
import RTBKit
@testable import CcinnOpenRTB

/// Runs pages as the test says: where each URL's page goes, in order; a page without a script stays at once, one in
/// `holding` waits for `go`.
@MainActor
final class FakePages {
    var redirects: [String: [PageRedirect]] = [:]
    var holding: Set<String> = []
    private(set) var ran: [NavigationDocument] = []
    private(set) var stops = 0
    private var held: FakePageRunner?

    func make() -> any PageRedirectRunning { FakePageRunner(pages: self) }

    /// The page being held goes to `url` (or stays, `nil`).
    func go(_ url: String?) {
        guard let runner = held else { return }
        if let url { _ = runner.onRedirect?(PageRedirect(url: url, method: "GET")) } else { runner.onEnd?() }
    }

    fileprivate func started(_ document: NavigationDocument, _ runner: FakePageRunner) {
        ran.append(document)
        if holding.contains(document.url) {
            held = runner
            return
        }
        for redirect in redirects[document.url] ?? [] where runner.onRedirect?(redirect) == true { return }
        runner.onEnd?()
    }

    fileprivate func stopped() { stops += 1 }
}

@MainActor
final class FakePageRunner: PageRedirectRunning {
    fileprivate var onRedirect: ((PageRedirect) -> Bool)?
    fileprivate var onEnd: (() -> Void)?
    private let pages: FakePages

    init(pages: FakePages) { self.pages = pages }

    func run(_ document: NavigationDocument, on device: DeviceProfile, onRedirect: @escaping (PageRedirect) -> Bool, onEnd: @escaping () -> Void) {
        self.onRedirect = onRedirect
        self.onEnd = onEnd
        // As WebKit: later, never inside `run`.
        Task { [weak self] in
            guard let self, self.onEnd != nil else { return }
            self.pages.started(document, self)
        }
    }

    func stop() {
        guard onEnd != nil else { return }
        (onRedirect, onEnd) = (nil, nil)
        pages.stopped()
    }
}
