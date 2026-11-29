import Testing
@testable import RTBKit

/// What the parsers keep for Open Measurement: the verification resource's API framework, the Native OMID tracker's
/// extensions (IAB "OpenRTB Advisory for Open Measurement SDK") and the request's integration partner.
@Suite("Open Measurement parsing")
struct OpenMeasurementParsingTests {
    // MARK: VAST

    @Test func theChosenResourceKeepsItsAPIFramework() throws {
        let (document, _) = try parsedDocument(VASTSamples.inline42Verification)
        guard case let .inline(inline) = document.ads.first?.body else { Issue.record("expected an inline ad"); return }
        #expect(inline.verifications.first?.apiFramework == "omid")
    }

    @Test func anOMIDResourceIsPreferredOverAnEarlierOne() throws {
        let verification = """
        <AdVerifications><Verification vendor="v.example-omid">
          <JavaScriptResource apiFramework="moat"><![CDATA[https://moat.example/v.js]]></JavaScriptResource>
          <JavaScriptResource apiFramework="OMID" browserOptional="true"><![CDATA[https://v.example/omid.js]]></JavaScriptResource>
        </Verification></AdVerifications>
        """
        let (document, issues) = try parsedDocument(VASTFixture.inline(version: "4.1", extraInline: verification))
        guard case let .inline(inline) = document.ads.first?.body else { Issue.record("expected an inline ad"); return }
        let parsed = try #require(inline.verifications.first)
        #expect(parsed.javaScriptResource == "https://v.example/omid.js")
        #expect(parsed.apiFramework == "OMID")
        #expect(parsed.runsWithOpenMeasurement)
        #expect(!issues.codes().contains("vast.verification.apiFramework.notOMID"))
    }

    @Test func aResourceWithoutTheOMIDFrameworkIsKeptAndExplained() throws {
        let verification = """
        <AdVerifications>
          <Verification vendor="a.example"><JavaScriptResource apiFramework="moat"><![CDATA[https://a.example/v.js]]></JavaScriptResource></Verification>
          <Verification vendor="b.example"><JavaScriptResource><![CDATA[https://b.example/v.js]]></JavaScriptResource></Verification>
        </AdVerifications>
        """
        let (document, issues) = try parsedDocument(VASTFixture.inline(version: "4.1", extraInline: verification))
        guard case let .inline(inline) = document.ads.first?.body else { Issue.record("expected an inline ad"); return }
        #expect(inline.verifications.map(\.apiFramework) == ["moat", nil])
        #expect(inline.verifications.map(\.javaScriptResource) == ["https://a.example/v.js", "https://b.example/v.js"])
        #expect(inline.verifications.allSatisfy { !$0.runsWithOpenMeasurement })
        #expect(issues.codes(.info).filter { $0 == "vast.verification.apiFramework.notOMID" }.count == 2)
    }

    @Test func onlyAnOMIDJavaScriptResourceRuns() {
        #expect(VASTVerification(javaScriptResource: "https://v.example/omid.js", apiFramework: "omid").runsWithOpenMeasurement)
        #expect(VASTVerification(javaScriptResource: "https://v.example/omid.js", apiFramework: " Omid ").runsWithOpenMeasurement)
        #expect(!VASTVerification(javaScriptResource: nil, apiFramework: "omid").runsWithOpenMeasurement)
        #expect(!VASTVerification(javaScriptResource: "  ", apiFramework: "omid").runsWithOpenMeasurement)
        #expect(!VASTVerification(javaScriptResource: "https://v.example/v.js", apiFramework: nil).runsWithOpenMeasurement)
    }

    // MARK: Native

    @Test func theOMIDTrackerKeepsItsVendorKeyAndParameters() {
        let json = #"""
        {"ver":"1.2","assets":[{"id":1,"title":{"text":"T"}}],"link":{"url":"https://a.example"},"eventtrackers":[
          {"event":555,"method":2,"url":"https://v.example/omid.js","ext":{"vendorKey":"v.example-omid","verification_parameters":"k=v"}},
          {"event":555,"method":2,"url":"https://w.example/omid.js","ext":{"vendor_key":"w.example-omid","verificationParameters":"{\"a\":1}"}},
          {"event":555,"method":2,"url":"https://x.example/omid.js","ext":{"vendorKey":7,"verification_parameters":{"nested":true}}},
          {"event":1,"method":1,"url":"https://t.example/imp"}]}
        """#
        let ad = NativeParser.parse(json).ad
        let trackers = ad?.eventTrackers ?? []
        #expect(trackers.map(\.vendorKey) == ["v.example-omid", "w.example-omid", nil, nil])
        #expect(trackers.map(\.verificationParameters) == ["k=v", #"{"a":1}"#, nil, nil])
    }

    @Test func onlyAJavaScriptEvent555TrackerIsAnOMIDResource() {
        #expect(NativeEventTracker(event: 555, method: 2, url: "https://v.example/omid.js").isOMIDVerification)
        // The advisory's earlier guidance used method 555 for the script.
        #expect(NativeEventTracker(event: 555, method: 555, url: "https://v.example/omid.js").isOMIDVerification)
        #expect(!NativeEventTracker(event: 555, method: 1, url: "https://v.example/pixel").isOMIDVerification)
        #expect(!NativeEventTracker(event: 1, method: 2, url: "https://v.example/imp.js").isOMIDVerification)
        #expect(!NativeEventTracker(event: 555, method: 2, url: " ").isOMIDVerification)
    }

    // MARK: Request

    @Test func thePartnerComesFromSourceExt() {
        let request = #"{"id":"r","imp":[{"id":"1","banner":{"w":320,"h":50,"api":[7]}}],"source":{"tid":"t","ext":{"omidpn":"Acme","omidpv":"7.1"}}}"#
        let summary = BidRequestReader.read(request).summary
        #expect(summary?.omidPartner == OMPartner(name: "Acme", version: "7.1"))
    }

    @Test func aTopLevelSourceFieldAndOpenRTB3AreReadToo() {
        let flat = #"{"id":"r","imp":[{"id":"1","banner":{"w":320,"h":50}}],"source":{"omidpn":"Flat","omidpv":"2"}}"#
        #expect(BidRequestReader.read(flat).summary?.omidPartner == OMPartner(name: "Flat", version: "2"))
        let v3 = #"{"openrtb":{"ver":"3.0","request":{"id":"r","source":{"ext":{"omidpn":"Three"}},"item":[{"id":"1","spec":{"placement":{"display":{"w":320,"h":50}}}}]}}}"#
        #expect(BidRequestReader.read(v3).summary?.omidPartner == OMPartner(name: "Three", version: ""))
    }

    @Test func noNameMeansNoPartner() {
        let request = #"{"id":"r","imp":[{"id":"1","banner":{"w":320,"h":50}}],"source":{"ext":{"omidpn":" ","omidpv":"1"}}}"#
        #expect(BidRequestReader.read(request).summary?.omidPartner == nil)
    }

    @Test func thePartnerMacroValueIsNameSlashVersion() {
        #expect(OMPartner(name: "Acme", version: "7.1").macroValue == "Acme/7.1")
        #expect(OMPartner(name: "Acme", version: "").macroValue == "Acme")
        #expect(OMPartner.simulator.macroValue == "CcinnOpenRTB/1.0")
    }
}
