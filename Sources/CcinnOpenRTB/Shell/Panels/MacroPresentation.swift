import Foundation
import RTBKit

/// What the Macros pane says about its values: which are defaults, which the user changed, and where each comes from
/// (pure). What it calls the value in use is what `MacroSettings.context` substitutes.
struct MacroPresentation: Equatable {
    /// A value typed over a default.
    struct Field: Equatable {
        /// What is substituted while nothing is typed; `nil`: nothing is.
        var defaultValue: String?
        /// Where the default comes from.
        var origin: String
        var isChanged: Bool
        /// Why what was typed is not used.
        var problem: String?

        /// The line under the value.
        var note: String {
            if let problem { return problem }
            guard isChanged else { return origin }
            return "Changed · default: " + (defaultValue.map { "\($0), \(Self.lowercasedFirst(origin))" } ?? "none")
        }

        private static func lowercasedFirst(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }
    }

    /// One row of a list of macros.
    struct Entry: Equatable {
        enum Status: Equatable {
            /// The simulator's own default.
            case unchanged
            case changed(defaultValue: String)
            case added
            /// Used by nothing: no key, or no value.
            case unused
            /// The pasted request says this one, whatever is typed here.
            case overruled(byRequest: String)
            /// Typed over the bid's own `bid.macro` value.
            case overridesBid(value: String)
            /// A later row has the same key.
            case shadowed
        }

        var status: Status
        /// It is not what a new window has.
        var isChanged: Bool

        var note: String {
            switch status {
            case .unchanged: "The simulator’s default"
            case let .changed(value): "Changed · default: \(Self.short(value))"
            case .added: "Added"
            case .unused: "Not used: it needs a key and a value"
            case let .overruled(value): (isChanged ? "Not used: the pasted request says " : "From the pasted request: ") + Self.short(value)
            case let .overridesBid(value): "Changed · the bid says \(Self.short(value))"
            case .shadowed: "Not used: a later row has the same key"
            }
        }

        /// The value typed is the one substituted.
        var isInUse: Bool {
            switch status {
            case .unchanged, .changed, .added, .overridesBid: true
            case .unused, .overruled, .shadowed: false
            }
        }

        /// What was typed does nothing.
        var isInVain: Bool { isChanged && !isInUse }

        private static let shownCharacters = 60

        private static func short(_ value: String) -> String {
            value.isEmpty ? "nothing" : value.count > shownCharacters ? value.prefix(shownCharacters) + "…" : value
        }
    }

    var clearingPrice: Field
    var encryptedPrice: Field
    var minimumToWin: Field
    var auctionID: Field
    var seatID: Field
    var lossReason: Field
    var requestValues: [Entry]
    var customMacros: [Entry]
    /// The bid's own `bid.macro` values that nothing here replaces.
    var bidMacros: [MacroEntry]
    /// Default request values that were removed.
    var removedDefaults: [MacroEntry]
    /// How many things differ from a new window's.
    var changeCount: Int

    var addedEntryCount: Int
}

// MARK: - From the session

extension MacroPresentation {
    init(_ macros: MacroSettings, candidate: AdCandidate?, input: ParsedInput, device: DeviceProfile) {
        clearingPrice = Self.price(macros.clearingPrice, default: candidate.map { InputSummary.price($0.price) },
                                   origin: candidate == nil ? Self.noBid : "The bid’s price")
        if clearingPrice.problem == nil, !Self.trimmed(macros.encryptedPrice).isEmpty {
            clearingPrice.problem = "Not used in ${AUCTION_PRICE}: the encrypted price is"
        }
        encryptedPrice = Self.text(macros.encryptedPrice, default: nil, origin: "The clearing price is sent as it is")
        minimumToWin = Self.price(macros.minimumToWin, default: nil, origin: "The macro stays as written")
        let requestID = Self.nonEmpty(input.request?.id)
        auctionID = Self.text(macros.auctionID, default: requestID ?? Self.nonEmpty(input.responseID),
                              origin: requestID != nil ? "The bid request’s id" : candidate == nil ? Self.noBid : "The response’s id")
        seatID = Self.text(macros.seatID, default: Self.nonEmpty(candidate?.seat), origin: candidate == nil ? Self.noBid : "The bid’s seat")
        lossReason = Field(defaultValue: "\(LossReason.lostToHigherBid.code) · \(LossReason.lostToHigherBid.title)", origin: "The default",
                           isChanged: macros.lossReason != .lostToHigherBid)

        let requested = Self.requestSupplied(candidate: candidate, input: input, device: device)
        requestValues = Self.requestEntries(macros.requestValues, requested: requested)
        customMacros = Self.customEntries(macros.customMacros, bid: candidate?.customMacros ?? [:])
        let typed = Set(zip(macros.customMacros, customMacros).filter { $0.1.isInUse }.map { MacroSettings.plainKey(Self.trimmed($0.0.key)) })
        bidMacros = (candidate?.customMacros ?? [:]).filter { !typed.contains($0.key) }.sorted { $0.key < $1.key }
            .map { MacroEntry(key: $0.key, value: $0.value) }
        let keys = Set(macros.requestValues.map { MacroSettings.bracketedKey(Self.trimmed($0.key)) })
        removedDefaults = MacroSettings.defaultRequestValues.filter { !keys.contains($0.key) }

        let fields = [clearingPrice, encryptedPrice, minimumToWin, auctionID, seatID, lossReason].filter(\.isChanged).count
        let options = [macros.exchangeSendsWinNotice != MacroSettings().exchangeSendsWinNotice, macros.deterministic].filter { $0 }.count
        changeCount = fields + options + (requestValues + customMacros).filter(\.isChanged).count + removedDefaults.count
        let defaultKeys = Set(MacroSettings.defaultRequestValues.map(\.key))
        addedEntryCount = macros.customMacros.count
            + macros.requestValues.filter { !defaultKeys.contains(MacroSettings.bracketedKey(Self.trimmed($0.key))) }.count
    }

    private static let noBid = "No bid is selected"

    private static func nonEmpty(_ text: String?) -> String? { text?.isEmpty == false ? text : nil }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespaces) }

    private static func text(_ typed: String, default defaultValue: String?, origin: String) -> Field {
        Field(defaultValue: defaultValue, origin: origin, isChanged: !trimmed(typed).isEmpty)
    }

    private static func price(_ typed: String, default defaultValue: String?, origin: String) -> Field {
        var field = text(typed, default: defaultValue, origin: origin)
        if field.isChanged, MacroSettings.price(typed) == nil { field.problem = "Not used: not a non-negative number" }
        return field
    }

    /// The bracketed macros the pasted request fills, as `MacroSettings.overlay` tells them: by what differs without it.
    private static func requestSupplied(candidate: AdCandidate?, input: ParsedInput, device: DeviceProfile) -> [String: String] {
        guard let candidate, let request = input.request else { return [:] }
        func defaults(_ request: BidRequestSummary?) -> MacroContext {
            MacroContext.simulatorDefaults(candidate: candidate, request: request, device: device, responseID: input.responseID,
                                           responseBidID: input.bidResponseID)
        }
        let base = defaults(request)
        let without = defaults(nil)
        var supplied: [String: String] = [:]
        for (key, value) in base.custom where value != without.custom[key] { supplied[key] = value }
        for (key, items) in base.customLists where items != without.customLists[key] { supplied[key] = items.joined(separator: ",") }
        return supplied
    }

    private static func requestEntries(_ entries: [MacroEntry], requested: [String: String]) -> [Entry] {
        let defaults = Dictionary(MacroSettings.defaultRequestValues.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        return entries.enumerated().map { index, entry in
            let key = trimmed(entry.key)
            let bracketed = MacroSettings.bracketedKey(key)
            let isChanged = defaults[bracketed] != entry.value
            let isEmptyList = MacroSettings.listMacroKeys.contains(bracketed) && MacroSettings.listItems(entry.value).isEmpty
            guard !key.isEmpty, !entry.value.isEmpty, !isEmptyList else { return Entry(status: .unused, isChanged: true) }
            if let value = requested[bracketed] { return Entry(status: .overruled(byRequest: value), isChanged: isChanged) }
            let isShadowed = entries.dropFirst(index + 1).contains { !$0.value.isEmpty && MacroSettings.bracketedKey(trimmed($0.key)) == bracketed }
            if isShadowed { return Entry(status: .shadowed, isChanged: isChanged) }
            guard let value = defaults[bracketed] else { return Entry(status: .added, isChanged: true) }
            return Entry(status: isChanged ? .changed(defaultValue: value) : .unchanged, isChanged: isChanged)
        }
    }

    private static func customEntries(_ entries: [MacroEntry], bid: [String: String]) -> [Entry] {
        entries.enumerated().map { index, entry in
            let key = trimmed(entry.key)
            guard !key.isEmpty else { return Entry(status: .unused, isChanged: true) }
            let plain = MacroSettings.plainKey(key)
            if entries.dropFirst(index + 1).contains(where: { MacroSettings.plainKey(trimmed($0.key)) == plain }) { return Entry(status: .shadowed, isChanged: true) }
            return Entry(status: bid[plain].map { .overridesBid(value: $0) } ?? .added, isChanged: true)
        }
    }
}

extension MacroSettings {
    /// `entry` as it is in a new window, when there is one.
    static func defaultRequestValue(for entry: MacroEntry) -> String? {
        let key = bracketedKey(entry.key.trimmingCharacters(in: .whitespaces))
        return defaultRequestValues.first { $0.key == key }?.value
    }
}
