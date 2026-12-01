import Foundation
import Testing
@testable import RTBKit

private func jsonString(_ text: String) -> String { JSONValue.string(text).serialized() }

@Suite("Issues – where they are and whose")
struct IssueLocatorTests {
    private static let vast = """
    <?xml version="1.0"?><!-- <VAST> --><VAST version="3.0">
      <Ad id="1"><InLine><AdSystem>A</AdSystem><Impression><![CDATA[https://t.example/?a=<Ad>]]></Impression><Creatives>
        <Creative><CompanionAds/></Creative>
        <Creative><Linear skipoffset='00:00:05'><MediaFiles><MediaFile type="a>b"/><MediaFile type="video/mp4" width="x"/></MediaFiles></Linear></Creative>
      </Creatives></InLine></Ad>
      <Ad id="2"/>
    </VAST>
    """

    private func shown(_ path: String, in text: String, request: String = "", rendered: AdCandidate? = nil) -> (text: String, isExact: Bool, side: IssueTarget.Side)? {
        let parsed = InputParser.parse(text, request: request.isEmpty ? nil : request)
        let issue = ValidationIssue(.warning, code: "test", message: "", path: path)
        guard let target = IssueLocator.target(of: issue, in: parsed, response: text, request: request, rendered: rendered ?? parsed.candidates.first)
        else { return nil }
        let bytes = Array((target.side == .request ? request : text).utf8)
        guard target.range.upperBound <= bytes.count else { return nil }
        return (String(decoding: bytes[target.range], as: UTF8.self), target.isExact, target.side)
    }

    // MARK: JSON

    @Test func membersElementsAndWhatIsMissing() throws {
        let text = "\n" + #"{"id":"r", "a/b~c":[1,{"é":true}], "seatbid":[{"bid":[{"id":"b","impid":"1","price" : 1,"adm":"<p>"# + String(repeating: "x", count: 200) + #"</p>"}]}]}"#
        #expect(try #require(shown("/seatbid/0/bid/0/price", in: text)).text == #""price" : 1"#)
        #expect(try #require(shown("/a~1b~0c/1/é", in: text)).text == #""é":true"#)
        #expect(try #require(shown("/a~1b~0c/0", in: text)).text == "1")
        // A long value: its name only.
        #expect(try #require(shown("/seatbid/0/bid/0/adm", in: text)).text == #""adm""#)
        // A missing member: where it belongs.
        let missing = try #require(shown("/seatbid/0/bid/0/crid", in: text))
        #expect(missing.text == "{" && !missing.isExact)
        #expect(try #require(shown("/seatbid/7/bid", in: text)).text.hasPrefix("\"seatbid\""))
        #expect(shown("/a~1b~0c/x", in: text)?.isExact == false)
        #expect(shown("", in: text)?.text == "{")
        #expect(shown("not a pointer", in: text) == nil || shown("not a pointer", in: text)?.isExact == false)
    }

    /// Foundation keeps the first of two members with the same name; so does the locator. An escaped name is the name.
    @Test func duplicateAndEscapedNames() throws {
        let text = #"{"id":"r","nbr":2,"cur":"US","x":{"a":1,"a":2}}"#
        #expect(try JSONValue.parse(text)["x"]?["a"] == 1)
        #expect(try #require(shown("/x/a", in: text)).text == #""a":1"#)
        #expect(try #require(shown("/cur", in: text)).text == #""cur":"US""#)
    }

    @Test func insideJSONHeldInAString() throws {
        let native = #"{"native":{"ver":"1.2","assets":[{"id":1,"title":{"text":"é \"quoted\""}},{"id":2,"img":{}}],"link":{"url":"https://x.example"}}}"#
        let text = #"{"id":"r","seatbid":[{"bid":[{"id":"b","impid":"1","price":1,"mtype":4,"adm":"# + jsonString(native) + "}]}]}"
        let title = try #require(shown("/seatbid/0/bid/0/adm/native/assets/0/title", in: text))
        #expect(title.isExact && JSONEscapedText.decodedBody(Array(title.text.utf8)[...]).map { String(decoding: $0, as: UTF8.self) } == #""title":{"text":"é \"quoted\""}"#)
        #expect(try #require(shown("/seatbid/0/bid/0/adm/native/assets/1/img", in: text)).text == #"\"img\":{}"#)
        // Every issue the parser reports for it is found.
        for issue in InputParser.parse(text).issues { #expect(shown(issue.path, in: text) != nil, "\(issue.path)") }
        // The whole response escaped as in a log.
        let escaped = String(jsonString(text).dropFirst().dropLast())
        #expect(try #require(shown("/seatbid/0/bid/0/price", in: escaped)).text == #"\"price\":1"#)
    }

    @Test func theRequestsIssuesAreInTheRequest() throws {
        let request = "  " + #"{"id":"r","imp":[{"id":"1","banner":{"w":"320"}}]}"#
        let found = try #require(shown("request:/imp/0/banner/w", in: OpenRTBFixtures.spec25WinNotice, request: request))
        #expect(found.text == #""w":"320""# && found.side == .request)
        let escaped = String(jsonString(request.trimmingCharacters(in: .whitespaces)).dropFirst().dropLast())
        #expect(try #require(shown("request:/imp/0/id", in: "", request: escaped)).text == #"\"id\":\"1\""#)
    }

    // MARK: VAST

    @Test func elementsAndAttributesOfAPastedDocument() throws {
        #expect(try #require(shown("VAST@version", in: Self.vast)).text == #"version="3.0""#)
        #expect(try #require(shown("VAST/Ad[1]/InLine/Impression", in: Self.vast)).text == "<Impression>")
        #expect(try #require(shown("VAST/Ad[1]/InLine/Creatives/Creative[2]/Linear@skipoffset", in: Self.vast)).text == "skipoffset='00:00:05'")
        let media = try #require(shown("VAST/Ad[1]/InLine/Creatives/Creative[2]/Linear/MediaFiles/MediaFile[2]", in: Self.vast))
        #expect(media.text == #"<MediaFile type="video/mp4" width="x"/>"# && media.isExact)
        #expect(try #require(shown("VAST/Ad[2]", in: Self.vast)).text == #"<Ad id="2"/>"#)
        // Missing elements: where they belong.
        let missing = try #require(shown("VAST/Ad[1]/InLine/AdTitle", in: Self.vast))
        #expect(missing.text == "<InLine>" && !missing.isExact)
        #expect(try #require(shown("VAST/Ad[2]/InLine", in: Self.vast)).text == #"<Ad id="2"/>"#)
        #expect(try #require(shown("VAST/Ad[1]@sequence", in: Self.vast)).text == #"<Ad id="1">"#)
        #expect(shown("VMAP/x", in: Self.vast) == nil)
    }

    @Test func insideTheRenderedBidsMarkup() throws {
        let text = #"{"id":"r","seatbid":[{"bid":[{"id":"a","impid":"1","price":1,"adm":"<p>"},{"id":"b","impid":"1","price":1,"mtype":2,"adm":"# + jsonString(Self.vast) + "}]}]}"
        let bid = try #require(InputParser.parse(text).candidates.last)
        #expect(try #require(shown("VAST/Ad[1]/InLine/Impression", in: text, rendered: bid)).text == "<Impression>")
        #expect(try #require(shown("VAST@version", in: text, rendered: bid)).text == #"version=\"3.0\""#)
        // A document fetched for it is not in the editor: the bid's markup is.
        let hop = try #require(shown("hop 2 › VAST/Ad[1]", in: text, rendered: bid))
        #expect(hop.text == #""adm""# && !hop.isExact)
        #expect(try #require(shown("nurl", in: OpenRTBFixtures.spec25WinNotice)).text.hasPrefix(#""nurl""#))
        // OpenRTB 3.0: in the AdCOM media.
        let version3 = OpenRTBFixtures.spec30(video: #"{"adm":"# + jsonString(Self.vast) + "}")
        #expect(try #require(shown("VAST/Ad[2]", in: version3)).text == #"<Ad id=\"2\"/>"#)
    }

    // MARK: Whose

    @Test func anIssueBelongsToTheBidItsPathNames() {
        func owner(_ path: String, rendered: AdCandidate? = nil) -> String? {
            IssueScope.candidateID(of: ValidationIssue(.error, code: "c", message: "", path: path), rendered: rendered)
        }
        let rendered = AdCandidate(id: "1.2", bidID: "b", price: 1, format: .video, markup: .none)
        #expect(owner("/seatbid/0/bid/3/adm/native/assets/0") == "0.3")
        #expect(owner("/openrtb/response/seatbid/1/bid/0/media") == "1.0")
        #expect(owner("/seatbid/0/bid") == nil && owner("/cur") == nil && owner("") == nil && owner("request:/imp/0") == nil)
        #expect(owner("/seatbid/x/bid/0") == nil)
        #expect(owner("VAST/Ad[1]", rendered: rendered) == "1.2" && owner("hop 1 › VAST", rendered: rendered) == "1.2" && owner("VAST/Ad[1]") == nil)
    }

    /// "This bid" hides another bid's issues only: never one that may concern this bid.
    @Test func thisBidKeepsItsOwnAndTheWholeInputs() {
        let paths = ["/seatbid/0/bid/0/price", "/seatbid/0/bid/1/price", "/cur", "request:/imp/0", "VAST/Ad[1]", ""]
        let issues = paths.map { ValidationIssue(.warning, code: "c", message: "", path: $0) }
        let rendered = AdCandidate(id: "0.1", bidID: "b", price: 1, format: .video, markup: .none)
        #expect(IssueScope.issues(issues, about: "0.0", rendered: rendered).map(\.path) == ["/seatbid/0/bid/0/price", "/cur", "request:/imp/0", ""])
        #expect(IssueScope.issues(issues, about: "0.1", rendered: rendered).map(\.path) == ["/seatbid/0/bid/1/price", "/cur", "request:/imp/0", "VAST/Ad[1]", ""])
        #expect(IssueScope.issues(issues, about: nil, rendered: nil) == issues)
        let severe = [ValidationIssue(.info, code: "a", message: "", path: "/seatbid/0/bid/0/x"), ValidationIssue(.error, code: "b", message: "", path: "/seatbid/0/bid/0/y"),
                      ValidationIssue(.error, code: "c", message: "", path: "/cur")]
        #expect(IssueScope.worstSeverities(severe, rendered: nil) == ["0.0": .error])
    }

    // MARK: Robustness

    /// Every issue of every sample, and of mutated samples, leads somewhere inside the text.
    @Test func everyIssueOfMutatedSamplesStaysInTheText() {
        var generator = SeededGenerator(seed: 7)
        for sample in SampleLibrary.all {
            for round in 0..<12 {
                var bytes = Array(sample.response.utf8)
                for _ in 0..<(round == 0 ? 0 : 3) {
                    let index = Int.random(in: 0..<bytes.count, using: &generator)
                    if Bool.random(using: &generator) { bytes.remove(at: index) } else { bytes[index] = UInt8.random(in: 32...126, using: &generator) }
                }
                let text = String(decoding: bytes, as: UTF8.self)
                let parsed = InputParser.parse(text, request: sample.request)
                var issues = parsed.issues
                if case let .vast(.xml(xml))? = parsed.candidates.first?.markup { issues += VASTParser.parse(xml).issues }
                for issue in issues.prefix(40) {
                    guard let target = IssueLocator.target(of: issue, in: parsed, response: text, request: sample.request ?? "", rendered: parsed.candidates.first)
                    else { continue }
                    let count = (target.side == .request ? sample.request ?? "" : text).utf8.count
                    #expect(target.range.lowerBound >= 0 && target.range.upperBound <= count, "\(issue.path)")
                }
            }
        }
    }

    /// What is repeated after what, and how often: an argument is printed in the test's log.
    @Test(arguments: [("", "{\"a\":", 2_000_000), ("<VAST>", "<a>", 3_000_000), ("<VAST ", "a=\"", 3_000_000), ("[", "\"x\",", 2_500_000)])
    func tenMegabytesStayLinear(start opening: String, part: String, count: Int) {
        let text = opening + String(repeating: part, count: count)
        let start = ContinuousClock.now
        let bytes = Array(text.utf8)
        _ = bytes.withUnsafeBytes { JSONLocator.locate(["a", "a", "a"] + Array(repeating: "a", count: 500), in: $0) }
        _ = bytes.withUnsafeBytes { JSONLocator.locate(["2499999", "0"], in: $0) }
        if let path = VASTPathLocator.Path("VAST/Ad[3]/InLine@x") { _ = bytes.withUnsafeBytes { VASTPathLocator.locate(path, in: $0) } }
        #expect(ContinuousClock.now - start < .seconds(60))
    }
}

@Suite("Markup that is plainly something else")
struct ApparentMarkupTests {
    private static let vast = #"<VAST version="3.0"><Ad id="1"><InLine/></Ad></VAST>"#
    private static let native = #"{"native":{"assets":[],"link":{"url":"https://x.example"}}}"#

    private func bid(mtype: Int?, adm: String, request: String? = nil) throws -> AdCandidate {
        let type = mtype.map { #""mtype":\#($0),"# } ?? ""
        let text = #"{"id":"req-1","seatbid":[{"bid":[{"id":"b","impid":"1","price":1,"# + type + #""adm":"# + jsonString(adm) + "}]}]}"
        return try #require(InputParser.parse(text, request: request).candidates.first)
    }

    /// Today's reading stays (the bid is rendered as it says); what the markup is, is only noted.
    @Test func theBidIsStillReadAsItSays() throws {
        let banner = try bid(mtype: 1, adm: Self.vast)
        #expect(banner.format == .banner && banner.markup == .html(Self.vast) && banner.apparentMarkup == .vast)
        #expect(try bid(mtype: 1, adm: Self.native).apparentMarkup == .native)
        #expect(try bid(mtype: 2, adm: "<div>x</div>").apparentMarkup == .html)
        #expect(try bid(mtype: 2, adm: Self.native).apparentMarkup == .native)
        #expect(try bid(mtype: 4, adm: Self.vast).apparentMarkup == .vast)
        #expect(try bid(mtype: 4, adm: " <!DOCTYPE html><p>x</p>").apparentMarkup == .html)
        // The impression says otherwise.
        let request = #"{"id":"req-1","imp":[{"id":"1","banner":{"w":300,"h":250}}]}"#
        let offered = try bid(mtype: nil, adm: Self.vast, request: request)
        #expect(offered.format == .banner && offered.apparentMarkup == .vast)
        // OpenRTB 3.0: the AdCOM media says otherwise.
        let display = try #require(InputParser.parse(OpenRTBFixtures.spec30(display: #"{"adm":"# + jsonString(Self.vast) + "}")).candidates.first)
        #expect(display.markup == .html(Self.vast) && display.apparentMarkup == .vast)
        let video = InputParser.parse(OpenRTBFixtures.spec30(video: #"{"adm":"<div>x</div>"}"#))
        #expect(video.candidates.first?.apparentMarkup == .html && video.issues.contains { $0.code == "openrtb.bid.markup.mismatch" })
    }

    @Test func agreementAndDoubtSayNothing() throws {
        #expect(try bid(mtype: 1, adm: "<div>x</div>").apparentMarkup == nil)
        #expect(try bid(mtype: 2, adm: Self.vast).apparentMarkup == nil)
        #expect(try bid(mtype: 3, adm: Self.vast).apparentMarkup == nil)
        #expect(try bid(mtype: 4, adm: Self.native).apparentMarkup == nil)
        #expect(try bid(mtype: nil, adm: Self.vast).apparentMarkup == nil)
        // Not plainly anything: text, a broken VAST root, another XML format, a URL, broken JSON.
        for adm in ["hello", "<vast><Ad/></vast>", "<?xml version=\"1.0\"?><x/>", "<VMAP/>", "https://a.example/x", #"{"native":"#, "< div>"] {
            #expect(try bid(mtype: 2, adm: adm).apparentMarkup == nil, "\(adm)")
        }
        for adm in ["hello", #"{"a":1}"#, "https://a.example/x"] { #expect(try bid(mtype: 1, adm: adm).apparentMarkup == nil, "\(adm)") }
    }

    @Test func readingABidAsWhatItIs() throws {
        let banner = try bid(mtype: 1, adm: Self.vast)
        let video = banner.read(as: .vast)
        #expect(video.format == .video && video.markup == .vast(.xml(Self.vast)))
        #expect(video.id == banner.id && video.price == banner.price && video.winURL == banner.winURL && video.markupType == 1)
        let audio = #"<VAST version="4.0"><Ad><InLine><MediaFile type="audio/mpeg">x</MediaFile></InLine></Ad></VAST>"#
        #expect(try bid(mtype: 1, adm: audio).read(as: .vast).format == .audio)
        #expect(try bid(mtype: 3, adm: Self.vast).read(as: .vast).format == .audio)
        let html = try bid(mtype: 2, adm: "<div>x</div>").read(as: .html)
        #expect(html.format == .banner && html.markup == .html("<div>x</div>"))
        let native = try bid(mtype: 1, adm: Self.native).read(as: .native)
        #expect(native.format == .native && native.markup == .native(Self.native))
        // Nothing inline: nothing to read otherwise.
        let reference = AdCandidate(id: "0.0", bidID: "b", price: 1, format: .video, markup: .vast(.url("https://a.example/x")))
        #expect(ApparentMarkup.allCases.allSatisfy { reference.read(as: $0) == reference })
    }
}
