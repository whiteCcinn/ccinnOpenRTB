import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB
@testable import CcinnOpenRTBKit

/// What the tabs that send say about it, beside their buttons, and that it is what the network gate does.
@Suite("Send notices")
struct SendNoticeTests {
    @Test func theClientNamesItsHostAndTheMode() {
        let url = "https://Bid.SSP.example:8443/openrtb2/auction?x=1"
        let simulated = SendNotice.client(url: url, redirects: .sameOrigin, mode: .simulated)
        #expect(simulated.effect == .sends)
        #expect(simulated.text == "Send makes a real request to bid.ssp.example, in Simulated too: it is not a tracker.")
        #expect(SendNotice.client(url: url, redirects: .all, mode: .real).text == "Send makes a real request to bid.ssp.example, and to wherever it redirects.")
        let offline = SendNotice.client(url: url, redirects: .all, mode: .offline)
        #expect(offline.effect == .recordsOnly)
        #expect(offline.text == "Offline: nothing is sent to bid.ssp.example. The request is recorded in the Network log.")
    }

    /// No host yet, or none that can be asked: no host is named.
    @Test(arguments: ["", "  ", "ftp://files.example/x", "ssp.example/auction", "https://", "javascript:alert(1)"])
    func noHostIsNamedWithoutOne(url: String) {
        let text = SendNotice.client(url: url, redirects: .all, mode: .simulated).text
        #expect(text.contains("the endpoint you enter") && !text.contains("example"), "\(text)")
        #expect(SendNotice.sync(startURL: url, mode: .simulated).text.contains("the start URL"))
        #expect(SendNotice.sync(startURL: url, mode: .offline).text == "Offline: nothing is sent. The sync is recorded in the Network log.")
    }

    /// The host named is the host asked, whatever the URL looks like.
    @Test(arguments: ["https://good.example@evil.example/x", "https://good.example:443@evil.example/x", "http://evil.example?u=good.example",
                      "https://evil.example#good.example"])
    func theHostIsTheOneRequested(url: String) {
        let text = SendNotice.client(url: url, redirects: .none, mode: .real).text
        #expect(text.contains("to evil.example.") && !text.contains("good.example"), "\(text)")
        #expect(URLText.requestURL(url)?.host == "evil.example")
    }

    @Test func aSyncGoesWhereverItRedirects() {
        let text = SendNotice.sync(startURL: "https://ssp.example/usersync?gdpr=${GDPR}&c=${GDPR_CONSENT_755}", mode: .simulated).text
        #expect(text == "Run makes real requests to ssp.example and every host it redirects to, in Simulated too: a sync is not a tracker.")
    }

    @Test func prebidNamesItsBidders() {
        #expect(SendNotice.prebid(bidders: [], mode: .simulated).text.contains("the servers of the bidders you add"))
        #expect(SendNotice.prebid(bidders: ["a"], mode: .real).text == "Run Auction sends real bid requests to the servers of a.")
        #expect(SendNotice.prebid(bidders: ["a", "b", "a"], mode: .simulated).text.contains("of a and b, in Simulated too"))
        #expect(SendNotice.prebid(bidders: ["a", "b", "c", "d", "e", "f"], mode: .real).text.hasSuffix("of a, b, c and 3 more."))
        let offline = SendNotice.prebid(bidders: ["a"], mode: .offline).text
        #expect(offline == "Offline: nothing is sent. The bid requests are recorded in the Network log.")
    }

    /// Typed names stay text: no emphasis, no link.
    @Test func typedTextIsNoMarkdown() {
        let name = "x**y_[z](https://evil.example)"
        let notice = SendNotice.prebid(bidders: [name], mode: .real)
        #expect(notice.parts.contains(SendNotice.Part(text: name, isStrong: true)))
    }

    /// The words are the gate's: what is said to be sent is sent, what is said to be recorded is not.
    @Test func theNoticesSayWhatTheGateDoes() {
        for (category, notice) in [(TrackerCategory.bidRequest, { SendNotice.client(url: "https://ssp.example/", redirects: .none, mode: $0) }),
                                   (.bidRequest, { SendNotice.prebid(bidders: ["a"], mode: $0) }),
                                   (.userSync, { SendNotice.sync(startURL: "https://ssp.example/", mode: $0) })] as [(TrackerCategory, (SessionMode) -> SendNotice)] {
            for mode in SessionMode.allCases {
                let action = DispatchPolicy.action(for: category, isScript: false, mode: mode == .real ? .real : .simulated, offline: mode == .offline)
                var sends = false
                if case .send = action { sends = true }
                #expect((notice(mode).effect == .sends) == sends, "\(category) in \(mode)")
            }
        }
    }
}
