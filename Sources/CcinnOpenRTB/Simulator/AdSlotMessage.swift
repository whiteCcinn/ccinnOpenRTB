import CoreGraphics
import RTBKit

/// What an ad slot without an ad says, and what can be done about it (pure).
struct AdSlotMessage: Equatable {
    enum Action: Equatable {
        case render
        case renderAgain
        /// Opens the Real-mode confirmation: switches nothing by itself.
        case askForRealMode
    }

    /// What the slot knows of the session.
    struct Context: Equatable {
        var phase: RenderPhase = .idle
        var format: AdFormat?
        var input: InputKind = .empty
        var isParsing = false
        /// There is a bid to render.
        var hasBid = false
        var mode: SessionMode = .simulated
    }

    var message: SimulatorMessage
    /// A short fact about the slot beside its title (`402 × 778`).
    var fact: String?
    var action: Action?
    /// The whole slot is the button; otherwise only the button in it is.
    var fillsSlot = false

    init(_ context: Context, size: CGSize) {
        switch context.phase {
        case .idle:
            self = Self.idle(context, size: size)
        case let .preparing(step):
            message = SimulatorMessage(symbol: "hourglass", title: step, isBusy: true)
        case .ready:
            message = SimulatorMessage(symbol: "xmark.rectangle", title: "The ad is gone", detail: "Render it again to bring it back.", tone: .quiet)
            action = context.hasBid ? .renderAgain : nil
        case let .noBid(reason):
            let why = reason.map { "\(NoBidReason.title(for: $0)) (nbr \($0))" }
            message = SimulatorMessage(symbol: "nosign", title: "No bid", detail: why ?? "The response has no bid.", tone: .quiet)
        case let .needsRealMode(reason):
            message = SimulatorMessage(symbol: "lock.shield", title: "Markup comes from the win notice", detail: Self.bounded(reason), tone: .attention)
            action = context.mode == .real ? .renderAgain : .askForRealMode
        case let .failed(reason):
            message = SimulatorMessage(symbol: "exclamationmark.triangle", title: "Could not render", detail: Self.bounded(reason), tone: .failure)
            action = context.hasBid ? .renderAgain : nil
        case let .lost(reason):
            message = SimulatorMessage(symbol: "flag.slash", title: "Lost the auction", detail: "\(reason.title) (loss reason \(reason.code))",
                                       tone: .attention)
            action = context.hasBid ? .renderAgain : nil
        }
    }

    private init(message: SimulatorMessage, fact: String?, action: Action?) {
        self.message = message
        self.fact = fact
        self.action = action
        fillsSlot = action != nil
    }

    private static func idle(_ context: Context, size: CGSize) -> AdSlotMessage {
        func slot(_ detail: String, action: Action? = nil) -> AdSlotMessage {
            AdSlotMessage(message: SimulatorMessage(symbol: symbol(for: context.format), title: "Ad slot", detail: detail),
                          fact: AdSlotPlaceholder.sizeText(size), action: action)
        }
        // A bid that is being replaced by what was just pasted is not the bid to render.
        if context.isParsing { return slot("Reading the response…") }
        if context.hasBid { return slot("The selected bid is not on the device yet.", action: .render) }
        switch context.input {
        case .empty: return slot("Paste a bid response, or pick a sample.")
        case .invalid: return slot("The response cannot be read: see its issues.")
        case .bidResponse: return slot("The response has no bid to render.")
        case .nativeMarkup, .vastMarkup, .vastURL, .htmlMarkup: return slot("There is nothing to render in the response.")
        }
    }

    /// A card's worth of a reason; the Log has all of it.
    static let reasonLimit = 280

    private static func bounded(_ reason: String) -> String {
        reason.count > reasonLimit ? reason.prefix(reasonLimit) + "…" : reason
    }

    private static func symbol(for format: AdFormat?) -> String {
        switch format {
        case .video?: "play.rectangle"
        case .audio?: "waveform"
        case .native?: "rectangle.grid.1x2"
        case .banner?, nil: "rectangle.dashed"
        }
    }
}

extension AdSlotMessage.Action {
    /// - Parameter isShort: there is room for a word or two only.
    func title(in mode: SessionMode, isShort: Bool) -> String {
        switch self {
        case .askForRealMode: return isShort ? "Real…" : "Switch to Real…"
        case .render, .renderAgain:
            let title = self == .render ? "Render" : "Render again"
            // A press here sends them: the button says so, not only the mode switch.
            if mode == .real { return isShort ? "Render (Real)" : title + " · sends trackers" }
            return isShort ? "Render" : title
        }
    }

    /// The press sends trackers.
    func isReal(in mode: SessionMode) -> Bool { mode == .real && self != .askForRealMode }
}

/// OpenRTB no-bid reason codes (OpenRTB 2.5 §5.24).
enum NoBidReason {
    static func title(for code: Int) -> String {
        switch code {
        case 0: "Unknown error"
        case 1: "Technical error"
        case 2: "Invalid request"
        case 3: "Known web spider"
        case 4: "Suspected non-human traffic"
        case 5: "Cloud, data center or proxy IP"
        case 6: "Unsupported device"
        case 7: "Blocked publisher or site"
        case 8: "Unmatched user"
        case 9: "Daily reader cap met"
        case 10: "Daily domain cap met"
        default: "Exchange-specific reason"
        }
    }
}
