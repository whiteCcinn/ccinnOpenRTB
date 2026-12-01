import Foundation
import Testing
@testable import RTBKit

/// A resolved VAST against an impression's `video` (or `audio`), and the issue expected of one rule.
struct VASTRuleCase: Sendable, CustomTestStringConvertible {
    let name: String
    let rule: RequestRule
    let vast: String
    let video: String
    var bid = ""
    var severity: ValidationIssue.Severity?
    var path: String?
    var source: String?
    var others: Set<RequestRule> = []
    /// The response to the wrapper's tag, if it has one.
    var fetched: String?
    var imp = ""

    var testDescription: String { "\(rule.rawValue): \(name)" }

    // MARK: Documents

    static let linearPath = "VAST/Ad[1]/InLine/Creatives/Creative[1]/Linear"
    static let file = #"<MediaFile delivery="progressive" type="video/mp4" width="1280" height="720" bitrate="900">https://cdn.example/a.mp4</MediaFile>"#

    static func linear(_ files: String = file, duration: String = "00:00:15", attributes: String = "", after: String = "") -> String {
        #"<Creative><Linear\#(attributes)><Duration>\#(duration)</Duration><MediaFiles>\#(files)</MediaFiles></Linear></Creative>\#(after)"#
    }

    static func inline(_ creatives: String = linear(), sequence: Int? = nil, extra: String = "", impression: String = "https://t.example/i") -> String {
        "<Ad\(sequence.map { " sequence=\"\($0)\"" } ?? "")><InLine><AdSystem>A</AdSystem><AdTitle>T</AdTitle><Impression>\(impression)</Impression>\(extra)"
            + "<Creatives>\(creatives)</Creatives></InLine></Ad>"
    }

    static func wrapper(_ tag: String) -> String {
        "<Ad><Wrapper><AdSystem>A</AdSystem><VASTAdTagURI>\(tag)</VASTAdTagURI><Impression>https://t.example/w</Impression></Wrapper></Ad>"
    }

    static func document(_ ads: String, version: String = "3.0") -> String {
        "<VAST version=\"\(version)\">\(ads)</VAST>"
    }

    // MARK: Cases

    static func drops(_ rule: RequestRule, _ name: String, _ vast: String, video: String, bid: String = "", at path: String, source: String,
                      others: Set<RequestRule> = [], fetched: String? = nil, imp: String = "") -> VASTRuleCase {
        VASTRuleCase(name: name, rule: rule, vast: vast, video: video, bid: bid, severity: .warning, path: path, source: source, others: others,
                     fetched: fetched, imp: imp)
    }

    static func notes(_ rule: RequestRule, _ name: String, _ vast: String, video: String, bid: String = "", at path: String, source: String? = nil,
                      others: Set<RequestRule> = [], fetched: String? = nil) -> VASTRuleCase {
        VASTRuleCase(name: name, rule: rule, vast: vast, video: video, bid: bid, severity: .info, path: path, source: source, others: others, fetched: fetched)
    }

    static func keeps(_ rule: RequestRule, _ name: String, _ vast: String, video: String, bid: String = "", others: Set<RequestRule> = [],
                      fetched: String? = nil, imp: String = "") -> VASTRuleCase {
        VASTRuleCase(name: name, rule: rule, vast: vast, video: video, bid: bid, others: others, fetched: fetched, imp: imp)
    }
}

@Suite("Request rules – the resolved VAST")
struct RequestRuleVASTTests {
    typealias Case = VASTRuleCase

    private static let plain = Case.document(Case.inline())
    private static func linear(_ element: String) -> String { VASTRuleCase.linearPath + element }
    private static func lasting(_ duration: String) -> String { Case.document(Case.inline(Case.linear(duration: duration))) }
    private static func media(_ files: String) -> String { Case.document(Case.inline(Case.linear(files))) }
    private static func beside(_ attributes: String?, _ other: String = "") -> String { VASTRuleCase.file + (attributes.map { file($0) } ?? other) }
    private static func file(_ attributes: String, _ url: String = "https://cdn.example/a.mp4") -> String { "<MediaFile \(attributes)>\(url)</MediaFile>" }

    static let protocols: [VASTRuleCase] = [
        .drops(.vastProtocol, "3.0 in line where 2.0 is accepted", plain, video: #""protocols":[2,5]"#, at: "VAST@version", source: "/imp/0/video/protocols"),
        .keeps(.vastProtocol, "3.0 in line", plain, video: #""protocols":[3]"#),
        .drops(.vastProtocol, "a wrapper where only in line is accepted", Case.document(Case.wrapper("https://w.example/")), video: #""protocols":[3]"#,
               at: "VAST@version", source: "/imp/0/video/protocols", fetched: plain),
        .keeps(.vastProtocol, "a wrapper and the ad below it", Case.document(Case.wrapper("https://w.example/")), video: #""protocols":[3,6]"#, fetched: plain),
        .notes(.vastProtocol, "a later document", Case.document(Case.wrapper("https://w.example/")), video: #""protocols":[6]"#,
               at: "hop 1 › VAST@version", source: "/imp/0/video/protocols", fetched: plain),
        .keeps(.vastProtocol, "4.1", Case.document(Case.inline(), version: "4.1"), video: #""protocols":[11]"#),
        .drops(.vastProtocol, "4.1 is not 4.0", Case.document(Case.inline(), version: "4.1"), video: #""protocols":[7]"#, at: "VAST@version",
               source: "/imp/0/video/protocols"),
        .keeps(.vastProtocol, "4.3", Case.document(Case.inline(), version: "4.3"), video: #""protocols":[15]"#),
        .keeps(.vastProtocol, "a version nobody knows", Case.document(Case.inline(), version: "9"), video: #""protocols":[2]"#),
        .keeps(.vastProtocol, "no protocols", plain, video: ""),
        .keeps(.vastProtocol, "said at the bid's protocol", plain, video: #""protocols":[2]"#, bid: #""protocol":3"#),
        .drops(.vastProtocol, "the bid says another", plain, video: #""protocols":[2]"#, bid: #""protocol":2"#, at: "VAST@version", source: "/imp/0/video/protocols"),
    ]

    static let durations: [VASTRuleCase] = [
        .drops(.vastDuration, "too short", plain, video: #""minduration":16"#, at: linear("/Duration"), source: "/imp/0/video/minduration"),
        .drops(.vastDuration, "too long", plain, video: #""maxduration":14"#, at: linear("/Duration"), source: "/imp/0/video/maxduration"),
        .drops(.vastDuration, "not in rqddurs", plain, video: #""rqddurs":[6,30]"#, at: linear("/Duration"), source: "/imp/0/video/rqddurs"),
        .keeps(.vastDuration, "in rqddurs", plain, video: #""rqddurs":[15]"#),
        .keeps(.vastDuration, "a fraction over", lasting("00:00:15.040"), video: #""maxduration":15"#),
        .keeps(.vastDuration, "a fraction under", lasting("00:00:14.960"), video: #""minduration":15"#),
        .drops(.vastDuration, "a second over", lasting("00:00:15.600"), video: #""maxduration":15"#, at: linear("/Duration"), source: "/imp/0/video/maxduration"),
        .keeps(.vastDuration, "within the limits", plain, video: #""minduration":15,"maxduration":15"#),
        .keeps(.vastDuration, "no limits", plain, video: ""),
        .keeps(.vastDuration, "said at the bid's dur", plain, video: #""maxduration":14"#, bid: #""dur":15"#),
        .notes(.vastDurationMismatch, "the bid says another", plain, video: "", bid: #""dur":30"#, at: linear("/Duration")),
        .keeps(.vastDurationMismatch, "the bid says it rounded", lasting("00:00:14.960"), video: "", bid: #""dur":15"#),
    ]

    static let playback: [VASTRuleCase] = [
        .drops(.vastLinearity, "non-linear where linear is asked for",
               Case.document(Case.inline(#"<Creative><NonLinearAds><NonLinear width="1" height="1"></NonLinear></NonLinearAds></Creative>"#)),
               video: #""linearity":1"#, at: "VAST/Ad[1]/InLine/Creatives", source: "/imp/0/video/linearity"),
        .drops(.vastLinearity, "linear where non-linear is asked for", plain, video: #""linearity":2"#, at: "VAST/Ad[1]/InLine/Creatives",
               source: "/imp/0/video/linearity"),
        .keeps(.vastLinearity, "linear", plain, video: #""linearity":1"#),
        .keeps(.vastLinearity, "the request does not say", plain, video: ""),
        .notes(.vastSkip, "the player does not skip", Case.document(Case.inline(Case.linear(attributes: #" skipoffset="00:00:05""#))),
               video: #""skip":0"#, at: linear("@skipoffset"), source: "/imp/0/video/skip"),
        .drops(.vastSkip, "skippable is blocked", Case.document(Case.inline(Case.linear(attributes: #" skipoffset="00:00:05""#))),
               video: #""skip":0,"battr":[16]"#, at: linear("@skipoffset"), source: "/imp/0/video/battr"),
        .keeps(.vastSkip, "said at the bid's attr", Case.document(Case.inline(Case.linear(attributes: #" skipoffset="00:00:05""#))),
               video: #""battr":[16]"#, bid: #""attr":[16]"#),
        .keeps(.vastSkip, "the player skips", Case.document(Case.inline(Case.linear(attributes: #" skipoffset="00:00:05""#))), video: #""skip":1"#),
        .keeps(.vastSkip, "not skippable", plain, video: #""skip":0,"battr":[16]"#),
        .keeps(.vastSkip, "the request does not say", Case.document(Case.inline(Case.linear(attributes: #" skipoffset="00:00:05""#))), video: ""),
        .notes(.vastOMID, "a verification script",
               Case.document(Case.inline(extra: #"<AdVerifications><Verification vendor="v"><JavaScriptResource apiFramework="omid">https://v.example/a.js</JavaScriptResource></Verification></AdVerifications>"#), version: "4.1"),
               video: #""api":[1]"#, at: "VAST/Ad[1]/InLine/AdVerifications", source: "/imp/0/video/api"),
        .keeps(.vastOMID, "OMID is supported",
               Case.document(Case.inline(extra: #"<AdVerifications><Verification vendor="v"><JavaScriptResource apiFramework="omid">https://v.example/a.js</JavaScriptResource></Verification></AdVerifications>"#), version: "4.1"),
               video: #""api":[7]"#),
        .keeps(.vastOMID, "no script", plain, video: #""api":[1]"#),
        .notes(.vastCompanion, "HTML where static is accepted",
               Case.document(Case.inline(Case.linear(after: #"<Creative><CompanionAds><Companion width="300" height="250"><HTMLResource><![CDATA[<p/>]]></HTMLResource></Companion></CompanionAds></Creative>"#))),
               video: #""companiontype":[1]"#, at: "VAST/Ad[1]/InLine/Creatives", source: "/imp/0/video/companiontype"),
        .keeps(.vastCompanion, "HTML is accepted",
               Case.document(Case.inline(Case.linear(after: #"<Creative><CompanionAds><Companion width="300" height="250"><HTMLResource><![CDATA[<p/>]]></HTMLResource></Companion></CompanionAds></Creative>"#))),
               video: #""companiontype":[1,2]"#),
        .keeps(.vastCompanion, "no companion", plain, video: #""companiontype":[1]"#),
    ]

    private static let vpaid = file(#"delivery="progressive" type="application/javascript" apiFramework="VPAID" width="1" height="1""#, "https://cdn.example/v.js")

    static let files: [VASTRuleCase] = [
        .drops(.vastMIME, "none accepted", plain, video: #""mimes":["video/webm"]"#, at: linear("/MediaFiles"), source: "/imp/0/video/mimes"),
        .keeps(.vastMIME, "one accepted", media(beside(#"delivery="progressive" type="video/webm" width="1280" height="720""#)), video: #""mimes":["video/webm"]"#),
        .keeps(.vastMIME, "without case and parameters", media(file(#"delivery="progressive" type="Video/MP4; codecs=x" width="1280" height="720""#)),
               video: #""mimes":["VIDEO/mp4"]"#),
        .keeps(.vastMIME, "HLS by its other name", media(file(#"delivery="streaming" type="application/vnd.apple.mpegurl" width="1280" height="720""#)),
               video: #""mimes":["application/x-mpegURL"]"#),
        .keeps(.vastMIME, "a file without a type", media(file(#"delivery="progressive" width="1280" height="720""#)), video: #""mimes":["video/webm"]"#),
        .keeps(.vastMIME, "no mimes", plain, video: ""),
        .drops(.vastVPAID, "VPAID only", media(vpaid), video: #""api":[7]"#, at: linear("/MediaFiles"), source: "/imp/0/video/api"),
        .keeps(.vastVPAID, "VPAID is supported", media(vpaid), video: #""api":[2]"#),
        .keeps(.vastVPAID, "a video beside it", media(beside(nil, vpaid)), video: #""api":[7]"#),
        .keeps(.vastVPAID, "no api", media(vpaid), video: ""),
        .drops(.vastBitrate, "too low", plain, video: #""minbitrate":1000"#, at: linear("/MediaFiles"), source: "/imp/0/video/minbitrate"),
        .drops(.vastBitrate, "too high", plain, video: #""maxbitrate":800"#, at: linear("/MediaFiles"), source: "/imp/0/video/maxbitrate"),
        .keeps(.vastBitrate, "between", plain, video: #""minbitrate":900,"maxbitrate":900"#),
        .keeps(.vastBitrate, "one that fits", media(beside(#"delivery="progressive" type="video/mp4" width="1280" height="720" bitrate="300""#)), video: #""maxbitrate":400"#),
        .keeps(.vastBitrate, "one that does not say", media(file(#"delivery="progressive" type="video/mp4" width="1280" height="720""#)), video: #""maxbitrate":400"#),
        .keeps(.vastBitrate, "an adaptive stream over the limit",
               media(file(#"delivery="streaming" type="application/x-mpegURL" width="1280" height="720" minBitrate="300" maxBitrate="3000""#)), video: #""maxbitrate":400"#),
        .drops(.vastDelivery, "streaming only", plain, video: #""delivery":[1]"#, at: linear("/MediaFiles"), source: "/imp/0/video/delivery"),
        .keeps(.vastDelivery, "progressive", plain, video: #""delivery":[2]"#),
        .keeps(.vastDelivery, "download", plain, video: #""delivery":[3]"#),
        .drops(.vastDelivery, "progressive only", media(file(#"delivery="streaming" type="application/x-mpegURL" width="1280" height="720""#)), video: #""delivery":[2]"#,
               at: linear("/MediaFiles"), source: "/imp/0/video/delivery"),
        .keeps(.vastDelivery, "no delivery", plain, video: ""),
        .notes(.vastShape, "lying in an upright player", plain, video: #""w":320,"h":480"#, at: linear("/MediaFiles"), source: "/imp/0/video/w"),
        .keeps(.vastShape, "both lying", plain, video: #""w":640,"h":480"#),
        .keeps(.vastShape, "a square", media(file(#"delivery="progressive" type="video/mp4" width="600" height="600""#)), video: #""w":320,"h":480"#),
        .drops(.vastShape, "no bars allowed", plain, video: #""w":640,"h":480,"boxingallowed":0"#, at: linear("/MediaFiles"), source: "/imp/0/video/boxingallowed"),
        .keeps(.vastShape, "no bars needed", plain, video: #""w":640,"h":360,"boxingallowed":0"#),
        .keeps(.vastShape, "no player size", plain, video: #""boxingallowed":0"#),
    ]

    static let secure: [VASTRuleCase] = [
        .drops(.insecureAsset, "a media file", media(file(#"delivery="progressive" type="video/mp4" width="1280" height="720""#, "http://cdn.example/a.mp4")), video: "",
               at: linear("/MediaFiles"), source: "/imp/0/secure", imp: #","secure":1"#),
        .drops(.insecureAsset, "a wrapper's tag", Case.document(Case.wrapper("http://w.example/")), video: "", at: "VAST/Ad[1]/Wrapper/VASTAdTagURI",
               source: "/imp/0/secure", fetched: plain, imp: #","secure":1"#),
        .drops(.insecureTracker, "a tracker", Case.document(Case.inline(impression: "http://t.example/i")), video: "", at: "VAST/Ad[1]/InLine/Impression",
               source: "/imp/0/secure", imp: #","secure":1"#),
        .keeps(.insecureAsset, "all HTTPS", plain, video: "", imp: #","secure":1"#),
        .keeps(.insecureAsset, "not secure", Case.document(Case.wrapper("http://w.example/")), video: "", fetched: plain, imp: #","secure":0"#),
    ]

    private static func pod(_ durations: [String]) -> String {
        Case.document(durations.enumerated().map { Case.inline(Case.linear(duration: $0.element), sequence: $0.offset + 1) }.joined())
    }

    static let pods: [VASTRuleCase] = [
        .drops(.vastPodLength, "more ads than maxseq", pod(["00:00:10", "00:00:10", "00:00:10"]), video: #""maxseq":2"#, at: "VAST", source: "/imp/0/video/maxseq"),
        .keeps(.vastPodLength, "as many as maxseq", pod(["00:00:10", "00:00:10"]), video: #""maxseq":2"#),
        .drops(.vastPodDuration, "longer than the pod", pod(["00:00:20", "00:00:11"]), video: #""poddur":30"#, at: "VAST", source: "/imp/0/video/poddur"),
        .keeps(.vastPodDuration, "as long as the pod", pod(["00:00:20", "00:00:10"]), video: #""poddur":30"#),
        .keeps(.vastPodDuration, "no pod in the request", pod(["00:00:20", "00:00:10"]), video: ""),
    ]

    static let all: [VASTRuleCase] = [protocols, durations, playback, files, secure, pods].flatMap { $0 }

    @Test(arguments: all)
    func rule(_ test: VASTRuleCase) async throws {
        let issues = try await Self.issues(of: test)
        let own = issues.filter { $0.code == test.rule.rawValue }
        #expect(Set(issues.compactMap(RequestRule.init(issue:))).subtracting([test.rule]) == test.others, "\(issues)")
        guard let severity = test.severity else {
            #expect(own.isEmpty, "\(own)")
            return
        }
        #expect(own.count == 1, "\(issues)")
        #expect(own.first?.severity == severity)
        #expect(own.first?.path == test.path)
        if let source = test.source { #expect(own.first?.message.contains("`\(source)`") == true, "\(own.first?.message ?? "")") }
    }

    private static func issues(of test: VASTRuleCase, format: Int = 2, key: String = "video") async throws -> [ValidationIssue] {
        let adm = JSONValue.string(test.vast).serialized()
        let response = RequestRuleCase.response("\"mtype\":\(format),\"adm\":\(adm)" + (test.bid.isEmpty ? "" : "," + test.bid))
        let parsed = InputParser.parse(response, request: RequestRuleCase.request("\"\(key)\":{\(test.video)}" + test.imp))
        let candidate = try #require(parsed.candidates.first)
        let vast = await VASTResolver(fetcher: FakeVASTFetcher(["https://w.example/": .body(test.fetched ?? ""), "http://w.example/": .body(test.fetched ?? "")]))
            .resolve(.xml(test.vast))
        return RequestRules.vastIssues(vast, candidate: candidate, request: parsed.request)
    }

    @Test func audioHasItsOwnTerms() async throws {
        let audio = VASTRuleCase.linear(#"<MediaFile delivery="progressive" type="audio/mpeg" width="0" height="0">https://cdn.example/a.mp3</MediaFile>"#)
        let test = VASTRuleCase(name: "", rule: .vastMIME, vast: VASTRuleCase.document(VASTRuleCase.inline(audio)), video: #""mimes":["audio/ogg"],"w":1,"h":9"#)
        let issues = try await Self.issues(of: test, format: 3, key: "audio")
        #expect(issues.map(\.code) == [RequestRule.vastMIME.rawValue])
        #expect(issues.first?.message.contains("`/imp/0/audio/mimes`") == true)
    }

    @Test func nothingIsSaidWithoutARequestOrAnImpression() async throws {
        let vast = await VASTResolver(fetcher: FakeVASTFetcher()).resolve(.xml(Self.plain))
        let candidate = AdCandidate(id: "0.0", bidID: "b", impID: "1", price: 1, format: .video, markup: .vast(.xml(Self.plain)))
        #expect(RequestRules.vastIssues(vast, candidate: candidate, request: nil).isEmpty)
        let request = InputParser.parse("", request: RequestRuleCase.request(#""video":{"maxduration":1}"#).replacingOccurrences(of: #""id":"1""#, with: #""id":"9""#)).request
        #expect(request?.impressions.first?.id == "9")
        #expect(RequestRules.vastIssues(vast, candidate: candidate, request: request).isEmpty)
    }

    @Test func pastedMarkupIsCheckedAgainstTheRequestToo() async throws {
        let parsed = InputParser.parse(Self.plain, request: RequestRuleCase.request(#""video":{"maxduration":10}"#))
        let candidate = try #require(parsed.candidates.first)
        let vast = await VASTResolver(fetcher: FakeVASTFetcher()).resolve(.xml(Self.plain))
        #expect(RequestRules.vastIssues(vast, candidate: candidate, request: parsed.request).map(\.code) == [RequestRule.vastDuration.rawValue])
    }

    /// A pod of thousands is checked as far as anyone reads, and each place once.
    @Test func aLongPodIsBounded() async throws {
        let ads = (1...400).map { VASTRuleCase.inline(sequence: $0) }.joined()
        let test = VASTRuleCase(name: "", rule: .vastDuration, vast: VASTRuleCase.document(ads),
                                video: #""maxduration":1,"mimes":["x/y"],"delivery":[1],"minbitrate":5000,"skip":0,"linearity":2"#)
        let issues = try await Self.issues(of: test)
        #expect(issues.count <= 60)
        #expect(Set(issues.map(\.id)).count == issues.count)
    }

    @Test func aNativeVideoAssetHasTheTermsOfItsRequest() async throws {
        let xml = Self.plain
        let vast = JSONValue.string(xml).serialized()
        let adm = JSONValue.string(#"{"assets":[{"id":1,"title":{"text":"T"}},{"id":4,"video":{"vasttag":\#(vast)}}],"link":{"url":"https://a.example"}}"#).serialized()
        let native = JSONValue.string(#"{"ver":"1.2","assets":[{"id":1,"title":{"len":9}},{"id":4,"video":{"mimes":["video/webm"],"minduration":5,"maxduration":10,"protocols":[2]}}]}"#)
            .serialized()
        let parsed = InputParser.parse(RequestRuleCase.response("\"mtype\":4,\"adm\":\(adm)"), request: RequestRuleCase.request("\"native\":{\"request\":\(native)}"))
        let candidate = try #require(parsed.candidates.first)
        guard case let .native(json) = candidate.markup else { Issue.record("native"); return }
        let hints = parsed.request?.impressions.first?.nativeHints
        let ad = try #require(NativeParser.parse(json, hints: hints).ad)
        let source = try #require(ad.assets.compactMap(\.vastSource).first)
        let resolved = await VASTResolver(fetcher: FakeVASTFetcher()).resolve(source)
        let issues = RequestRules.nativeVideoIssues(resolved, source: source, native: ad, candidate: candidate, request: parsed.request)
        #expect(issues.map(\.code) == [RequestRule.vastProtocol, .vastDuration, .vastMIME].map(\.rawValue))
        #expect(issues.allSatisfy { $0.message.contains("`/imp/0/native/request/assets/1/video/") })
        #expect(RequestRules.nativeVideoIssues(resolved, source: .url("https://other.example/"), native: ad, candidate: candidate, request: parsed.request).isEmpty)
        #expect(RequestRules.nativeVideoIssues(resolved, source: source, native: nil, candidate: candidate, request: nil).isEmpty)
    }
}
