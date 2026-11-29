import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// What the shell shows about Open Measurement: the Real-mode host list, the inspector's verification rows, and the
/// confirmation re-prompting when the setting changes.
@MainActor
@Suite("Open Measurement (shell)")
struct OpenMeasurementShellTests {
    private static let omid = VASTVerification(vendor: "v.example-omid", javaScriptResource: "https://scripts.v.example/omid.js", parameters: nil,
                                               trackingEvents: [VASTTracking(event: .other("verificationNotExecuted"), url: "https://vne.v.example/n")],
                                               apiFramework: "omid")
    private static let moat = VASTVerification(vendor: "m.example", javaScriptResource: "https://scripts.m.example/m.js", apiFramework: "moat")

    private static var resolved: ResolvedVAST {
        ResolvedVAST(ads: [ResolvedVASTAd(inline: VASTInline(adSystem: "Acme"), verifications: [omid, moat])])
    }

    @Test func theRealModeListHasTheVerificationScriptsOnlyWhileOMRuns() {
        let candidate = Fixtures.candidate(.vast(.xml("<VAST/>")), format: .video)
        let on = TrackerHosts.summary(candidate: candidate, native: nil, vastDocuments: [], resolved: Self.resolved, openMeasurement: true)
        #expect(on.hosts.first { $0.name == "scripts.v.example" }?.kinds == [TrackerHosts.verificationScriptKind])
        #expect(!on.hosts.contains { $0.name == "scripts.m.example" }, "a script the OM player does not run is never loaded")
        #expect(on.notes.contains(TrackerHosts.scriptsNote))
        let off = TrackerHosts.summary(candidate: candidate, native: nil, vastDocuments: [], resolved: Self.resolved, openMeasurement: false)
        #expect(!off.hosts.contains { $0.name == "scripts.v.example" })
        #expect(off.hosts.contains { $0.name == "vne.v.example" })
        // Before resolution, the documents' scripts.
        let document = VASTDocument(ads: [VASTAd(body: .inline(VASTInline(verifications: [Self.omid])))])
        let unresolved = TrackerHosts.summary(candidate: candidate, native: nil, vastDocuments: [document], resolved: nil, openMeasurement: true)
        #expect(unresolved.hosts.contains { $0.name == "scripts.v.example" })
    }

    @Test func theInspectorSaysWhatAnOMPlayerDoesWithEachVerification() {
        #expect(InspectorTree.verificationDetail(Self.omid) == "omid · runs with Open Measurement · https://scripts.v.example/omid.js")
        #expect(InspectorTree.verificationDetail(Self.moat) == "apiFramework moat · not OMID: verificationNotExecuted (reason 2) · https://scripts.m.example/m.js")
        #expect(InspectorTree.verificationDetail(VASTVerification(vendor: "x")) == "no JavaScriptResource: verificationNotExecuted (reason 2)")
        #expect(InspectorTree.nativeEventName(555) == "OMID verification script")
        #expect(InspectorTree.nativeEventName(556) == "exchange-specific")
    }

    @Test func changingTheSettingRepromptsAShownConfirmation() async throws {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.vast(.xml("<VAST/>")), format: .video)]), resolved: Self.resolved)
        await harness.paste()
        await harness.renderAndWait()
        harness.session.requestRealMode()
        let shown = try #require(harness.session.realModeConfirmation)
        #expect(shown.summary.hosts.contains { $0.name == "scripts.v.example" })
        harness.session.openMeasurement = false
        await harness.waitUntilSettled()
        let now = try #require(harness.session.realModeConfirmation)
        #expect(now.id != shown.id)
        #expect(!now.summary.hosts.contains { $0.name == "scripts.v.example" })
    }
}
