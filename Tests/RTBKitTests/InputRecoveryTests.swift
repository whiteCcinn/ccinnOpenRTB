import Foundation
import Testing
@testable import RTBKit

/// `text` as the inside of a JSON string.
private func escaped(_ text: String) -> String {
    JSONValue.string(text).serialized().dropFirst().dropLast().description
}

private func issue(_ code: String, in input: ParsedInput) -> ValidationIssue? {
    input.issues.first { $0.code == code }
}

@Suite("Input recovery – what an input holds")
struct InputRecoveryTests {
    static let response = #"{"id":"r1","cur":"EUR","seatbid":[{"seat":"dsp","bid":[{"id":"b1","impid":"1","price":1.50,"mtype":1,"adm":"<p>${AUCTION_PRICE}</p>","w":320,"h":50}]}]}"#
    static let bid = #"{"id":"b1","impid":"1","price":1.5,"adm":"<p>x</p>"}"#
    static let bid3 = #"{"id":"b1","item":"1","price":1.5,"media":{"ad":{"id":"a","display":{"adm":"<p>x</p>","w":320,"h":50}}}}"#
    static let vast = #"<VAST version="3.0"><Ad id="1"><InLine><AdSystem>A</AdSystem></InLine></Ad></VAST>"#

    /// Nothing is read until it is chosen; the offer says what and where; choosing it reads exactly that.
    private func expectOffer(_ text: String, _ content: InputRecovery.Content, at place: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> ParsedInput {
        let input = InputParser.parse(text)
        guard case .invalid = input.kind else {
            Issue.record("read without being asked: \(input.kind)", sourceLocation: sourceLocation)
            return input
        }
        #expect(input.candidates.isEmpty, sourceLocation: sourceLocation)
        let offer = try #require(input.recoveries.first, "nothing found", sourceLocation: sourceLocation)
        #expect(offer.content == content && offer.place == place, "\(offer.content) at \(offer.place)", sourceLocation: sourceLocation)
        return InputParser.parse(text, request: nil, using: offer)
    }

    private func expectResponse(_ text: String, at place: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let chosen = try expectOffer(text, .bidResponse, at: place, sourceLocation: sourceLocation)
        #expect(chosen.candidates == InputParser.parse(Self.response).candidates, sourceLocation: sourceLocation)
        #expect(chosen.currency == "EUR", sourceLocation: sourceLocation)
        let note = try #require(issue("input.recovered", in: chosen), sourceLocation: sourceLocation)
        #expect(note.severity == .info && note.message.contains("found at \(place)"), "\(note.message)", sourceLocation: sourceLocation)
        #expect(chosen.recoveries.isEmpty, sourceLocation: sourceLocation)
    }

    @Test func envelopes() throws {
        try expectResponse(#"{"code":0,"data":"# + Self.response + "}", at: "/data")
        try expectResponse(#"{"result":{"body/1":[null,"# + Self.response + "]}}", at: "/result/body~11/1")
        try expectResponse("[" + Self.response + "]", at: "/0")
        try expectResponse(#"{"id":"x","cur":"USD","data":"# + Self.response.replacingOccurrences(of: "r1", with: "r1") + "}", at: "/data", skippingKind: true)
    }

    /// An object that only looks like a response because of its `id` and `cur` is read as a no-bid; what it holds is offered too.
    private func expectResponse(_ text: String, at place: String, skippingKind: Bool) throws {
        let input = InputParser.parse(text)
        #expect(input.kind == .bidResponse(.v2("2.x")) && input.candidates.isEmpty)
        #expect(input.recoveries.map(\.place) == [place])
    }

    @Test func stringsHoldingJSON() throws {
        try expectResponse(#"{"body":""# + escaped(Self.response) + #""}"#, at: "/body")
        try expectResponse(#"{"body":""# + escaped(#"{"data":"# + Self.response + "}") + #""}"#, at: "/body/data")
        try expectResponse(#"{"log":""# + escaped(#"{"body":""# + escaped(Self.response) + #""}"#) + #""}"#, at: "/log/body")
        // The whole input escaped.
        try expectResponse("\"" + escaped(#"{"data":"# + Self.response + "}") + "\"", at: "/data")
    }

    @Test func logLines() throws {
        let line = "2026-12-01 10:00:00.123 INFO [bid] {thread-1} dsp=7 resp="
        try expectResponse(line + Self.response + " cost=12ms", at: "line 1, column \(line.count + 1)")
        try expectResponse("a\nb " + Self.response, at: "line 2, column 3")
        try expectResponse(line + #"{"data":"# + Self.response + "}", at: "line 1, column \(line.count + 9)")
        // Escaped in the line, and in a line of JSON logs.
        try expectResponse(line + escaped(Self.response) + " cost=12ms", at: "line 1, column \(line.count + 1)")
        try expectResponse(#"{"level":"info","msg":"got "# + escaped(Self.response) + #" in 3 ms"}"#, at: "line 1, column 28")
        try expectResponse(line + escaped(escaped(Self.response)), at: "line 1, column \(line.count + 1)")
    }

    @Test func severalAreListedInOrderAndNoneIsChosen() throws {
        let other = Self.response.replacingOccurrences(of: "r1", with: "r2")
        let lines = InputParser.parse(Self.response + "\n" + other)
        #expect(lines.recoveries.map(\.place) == ["line 1, column 1", "line 2, column 1"])
        #expect(try #require(issue("input.json.invalid", in: lines)).message.contains("another JSON value"))
        let second = InputParser.parse(Self.response + "\n" + other, request: nil, using: lines.recoveries[1])
        #expect(second.responseID == "r2")
        let array = InputParser.parse("[\(Self.response),\(other)]")
        #expect(array.recoveries.map(\.place) == ["/0", "/1"] && array.candidates.isEmpty)
        let many = InputParser.parse("[" + Array(repeating: Self.response, count: 60).joined(separator: ",") + "]")
        #expect(many.recoveries.count == InputRecoveryScan.maxOffers)
    }

    /// Issues of a recovered document are shown where the user sees the text: in the envelope, the log line, the string.
    @Test func issuesOfWhatWasFoundPointIntoThePastedText() throws {
        let bad = Self.response.replacingOccurrences(of: "1.50", with: "\"1.50\"")
        for text in [#"{"data":"# + bad + "}", #"{"body":""# + escaped(bad) + #""}"#, "resp=" + bad + ";", "resp=" + escaped(bad)] {
            let offer = try #require(InputParser.parse(text).recoveries.first)
            let input = InputParser.parse(text, request: nil, using: offer)
            let warning = try #require(issue("openrtb.type.mismatch", in: input))
            #expect(warning.path == "/seatbid/0/bid/0/price")
            let target = try #require(IssueLocator.target(of: warning, in: input, response: text, request: "", rendered: nil))
            let shown = String(decoding: Array(text.utf8)[target.range], as: UTF8.self)
            #expect(shown == #""price":"1.50""# || shown == escaped(#""price":"1.50""#), "\(shown)")
        }
        // So are positions: a trailing comma inside the found response.
        let comma = "resp=" + Self.response.dropLast() + ",}"
        let offer = try #require(InputParser.parse(comma).recoveries.first)
        let warning = try #require(issue("input.json.trailingComma", in: InputParser.parse(comma, request: nil, using: offer)))
        #expect(warning.position?.offset == comma.utf8.count - 2)
    }

    // MARK: Less than a response

    @Test func aBidWithoutItsResponse() throws {
        let alone = try expectOffer(Self.bid, .bid, at: "")
        #expect(alone.candidates.map(\.bidID) == ["b1"] && alone.candidates.first?.price == 1.5)
        // The response is ours: what it lacks is not reported.
        #expect(!alone.issues.contains { $0.severity == .error }, "\(alone.issues)")
        #expect(InputParser.parse(Self.bid).recoveries.first?.actionTitle == "Use it as the only bid of a response")
        guard case let .invalid(reason) = InputParser.parse(Self.bid).kind else { Issue.record("kind"); return }
        #expect(reason.contains("a bid on its own") && reason.contains("seatbid"))

        let seat = try expectOffer(#"{"seat":"s","bid":["# + Self.bid + "]}", .seatBid, at: "")
        #expect(seat.candidates.first?.seat == "s")
        #expect(try expectOffer("[" + Self.bid + "]", .bid, at: "/0").candidates.count == 1)
        let version3 = try expectOffer(Self.bid3, .bid, at: "")
        #expect(version3.kind == .bidResponse(.v3("3.0")) && version3.candidates.first?.markup == .html("<p>x</p>"))
        // Its issues point at it.
        let noPrice = Self.bid.replacingOccurrences(of: #""price":1.5,"#, with: #""price":"2","#)
        let input = try expectOffer(noPrice, .bid, at: "")
        let warning = try #require(issue("openrtb.type.mismatch", in: input))
        let target = try #require(IssueLocator.target(of: warning, in: input, response: noPrice, request: "", rendered: nil))
        #expect(Array(noPrice.utf8)[target.range].elementsEqual(#""price":"2""#.utf8))
    }

    @Test func markupNextToOtherMembersOrInALine() throws {
        #expect(try expectOffer(#"{"creative":{"adm":"<div>x</div>"}}"#, .html, at: "/creative/adm").candidates.first?.markup == .html("<div>x</div>"))
        #expect(try expectOffer(#"{"creative":{"tag":""# + escaped(Self.vast) + #""}}"#, .vast, at: "/creative/tag").kind == .vastMarkup)
        #expect(try expectOffer("adm=" + Self.vast + " ok", .vast, at: "line 1, column 5").kind == .vastMarkup)
        let inLine = try expectOffer("adm=" + escaped(Self.vast).replacingOccurrences(of: "</", with: "<\\/") + " ok", .vast, at: "line 1, column 5")
        #expect(inLine.candidates.first?.markup == .vast(.xml(Self.vast)))
        let native = #"{"assets":[{"id":1,"title":{"text":"Hi"}}],"link":{"url":"https://x.example"}}"#
        #expect(try expectOffer(#"{"data":"# + native + "}", .native, at: "/data").kind == .nativeMarkup)
    }

    @Test func aBidRequestGoesToTheRequestField() throws {
        let request = OpenRTBFixtures.request26
        let pasted = InputParser.parse(request)
        guard case let .invalid(reason) = pasted.kind else { Issue.record("kind"); return }
        #expect(reason.contains("bid request") && reason.contains("Request field"))
        let offer = try #require(pasted.recoveries.first)
        #expect(offer.content == .bidRequest && offer.actionTitle == "Move it to the Request field")
        #expect(offer.text(in: request) == request)
        // It is never read as a response.
        #expect(InputParser.parse(request, request: nil, using: offer) == pasted)

        let exchange = #"{"request":"# + request + #","response":"# + Self.response + "}"
        let both = InputParser.parse(exchange)
        #expect(both.recoveries.map(\.actionTitle) == ["Copy the request found at /request to the Request field", "Use the response found at /response"])
        #expect(both.recoveries[0].text(in: exchange).flatMap { BidRequestReader.read($0).summary?.id } == "req-1")
    }

    /// Truncated in a log: the broken place is named, and the bids that are whole are offered.
    @Test func aTruncatedLineSaysWhereItEnds() throws {
        let line = "resp=" + Self.response.dropLast(3)
        let input = InputParser.parse(line)
        let broken = try #require(issue("input.json.invalid", in: input))
        #expect(broken.message.contains("starts at line 1, column 6") && broken.message.contains("the text ends before"), "\(broken.message)")
        #expect(broken.position?.offset == line.utf8.count)
        #expect(input.recoveries.map(\.content) == [.bid])
        guard case let .invalid(reason) = InputParser.parse(String(Self.response.dropLast(3))).kind else { Issue.record("kind"); return }
        #expect(reason.contains("the text ends before"))
    }

    @Test func nothingIsOfferedForWhatIsRead() {
        for text in [Self.response, OpenRTBFixtures.spec30Banner, NativeFixtures.response10, Self.vast, "<p>x</p>", "https://a.example/vast", "",
                     #"{"id":"a","nbr":2}"#, #"{"id":"r","seatbid":[]}"#] {
            #expect(InputParser.parse(text).recoveries.isEmpty, "\(text)")
        }
        for text in ["hello", "{}", "[1,2,3]", #"{"url":"https://x.example/${AUCTION_PRICE}"}"#, "{ x } {{{ }}}", #"{"a":"{\"b\":1}"}"#] {
            #expect(InputParser.parse(text).recoveries.isEmpty, "\(text)")
        }
    }

    @Test func unrecognizedJSONNamesItsMembers() {
        guard case let .invalid(reason) = InputParser.parse(#"{"foo":1,"bar":2}"#).kind else { Issue.record("kind"); return }
        #expect(reason.contains("`bar`, `foo`") && reason.contains("`seatbid`"))
        guard case let .invalid(array) = InputParser.parse("[1]").kind else { Issue.record("kind"); return }
        #expect(array.contains("array"))
    }

    /// A recovery made for another text reads nothing from this one that it does not name.
    @Test func aRecoveryOfAnotherTextIsHarmless() throws {
        let offer = try #require(InputParser.parse(#"{"data":"# + Self.response + "}").recoveries.first)
        #expect(InputParser.parse("{}", request: nil, using: offer).kind == InputParser.parse("{}").kind)
        #expect(InputParser.parse(Self.response, request: nil, using: nil) == InputParser.parse(Self.response))
    }

    // MARK: Robustness

    @Test func mutatedWrappedInputNeverTraps() {
        var generator = SeededGenerator(seed: 19)
        let alphabet = Array(#"{}[]":,\/<>VASTadm 0123456789"#.utf8)
        let bases = [#"{"data":"# + Self.response + "}", "resp=" + escaped(Self.response) + " adm=" + Self.vast,
                     #"{"log":""# + escaped(#"{"body":""# + escaped(Self.response) + #""}"#) + #""}"#, "[" + Self.bid + "," + Self.bid3 + "]"]
        for base in bases {
            for _ in 0..<250 {
                var bytes = Array(base.utf8)
                for _ in 0..<Int.random(in: 1...5, using: &generator) where !bytes.isEmpty {
                    let index = Int.random(in: 0..<bytes.count, using: &generator)
                    switch Int.random(in: 0..<3, using: &generator) {
                    case 0: bytes[index] = alphabet.randomElement(using: &generator) ?? 0
                    case 1: bytes.remove(at: index)
                    default: bytes = Array(bytes.prefix(index))
                    }
                }
                let text = String(decoding: bytes, as: UTF8.self)
                let input = InputParser.parse(text)
                for offer in input.recoveries {
                    #expect(offer.position.offset <= text.utf8.count)
                    let chosen = InputParser.parse(text, request: nil, using: offer)
                    for issue in chosen.issues.prefix(5) {
                        if let target = IssueLocator.target(of: issue, in: chosen, response: text, request: "", rendered: chosen.candidates.first) {
                            #expect(target.range.upperBound <= text.utf8.count)
                        }
                    }
                }
            }
        }
    }

    static let hostile: [String] = {
        let size = 3_000_000
        func repeated(_ unit: String) -> String { String(repeating: unit, count: size / unit.utf8.count) }
        let nested = escaped(escaped(escaped(response)))
        return [
            repeated("{"), repeated(#"{""#), repeated(#"{"a":"#), repeated(#"{\""#), repeated("<VAST "), repeated(#"x{"a":[1,2"#),
            "[" + repeated(#"{"a":"{\"b\":1}"},"#) + "1]", #"{"a":[{"a":[{"a":["# + repeated("1,"), "x " + repeated(#"{"seatbid":["#),
            "[" + repeated(#"{"seatbid":[]},"#) + "1]", "x " + repeated(response + "\n"), repeated(#"{"log":""# + nested + #""}"#),
            #"{"x":""# + repeated(#"{\"a\":\"{\\\"b\\\":1}\"} "#) + #""}"#, repeated("x"), "{" + repeated(#""k":"{\"a\":1}","#) + #""z":1}"#,
        ]
    }()

    /// Megabytes of anything end in bounded time (a hang guard, not a benchmark: CI has three starved cores; a file may hold
    /// ten, and the scans are linear).
    @Test(.serialized, arguments: hostile.indices)
    func megabytesEndInBoundedTime(_ index: Int) {
        let text = Self.hostile[index]
        let start = ContinuousClock.now
        let input = InputParser.parse(text)
        #expect(ContinuousClock.now - start < .seconds(120), "\(text.prefix(40))")
        #expect(input.recoveries.count <= InputRecoveryScan.maxOffers)
        if let offer = input.recoveries.last { _ = InputParser.parse(text, request: nil, using: offer) }
        #expect(ContinuousClock.now - start < .seconds(120), "\(text.prefix(40))")
    }
}
