import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTBKit

@Suite("Tracker audit")
struct TrackerAuditTests {
    private func codes(_ url: String, template: String? = nil, unknown: [String] = [], secure: Bool? = nil, navigation: Bool = false) -> Set<String> {
        Set(TrackerURLCheck.findings(template: template ?? url, url: url, unknownMacros: unknown, isSecure: secure, isNavigation: navigation).map(\.code))
    }

    @Test(arguments: [
        "https://t.example/i?a=1&b=2", "https://t.example:8443/i", "https://t.example/i?u=https%3A%2F%2Fx.example%2F%3Fq%3D1", "https://xn--bcher-kva.example/i",
        "https://t.example/i?ts=1700000000&cb=12345678",
    ])
    func aPlainTrackerIsFine(url: String) {
        #expect(codes(url, secure: true).isEmpty, "\(codes(url, secure: true))")
    }

    @Test(arguments: [
        ("", "empty"), ("   ", "empty"), ("t.example/i", "no_scheme"), ("//t.example/i", "scheme_relative"), ("javascript:alert(1)", "scheme"), ("ftp://t.example/i", "scheme"),
        ("https:///i", "no_host"), ("https://tracker/i", "host"), ("https://a b.example/i", "whitespace"), ("https://t_r.example/i", "host_underscore"), ("https://t!.example/i", "host"),
        ("https://localhost/i", "private_host"), ("https://127.0.0.1/i", "private_host"), ("https://10.1.2.3/i", "private_host"), ("https://172.20.0.1/i", "private_host"),
        ("https://192.168.1.4:8080/i", "private_host"), ("https://mac.local/i", "private_host"), ("https://user:pw@t.example/i", "credentials"), ("https://t.example/i#x=1", "fragment"),
        ("https://t.example/i?a=1&amp;b=2", "html_escaped"), ("https://t.example/i?a=1\\u0026b=2", "json_escaped"), ("https:\\/\\/t.example\\/i", "json_escaped"),
        ("https://t.example/i?u=https%253A%252F%252Fx", "encoded_twice"), ("https://t.example/i?p=100%", "bad_percent"), ("https://t.example/i?a=1|2", "unescaped"),
        ("https://t.example/i?c=%%CACHEBUSTER%%", "foreign_placeholder"), ("https://t.example/i?c={{campaign.id}}", "foreign_placeholder"), ("https://t.example/i?c=__TS__", "foreign_placeholder"),
        (" https://t.example/i\n", "surrounding_space"),
    ])
    func whatIsWrongIsFound(url: String, code: String) {
        #expect(codes(url).contains(code), "\(url): \(codes(url))")
    }

    @Test func cleartextDependsOnTheImpression() {
        func severity(_ secure: Bool?) -> TrackerFinding.Severity? {
            TrackerURLCheck.findings(template: "", url: "http://t.example/i", unknownMacros: [], isSecure: secure, isNavigation: false).first { $0.code == "insecure" }?.severity
        }
        #expect(severity(true) == .problem && severity(false) == .warning && severity(nil) == .warning)
        // A click may go anywhere an app opens.
        #expect(codes("myapp://open", navigation: true).isEmpty)
        #expect(codes("http://land.example/", navigation: true).isEmpty)
        #expect(codes("http://land.example/", secure: true, navigation: true).contains("insecure"))
    }

    @Test func lengthAndMacros() {
        let path = "https://t.example/i?x="
        #expect(codes(path + String(repeating: "a", count: 3_000)).contains("long"))
        #expect(codes(path + String(repeating: "a", count: 9_000)).contains("too_long"))
        #expect(codes(path + String(repeating: "%", count: 900_000)) == ["too_long"], "nothing else is looked for in it")
        #expect(codes("https://t.example/i?p=${AUCTION_PRICE}", unknown: ["${AUCTION_PRICE}"]).contains("unresolved_macro"))
        func text(_ macro: String) -> String {
            TrackerURLCheck.findings(template: "", url: "https://t.example/i?p=\(macro)", unknownMacros: [macro], isSecure: nil, isNavigation: false).first { $0.code == "unresolved_macro" }?.text ?? ""
        }
        #expect(text("${NOPE}").contains("no macro of OpenRTB") && text("${AUCTION_PRICE}").contains("fetched later") && text("[IFA]").contains("VAST macro"))
        #expect(codes("https://t.example/i?p=&q=-1&r=5", template: "https://t.example/i?p=${AUCTION_SEAT_ID}&q=[IFA]&r=[X]").contains("macro_without_value"))
    }

    // MARK: A delivery

    private func audit(_ events: [ExpectedEvent], progress: ExpectedEvents.Progress?, fired: [TrackerAudit.Fired] = [], kind: InputKind = .bidResponse(.v2("2.6"))) -> TrackerAudit {
        let candidate = AdCandidate(id: "1.2", bidID: "b", price: 1, format: .banner, markup: .html("<b>x</b>"))
        return TrackerAudit(TrackerAudit.Delivery(catalogue: .init(events: events), plan: nil, progress: progress, fired: fired, candidate: candidate, kind: kind) { _ in "event" })
    }

    private func event(_ event: AdLifecycleEvent, _ requests: [ExpectedEvent.Request]) -> ExpectedEvent {
        ExpectedEvent(subject: .lifecycle(event), trigger: .automatic, moment: .rendered("when shown"), requests: requests)
    }

    private func request(_ category: TrackerCategory, _ url: String, source: String) -> ExpectedEvent.Request {
        ExpectedEvent.Request(category: category, template: url, source: source)
    }

    @Test func pathsLeadIntoTheResponse() {
        let requests = [request(.win, "https://w.example/", source: "bid 1.2 › win notice"), request(.billing, "https://b.example/", source: "bid 1.2 › burl"),
                        request(.impression, "https://i.example/", source: "bid 1.2 › native › imptrackers[0]"), request(.event, "https://e.example/", source: "bid 1.2 › display › event[3]")]
        #expect(audit([event(.rendered, requests)], progress: nil).trackers.map(\.path) == ["/seatbid/1/bid/2/nurl", "/seatbid/1/bid/2/burl", "/seatbid/1/bid/2/adm", "/seatbid/1/bid/2/adm"])
        #expect(audit([event(.rendered, requests)], progress: nil, kind: .bidResponse(.v3("3.0"))).trackers.map(\.path)
            == ["/openrtb/response/seatbid/1/bid/2/purl", "/openrtb/response/seatbid/1/bid/2/burl", "/openrtb/response/seatbid/1/bid/2/media/ad", "/openrtb/response/seatbid/1/bid/2/media/ad/display/event/3"])
        #expect(audit([event(.rendered, requests)], progress: nil, kind: .htmlMarkup).trackers.allSatisfy { $0.path.isEmpty })
    }

    /// Two declarations of one URL are two requests: each takes one of those recorded.
    @Test func eachDeclarationTakesOneRequest() {
        let twice = [request(.impression, "https://i.example/", source: "a"), request(.impression, "https://i.example/", source: "b")]
        let fired = [TrackerAudit.Fired(event: .rendered, template: "https://i.example/", url: "https://i.example/", outcome: "recorded, not sent", entry: 4)]
        let result = audit([event(.rendered, twice)], progress: ExpectedEvents.Progress(stage: .onDevice, fired: [.rendered: 1]), fired: fired)
        #expect(result.trackers.map(\.state) == [.fired(outcome: "recorded, not sent", entry: 4), .fired(outcome: "recorded (its Network entry is gone)", entry: nil)])
        #expect(result.trackers.allSatisfy { $0.findings.contains { $0.code == "duplicate" } })
    }

    @Test func whatDidNotFireSaysWhy() {
        let one = [request(.impression, "https://i.example/", source: "a")]
        guard case .notYet = audit([event(.rendered, one)], progress: ExpectedEvents.Progress(stage: .onDevice)).trackers.first?.state else { Issue.record("not yet"); return }
        guard case .cannot = audit([event(.rendered, one)], progress: ExpectedEvents.Progress(stage: .notRendered("no markup"))).trackers.first?.state else { Issue.record("cannot"); return }
        guard case .cannot = audit([event(.rendered, one)], progress: ExpectedEvents.Progress(stage: .onDevice, hasEnded: true)).trackers.first?.state else { Issue.record("ended"); return }
        #expect(audit([event(.rendered, one)], progress: nil).trackers.first?.state == .notRendered)
    }

    @Test func theListIsBounded() {
        let many = (0..<3_000).map { request(.event, "https://e.example/\($0)", source: "s") }
        let result = audit([event(.rendered, many)], progress: nil)
        #expect(result.trackers.count == TrackerAudit.limit && result.omitted == 3_000 - TrackerAudit.limit)
    }

    @Test func whatIsMissingIsSaid() {
        #expect(Set(audit([], progress: nil).notes.map(\.code)) == ["no_burl", "no_nurl", "html_trackers"])
        #expect(audit([], progress: nil, kind: .htmlMarkup).notes.map(\.code) == ["html_trackers"])
    }
}
