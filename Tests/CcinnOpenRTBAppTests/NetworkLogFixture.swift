import Foundation
import os
import RTBKit
@testable import CcinnOpenRTB
@testable import CcinnOpenRTBKit

/// A clock the tests move by hand.
final class ManualNetworkClock: NetworkClock {
    private let current = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))
    func now() -> Date { current.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { current.withLock { $0 = $0.addingTimeInterval(seconds) } }
}

/// Answers by path, at once; nothing leaves the Mac.
struct PathTransport: HTTPTransport {
    func perform(_ request: HTTPRequest) async throws -> HTTPResponse {
        switch request.url.path {
        case let path where path.hasSuffix(".mp4"):
            return HTTPResponse(status: 206, headers: ["Content-Type": "video/mp4"], body: Data(count: 61_000))
        case let path where path.hasSuffix(".xml"):
            return HTTPResponse(status: 200, headers: ["Content-Type": "application/xml"], body: Data("<VAST/>".utf8))
        case "/missing": return HTTPResponse(status: 404, headers: [:], body: Data())
        case "/moved": return HTTPResponse(status: 302, headers: ["Location": "https://sync.partner.example/px"], body: Data())
        case "/refused": throw URLError(.cannotConnectToHost)
        default: return HTTPResponse(status: 200, headers: ["Content-Type": "image/gif"], body: Data(count: 43))
        }
    }
}

/// A session's log, as a play of a video ad leaves it.
@MainActor
struct NetworkLogFixture {
    let clock = ManualNetworkClock()
    let monitor: NetworkMonitor
    let log: NetworkLogModel
    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)"

    init() {
        monitor = NetworkMonitor(transport: PathTransport(), clock: clock, publishInterval: .zero)
        log = NetworkLogModel(monitor: monitor)
    }

    @discardableResult
    func tracker(_ category: TrackerCategory, _ trigger: String, _ url: String, after seconds: TimeInterval = 0.05, source: String = "bid 0.0 › VAST inline",
                 unknown: [String] = [], script: Bool = false) -> UUID {
        clock.advance(seconds)
        return monitor.dispatch(TrackerRequest(category: category, trigger: trigger, source: source, template: url, url: url, unknownMacros: unknown,
                                               isScript: script), userAgent: userAgent)
    }

    func content(_ url: String, _ trigger: String, parent: UUID? = nil, source: String = "bid 0.0 › VAST", after seconds: TimeInterval = 0.05) async -> UUID? {
        clock.advance(seconds)
        return try? await monitor.fetchContent(url, trigger: trigger, source: source, parentID: parent, userAgent: userAgent).entryID
    }

    /// A remote media file and the byte ranges a player asks for.
    @discardableResult
    func media(ranges: Int, parent: UUID? = nil, dropsLast: Bool = false) async -> UUID {
        clock.advance(0.05)
        let url = "https://cdn.example.net/creative/spring-sale-1080.mp4"
        let prepared = await monitor.prepareMedia(url, trigger: "media file", source: "bid 0.0 › VAST inline › MediaFile", parentID: parent, userAgent: userAgent)
        for _ in 0..<ranges {
            clock.advance(0.03)
            await range(of: prepared.entryID, url: url)
        }
        monitor.finishRendererLoad(prepared.entryID, mimeType: "video/mp4")
        return prepared.entryID
    }

    func range(of media: UUID, url: String = "https://cdn.example.net/creative/spring-sale-1080.mp4") async {
        guard let address = URL(string: url) else { return }
        _ = await monitor.fetchMediaPart(MediaPartRequest(url: address, range: nil, parentID: media, trigger: "media file",
                                                          source: "bid 0.0 › VAST inline › MediaFile › bytes", userAgent: userAgent, maxBodyBytes: 1 << 20))
    }

    /// Prebid.js files, a bid request from the Client, two plays in Simulated mode, then Real mode with what goes wrong.
    func populate() async {
        _ = await content("https://cdn.jsdelivr.net/npm/prebid.js@9.0.0/dist/bundle.js", "Prebid.js dist/bundle.js", source: "prebid › library 9.0.0")
        _ = try? await monitor.send(ComposedRequest(url: "https://ssp.example/openrtb2/auction", body: Data("{}".utf8)), userAgent: userAgent)
        clock.advance(0.4)
        await play("Render · bid 0.0 · iPhone 18 Pro")
        clock.advance(21)
        monitor.mark(.reset, label: "Reset")
        clock.advance(2)
        monitor.mode = .real
        monitor.mark(.render, label: "Render · bid 0.0 · iPhone 18 Pro · replay 1")
        await play(nil)
        tracker(.error, "VAST Error 303", "https://track.example.com/missing?code=303", after: 0.2)
        tracker(.impression, "VAST Impression (wrapper)", "https://track.example.com/moved", after: 0.1)
        tracker(.viewability, "VAST viewable", "https://view.example.org/refused", after: 1.2)
        tracker(.verification, "verificationNotExecuted", "https://verify.example.org/vne?reason=2&x=[OMIDPARTNER]", after: 0.1, unknown: ["[OMIDPARTNER]"])
        await monitor.waitUntilIdle()
        clock.advance(33)
        let click = tracker(.click, "VAST ClickTracking", "https://track.example.com/click", after: 61)
        monitor.recordNavigation(url: "https://advertiser.example.com/landing?utm_source=ccinn", trigger: "ClickThrough",
                                 source: "bid 0.0 › VAST inline › VideoClicks", parentID: click)
        await monitor.waitUntilIdle()
        monitor.flush()
    }

    private func play(_ label: String?) async {
        if let label { monitor.mark(.render, label: label) }
        tracker(.win, "win", "https://dsp.example.com/win?price=1.23", source: "bid 0.0")
        let wrapper = await content("https://adserver.example.com/vast/wrapper.xml", "VAST tag")
        let inline = await content("https://cdn.example.net/vast/inline-42.xml", "VAST wrapper", parent: wrapper)
        let file = await media(ranges: 14, parent: inline)
        tracker(.impression, "VAST Impression", "https://track.example.com/imp")
        tracker(.billing, "billing", "https://dsp.example.com/bill?p=1.23", source: "bid 0.0")
        for (index, event) in ["creativeView", "start", "firstQuartile", "midpoint", "thirdQuartile", "complete"].enumerated() {
            tracker(.event, "VAST \(event)", "https://track.example.com/q?e=\(event)", after: index < 2 ? 0.01 : 3.7)
            if index == 2 { await range(of: file) }
        }
        tracker(.impression, "jstracker", "https://measure.example.com/tag.js", source: "bid 0.0 › native › jstracker", script: true)
        await monitor.waitUntilIdle()
    }
}
