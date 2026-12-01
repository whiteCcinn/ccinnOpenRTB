import Foundation
import Testing
@testable import RTBKit

/// One bid against one request, and the one issue expected of one rule (none, when the bid keeps it or the request does not
/// say).
struct RequestRuleCase: Sendable, CustomTestStringConvertible {
    let name: String
    let rule: RequestRule
    let response: String
    let request: String
    var severity: ValidationIssue.Severity?
    var path: String?
    var source: String?
    /// The exchange's other findings about this pair.
    var others: Set<RequestRule> = []

    var testDescription: String { "\(rule.rawValue): \(name)" }

    // MARK: OpenRTB 2.x

    static let bidPath = "/seatbid/0/bid/0"

    static func response(_ bid: String, seat: String = #""seat":"s1","#, currency: String = "") -> String {
        #"{"id":"r","# + currency + #""seatbid":[{"# + seat + #""bid":[{"id":"b1","impid":"1","price":1.5"# + (bid.isEmpty ? "" : "," + bid) + "}]}]}"
    }

    static func request(_ imp: String, _ members: String = "") -> String {
        #"{"id":"r","imp":[{"id":"1""# + (imp.isEmpty ? "" : "," + imp) + "}]" + (members.isEmpty ? "" : "," + members) + "}"
    }

    static let banner = #""banner":{"w":320,"h":50}"#
    static let html = #""adm":"<div></div>","w":320,"h":50"#
    static let video = #""video":{"mimes":["video/mp4"]}"#
    static let vast = #""mtype":2,"adm":"<VAST version=\"4.0\"></VAST>""#

    /// An exchange would drop the bid.
    static func drops(_ rule: RequestRule, _ name: String, bid: String, imp: String = banner, request members: String = "", at path: String,
                      source: String?, others: Set<RequestRule> = []) -> RequestRuleCase {
        RequestRuleCase(name: name, rule: rule, response: response(bid), request: request(imp, members), severity: .warning, path: path,
                        source: source, others: others)
    }

    /// Worth a look.
    static func notes(_ rule: RequestRule, _ name: String, bid: String, imp: String = banner, request members: String = "", at path: String,
                      source: String?, others: Set<RequestRule> = []) -> RequestRuleCase {
        RequestRuleCase(name: name, rule: rule, response: response(bid), request: request(imp, members), severity: .info, path: path,
                        source: source, others: others)
    }

    static func keeps(_ rule: RequestRule, _ name: String, bid: String, imp: String = banner, request members: String = "") -> RequestRuleCase {
        RequestRuleCase(name: name, rule: rule, response: response(bid), request: request(imp, members))
    }

    // MARK: OpenRTB 3.0

    static let bid3Path = "/openrtb/response/seatbid/0/bid/0"

    static func response3(_ ad: String, bid: String = "") -> String {
        #"{"openrtb":{"ver":"3.0","domainspec":"adcom","domainver":"1.0","response":{"id":"r","seatbid":[{"seat":"s1","bid":[{"id":"b","item":"1","price":1.5"#
            + (bid.isEmpty ? "" : "," + bid) + #","media":{"ad":{"id":"a","# + ad + "}}}]}]}}}"
    }

    static func request3(placement: String, item: String = "", request members: String = "", restrictions: String = "{}", regs: String = "{}") -> String {
        #"{"openrtb":{"ver":"3.0","request":{"id":"r","item":[{"id":"1""# + (item.isEmpty ? "" : "," + item) + #","spec":{"placement":{"# + placement
            + #"}}}],"context":{"restrictions":"# + restrictions + #","regs":"# + regs + "}" + (members.isEmpty ? "" : "," + members) + "}}}"
    }
}

/// Runs a table: the rule's issue and no other finding of any rule.
func expect(_ test: RequestRuleCase) {
    let parsed = InputParser.parse(test.response, request: test.request)
    #expect(!parsed.candidates.isEmpty)
    #expect(parsed.request != nil)
    let findings = parsed.issues.filter { RequestRule(issue: $0) != nil }
    let own = findings.filter { $0.code == test.rule.rawValue }
    let others = Set(findings.compactMap(RequestRule.init(issue:))).subtracting([test.rule])
    #expect(others == test.others, "\(findings)")
    guard let severity = test.severity else {
        #expect(own.isEmpty, "\(own)")
        return
    }
    #expect(own.count == 1, "\(findings)")
    #expect(own.first?.severity == severity)
    #expect(own.first?.path == test.path)
    if let source = test.source { #expect(own.first?.message.contains("`\(source)`") == true, "\(own.first?.message ?? "")") }
    // The request's types are as the spec has them.
    #expect(!parsed.issues.contains { $0.code.hasSuffix("type.mismatch") }, "\(parsed.issues)")
}
