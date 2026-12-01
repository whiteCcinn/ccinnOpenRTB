import AppKit
import CcinnOpenRTBKit
@testable import CcinnOpenRTB
import Foundation
import RTBKit
import SwiftUI
import Testing

/// With `CCINN_POLISH_SNAPSHOTS=<dir>`: the panels and the device's own messages as PNGs, light and dark, narrow and wide.
@MainActor
@Suite("Polish snapshots", .serialized, .enabled(if: ViewPicture.directory != nil))
struct PolishSnapshotTests {
    private func everySize(_ name: String, height: CGFloat = 760, _ view: () -> some View) async throws {
        for (suffix, width) in [("narrow", 420.0), ("wide", 720.0)] {
            for dark in [false, true] {
                try await ViewPicture.write(view(), size: CGSize(width: width, height: height), dark: dark, name: "\(name)-\(suffix)")
            }
        }
    }

    private func session(_ sampleID: String? = nil, render: Bool = false) async throws -> AcceptanceSession {
        let harness = AcceptanceSession(transport: CountingTransport())
        if let sampleID {
            let sample = try #require(SampleLibrary.sample(id: sampleID))
            if render {
                try await harness.render(sample)
            } else {
                await harness.session.load(sample, render: false)
            }
        }
        return harness
    }

    @Test func messages() async throws {
        for dark in [false, true] {
            for (name, size, ground) in [("banner", CGSize(width: 320, height: 50), Color.white), ("phone", CGSize(width: 402, height: 700), .black),
                                         ("feed", CGSize(width: 300, height: 250), .white)] {
                let view = RendererMessageView(symbol: "exclamationmark.triangle", title: "The creative did not load",
                                               detail: "The web view reported: a server with the specified hostname could not be found.")
                    .background(ground)
                try await ViewPicture.write(view, size: size, dark: dark, name: "message-\(name)")
            }
        }
    }

    private static let phases: [(String, AdSlotMessage.Context)] = [
        ("empty", .init()), ("idle", .init(format: .video, input: .bidResponse(.v2("2.6")), hasBid: true)),
        ("preparing", .init(phase: .preparing("Resolving VAST…"), hasBid: true)), ("nobid", .init(phase: .noBid(reason: 2))),
        ("lost", .init(phase: .lost(.lostToHigherBid), hasBid: true)),
        ("failed", .init(phase: .failed("The markup could not be fetched from display.curl: the request timed out."), hasBid: true)),
        ("needsreal", .init(phase: .needsRealMode("The markup is delivered by the win notice — switch to Real to fetch it."), hasBid: true)),
        ("real", .init(format: .banner, hasBid: true, mode: .real)),
    ]

    @Test func slots() async throws {
        let article = LinearGradient(colors: [.white, .blue, .orange], startPoint: .topLeading, endPoint: .bottomTrailing)
        for (kind, size) in [("banner", CGSize(width: 320, height: 50)), ("feed", CGSize(width: 300, height: 250)), ("phone", CGSize(width: 402, height: 600)),
                             ("tv", CGSize(width: 1920, height: 1080))] {
            for dark in [false, true] {
                let grid = HStack(spacing: 10) {
                    ForEach(0..<2, id: \.self) { column in
                        VStack(spacing: 10) {
                            ForEach(0..<4, id: \.self) { row in
                                let context = Self.phases[column * 4 + row].1
                                AdSlotPlaceholder(slot: AdSlotMessage(context, size: size), mode: context.mode, size: size, perform: { _ in })
                                    .frame(width: size.width, height: size.height)
                                    .background(article)
                            }
                        }
                    }
                }
                let scale = kind == "tv" ? 0.3 : 1
                let all = CGSize(width: size.width * 2 + 10, height: size.height * 4 + 30)
                let view = grid.scaleEffect(scale, anchor: .topLeading).frame(width: all.width * scale, height: all.height * scale, alignment: .topLeading)
                try await ViewPicture.write(view, size: CGSize(width: all.width * scale, height: all.height * scale), dark: dark, name: "slots-\(kind)")
            }
        }
    }

    @Test func devices() async throws {
        let harness = try await session("ortb25-banner-html")
        for (name, device, placement) in [("phone-banner", "iphone-18-pro", Placement.inlineBanner), ("phone-full", "iphone-18-pro", .interstitial),
                                          ("android-feed", "pixel-8", .inFeed), ("tv", "apple-tv-4k", .ctvInstream)] {
            harness.session.device = try #require(DeviceCatalog.device(id: device))
            harness.session.placement = placement
            let size = DeviceFrameStyle(layout: harness.session.layout).outerSize
            for (phase, act) in [("idle", { harness.session.reset() }), ("lost", { harness.session.lose(.lostToHigherBid) })] {
                act()
                for dark in [false, true] {
                    try await ViewPicture.write(DeviceView(session: harness.session), size: size, dark: dark, name: "device-\(name)-\(phase)")
                }
            }
        }
    }

    @Test func panels() async throws {
        let harness = try await session("ortb26-vast30-skippable", render: true)
        let sync = SyncModel(target: harness.session)
        try await everySize("sync") { SyncPane(sync: sync) }
        let cache = TemporaryDirectory()
        defer { cache.cleanUp() }
        let monitor = harness.session.monitor
        let prebid = PrebidModel(target: harness.session, library: PrebidLibrary(cacheDirectory: cache.url, monitor: { monitor }, userAgent: { "UA" }))
        prebid.setup.version = "11.51.0"
        try await everySize("prebid") { PrebidPane(prebid: prebid, openSyncTab: {}) }
        prebid.insertExample()
        try await everySize("prebid-example") { PrebidPane(prebid: prebid, openSyncTab: {}) }
        let directory = TemporaryDirectory()
        defer { directory.cleanUp() }
        let client = ClientModel(target: harness.session, library: SavedRequestLibrary(store: SavedRequestStore(directory: directory.url)))
        client.request.url = "https://bid.ssp.example/openrtb2/auction"
        sync.startURL = "https://ssp.example/usersync?gdpr=${GDPR}&gdpr_consent=${GDPR_CONSENT_755}"
        try await everySize("client") { ClientPane(client: client, session: harness.session) }
        harness.session.useOfflineMode()
        try await everySize("client-offline") { ClientPane(client: client, session: harness.session) }
        try await everySize("sync-offline") { SyncPane(sync: sync) }
        harness.session.useSimulatedMode()
        for width in [300.0, 420, 560] {
            for dark in [false, true] {
                let panel = InputPanel(session: harness.session, client: client, sync: sync, prebid: prebid)
                try await ViewPicture.write(panel, size: CGSize(width: width, height: 420), dark: dark, name: "tabs-\(Int(width))")
            }
        }
    }

    @Test func inspector() async throws {
        let waiting = try await session("ortb26-vast30-skippable")
        _ = await Wait.until(timeout: .seconds(60)) { waiting.session.inspectedVAST != nil }
        try await everySize("inspector-waiting") { InspectorPane(session: waiting.session, workspace: InputWorkspace()) }
        for (name, sample) in [("video", "ortb26-vast30-skippable"), ("native", "ortb26-native12-eventtrackers")] {
            let harness = try await session(sample, render: true)
            harness.session.fireManually(.rendered)
            harness.session.fireManually(.viewable(.mrc50))
            if harness.session.isVAST {
                harness.session.fireManually(.video(.start, adIndex: 0))
                harness.session.fireManually(.video(.firstQuartile, adIndex: 0))
            }
            await harness.waitUntilSettled()
            try await everySize("inspector-\(name)", height: 900) { InspectorPane(session: harness.session, workspace: InputWorkspace()) }
        }
    }

    @Test func macros() async throws {
        let harness = try await session("ortb26-vast30-skippable", render: true)
        try await everySize("macros") { MacrosPane(session: harness.session) }
        harness.session.macros.clearingPrice = "7.10"
        harness.session.macros.seatID = "another-seat"
        harness.session.macros.minimumToWin = "abc"
        harness.session.macros.customMacros = [MacroEntry(key: "CAMPAIGN", value: "summer")]
        harness.session.macros.requestValues[1].value = "other.example.com"
        harness.session.macros.requestValues[2].value = "https://other.example.com/a-long-page-address/that-does-not-fit"
        harness.session.macros.requestValues.remove(at: 4)
        harness.session.macros.deterministic = true
        try await everySize("macros-changed", height: 1500) { MacrosPane(session: harness.session) }
    }

    @Test func settings() async throws {
        for dark in [false, true] {
            try await ViewPicture.write(NetworkSettingsView(), size: CGSize(width: 560, height: 520), dark: dark, name: "settings-network")
            try await ViewPicture.write(ModeSettingsView(), size: CGSize(width: 560, height: 720), dark: dark, name: "settings-modes")
        }
    }
}
