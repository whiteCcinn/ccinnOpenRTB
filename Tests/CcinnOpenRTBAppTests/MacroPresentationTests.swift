import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// What the Macros pane says about a value is what the trackers get (`MacroSettings.context`).
@Suite("Macros pane")
struct MacroPresentationTests {
    private static let device = DeviceCatalog.defaultDevice

    private static var candidate: AdCandidate {
        var candidate = Fixtures.candidate(.html("<div/>"))
        candidate.customMacros = ["CAMPAIGN": "spring", "TIER": "gold"]
        return candidate
    }

    private static func input(requestDomain: String? = nil, requestID: String? = nil) -> ParsedInput {
        var input = Fixtures.input([candidate])
        if requestDomain != nil || requestID != nil {
            var request = BidRequestSummary(id: requestID ?? "", impressions: [])
            request.domain = requestDomain
            input.request = request
        }
        return input
    }

    private func shown(_ macros: MacroSettings = MacroSettings(), input: ParsedInput = input()) -> MacroPresentation {
        MacroPresentation(macros, candidate: Self.candidate, input: input, device: Self.device)
    }

    private func context(_ macros: MacroSettings, input: ParsedInput = input()) -> MacroContext {
        macros.context(candidate: Self.candidate, input: input, device: Self.device, playerSize: CGSize(width: 320, height: 50), transactionID: "t")
    }

    @Test func aNewWindowHasOnlyDefaults() {
        let shown = shown()
        #expect(shown.changeCount == 0 && shown.addedEntryCount == 0)
        #expect(shown.clearingPrice == .init(defaultValue: "2.50", origin: "The bid’s price", isChanged: false))
        #expect(shown.auctionID.defaultValue == "auction-1" && shown.auctionID.note == "The response’s id")
        #expect(shown.seatID.defaultValue == "seat-a")
        #expect(shown.encryptedPrice.defaultValue == nil && shown.minimumToWin.defaultValue == nil)
        #expect(shown.requestValues.allSatisfy { $0.status == .unchanged } && shown.removedDefaults.isEmpty)
        #expect(shown.bidMacros.map(\.key) == ["CAMPAIGN", "TIER"])
        // The defaults shown are the values substituted.
        let context = context(MacroSettings())
        #expect(shown.clearingPrice.defaultValue == context.price.map(InputSummary.price))
        #expect(shown.auctionID.defaultValue == context.auctionID && shown.seatID.defaultValue == context.seatID)
        #expect(context.encryptedPrice == nil && context.minimumToWin == nil)
        for macro in shown.bidMacros { #expect(context.custom[macro.key] == macro.value) }
    }

    @Test func theRequestsIDWins() {
        let input = Self.input(requestID: "req-9")
        #expect(shown(input: input).auctionID.defaultValue == "req-9" && shown(input: input).auctionID.note == "The bid request’s id")
        #expect(context(MacroSettings(), input: input).auctionID == "req-9")
        let empty = Self.input(requestID: "")
        #expect(shown(input: empty).auctionID.defaultValue == "auction-1" && context(MacroSettings(), input: empty).auctionID == "auction-1")
    }

    @Test func whatIsTypedIsMarkedAndSaysItsDefault() {
        var macros = MacroSettings()
        macros.clearingPrice = "1,25"
        macros.seatID = "seat-z"
        macros.deterministic = true
        let shown = shown(macros)
        #expect(shown.clearingPrice.isChanged && shown.clearingPrice.note == "Changed · default: 2.50, the bid’s price")
        #expect(shown.seatID.note == "Changed · default: seat-a, the bid’s seat")
        #expect(!shown.auctionID.isChanged)
        #expect(shown.changeCount == 3)
        let context = context(macros)
        #expect(context.price == 1.25 && context.seatID == "seat-z")
    }

    @Test(arguments: ["abc", "-1", "nan", "inf"])
    func aPriceThatIsNoneIsNotUsed(text: String) {
        var macros = MacroSettings()
        macros.clearingPrice = text
        macros.minimumToWin = text
        let shown = shown(macros)
        #expect(shown.clearingPrice.problem != nil && shown.minimumToWin.problem != nil)
        #expect(context(macros).price == 2.5 && context(macros).minimumToWin == nil)
    }

    @Test func anEncryptedPriceReplacesTheClearingPrice() {
        var macros = MacroSettings()
        macros.encryptedPrice = "AbC=="
        #expect(shown(macros).clearingPrice.problem?.contains("encrypted") == true)
        #expect(shown(macros).encryptedPrice.isChanged)
        #expect(context(macros).encryptedPrice == "AbC==")
    }

    /// Every status of a request value, and whether the value is in use, against what is substituted.
    @Test func requestValuesSayWhoWins() throws {
        var macros = MacroSettings()
        let domain = try #require(macros.requestValues.firstIndex { $0.key == "[DOMAIN]" })
        macros.requestValues[domain].value = "typed.example"
        macros.requestValues.append(MacroEntry(key: "CONTENTID", value: "c-1"))
        macros.requestValues.append(MacroEntry(key: "[STOREURL]", value: ""))
        macros.requestValues.append(MacroEntry(key: "[REGULATIONS]", value: " , "))
        macros.requestValues.append(MacroEntry(key: "[CONTENTID]", value: "c-2"))

        let typed = shown(macros)
        func status(_ index: Int) -> MacroPresentation.Entry.Status { typed.requestValues[index].status }
        #expect(status(domain) == .changed(defaultValue: "news.example.com"))
        let added = MacroSettings.defaultRequestValues.count
        #expect(status(added) == .shadowed && status(added + 1) == .unused && status(added + 2) == .unused && status(added + 3) == .added)
        let used = context(macros)
        #expect(used.custom["[DOMAIN]"] == "typed.example" && used.custom["[CONTENTID]"] == "c-2")
        #expect(used.custom["[STOREURL]"] == nil && used.customLists["[REGULATIONS]"] == nil)
        #expect(typed.changeCount == 5 && typed.addedEntryCount == 4)

        let requested = Self.input(requestDomain: "asked.example")
        let overruled = MacroPresentation(macros, candidate: Self.candidate, input: requested, device: Self.device)
        #expect(overruled.requestValues[domain].status == .overruled(byRequest: "asked.example") && !overruled.requestValues[domain].isInUse)
        #expect(overruled.requestValues[domain].isInVain, "typed for nothing")
        #expect(context(macros, input: requested).custom["[DOMAIN]"] == "asked.example")
        // A default the request replaces is no change, and no mistake.
        let untouched = shown(input: requested)
        #expect(untouched.changeCount == 0 && !untouched.requestValues[domain].isInVain)
        #expect(untouched.requestValues[domain].note == "From the pasted request: asked.example")
    }

    @Test func aRemovedDefaultIsOfferedBack() {
        var macros = MacroSettings()
        macros.requestValues.removeAll { $0.key == "[IFA]" }
        let shown = shown(macros)
        #expect(shown.removedDefaults.map(\.key) == ["[IFA]"] && shown.changeCount == 1 && shown.addedEntryCount == 0)
    }

    @Test func customMacrosOverTheBids() {
        var macros = MacroSettings()
        macros.customMacros = [MacroEntry(key: "${CAMPAIGN}", value: "summer"), MacroEntry(key: "MINE", value: "1"), MacroEntry(key: " ", value: "x"),
                               MacroEntry(key: "MINE", value: "2")]
        let shown = shown(macros)
        #expect(shown.customMacros.map(\.status) == [.overridesBid(value: "spring"), .shadowed, .unused, .added])
        #expect(shown.bidMacros.map(\.key) == ["TIER"], "a macro typed over is the bid's no more")
        let context = context(macros)
        #expect(context.custom["CAMPAIGN"] == "summer" && context.custom["MINE"] == "2" && context.custom["TIER"] == "gold")
    }

    /// Without a bid there is nothing to take a default from, and nothing to crash on.
    @Test func withoutABid() {
        let shown = MacroPresentation(MacroSettings(), candidate: nil, input: ParsedInput(kind: .empty), device: Self.device)
        #expect(shown.clearingPrice.defaultValue == nil && shown.clearingPrice.note == "No bid is selected")
        #expect(shown.changeCount == 0 && shown.bidMacros.isEmpty)
    }

    @Test func resetAllIsANewWindows() {
        #expect(MacroSettings() == MacroSettings(), "the default entries keep their identity, so a reset is no change of rows")
    }
}
