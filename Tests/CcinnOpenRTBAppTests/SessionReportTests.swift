import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
import WebKit
@testable import CcinnOpenRTB

/// One page that tells what a render came to: complete, harmless to open, and without the person the bid was for.
@MainActor
@Suite("Session report")
struct SessionReportTests {
    private static let evil = "</td><script>alert(1)</script><img src=x onerror=alert(1)>\" onload='x' &amp; \u{202E}gpj.exe\u{0}"

    private func sample() -> SessionReport {
        var report = SessionReport(title: Self.evil, summary: Self.evil, createdAt: Date(timeIntervalSince1970: 1_800_000_000), appVersion: "1.0",
                                   facts: [.init(name: Self.evil, value: Self.evil)], headline: Self.evil)
        report.steps = [Self.evil]
        report.evidence = [.init(name: Self.evil, value: Self.evil)]
        report.timeline = [.init(time: "+0.10 s", title: Self.evil, detail: Self.evil, requests: [Self.evil]), .init(time: "", title: Self.evil, detail: "", isSeparator: true)]
        report.expected = [.init(title: Self.evil, rows: [.init(time: "", title: Self.evil, detail: Self.evil)])]
        report.issues = [.init(severity: "error", code: Self.evil, message: Self.evil, path: Self.evil)]
        report.requests = [.init(number: 1, time: Self.evil, category: Self.evil, trigger: Self.evil, url: Self.evil, outcome: Self.evil)]
        report.picture = Data([1, 2, 3])
        return report
    }

    /// Nothing of an ad runs or loads in the page, wherever it stands.
    @Test func nothingOfTheAdIsMarkup() {
        let html = SessionReportHTML.document(sample())
        #expect(!html.contains("<script") && !html.contains("onerror=alert(1)>") && !html.contains("<img src=x"))
        #expect(!html.contains("\u{202E}") && !html.contains("\u{0}"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(html.contains("default-src 'none'; img-src data:; style-src 'unsafe-inline'"))
        #expect(!html.contains("<a "), "no address is a link")
        #expect(html.components(separatedBy: "http").count == html.components(separatedBy: "http-equiv").count, "nothing is loaded from anywhere")
        #expect(html.contains("data:image/png;base64,AQID"))
    }

    @Test func itIsWellFormed() throws {
        let html = SessionReportHTML.document(sample())
        let body = try #require(html.range(of: "<main>").flatMap { start in html.range(of: "</main>").map { String(html[start.lowerBound..<$0.upperBound]) } })
        // As XML: every element closed, every value escaped (void elements closed for it).
        let xml = body.replacingOccurrences(of: "<br>", with: "<br/>").replacingOccurrences(of: "AQID\">", with: "AQID\"/>")
        #expect(throws: Never.self) { try XMLDocument(xmlString: xml) }
    }

    @Test func emptySectionsAreLeftOut() {
        let html = SessionReportHTML.document(SessionReport(title: "Banner", summary: "", createdAt: .now, appVersion: "1", facts: [], headline: "Nothing was rendered"))
        #expect(!html.contains("<section>") && html.contains("Nothing was rendered"))
    }

    /// Every text of a report goes through the redaction: a field added later without it fails here.
    @Test func everyTextIsRedacted() {
        let redacted = sample().redacted { $0.replacingOccurrences(of: "alert", with: "gone") }
        var texts: [String] = []
        func collect(_ value: Any) {
            if let text = value as? String { texts.append(text) }
            for child in Mirror(reflecting: value).children { collect(child.value) }
        }
        collect(redacted)
        // Names the app writes itself: a fact's, a group's, a request's time and category, an issue's code.
        let untouched = texts.filter { $0.contains("alert") }
        #expect(untouched.count == 5, "\(untouched.count)")
        #expect(texts.filter { $0.contains("gone") }.count == 18, "\(texts.filter { $0.contains("gone") }.count)")
    }

    @Test func aRenderIsTold() async throws {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"))]))
        await harness.paste()
        await harness.renderAndWait()
        harness.session.report(.rendered)
        harness.clock.set(2)
        harness.session.settleViewability()
        let report = SessionReportSource.report(of: harness.session, explanation: AdExplanation(kind: .banner, title: "Banner 320×50", summary: "A small page."),
                                                picture: nil, includesIdentifiers: true)
        #expect(report.title == "Banner 320×50")
        #expect(report.facts.map(\.name) == ["Device", "Placement", "Mode", "Bid", "Price", "Play"])
        #expect(report.timeline.contains { $0.title == "rendered" })
        #expect(report.requests.map(\.trigger).contains("win"))
        #expect(report.requests.allSatisfy { $0.outcome.contains("recorded") || $0.outcome.contains("not sent") || !$0.outcome.isEmpty })
        #expect(SessionReportHTML.document(report).contains("win.dsp.example"))
    }

    @Test func anEmptySessionHasAReport() {
        let harness = SessionHarness(Fixtures.input([]))
        let report = SessionReportSource.report(of: harness.session, explanation: AdExplanation(kind: .nothing, title: "No ad yet", summary: ""), picture: nil,
                                                includesIdentifiers: false)
        #expect(report.headline == "Nothing was rendered" && report.timeline.isEmpty)
    }

    /// Without being asked to, the report holds no identifier of the pasted request, in any of its places.
    @Test func thePersonIsNotInIt() async throws {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"), winURL: "https://win.dsp.example/w?ifa=0F5A9C1E-77B2-4D7B-9A44-1234567890AB&u=buyer-77421")]))
        harness.session.requestText = #"{"id":"r","imp":[{"id":"1"}],"device":{"ifa":"0F5A9C1E-77B2-4D7B-9A44-1234567890AB","ip":"203.0.113.77"},"user":{"buyeruid":"buyer-77421"}}"#
        await harness.paste()
        await harness.renderAndWait()
        let explanation = AdExplanation(kind: .banner, title: "Banner", summary: "", steps: ["from 203.0.113.77"])
        func html(_ includes: Bool) -> String {
            SessionReportHTML.document(SessionReportSource.report(of: harness.session, explanation: explanation, picture: nil, includesIdentifiers: includes))
        }
        let kept = html(false)
        for value in ["0F5A9C1E-77B2-4D7B-9A44-1234567890AB", "buyer-77421", "203.0.113.77"] {
            #expect(!kept.lowercased().contains(value.lowercased()), "\(value)")
        }
        #expect(kept.contains("were replaced"))
        #expect(html(true).contains("203.0.113.77") && html(true).contains("are in this report"))
    }

    /// What was recorded holds the identifiers of the request it was rendered with, also when that is edited or gone.
    @Test func theRequestOfTheRenderCountsNotTheOneInTheEditor() async throws {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"), winURL: "https://win.dsp.example/w?u=buyer-77421")]))
        harness.session.requestText = #"{"id":"r","imp":[{"id":"1"}],"user":{"buyeruid":"buyer-77421"}}"#
        await harness.paste()
        await harness.renderAndWait()
        for edited in ["", #"{"id":"r","imp":[{"id":"1"}],"user":{"buyeruid":"somebody-else"}}"#] {
            harness.session.requestText = edited
            await harness.session.parseNow()
            let report = SessionReportSource.report(of: harness.session, explanation: AdExplanation(kind: .banner, title: "Banner", summary: ""), picture: nil,
                                                    includesIdentifiers: false)
            let html = SessionReportHTML.document(report)
            #expect(html.contains("win.dsp.example") && !html.contains("buyer-77421"), "\(edited)")
            #expect(!(await harness.session.assistantSnapshot().identifiers.filter { $0.value == "buyer-77421" }.isEmpty), "the assistant withholds it, too")
        }
    }

    /// The ad's requests; not what the Client tab sends, whose body no report knows.
    @Test func otherTabsTrafficIsNotInIt() async throws {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.html("<div>ad</div>"))]))
        func report() -> SessionReport {
            SessionReportSource.report(of: harness.session, explanation: AdExplanation(kind: .nothing, title: "No ad yet", summary: ""), picture: nil, includesIdentifiers: true)
        }
        func send(_ url: String) async {
            let request = ComposedRequest(url: url, method: "POST", headers: [:], body: nil, redirects: .none, purpose: .bidRequest, trigger: "bid request", source: "client")
            _ = try? await harness.session.monitor.send(request, userAgent: "UA")
        }
        await send("https://dsp.example/bid?token=BEFORE")
        #expect(report().requests.isEmpty, "nothing was rendered")
        await harness.paste()
        await harness.renderAndWait()
        await send("https://dsp.example/bid?token=SECRET")
        #expect(harness.session.monitor.liveEntries.contains { $0.url.contains("SECRET") })
        #expect(!report().requests.isEmpty && !report().requests.contains { $0.url.contains("dsp.example/bid") })
    }

    @Test func theNewestRequestsAreKept() {
        var played = PlayedRequests()
        for text in ["", "  \n", "a", "b", "a"] { played.add(text) }
        #expect(played.texts == ["b", "a"])
        for index in 0..<100 { played.add("request \(index)") }
        #expect(played.texts.count == PlayedRequests.limit && played.texts.last == "request 99")
        let large = String(repeating: "x", count: PlayedRequests.byteLimit / 2 + 10)
        for name in ["1", "2", "3"] { played.add(large + name) }
        #expect(played.texts == [large + "3"])
    }

    @Test func aLongListOfRequestsIsCut() {
        var report = sample()
        report.omittedRequests = 12
        #expect(SessionReportHTML.document(report).contains("12 more requests are not listed."))
    }
}
