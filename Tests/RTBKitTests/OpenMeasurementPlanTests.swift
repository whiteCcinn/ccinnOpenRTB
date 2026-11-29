import Foundation
import Testing
@testable import RTBKit

/// The OM part of the tracking plan and the macro defaults: which verification resources run, when
/// `verificationNotExecuted` fires and with which `[REASON]`, `[OMIDPARTNER]` and `[APIFRAMEWORKS]`.
@Suite("Open Measurement plan")
struct OpenMeasurementPlanTests {
    private typealias F = VASTFixture
    private let phone = DeviceProfile(id: "p", name: "Phone", family: .iPhone, screenWidth: 393, screenHeight: 852, scale: 3, os: "iOS",
                                      osVersion: "18", make: "Apple", model: "iPhone", userAgent: "UA", openRTBDeviceType: 4)
    private let bid = AdCandidate(id: "0.0", bidID: "bid-1", impID: "imp-1", seat: "seat-1", price: 1.5, format: .video, markup: .none)

    private func plan(_ event: AdLifecycleEvent, _ vast: ResolvedVAST, runs: Bool) -> [TrackerRequest] {
        VASTTrackingPlan.requests(for: event, vast: vast, candidate: nil, context: MacroContext(cacheBuster: "1"), source: "bid 0.0",
                                  runsOMIDVerifications: runs)
    }

    /// A wrapper with an OMID verification over an inline ad with a Moat one and an OMID one.
    private func chain() async -> (vast: ResolvedVAST, root: UUID) {
        let inner = F.inline(version: "4.1", extraInline: """
        <AdVerifications>
          <Verification vendor="moat-vendor"><JavaScriptResource apiFramework="moat">https://moat.example/v.js</JavaScriptResource>
            <TrackingEvents><Tracking event="verificationNotExecuted">https://moat.example/vne?r=[REASON]</Tracking></TrackingEvents></Verification>
          <Verification vendor="inline-vendor"><JavaScriptResource apiFramework="omid">https://tracker.example/inline.js</JavaScriptResource>
            <VerificationParameters>inline=1</VerificationParameters>
            <TrackingEvents><Tracking event="verificationNotExecuted">https://tracker.example/inline/vne?r=[REASON]</Tracking></TrackingEvents></Verification>
        </AdVerifications>
        """)
        let outer = """
        <VAST version="4.1"><Ad><Wrapper><AdSystem>w</AdSystem><VASTAdTagURI>\(F.dataURL(inner))</VASTAdTagURI>
        <AdVerifications><Verification vendor="wrapper-vendor"><JavaScriptResource apiFramework="omid">https://tracker.example/w.js</JavaScriptResource>
        <TrackingEvents><Tracking event="verificationNotExecuted">https://tracker.example/w/vne?r=[REASON]</Tracking></TrackingEvents></Verification></AdVerifications>
        </Wrapper></Ad></VAST>
        """
        let root = UUID()
        return (await resolved(outer, parentRequestID: root), root)
    }

    // MARK: verificationNotExecuted

    @Test func withoutOpenMeasurementEveryVerificationReportsNotSupported() async {
        let (vast, _) = await chain()
        let requests = plan(.video(.creativeView, adIndex: 0), vast, runs: false).filter { $0.category == .verification }
        #expect(requests.map(\.url) == ["https://tracker.example/w/vne?r=2", "https://moat.example/vne?r=2", "https://tracker.example/inline/vne?r=2"])
    }

    @Test func withOpenMeasurementOnlyTheScriptsItCannotRunReportAtTheFirstFrame() async {
        let (vast, _) = await chain()
        let requests = plan(.video(.creativeView, adIndex: 0), vast, runs: true).filter { $0.category == .verification }
        #expect(requests.map(\.url) == ["https://moat.example/vne?r=2"])
        #expect(requests.first?.source == "bid 0.0 › VAST hop 1 › InLine Ad[1] 'inline' › AdVerifications/Verification 'moat-vendor'/verificationNotExecuted")
    }

    @Test func aScriptThatFailedToLoadReportsItsOwnTrackersWithReason3() async {
        let (vast, root) = await chain()
        let wrapper = plan(.verificationNotExecuted(adIndex: 0, verificationIndex: 0, reason: .loadFailed), vast, runs: true)
        #expect(wrapper.map(\.url) == ["https://tracker.example/w/vne?r=3"])
        #expect(wrapper.map(\.category) == [.verification])
        #expect(wrapper.map(\.trigger) == ["VAST verificationNotExecuted"])
        #expect(wrapper.map(\.parentID) == [root])
        #expect(wrapper.first?.source == "bid 0.0 › VAST › Wrapper Ad[1] › AdVerifications/Verification 'wrapper-vendor'/verificationNotExecuted")
        let inline = plan(.verificationNotExecuted(adIndex: 0, verificationIndex: 2, reason: .loadFailed), vast, runs: true)
        #expect(inline.map(\.url) == ["https://tracker.example/inline/vne?r=3"])
        #expect(inline.map(\.parentID) == [vast.chain[1].requestID])
        let rejected = plan(.verificationNotExecuted(adIndex: 0, verificationIndex: 1, reason: .rejected), vast, runs: true)
        #expect(rejected.map(\.url) == ["https://moat.example/vne?r=1"])
    }

    @Test func untrustedIndicesPlanNothing() async {
        let (vast, _) = await chain()
        for (ad, verification) in [(0, 3), (0, -1), (1, 0), (-1, 0), (0, Int.max), (Int.max, 0)] {
            #expect(plan(.verificationNotExecuted(adIndex: ad, verificationIndex: verification, reason: .loadFailed), vast, runs: true).isEmpty)
        }
    }

    @Test func theTrackingPlanPassesTheOptionOn() async {
        let (vast, _) = await chain()
        let options = TrackingPlan.Options(runsOMIDVerifications: true)
        let requests = TrackingPlan.requests(for: .video(.creativeView, adIndex: 0), candidate: bid, native: nil, vast: vast,
                                             context: MacroContext(cacheBuster: "1"), options: options)
        #expect(requests.filter { $0.category == .verification }.map(\.url) == ["https://moat.example/vne?r=2"])
        #expect(TrackingPlan.Options().runsOMIDVerifications == false)
    }

    // MARK: Resources

    @Test func vastResourcesAreTheOMIDScriptsOfTheChainWithTheirPlanIndex() async {
        let (vast, root) = await chain()
        let resources = TrackingPlan.vastVerificationResources(adIndex: 0, candidate: bid, native: nil, vast: vast)
        #expect(resources.map(\.scriptURL) == ["https://tracker.example/w.js", "https://tracker.example/inline.js"])
        #expect(resources.map(\.origin) == [.vast(adIndex: 0, verificationIndex: 0), .vast(adIndex: 0, verificationIndex: 2)])
        #expect(resources.map(\.vendorKey) == ["wrapper-vendor", "inline-vendor"])
        #expect(resources.map(\.parameters) == [nil, "inline=1"])
        #expect(resources.map(\.parentID) == [root, vast.chain[1].requestID])
        #expect(resources.map(\.source) == [
            "bid 0.0 › VAST › Wrapper Ad[1] › AdVerifications/Verification 'wrapper-vendor'/JavaScriptResource",
            "bid 0.0 › VAST hop 1 › InLine Ad[1] 'inline' › AdVerifications/Verification 'inline-vendor'/JavaScriptResource",
        ])
        #expect(TrackingPlan.vastVerificationResources(adIndex: 1, candidate: bid, native: nil, vast: vast).isEmpty)
        #expect(TrackingPlan.vastVerificationResources(adIndex: -1, candidate: bid, native: nil, vast: vast).isEmpty)
    }

    @Test func nativeResourcesAreTheEvent555Trackers() {
        let native = NativeAd(eventTrackers: [
            NativeEventTracker(event: 1, method: 1, url: "https://t.example/imp"),
            NativeEventTracker(event: 555, method: 2, url: " https://v.example/omid.js ", vendorKey: "v.example-omid", verificationParameters: "k=v"),
            NativeEventTracker(event: 555, method: 1, url: "https://v.example/pixel"),
        ])
        let markup = UUID()
        var candidate = bid
        candidate.format = .native
        let resources = TrackingPlan.nativeVerificationResources(candidate: candidate, native: native,
                                                                 options: TrackingPlan.Options(markupRequestID: markup))
        #expect(resources.map(\.scriptURL) == ["https://v.example/omid.js"])
        #expect(resources.map(\.origin) == [.native(trackerIndex: 1)])
        #expect(resources.map(\.vendorKey) == ["v.example-omid"])
        #expect(resources.map(\.parameters) == ["k=v"])
        #expect(resources.map(\.parentID) == [markup])
        #expect(resources.map(\.source) == ["bid 0.0 › native › eventtrackers[1]"])
    }

    // MARK: Macros

    @Test func openMeasurementOnUsesTheSimulatorsIntegration() {
        let context = MacroContext.simulatorDefaults(candidate: bid, request: nil, device: phone, openMeasurement: true)
        #expect(MacroExpander.expand("p=[OMIDPARTNER]&a=[APIFRAMEWORKS]", context: context).url == "p=CcinnOpenRTB%2F1.0&a=7")
    }

    @Test func theRequestsPartnerWinsInEitherState() {
        var request = BidRequestSummary(id: "r", impressions: [])
        request.omidPartner = OMPartner(name: "Acme", version: "7.1")
        for on in [true, false] {
            let context = MacroContext.simulatorDefaults(candidate: bid, request: request, device: phone, openMeasurement: on)
            #expect(MacroExpander.expand("p=[OMIDPARTNER]", context: context).url == "p=Acme%2F7.1")
        }
    }

    @Test func openMeasurementOffDeclaresNoFrameworkAndNoPartner() {
        let context = MacroContext.simulatorDefaults(candidate: bid, request: nil, device: phone, openMeasurement: false)
        #expect(MacroExpander.expand("p=[OMIDPARTNER]&a=[APIFRAMEWORKS]", context: context).url == "p=-1&a=")
    }

    @Test func anUnsaidStateLeavesBothUnknown() {
        let context = MacroContext.simulatorDefaults(candidate: bid, request: nil, device: phone)
        #expect(MacroExpander.expand("p=[OMIDPARTNER]&a=[APIFRAMEWORKS]", context: context).url == "p=-1&a=-1")
    }
}
