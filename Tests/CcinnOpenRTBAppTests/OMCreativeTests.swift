import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// An HTML creative's own verification script, end to end: the HTML renderer injects the OM service, the render's hub
/// sends the session's events into the creative's web view, and the built-in sample's script shows them on the ad and
/// beacons each one (blocked and recorded in Simulated mode).
@MainActor
@Suite("OM in an HTML creative (WebKit)", .serialized)
struct OMCreativeTests {
    @MainActor
    private final class Host: AdRenderingHost {
        let monitor = NetworkMonitor(transport: OfflineTransport(), publishInterval: .zero)
        var device = RendererFixtures.phone
        var hub: OpenMeasurementHub?
        private(set) var events: [AdLifecycleEvent] = []

        var openMeasurement: OpenMeasurementHub? { hub }
        func report(_ event: AdLifecycleEvent) { events.append(event) }
        func navigate(to url: String, trigger: String, source: String) {}
        func fetchContent(_ url: String, trigger: String, source: String) async throws -> Data { throw CancellationError() }
    }

    private static let full = OMGeometry(viewportWidth: 390, viewportHeight: 844, ad: OMRect(x: 45, y: 300, width: 300, height: 250),
                                         onScreen: OMRect(x: 45, y: 300, width: 300, height: 250), percentageInView: 100)
    private static let half = OMGeometry(viewportWidth: 390, viewportHeight: 844, ad: OMRect(x: 45, y: 300, width: 300, height: 250),
                                         onScreen: OMRect(x: 45, y: 300, width: 300, height: 125), percentageInView: 50, reasons: [.viewport])

    @Test func theSampleCreativesScriptSeesTheSessionAndBeacons() async throws {
        let sample = try #require(SampleLibrary.sample(id: "ortb26-html-omid"))
        let bid = try #require(InputParser.parse(sample.response, request: sample.request).candidates.first)
        guard case let .html(adm) = bid.markup else { Issue.record("html markup"); return }
        let host = Host()
        let omHost = FakeOMHost()
        let environment = OMEnvironment(partner: .simulator, appID: "com.example.ccinn.news", device: host.device, contentURL: nil)
        let hub = OpenMeasurementHub(host: omHost, sessions: OMRenderSessions(kind: .display(adSessionType: .html, creativeType: .htmlDisplay, video: nil),
                                                                              environment: environment, geometry: Self.full),
                                     resources: { _ in [] }, makeRunner: { FakeOMRunner() }, geometryInterval: .zero)
        host.hub = hub
        let model = HTMLAdModel(host: host)
        defer { model.teardown() }
        model.load(markup: adm, request: RendererFixtures.request(.html(adm), placement: .inFeed, visibleFraction: 1), blocksNetwork: true)
        #expect(await Wait.until(timeout: .seconds(60)) { host.events.contains(.rendered) })
        hub.handle(.rendered, playback: nil)

        func shown() async -> String {
            let script = "return ['service', 'session', 'impression', 'view'].map(function (id) { return document.getElementById(id).textContent; }).join('|')"
            return (try? await model.controller.webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)) as? String ?? ""
        }
        let started = await Wait.until(timeout: .seconds(60)) { await shown() == "found|started (html)|recorded|100%" }
        let afterStart = await shown()
        #expect(started, "\(afterStart)")
        hub.geometryChanged(Self.half)
        let moved = await Wait.until(timeout: .seconds(60)) { await shown().hasSuffix("|50% (viewport)") }
        let afterMove = await shown()
        #expect(moved, "\(afterMove)")
        #expect(omHost.messages.contains("A script in the creative registered a session observer (tracker.example-omid)"))
        let beacons = await Wait.until(timeout: .seconds(60)) {
            host.monitor.liveEntries.contains { $0.category == .creative && $0.url.hasPrefix("https://tracker.example/omid/demo?event=impression")
                && $0.state == .blocked }
        }
        #expect(beacons, "\(host.monitor.liveEntries.map(\.url))")
    }

    @Test func withoutAHubTheCreativeFindsNoService() async throws {
        let sample = try #require(SampleLibrary.sample(id: "ortb26-html-omid"))
        let bid = try #require(InputParser.parse(sample.response, request: sample.request).candidates.first)
        guard case let .html(adm) = bid.markup else { Issue.record("html markup"); return }
        let host = Host()
        let model = HTMLAdModel(host: host)
        defer { model.teardown() }
        model.load(markup: adm, request: RendererFixtures.request(.html(adm), placement: .inFeed, visibleFraction: 1), blocksNetwork: true)
        #expect(await Wait.until(timeout: .seconds(60)) { host.events.contains(.rendered) })
        let service = try await model.controller.webView.callAsyncJavaScript("return document.getElementById('service').textContent", arguments: [:],
                                                                             in: nil, contentWorld: .page)
        #expect(service as? String == "not found")
    }
}
