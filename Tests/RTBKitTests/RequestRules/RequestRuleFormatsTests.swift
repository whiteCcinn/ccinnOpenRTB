import Foundation
import Testing
@testable import RTBKit

@Suite("Request rules – native")
struct RequestRuleNativeTests {
    private static func bid(_ native: String, more: String = "") -> String {
        let adm = JSONValue.string(#"{"link":{"url":"https://a.example"},\#(native)}"#).serialized()
        return "\"mtype\":4,\"adm\":\(adm)" + (more.isEmpty ? "" : "," + more)
    }

    private static func imp(_ request: String, native: String = "") -> String {
        "\"native\":{\(native)\"request\":\(JSONValue.string("{\"ver\":\"1.2\",\(request)}").serialized())}"
    }

    private static func title(_ more: String = "") -> String { join(#""assets":[{"id":1,"title":{"text":"T"}}]"#, more) }
    private static func titleRequest(_ more: String = "") -> String { join(#""assets":[{"id":1,"title":{"len":9}}]"#, more) }
    private static func join(_ first: String, _ second: String) -> String { second.isEmpty ? first : first + "," + second }
    private static func image(_ members: String) -> String { #""assets":[{"id":2,"img":{"url":"https://a.example/a.png"\#(members)}}]"# }
    private static func imageRequest(_ members: String) -> String { #""assets":[{"id":2,"img":{"type":3\#(members)}}]"# }
    private static func tracker(_ event: Int, _ method: Int) -> String {
        title(#""eventtrackers":[{"event":\#(event),"method":\#(method),"url":"https://t.example/"},{"event":\#(event),"method":\#(method),"url":"https://t.example/2"}]"#)
    }

    private static func adm(_ inner: String) -> String { "/seatbid/0/bid/0/adm" + inner }
    private static func native(_ inner: String) -> String { "/imp/0/native/request" + inner }

    static let cases: [RequestRuleCase] = [
        .drops(.nativeImageSize, "smaller than wmin", bid: bid(image(#","w":500,"h":400"#)), imp: imp(imageRequest(#","wmin":600,"hmin":314"#)),
               at: adm("/assets/0/img"), source: native("/assets/0/img")),
        .drops(.nativeImageSize, "not the exact w", bid: bid(image(#","w":1201,"h":627"#)), imp: imp(imageRequest(#","w":1200,"h":627"#)),
               at: adm("/assets/0/img"), source: native("/assets/0/img")),
        .keeps(.nativeImageSize, "larger than wmin", bid: bid(image(#","w":1200,"h":627"#)), imp: imp(imageRequest(#","w":1000,"wmin":600,"hmin":314"#))),
        .keeps(.nativeImageSize, "the exact size", bid: bid(image(#","w":1200,"h":627"#)), imp: imp(imageRequest(#","w":1200,"h":627"#))),
        .keeps(.nativeImageSize, "the image does not say", bid: bid(image("")), imp: imp(imageRequest(#","w":1200,"h":627"#))),
        .keeps(.nativeImageSize, "the request does not say", bid: bid(image(#","w":1,"h":1"#)), imp: imp(imageRequest(""))),
        .notes(.nativeEventTracker, "an event, once", bid: bid(tracker(2, 1)), imp: imp(titleRequest(#""eventtrackers":[{"event":1,"methods":[1]}]"#)),
               at: adm("/eventtrackers/0"), source: native("/eventtrackers")),
        .notes(.nativeEventTracker, "a method", bid: bid(tracker(1, 2)), imp: imp(titleRequest(#""eventtrackers":[{"event":1,"methods":[1]}]"#)),
               at: adm("/eventtrackers/0"), source: native("/eventtrackers")),
        .keeps(.nativeEventTracker, "supported", bid: bid(tracker(1, 1)), imp: imp(titleRequest(#""eventtrackers":[{"event":1,"methods":[1,2]}]"#))),
        .keeps(.nativeEventTracker, "the request does not say", bid: bid(tracker(1, 2)), imp: imp(titleRequest())),
        .notes(.nativePrivacy, "not supported", bid: bid(title(#""privacy":"https://p.example""#)), imp: imp(titleRequest(#""privacy":0"#)),
               at: adm("/privacy"), source: native("/privacy")),
        .keeps(.nativePrivacy, "supported", bid: bid(title(#""privacy":"https://p.example""#)), imp: imp(titleRequest(#""privacy":1"#))),
        .keeps(.nativePrivacy, "the request does not say", bid: bid(title(#""privacy":"https://p.example""#)), imp: imp(titleRequest())),
        .drops(.nativeAssetsURL, "not supported", bid: bid(#""assetsurl":"https://a.example/assets""#), imp: imp(#""assets":[],"aurlsupport":0"#),
               at: adm("/assetsurl"), source: native("/aurlsupport")),
        .keeps(.nativeAssetsURL, "supported", bid: bid(#""assetsurl":"https://a.example/assets""#), imp: imp(#""assets":[],"aurlsupport":1"#)),
        .keeps(.nativeAssetsURL, "the request does not say", bid: bid(#""assetsurl":"https://a.example/assets""#), imp: imp(#""assets":[]"#)),
        .drops(.nativeDCOURL, "not supported", bid: bid(#""dcourl":"https://a.example/dco""#), imp: imp(#""assets":[],"durlsupport":0"#),
               at: adm("/dcourl"), source: native("/durlsupport")),
        .keeps(.nativeDCOURL, "supported", bid: bid(#""dcourl":"https://a.example/dco""#), imp: imp(#""assets":[],"durlsupport":1"#)),
        // What `NativeValidator` says is an exchange's reason too.
        RequestRuleCase(name: "a required asset", rule: .nativeAssetMissing, response: RequestRuleCase.response(bid(title())),
                        request: RequestRuleCase.request(imp(#""assets":[{"id":1,"title":{"len":9}},{"id":2,"required":1,"data":{"type":1}}]"#)),
                        severity: .error, path: adm("/assets")),
        .drops(.attributeBlocked, "native.battr", bid: bid(title(), more: #""attr":[9]"#),
               imp: imp(titleRequest(), native: #""battr":[9],"#),
               at: "/seatbid/0/bid/0/attr", source: "/imp/0/native/battr"),
        .drops(.apiUnrequested, "native.api", bid: bid(title(), more: #""api":5"#),
               imp: imp(titleRequest(), native: #""api":[7],"#),
               at: "/seatbid/0/bid/0/api", source: "/imp/0/native/api"),
    ]

    @Test(arguments: cases)
    func rule(_ test: RequestRuleCase) {
        expect(test)
    }
}

@Suite("Request rules – OpenRTB 3.0 and AdCOM")
struct RequestRuleAdCOMTests {
    private static func bid(_ inner: String) -> String { "/openrtb/response/seatbid/0/bid/0" + inner }
    private static func ad(_ inner: String) -> String { "/openrtb/response/seatbid/0/bid/0/media/ad" + inner }
    private static func labelled(_ members: String) -> String { members + "," + display }
    private static let display = #""display":{"w":320,"h":50,"mime":"image/png","banner":{"img":"https://a.example/a.png"}}"#
    private static let video = #""video":{"adm":"<VAST version=\"4.0\"></VAST>"}"#
    private static let placement = #""display":{"w":320,"h":50}"#

    private static func test(_ rule: RequestRule, _ name: String, ad: String = display, bid: String = "", request: String,
                             _ severity: ValidationIssue.Severity? = nil, at path: String? = nil, source: String? = nil) -> RequestRuleCase {
        RequestRuleCase(name: name, rule: rule, response: RequestRuleCase.response3(ad, bid: bid), request: request, severity: severity, path: path, source: source)
    }

    private static func request(_ placement: String = placement, item: String = "", members: String = "", restrictions: String = "{}", regs: String = "{}") -> String {
        RequestRuleCase.request3(placement: placement, item: item, request: members, restrictions: restrictions, regs: regs)
    }

    static let cases: [RequestRuleCase] = [
        test(.seatNotAllowed, "seat is an allow list", request: request(members: #""seat":["x"]"#), .warning,
             at: "/openrtb/response/seatbid/0/seat", source: "/openrtb/request/seat"),
        test(.seatBlocked, "seat with wseat 0 is a block list", request: request(members: #""seat":["s1"],"wseat":0"#), .warning,
             at: "/openrtb/response/seatbid/0/seat", source: "/openrtb/request/seat"),
        test(.seatNotAllowed, "in the list", request: request(members: #""seat":["s1"],"wseat":1"#)),
        test(.belowFloor, "flr", request: request(item: #""flr":2"#), .warning, at: bid("/price"), source: "/openrtb/request/item/0/flr"),
        test(.floorCurrency, "flrcur", request: request(item: #""flr":2,"flrcur":"EUR""#), .info, at: bid("/price"), source: "/openrtb/request/item/0/flr"),
        test(.belowFloor, "above flr", request: request(item: #""flr":1"#)),
        test(.dealUnknown, "deal", bid: #""deal":"d9""#, request: request(item: #""deal":[{"id":"d1"}]"#), .warning, at: bid("/deal"),
             source: "/openrtb/request/item/0/deal"),
        test(.belowDealFloor, "the deal's flr", bid: #""deal":"d1""#, request: request(item: #""flr":9,"deal":[{"id":"d1","flr":2}]"#), .warning,
             at: bid("/price"), source: "/openrtb/request/item/0/deal/0/flr"),
        test(.dealMissing, "private", request: request(item: #""private":1,"deal":[{"id":"d1"}]"#), .warning, at: bid("/deal"),
             source: "/openrtb/request/item/0/private"),
        test(.categoryBlocked, "restrictions.bcat", ad: labelled(#""cat":["IAB25-1"]"#), request: request(restrictions: #"{"bcat":["IAB25"]}"#), .warning,
             at: ad("/cat"), source: "/openrtb/request/context/restrictions/bcat"),
        test(.categoryTaxonomy, "cattax", ad: labelled(#""cat":["IAB25-1"],"cattax":1"#), request: request(restrictions: #"{"bcat":["2"],"cattax":2}"#), .info,
             at: ad("/cattax"), source: "/openrtb/request/context/restrictions/bcat"),
        test(.advertiserBlocked, "restrictions.badv", ad: labelled(#""adomain":["www.brand.example"]"#), request: request(restrictions: #"{"badv":["brand.example"]}"#),
             .warning, at: ad("/adomain"), source: "/openrtb/request/context/restrictions/badv"),
        test(.appBlocked, "restrictions.bapp", ad: labelled(#""bundle":["com.brand.app"]"#), request: request(restrictions: #"{"bapp":["com.brand.app"]}"#), .warning,
             at: ad("/bundle"), source: "/openrtb/request/context/restrictions/bapp"),
        test(.attributeBlocked, "restrictions.battr", ad: labelled(#""attr":[8]"#), request: request(restrictions: #"{"battr":[8]}"#), .warning, at: ad("/attr"),
             source: "/openrtb/request/context/restrictions/battr"),
        test(.sizeUnrequested, "displayfmt", request: request(#""display":{"displayfmt":[{"w":300,"h":250}]}"#), .warning, at: ad("/display/w"),
             source: "/openrtb/request/item/0/spec/placement/display/displayfmt"),
        test(.sizeUnrequested, "inches are not compared", request: request(#""display":{"w":3,"h":2,"unit":2}"#)),
        test(.mimeUnrequested, "mime", request: request(#""display":{"w":320,"h":50,"mime":["text/html"]}"#), .warning, at: ad("/display/mime"),
             source: "/openrtb/request/item/0/spec/placement/display/mime"),
        test(.mimeUnrequested, "mime accepted", request: request(#""display":{"w":320,"h":50,"mime":["IMAGE/PNG"]}"#)),
        test(.subtypeUnrequested, "a structured image where HTML is accepted", request: request(#""display":{"w":320,"h":50,"ctype":[1]}"#), .warning,
             at: ad("/display/ctype"), source: "/openrtb/request/item/0/spec/placement/display/ctype"),
        test(.subtypeUnrequested, "accepted", request: request(#""display":{"w":320,"h":50,"ctype":[3]}"#)),
        test(.apiUnrequested, "api", ad: #""display":{"w":320,"h":50,"api":[5],"adm":"<p></p>"}"#, request: request(#""display":{"w":320,"h":50,"api":[6]}"#), .warning,
             at: ad("/display/api"), source: "/openrtb/request/item/0/spec/placement/display/api"),
        test(.mraidUnrequested, "mraid.js", ad: #""display":{"w":320,"h":50,"adm":"<script src='mraid.js'></script>"}"#,
             request: request(#""display":{"w":320,"h":50,"api":[7]}"#), .warning, at: ad("/display/adm"),
             source: "/openrtb/request/item/0/spec/placement/display/api"),
        test(.protocolUnrequested, "ctype", ad: #""video":{"ctype":3,"adm":"<VAST version=\"4.0\"></VAST>"}"#, request: request(#""video":{"ctype":[2]}"#), .warning,
             at: ad("/video/ctype"), source: "/openrtb/request/item/0/spec/placement/video/ctype"),
        test(.durationUnrequested, "dur", ad: #""video":{"dur":31,"adm":"<VAST version=\"4.0\"></VAST>"}"#, request: request(#""video":{"maxdur":30}"#), .warning,
             at: ad("/video/dur"), source: "/openrtb/request/item/0/spec/placement/video/maxdur"),
        test(.mimeUnrequested, "the video's mime", ad: #""video":{"mime":["video/webm"],"adm":"<VAST version=\"4.0\"></VAST>"}"#,
             request: request(#""video":{"mime":["video/mp4"]}"#), .warning, at: ad("/video/mime"),
             source: "/openrtb/request/item/0/spec/placement/video/mime"),
        test(.durationUnrequested, "audio", ad: #""audio":{"dur":3,"adm":"<VAST version=\"4.0\"></VAST>"}"#, request: request(#""audio":{"mindur":5}"#), .warning,
             at: ad("/audio/dur"), source: "/openrtb/request/item/0/spec/placement/audio/mindur"),
        test(.languageNotAllowed, "AdCOM's lang is not compared with nothing", ad: labelled(#""lang":"fr""#), request: request()),
        test(.dsaMissing, "context.regs.ext.dsa", request: request(regs: #"{"ext":{"dsa":{"dsarequired":2}}}"#), .warning, at: bid("/ext/dsa"),
             source: "/openrtb/request/context/regs/ext/dsa"),
    ]

    @Test(arguments: cases)
    func rule(_ test: RequestRuleCase) {
        expect(test)
    }
}

@Suite("Request rules – every input")
struct RequestRuleRobustnessTests {
    /// Every list the rules read, in one pair, so a mutation meets each of them.
    private static let response = #"""
    {"id":"r","cur":"USD","seatbid":[{"seat":"s1","ext":{"a":1},"bid":[
      {"id":"b1","impid":"1","price":1.5,"dealid":"d1","cat":["IAB25-3"],"cattax":1,"attr":[1,16],"adomain":["www.brand.co.uk"],"bundle":"id123","language":"en",
       "langb":"en-GB","apis":[5],"api":3,"w":320,"h":50,"wratio":16,"hratio":9,"adm":"<script src='mraid.js'></script><img src=http://a.example>","ext":{"dsa":{"behalf":"B","adrender":1,"transparency":[{"domain":"a","dsaparams":[1]}]}}},
      {"id":"b2","impid":"2","price":2,"mtype":2,"protocol":3,"dur":15,"slotinpod":1,"adm":"<VAST version=\"3.0\"><Ad><InLine><Creatives><Creative><Linear skipoffset=\"00:00:05\"><Duration>00:00:15</Duration><MediaFiles><MediaFile delivery=\"progressive\" type=\"video/mp4\" width=\"640\" height=\"360\" bitrate=\"9\">http://a.example/a.mp4</MediaFile></MediaFiles></Linear></Creative></Creatives></InLine></Ad></VAST>"},
      {"id":"b3","impid":"3","price":2,"mtype":4,"adm":"{\"link\":{\"url\":\"https://a.example\"},\"assets\":[{\"id\":2,\"img\":{\"url\":\"https://a.example/a.png\",\"w\":1,\"h\":1}}],\"eventtrackers\":[{\"event\":1,\"method\":1,\"url\":\"https://t.example\"}],\"privacy\":\"https://p.example\"}"}]}]}
    """#

    private static let request = #"""
    {"id":"r","cur":["USD"],"bcat":["IAB25"],"acat":["IAB1"],"cattax":1,"badv":["brand.co.uk"],"bapp":["123"],"wseat":["s2"],"bseat":["s1"],"wlang":["fr"],"wlangb":["fr"],
     "regs":{"ext":{"dsa":{"dsarequired":3,"pubrender":2,"datatopub":0}}},
     "imp":[{"id":"1","secure":1,"bidfloor":2,"bidfloorcur":"USD","ext":{"x":[1]},"pmp":{"private_auction":1,"deals":[{"id":"d1","bidfloor":3,"wseat":["x"],"wadomain":["y.example"]}]},
       "banner":{"w":300,"h":250,"format":[{"w":1,"h":1},{"wratio":4,"hratio":3,"wmin":9}],"battr":[1],"mimes":["image/png"],"api":[7],"expdir":[1],"wmin":1,"wmax":2}},
      {"id":"2","secure":1,"video":{"mimes":["video/webm"],"protocols":[2],"minduration":20,"maxduration":10,"maxextended":5,"rqddurs":[30],"w":9,"h":16,"linearity":2,"skip":0,"battr":[16],
       "api":[1],"minbitrate":100,"maxbitrate":200,"delivery":[1],"companiontype":[1],"boxingallowed":0,"maxseq":1,"poddur":5,"slotinpod":0,"mincpmpersec":9}},
      {"id":"3","native":{"request":"{\"assets\":[{\"id\":2,\"img\":{\"w\":2,\"h\":2}},{\"id\":3,\"required\":1,\"video\":{\"mimes\":[\"video/mp4\"]}}],\"eventtrackers\":[{\"event\":2,\"methods\":[2]}],\"privacy\":0,\"aurlsupport\":0}"}}]}
    """#

    private static func exercise(_ response: String, _ request: String) async {
        let parsed = InputParser.parse(response, request: request)
        let findings = parsed.issues.filter { RequestRule(issue: $0) != nil }
        #expect(Set(findings.map(\.id)).count == findings.count, "one issue per rule and place: \(findings)")
        for candidate in parsed.candidates {
            guard case let .vast(source) = candidate.markup else { continue }
            let vast = await VASTResolver(fetcher: FakeVASTFetcher()).resolve(source)
            let issues = RequestRules.vastIssues(vast, candidate: candidate, request: parsed.request)
            #expect(Set(issues.map(\.id)).count == issues.count)
        }
        for candidate in parsed.candidates {
            _ = BidVerdict(candidate: candidate, issues: parsed.issues, parsed: parsed, isVASTChecked: false)?.text
        }
    }

    @Test func thePairBreaksManyRules() async {
        let parsed = InputParser.parse(Self.response, request: Self.request)
        let broken = Set(parsed.issues.compactMap(RequestRule.init(issue:)))
        #expect(broken.count > 20, "\(broken)")
        await Self.exercise(Self.response, Self.request)
    }

    /// A click on a finding shows its place, or the closest one on the way (a member the bid lacks).
    @Test func everyFindingIsFoundInTheText() async throws {
        let parsed = InputParser.parse(Self.response, request: Self.request)
        let video = try #require(parsed.candidates.first { $0.format == .video })
        guard case let .vast(source) = video.markup else { Issue.record("VAST"); return }
        let vast = await VASTResolver(fetcher: FakeVASTFetcher()).resolve(source)
        let findings = parsed.issues + RequestRules.vastIssues(vast, candidate: video, request: parsed.request)
        #expect(findings.contains { $0.path.hasPrefix("VAST") })
        for issue in findings where RequestRule(issue: issue) != nil {
            let target = IssueLocator.target(of: issue, in: parsed, response: Self.response, request: Self.request, rendered: video)
            #expect(target?.side == .response, "\(issue)")
            #expect(target?.range.isEmpty == false, "\(issue)")
        }
    }

    @Test(arguments: 0..<40)
    func mutationsNeverTrapAndNeverRepeatAFinding(seed: Int) async throws {
        var generator = SeededGenerator(seed: UInt64(seed))
        func mutated(_ text: String) throws -> String {
            var value = try JSONValue.parse(text)
            var paths: [[RobustnessTests.PathStep]] = []
            RobustnessTests.paths(in: value, into: &paths)
            for _ in 0..<Int.random(in: 1...6, using: &generator) {
                guard let path = paths.randomElement(using: &generator), !path.isEmpty else { continue }
                value = RobustnessTests.replacing(value, at: path[...], with: RobustnessTests.hostileValues.randomElement(using: &generator) ?? .null)
            }
            return value.serialized()
        }
        for _ in 0..<25 {
            await Self.exercise(try mutated(Self.response), try mutated(Self.request))
        }
    }

    /// No false alarm: the built-in samples keep every rule, resolved or not.
    @Test(arguments: SampleLibrary.all.map(\.id))
    func theSamplesKeepEveryRule(id: String) async throws {
        let sample = try #require(SampleLibrary.sample(id: id))
        let parsed = InputParser.parse(sample.response, request: sample.request)
        #expect(parsed.issues.filter { RequestRule(issue: $0) != nil }.isEmpty)
        for candidate in parsed.candidates {
            guard case let .vast(source) = candidate.markup else { continue }
            let vast = await VASTResolver(fetcher: FakeVASTFetcher()).resolve(source)
            #expect(!vast.ads.isEmpty)
            #expect(RequestRules.vastIssues(vast, candidate: candidate, request: parsed.request).isEmpty)
        }
    }

    /// Thousands of bids and long lists cost each bid its own members.
    @Test(.timeLimit(.minutes(1))) func aLargePairIsCheckedInOnePass() {
        let bids = (0..<3000).map { #"{"id":"b\#($0)","impid":"\#($0 % 50)","price":1,"adm":"<p></p>","adomain":["d\#($0).example"],"cat":["IAB\#($0)"]}"# }
        let imps = (0..<50).map { #"{"id":"\#($0)","banner":{}}"# }
        let domains = (0..<5000).map { #""d\#($0 * 2).example""# }
        let parsed = InputParser.parse(#"{"id":"r","seatbid":[{"seat":"s","bid":[\#(bids.joined(separator: ","))]}]}"#,
                                       request: #"{"id":"r","badv":[\#(domains.joined(separator: ","))],"imp":[\#(imps.joined(separator: ","))]}"#)
        #expect(parsed.issues.filter { $0.code == RequestRule.advertiserBlocked.rawValue }.count == 1500)
        #expect(parsed.issues.filter { $0.code == RequestRule.impressionShared.rawValue }.count == 50)
    }
}
