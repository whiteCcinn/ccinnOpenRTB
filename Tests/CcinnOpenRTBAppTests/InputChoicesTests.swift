import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// The live kit, a transport that counts, and no parse delay.
@MainActor
struct InputSession {
    let session: AdSession
    let transport = CountingTransport()

    init() {
        session = AdSession(services: .live, monitor: NetworkMonitor(transport: transport, publishInterval: .zero), clock: ManualSessionClock(),
                            browser: RecordingBrowser(), opensClickThroughs: { false }, parseDebounce: .zero, makeOMRunner: { _ in FakeOMRunner() })
    }

    func paste(_ text: String, request: String = "") async {
        if session.requestText != request { session.requestText = request }
        session.responseText = text
        await session.parseNow()
    }

    /// Waits until the parse a choice started is applied.
    func parsed(where condition: (ParsedInput) -> Bool) async -> Bool {
        await Wait.until(timeout: .seconds(60)) { !session.isParsing && condition(session.parsed) }
    }

    func rendered() async -> Bool {
        await Wait.until(timeout: .seconds(60)) { session.phase == .ready }
    }
}

enum InputTexts {
    static let vast = #"<VAST version="3.0"><Ad id="1"><InLine><AdSystem>A</AdSystem><AdTitle>T</AdTitle><Impression>https://t.example/imp</Impression></InLine></Ad></VAST>"#
    static let native = #"{"native":{"assets":[{"id":1,"title":{"text":"Hi"}}],"link":{"url":"https://x.example"}}}"#

    static func bid(_ id: String, mtype: Int = 1, adm: String = "<p>x</p>", impID: String = "1", price: String = "1.50") -> String {
        #"{"id":""# + id + #"","impid":""# + impID + #"","price":"# + price + #","mtype":"# + String(mtype) + #","w":320,"h":50,"adm":"#
            + JSONValue.string(adm).serialized() + "}"
    }

    static func response(_ bids: String..., id: String = "r1") -> String {
        #"{"id":""# + id + #"","cur":"EUR","seatbid":[{"seat":"dsp","bid":["# + bids.joined(separator: ",") + "]}]}"
    }
}

@MainActor
@Suite("What the user chose about the input")
struct InputChoicesTests {
    private func issue(_ code: String, _ session: AdSession) -> ValidationIssue? { session.issues.first { $0.code == code } }

    // MARK: Recovery

    @Test func aFoundResponseIsReadOnlyWhenChosen() async throws {
        let input = InputSession()
        let session = input.session
        await input.paste(#"{"data":"# + InputTexts.response(InputTexts.bid("b1")) + "}")
        #expect(session.parsed.candidates.isEmpty && session.selectedCandidateID == nil)
        let offer = try #require(session.parsed.recoveries.first)
        #expect(offer.actionTitle == "Use the response found at /data")
        session.render()
        #expect(session.phase != .ready)

        session.use(offer)
        #expect(await input.parsed { $0.candidates.count == 1 })
        #expect(session.selectedCandidate?.bidID == "b1" && session.parsed.currency == "EUR")
        #expect(issue("input.recovered", session)?.severity == .info)
        // Nothing was rendered by choosing it, and nothing sent.
        #expect(session.phase != .ready && input.transport.requests.isEmpty)
        session.render()
        #expect(await input.rendered())

        // Back to the whole input.
        session.use(nil)
        #expect(await input.parsed { $0.candidates.isEmpty })
        #expect(issue("input.recovered", session) == nil && session.parsed.recoveries == [offer])
    }

    @Test func anotherFindCanBeChosenAndAnEditForgetsTheChoice() async throws {
        let input = InputSession()
        let session = input.session
        let two = "[" + InputTexts.response(InputTexts.bid("b1")) + "," + InputTexts.response(InputTexts.bid("b2"), id: "r2") + "]"
        await input.paste(two)
        let offers = session.parsed.recoveries
        #expect(offers.map(\.place) == ["/0", "/1"])
        session.use(offers[1])
        #expect(await input.parsed { $0.responseID == "r2" })
        #expect(session.parsed.recoveries == offers)
        session.use(offers[0])
        #expect(await input.parsed { $0.responseID == "r1" })
        // The request is not the text it was chosen in.
        session.requestText = #"{"id":"r1","imp":[{"id":"1","banner":{"w":320,"h":50}}]}"#
        await session.parseNow()
        #expect(session.parsed.responseID == "r1" && session.parsed.request?.id == "r1")
        // An edit of the response is another input.
        session.responseText += " "
        await session.parseNow()
        #expect(session.inputChoices == InputChoices() && session.parsed.candidates.isEmpty && session.parsed.recoveries.count == 2)
    }

    /// An earlier input's ad on the device, with the same candidate id: neither a paste nor a choice renders over it,
    /// although the new bid suggests another placement.
    @Test func neitherAPasteNorAChoiceRendersOverAnEarlierAd() async throws {
        let input = InputSession()
        let session = input.session
        let video = InputTexts.response(InputTexts.bid("v", mtype: 2, adm: InputTexts.vast), id: "r2")
        for text in [video, #"{"data":"# + video + "}"] {
            await input.paste(InputTexts.response(InputTexts.bid("b1")))
            session.render()
            #expect(await input.rendered())
            let renders = session.lifecycleLog.filter { $0.label.hasPrefix("render bid") }.count
            await input.paste(text)
            if let offer = session.parsed.recoveries.first { session.use(offer) }
            #expect(await input.parsed { $0.responseID == "r2" })
            #expect(session.selectedCandidateID == "0.0" && session.placement != .inlineBanner)
            try await Task.sleep(for: .milliseconds(30))
            #expect(session.lifecycleLog.filter { $0.label.hasPrefix("render bid") }.count == renders, "\(text.prefix(12))")
            #expect(session.prepared == nil || session.renderIsStale)
        }
    }

    /// A stale offer (of a text that was replaced meanwhile) reads nothing.
    @Test func anOfferOfAnotherTextIsRefused() async throws {
        let input = InputSession()
        let session = input.session
        await input.paste(#"{"data":"# + InputTexts.response(InputTexts.bid("b1")) + "}")
        let offer = try #require(session.parsed.recoveries.first)
        session.responseText = "{}"
        session.use(offer) // still parsing the new text
        #expect(session.inputChoices.recovery == nil)
        await session.parseNow()
        session.use(offer)
        #expect(session.inputChoices.recovery == nil)
    }

    @Test func aBidRequestMovesToTheRequestField() async throws {
        let input = InputSession()
        let session = input.session
        let request = #"{"id":"q1","imp":[{"id":"1","banner":{"w":320,"h":50}}]}"#
        await input.paste(request)
        session.choose(try #require(session.parsed.recoveries.first))
        #expect(session.requestText == request && session.responseText.isEmpty)
        await session.parseNow()
        #expect(session.parsed.kind == .empty && session.parsed.request?.id == "q1")

        // Next to a response it is copied, and the response can still be chosen.
        let exchange = #"{"request":"# + request + #","response":"# + InputTexts.response(InputTexts.bid("b1")) + "}"
        await input.paste(exchange)
        let offers = session.parsed.recoveries
        #expect(offers.map(\.content) == [.bidRequest, .bidResponse])
        session.choose(offers[0])
        #expect(session.responseText == exchange && session.requestText == request)
        await session.parseNow()
        session.choose(try #require(session.parsed.recoveries.last))
        #expect(await input.parsed { $0.candidates.count == 1 && $0.request?.id == "q1" })
    }

    // MARK: Reading a bid as what it is

    @Test func aWrongMtypeIsRenderedAsItSaysUntilTheUserSaysOtherwise() async throws {
        let input = InputSession()
        let session = input.session
        await input.paste(InputTexts.response(InputTexts.bid("b1", mtype: 1, adm: InputTexts.vast)))
        let says = try #require(session.selectedCandidate)
        #expect(says.format == .banner && says.apparentMarkup == .vast)
        #expect(session.placement == .inlineBanner)
        session.render()
        #expect(await input.rendered())
        #expect(session.prepared?.candidate.markup == .html(InputTexts.vast) && !session.isVAST)

        session.render(as: .vast)
        #expect(await input.rendered())
        #expect(session.isVAST && session.selectedCandidate?.format == .video)
        #expect(session.placement != .inlineBanner, "a video is not shown in a banner's place")
        #expect(session.reading(of: says) == .vast)
        // Once: one play more, not one per placement change.
        #expect(session.replay == 1)
        #expect(session.lifecycleLog.filter { $0.label.hasPrefix("render bid") }.count == 2)
        #expect(session.lifecycleLog.contains { $0.label.contains("as VAST (not what the bid says)") })
        // The response itself is not changed, and its warning stays.
        #expect(session.parsed.candidates.first?.format == .banner && issue("openrtb.bid.markup.mismatch", session) != nil)

        session.render(as: nil)
        #expect(await input.rendered())
        #expect(session.prepared?.candidate.markup == .html(InputTexts.vast) && session.placement == .inlineBanner && session.inputChoices == InputChoices())
        #expect(input.transport.requests.isEmpty)
    }

    @Test func itIsPerBidAndGoesWithTheInput() async throws {
        let input = InputSession()
        let session = input.session
        let text = InputTexts.response(InputTexts.bid("b1", adm: InputTexts.vast), InputTexts.bid("b2", adm: InputTexts.vast))
        await input.paste(text)
        session.render(as: .vast)
        #expect(session.selectedCandidate?.format == .video)
        session.selectedCandidateID = "0.1"
        #expect(session.selectedCandidate?.format == .banner)
        session.selectedCandidateID = "0.0"
        #expect(session.selectedCandidate?.format == .video)
        // The request is part of the input (its impressions say what the bids are); so is the response.
        session.requestText = #"{"id":"r1","imp":[{"id":"1","banner":{}}]}"#
        await session.parseNow()
        #expect(session.inputChoices == InputChoices() && session.selectedCandidate?.format == .banner)
        session.render(as: .vast)
        session.responseText = text + "\n"
        await session.parseNow()
        #expect(session.inputChoices == InputChoices() && session.selectedCandidate?.format == .banner)
        #expect(session.renderIsStale || session.phase != .ready)
    }

    @Test func everyReadingRenders() async throws {
        let input = InputSession()
        let session = input.session
        for (mtype, adm, reading) in [(2, "<div>x</div>", ApparentMarkup.html), (1, InputTexts.native, .native), (4, InputTexts.vast, .vast)] {
            await input.paste(InputTexts.response(InputTexts.bid("b", mtype: mtype, adm: adm)))
            #expect(session.selectedCandidate?.apparentMarkup == reading)
            session.render(as: reading)
            #expect(await input.rendered(), "\(reading)")
            #expect(session.prepared?.native != nil || reading != .native)
        }
        #expect(input.transport.requests.isEmpty)
    }

    /// Real mode: choosing a reading is an explicit Render, like any other; without it nothing changes on the device.
    @Test func inRealModeNothingIsSentWithoutTheClick() async throws {
        let input = InputSession()
        let session = input.session
        await input.paste(InputTexts.response(InputTexts.bid("b1", adm: InputTexts.vast)))
        session.requestRealMode()
        session.confirmRealMode(try #require(session.realModeConfirmation))
        #expect(session.mode == .real)
        session.requestText = #"{"id":"r1","imp":[{"id":"1","banner":{}}]}"#
        await session.parseNow()
        #expect(session.phase == .idle && input.transport.requests.isEmpty)
    }
}
