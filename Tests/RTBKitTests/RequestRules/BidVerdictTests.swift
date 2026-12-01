import Foundation
import Testing
@testable import RTBKit

@Suite("Would an exchange keep this bid?")
struct BidVerdictTests {
    private static let response = #"""
    {"id":"r","seatbid":[
      {"seat":"s1","bid":[{"id":"b1","impid":"1","price":1.5,"adm":"<p></p>","w":300,"h":250,"crid":"c1","cat":["IAB25"]},
                          {"id":"b2","impid":"2","price":3,"adm":"<p></p>","w":320,"h":50}]},
      {"seat":"s2","bid":[{"id":"b3","impid":"3","price":3,"adm":"<p></p>","w":320,"h":50,"apis":[7]}]}]}
    """#

    private static let request = #"""
    {"id":"r","bcat":["IAB25"],"bseat":["s2"],"imp":[{"id":"1","bidfloor":2,"banner":{"w":320,"h":50,"api":[5]}},{"id":"2","banner":{"w":320,"h":50}},{"id":"3","banner":{"w":320,"h":50,"api":[5]}}]}
    """#

    private static func verdict(_ index: Int, response: String = response, request: String? = request, extra: [ValidationIssue] = []) throws -> BidVerdict? {
        let parsed = InputParser.parse(response, request: request)
        let candidate = try #require(parsed.candidates.dropFirst(index).first)
        return BidVerdict(candidate: candidate, issues: parsed.issues + extra, parsed: parsed, isVASTChecked: false)
    }

    @Test func aBidThatBreaksRulesIsDropped() throws {
        let verdict = try #require(try Self.verdict(0))
        #expect(verdict.reasons.map(\.title) == ["Blocked category", "Below the floor", "Size not offered"])
        #expect(verdict.reasons.map(\.lossReason) == [209, 100, 203])
        #expect(verdict.notes.isEmpty)
        #expect(verdict.answer == "No: 3 reasons")
        #expect(!verdict.awaitsVAST)
        let lines = verdict.text.components(separatedBy: "\n")
        #expect(lines.first == "Would an exchange keep this bid?")
        #expect(lines[1] == "Bid b1 · seat s1 · impid 1 · 1.5 USD · banner · crid c1")
        #expect(lines[3] == "1. Blocked category — Category IAB25 is blocked (request `/bcat`). [openrtb.bid.cat.blocked at /seatbid/0/bid/0/cat, loss reason 209 Creative Filtered - Category Exclusions]")
        #expect(lines.last == "Compared with the pasted bid request only; an exchange has rules of its own.")
    }

    @Test func aBidThatKeepsThemIsNotRuledOut() throws {
        let verdict = try #require(try Self.verdict(1))
        #expect(verdict.reasons.isEmpty)
        #expect(verdict.answer == "Nothing in the request rules it out")
    }

    @Test func anotherSeatsFindingsAndNotesAreToldApart() throws {
        let verdict = try #require(try Self.verdict(2))
        #expect(verdict.reasons.map(\.title) == ["Buyer seat blocked"])
        #expect(verdict.answer == "No: 1 reason")
        #expect(verdict.notes.map(\.title) == ["API not supported"])
        #expect(verdict.notes.first?.lossReason == nil)
        #expect(verdict.text.contains("Worth a look:\n- API not supported — "))
        // The other seat's bid does not have it.
        #expect(try Self.verdict(1)?.reasons.isEmpty == true)
    }

    @Test func withoutARequestThereIsNoVerdict() throws {
        #expect(try Self.verdict(0, request: nil) == nil)
        #expect(try Self.verdict(0, request: "not JSON") == nil)
    }

    @Test func anInvalidResponseIsAReason() throws {
        let response = #"{"id":"r","seatbid":[{"bid":[{"impid":"2","w":320,"h":50}]}]}"#
        let verdict = try #require(try Self.verdict(0, response: response))
        #expect(verdict.reasons.map(\.title) == ["Invalid response", "No price", "No markup"])
        #expect(verdict.reasons.map(\.lossReason) == [3, 9, 7])
        let free = #"{"id":"r","seatbid":[{"bid":[{"id":"b","impid":"2","price":0,"adm":"<p></p>","w":320,"h":50}]}]}"#
        #expect(try Self.verdict(0, response: free)?.reasons.map(\.title) == ["No price"])
    }

    @Test func whatIsWrongInTheRequestIsNotTheBidsFault() throws {
        let verdict = try #require(try Self.verdict(1, request: #"{"id":"r","imp":[{"id":"2","banner":{"w":320,"h":50}}],"bcat":7,"regs":{"gdpr":9}}"#))
        #expect(verdict.reasons.isEmpty)
        #expect(verdict.notes.isEmpty)
    }

    @Test func aVideoAwaitsItsVAST() async throws {
        let adm = JSONValue.string(VASTRuleCase.document(VASTRuleCase.inline())).serialized()
        let parsed = InputParser.parse(RequestRuleCase.response("\"mtype\":2,\"adm\":\(adm)"), request: RequestRuleCase.request(#""video":{"maxduration":5}"#))
        let candidate = try #require(parsed.candidates.first)
        let before = try #require(BidVerdict(candidate: candidate, issues: parsed.issues, parsed: parsed, isVASTChecked: false))
        #expect(before.awaitsVAST)
        #expect(before.reasons.isEmpty)
        #expect(before.answer == "Not ruled out so far")
        #expect(before.text.contains("not resolved yet"))
        guard case let .vast(source) = candidate.markup else { Issue.record("VAST"); return }
        let vast = await VASTResolver(fetcher: FakeVASTFetcher()).resolve(source)
        let issues = parsed.issues + RequestRules.vastIssues(vast, candidate: candidate, request: parsed.request)
        let after = try #require(BidVerdict(candidate: candidate, issues: issues, parsed: parsed, rendered: candidate, isVASTChecked: true))
        #expect(!after.awaitsVAST)
        #expect(after.reasons.map(\.title) == ["Duration not accepted"])
        // Another bid was rendered: its VAST's findings are its own.
        var other = candidate
        other.id = "0.1"
        #expect(BidVerdict(candidate: candidate, issues: issues, parsed: parsed, rendered: other, isVASTChecked: false)?.reasons.isEmpty == true)
    }

    @Test func everyRuleHasATitleAndAKnownLossReason() {
        for rule in RequestRule.allCases {
            #expect(!rule.title.isEmpty)
            if let loss = rule.lossReason { #expect(OpenRTBCodes.lossReasonCodes.contains(loss), "\(rule)") }
            #expect(rule.rawValue.hasPrefix("openrtb.") || rule.rawValue.hasPrefix("native."))
        }
    }
}
