import Foundation
import Testing
@testable import RTBKit

/// What a request says about its video: where it plays and whether the player lets it be skipped.
@Suite("Video in the bid request")
struct VideoRequestTests {
    private func impression(_ json: String) throws -> BidRequestSummary.Impression {
        try #require(BidRequestReader.read(#"{"id":"r","imp":[{"id":"1","video":"# + json + "}]}").summary?.impressions.first)
    }

    @Test(arguments: [(#"{"plcmt":1}"#, "instream"), (#"{"plcmt":2}"#, "inPage"), (#"{"plcmt":3}"#, "interstitial"), (#"{"plcmt":4}"#, "inPage"),
                      (#"{"placement":1}"#, "instream"), (#"{"placement":2}"#, "inPage"), (#"{"placement":3}"#, "inPage"),
                      (#"{"placement":4}"#, "inPage"), (#"{"placement":5}"#, "interstitial"), (#"{"placement":5,"plcmt":2}"#, "inPage"),
                      (#"{"plcmt":9,"placement":4}"#, "inPage"), (#"{"placement":0}"#, "nil"), ("{}", "nil")])
    func placement(json: String, expected: String) throws {
        let read = try impression(json)
        #expect(read.videoPlacement.map { "\($0)" } ?? "nil" == expected)
        #expect(read.isInterstitial == (expected == "interstitial"))
    }

    @Test func skip() throws {
        #expect(try impression("{}").videoSkip == nil)
        #expect(try impression(#"{"skip":0,"skipafter":5}"#).videoSkip == nil)
        #expect(try impression(#"{"skip":1}"#).videoSkip == .init(minimumDuration: 0, after: 0))
        #expect(try impression(#"{"skip":1,"skipmin":15,"skipafter":5}"#).videoSkip == .init(minimumDuration: 15, after: 5))
        #expect(try impression(#"{"skip":1,"skipmin":-3,"skipafter":"x"}"#).videoSkip == .init(minimumDuration: 0, after: 0))
    }

    @Test func adCOMVideo() throws {
        let json = #"{"openrtb":{"request":{"id":"r","item":[{"id":"1","spec":{"placement":{"video":{"ptype":4,"skip":1,"skipafter":7}}}}]}}}"#
        let read = try #require(BidRequestReader.read(json).summary?.impressions.first)
        #expect(read.videoPlacement == .inPage)
        #expect(read.videoSkip == .init(minimumDuration: 0, after: 7))
        #expect(!read.isInterstitial)
    }
}

@Suite("VAST Companion@renderingMode")
struct VASTCompanionRenderingModeTests {
    private func document(_ attribute: String, version: String = "4.2") -> String {
        VASTCompanionRequirementTests.document(version: version, required: nil)
            .replacingOccurrences(of: #"<Companion id="big""#, with: #"<Companion id="big" "# + attribute)
    }

    @Test(arguments: [("", VASTCompanion.RenderingMode.default), (#"renderingMode="default""#, .default), (#"renderingMode="end-card""#, .endCard),
                      (#"renderingMode=" Concurrent ""#, .concurrent), (#"renderingMode="popup""#, .default)])
    func parsed(attribute: String, expected: VASTCompanion.RenderingMode) throws {
        let inline = try VASTCompanionRequirementTests.inline(document(attribute))
        #expect(inline.creatives.flatMap(\.companions).map(\.renderingMode) == [expected, .default])
    }

    @Test func invalidAndTooNewAreReported() {
        let invalid = VASTParser.parse(document(#"renderingMode="popup""#)).issues
        #expect(invalid.contains { $0.code == "vast.companion.renderingMode.invalid" && $0.severity == .warning })
        let old = VASTParser.parse(document(#"renderingMode="end-card""#, version: "3.0")).issues
        #expect(old.contains { $0.code == "vast.element.newerVersion" && $0.path.hasSuffix("@renderingMode") })
    }
}
