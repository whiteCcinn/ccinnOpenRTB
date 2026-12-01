import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTBKit

/// Following a click-through's HTTP redirects: Real mode only, hop by hop, handing over what the device opens itself.
@MainActor
@Suite("Network monitor: following click-throughs")
struct NavigationFollowTests {
    private static let start = "https://jump.example/click/1"
    /// What the device opens itself: anything but http(s), and Google Play's pages.
    private static let handsOver: @Sendable (String) -> Bool = { !$0.hasPrefix("http") || $0.hasPrefix("https://play.google.com/") }

    private func begin(_ monitor: NetworkMonitor, _ url: String = start, parentID: UUID? = nil, userConfirmed: Bool = false) -> NavigationFollow? {
        monitor.followNavigation(url: url, trigger: "VAST click", source: "bid 0.0", parentID: parentID, userAgent: deviceUA,
                                 note: "Opens in the in-app browser", userConfirmed: userConfirmed, handsOver: Self.handsOver)
    }

    /// Waits for `condition`; 60 s is a hang guard.
    private func reached(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        try #require(condition())
    }

    @Test func onlyRealModeOnlineGetsAPermit() {
        #expect(DispatchPolicy.permit(for: .navigation, isScript: false, mode: .real) != nil)
        #expect(DispatchPolicy.permit(for: .navigation, isScript: false, mode: .simulated) == nil)
        #expect(DispatchPolicy.permit(for: .navigation, isScript: false, mode: .real, offline: true) == nil)
        #expect(DispatchPolicy.permit(for: .navigation, isScript: false, mode: .simulated, offline: true) == nil)
        // `dispatch` never sends one, whatever the mode: only `followNavigation` does.
        for mode in [TrackingMode.simulated, .real] {
            #expect(DispatchPolicy.action(for: .navigation, isScript: false, mode: mode)
                == .record(.simulated, .simulated, note: DispatchPolicy.navigationNote))
        }
    }

    @Test func simulatedAndOfflineSendAndRecordNothing() async {
        let monitor = makeMonitor(transport: FailingTransport())
        #expect(begin(monitor) == nil)
        monitor.offline = true
        #expect(begin(monitor) == nil)
        await monitor.waitUntilIdle()
        #expect(monitor.liveEntries.isEmpty, "the caller records it")
    }

    /// The user's confirmation (Simulated mode) is for a navigation, and only online; it is no permit for anything else.
    @Test func aConfirmedNavigationGetsAPermitInSimulatedModeAndNothingElseDoes() {
        #expect(DispatchPolicy.permit(for: .navigation, isScript: false, mode: .simulated, userConfirmed: true) != nil)
        #expect(DispatchPolicy.permit(for: .navigation, isScript: false, mode: .simulated, offline: true, userConfirmed: true) == nil)
        for category in TrackerCategory.allCases where category.isTracker || category == .creative {
            #expect(DispatchPolicy.permit(for: category, isScript: false, mode: .simulated, userConfirmed: true) == nil, "\(category)")
        }
        #expect(DispatchPolicy.permit(for: .content, isScript: false, mode: .simulated, offline: true, userConfirmed: true) == nil)
    }

    @Test func aConfirmedChainIsFollowedInSimulatedModeHopByHop() async throws {
        let transport = FakeTransport()
        transport.redirect(Self.start, to: "https://mid.example/")
        transport.redirect("https://mid.example/", to: "market://details?id=com.a")
        let monitor = makeMonitor(transport: transport)
        let follow = try #require(begin(monitor, userConfirmed: true))
        #expect(await follow.outcome.value == NavigationOutcome(url: "market://details?id=com.a", redirects: 2, end: .handedOver))
        #expect(transport.requestedURLs == [Self.start, "https://mid.example/"])
        #expect(monitor.entry(id: follow.entryID)?.sessionMode == .simulated)
        monitor.dispatch(tracker(.click, "https://t.example/click"), userAgent: deviceUA)
        await monitor.waitUntilIdle()
        #expect(transport.requests.count == 2, "the confirmation sends no tracker")
    }

    @Test func goingOfflineStopsAConfirmedChain() async throws {
        let transport = FakeTransport()
        let monitor = makeMonitor(transport: transport)
        transport.respond(Self.start, status: 302, headers: ["Location": "https://next.example/"]) { monitor.offline = true }
        let follow = try #require(begin(monitor, userConfirmed: true))
        _ = await follow.outcome.value
        #expect(transport.requestedURLs == [Self.start])
    }

    @Test func aDispatchedNavigationIsNeverSent() async {
        let monitor = makeMonitor(transport: FailingTransport())
        monitor.mode = .real
        monitor.dispatch(tracker(.navigation, Self.start), userAgent: deviceUA)
        await monitor.waitUntilIdle()
    }

    @Test func redirectsAreFollowedToThePageThatAnswers() async throws {
        let transport = FakeTransport()
        transport.redirect(Self.start, to: "https://mid.example/r?id=7")
        transport.redirect("https://mid.example/r?id=7", to: "/landing", status: 307)
        transport.respond("https://mid.example/landing", headers: ["Content-Type": "text/html"], body: "<html>")
        let monitor = makeMonitor(transport: transport)
        monitor.mode = .real
        let parent = UUID()
        let follow = try #require(begin(monitor, parentID: parent))
        let root = try #require(monitor.entry(id: follow.entryID))
        #expect(root.state == .pending && root.delivery == .network && root.category == .navigation && root.parentID == parent)
        let outcome = await follow.outcome.value
        #expect(outcome == NavigationOutcome(url: "https://mid.example/landing", redirects: 2, end: .page(status: 200),
                                             document: NavigationDocument(url: "https://mid.example/landing", html: "<html>")))
        #expect(transport.requestedURLs == [Self.start, "https://mid.example/r?id=7", "https://mid.example/landing"])
        #expect(transport.requests.allSatisfy { $0.headers["User-Agent"] == deviceUA && $0.method == "GET" && $0.headers["Cookie"] == nil })
        #expect(transport.requests.allSatisfy { $0.maxBodyBytes == NetworkMonitor.maxNavigationBodyBytes })
        let hops = monitor.liveEntries.filter(\.isRedirectHop)
        #expect(hops.count == 2 && hops.allSatisfy { $0.parentID == follow.entryID && $0.category == .navigation })
    }

    @Test func whatTheDeviceOpensIsHandedOverUnrequested() async throws {
        for target in ["https://play.google.com/store/apps/details?id=com.a&referrer=x%3D1%26y%3D2", "market://details?id=com.a",
                       "intent://p/1#Intent;scheme=shop;package=com.shop;end", "lazada://product/1", "tel:+60123"] {
            let transport = FakeTransport()
            transport.redirect(Self.start, to: target)
            let monitor = makeMonitor(transport: transport)
            monitor.mode = .real
            let follow = try #require(begin(monitor))
            let outcome = await follow.outcome.value
            #expect(outcome == NavigationOutcome(url: target, redirects: 1, end: .handedOver), "\(target)")
            #expect(transport.requestedURLs == [Self.start], "\(target) must not be requested")
            let hop = try #require(monitor.liveEntries.last)
            #expect(hop.url == target && hop.state == .simulated && hop.delivery == .simulated && hop.requestHeaders.isEmpty, "\(hop)")
            #expect(hop.parentID == follow.entryID && hop.isRedirectHop)
            #expect(monitor.entry(id: follow.entryID)?.state == .completed(status: 302))
        }
    }

    /// The page itself comes back only when it is complete HTML: what may redirect itself.
    @Test func onlyACompleteHTMLPageIsADocument() async throws {
        func document(_ headers: [String: String], _ body: Data) async throws -> NavigationDocument? {
            let transport = FakeTransport()
            transport.respond(Self.start, headers: headers, data: body)
            let monitor = makeMonitor(transport: transport)
            monitor.mode = .real
            return await (try #require(begin(monitor))).outcome.value.document
        }
        let html = Data("<p>hé".utf8)
        #expect(try await document(["Content-Type": "text/html; charset=utf-8"], html)?.html == "<p>hé")
        #expect(try await document(["Content-Type": "application/xhtml+xml"], html) != nil)
        #expect(try await document(["Content-Type": "application/json"], html) == nil)
        #expect(try await document([:], html) == nil)
        #expect(try await document(["Content-Type": "text/html"], Data(count: NetworkMonitor.maxNavigationBodyBytes + 1)) == nil, "truncated")
        #expect(try await document(["Content-Type": "text/html", "Refresh": "0; url=/next"], html)?.refreshTarget == "https://jump.example/next")
    }

    @Test func refreshHeadersAreRead() {
        let base = URL(string: "https://a.example/p/1")
        func target(_ header: String?) -> String? { NavigationDocument.refreshTarget(header: header, base: base) }
        #expect(target("0;url=https://b.example/x") == "https://b.example/x")
        #expect(target("3; URL = '/next'") == "https://a.example/next")
        #expect(target("0, url=\"market://details?id=a\"") == "market://details?id=a")
        for none in [nil, "", "5", "0;", "0; url", "0; url=", "0; other=1", "0; url=''"] { #expect(target(none) == nil, "\(none ?? "nil")") }
    }

    @Test func anErrorPageIsAPage() async throws {
        let transport = FakeTransport()
        transport.respond(Self.start, status: 404, body: "gone")
        let monitor = makeMonitor(transport: transport)
        monitor.mode = .real
        let outcome = try #require(begin(monitor)).outcome
        #expect(await outcome.value == NavigationOutcome(url: Self.start, redirects: 0, end: .page(status: 404)))
    }

    @Test func loopsTooManyRedirectsAndFailuresStopWithAReason() async throws {
        let loop = FakeTransport()
        loop.redirect(Self.start, to: "https://b.example/2")
        loop.redirect("https://b.example/2", to: Self.start)
        let looping = makeMonitor(transport: loop)
        looping.mode = .real
        let looped = await (try #require(begin(looping))).outcome.value
        #expect(looped.redirects == 1 && looped.url == "https://b.example/2")
        if case let .stopped(reason) = looped.end { #expect(reason.lowercased().contains("loop")) } else { Issue.record("\(looped)") }

        let many = FakeTransport()
        many.redirect(Self.start, to: "https://r.example/0")
        for index in 0...12 { many.redirect("https://r.example/\(index)", to: "https://r.example/\(index + 1)") }
        let tooMany = makeMonitor(transport: many)
        tooMany.mode = .real
        let stopped = await (try #require(begin(tooMany))).outcome.value
        #expect(stopped.redirects == NetworkMonitor.maxRedirects && many.requests.count == NetworkMonitor.maxRedirects + 1)
        if case .stopped = stopped.end {} else { Issue.record("\(stopped)") }

        let dead = FakeTransport()
        dead.redirect(Self.start, to: "https://dead.example/")
        let failing = makeMonitor(transport: dead)
        failing.mode = .real
        let failed = await (try #require(begin(failing))).outcome.value
        #expect(failed.url == "https://dead.example/" && failed.redirects == 1)
        if case .stopped = failed.end {} else { Issue.record("\(failed)") }
    }

    @Test func onlyHTTPURLsWithAHostAreFollowed() {
        let monitor = makeMonitor(transport: FailingTransport())
        monitor.mode = .real
        for url in ["lazada://p", "about:blank", "", "https://", "data:text/html,x"] { #expect(begin(monitor, url) == nil, "\(url)") }
    }

    /// Leaving Real mode and Offline stop a chain at once: the answer in flight starts no further hop.
    @Test(arguments: [true, false])
    func leavingRealModeStopsTheChain(goingOffline: Bool) async throws {
        let transport = FakeTransport()
        let monitor = makeMonitor(transport: transport)
        transport.respond(Self.start, status: 302, headers: ["Location": "https://next.example/"]) {
            if goingOffline { monitor.offline = true } else { monitor.mode = .simulated }
        }
        transport.respond("https://next.example/", body: "never")
        monitor.mode = .real
        let follow = try #require(begin(monitor))
        let outcome = await follow.outcome.value
        #expect(transport.requestedURLs == [Self.start])
        if case .stopped = outcome.end {} else { Issue.record("\(outcome)") }
        #expect(monitor.liveEntries.count == 1)
    }

    /// Render, Reset and Lose cancel what obeys the mode: trackers and followed navigations.
    @Test func cancellingTrackersCancelsANavigationInFlight() async throws {
        let transport = FakeTransport()
        transport.respond(Self.start, status: 302, headers: ["Location": "https://next.example/"], delay: .seconds(60))
        let monitor = makeMonitor(transport: transport)
        monitor.mode = .real
        let follow = try #require(begin(monitor))
        try await reached { !transport.requests.isEmpty }
        monitor.cancelInFlightTrackers(reason: "a new render started")
        let outcome = await follow.outcome.value
        if case let .stopped(reason) = outcome.end { #expect(reason.contains("a new render started")) } else { Issue.record("\(outcome)") }
        #expect(transport.requestedURLs == [Self.start])
    }

    @Test func oneNavigationIsCancelledAloneTrackersGoOn() async throws {
        let transport = FakeTransport()
        transport.respond(Self.start, status: 302, headers: ["Location": "https://next.example/"], delay: .seconds(60))
        transport.respond("https://t.example/click", body: "ok", delay: .milliseconds(50))
        let monitor = makeMonitor(transport: transport)
        monitor.mode = .real
        let click = monitor.dispatch(tracker(.click, "https://t.example/click"), userAgent: deviceUA)
        let follow = try #require(begin(monitor))
        try await reached { transport.requests.count >= 2 }
        monitor.cancelNavigation(follow.entryID, reason: "closed")
        _ = await follow.outcome.value
        await monitor.waitUntilIdle()
        #expect(monitor.entry(id: follow.entryID)?.state == .failed("Cancelled: closed"))
        #expect(monitor.entry(id: click)?.state == .completed(status: 200), "the click tracker is not the navigation")
    }
}
