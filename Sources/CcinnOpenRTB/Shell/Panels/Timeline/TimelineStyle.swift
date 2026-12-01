import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// The timeline's colours, symbols and column widths.
enum TimelineStyle {
    static let gutter: CGFloat = 12
    /// `+59.99 s`.
    static let timeWidth: CGFloat = 50
    static let railWidth: CGFloat = 18
    static let spacing: CGFloat = 8

    static func category(of event: AdLifecycleEvent) -> TrackerCategory {
        switch event {
        case .won: .win
        case .rendered, .video(.creativeView, _): .impression
        case .viewable, .videoViewability: .viewability
        case .video, .companionView, .iconView, .closed: .event
        case .click, .videoClick, .companionClick, .iconClick: .click
        case .loss: .loss
        case .error: .error
        case .verificationNotExecuted: .verification
        }
    }

    static func symbol(for entry: LifecycleLogEntry) -> String {
        switch entry.outcome {
        case .note: "circle.fill"
        case .notRendered: "xmark.octagon.fill"
        case .waiting: "hourglass"
        case .ignored: "minus.circle"
        case .alreadyFired: "arrow.counterclockwise.circle"
        case .contradictsOutcome: "exclamationmark.triangle.fill"
        case .fired:
            switch entry.event {
            case .closed?: "xmark.circle"
            case let event?: Theme.icon(for: category(of: event))
            case nil: Theme.icon(for: entry.requests.first?.category ?? .content)
            }
        }
    }

    static func color(for entry: LifecycleLogEntry) -> Color {
        switch entry.outcome {
        case .note: Color.secondary.opacity(0.45)
        case .notRendered, .contradictsOutcome: failure
        case .waiting, .ignored, .alreadyFired: warning
        case .fired:
            if let event = entry.event { Theme.color(for: category(of: event)) } else { Theme.color(for: entry.requests.first?.category ?? .content) }
        }
    }

    static func color(for kind: RequestOutcome.Kind) -> Color {
        switch kind {
        case .recorded: Theme.color(for: NetworkDelivery.simulated)
        case .opened: Theme.color(for: .navigation)
        case .pending: Color(nsColor: .adaptive(light: .hex(0x1D4ED8), dark: .hex(0x93C5FD)))
        case .loaded: Theme.color(for: NetworkDelivery.local)
        case .sent: success
        case .withheld: warning
        case .failed: failure
        }
    }

    static func symbol(for kind: RequestOutcome.Kind) -> String {
        switch kind {
        case .recorded: "circle.dashed"
        case .opened: "arrow.up.forward.app"
        case .loaded: "arrow.down.circle"
        case .pending: "ellipsis.circle"
        case .sent: "checkmark.circle"
        case .withheld: "nosign"
        case .failed: "xmark.circle"
        }
    }

    static let success = Color(nsColor: .adaptive(light: .hex(0x15803D), dark: .hex(0x4ADE80)))
    static let warning = Color(nsColor: .adaptive(light: .hex(0xB45309), dark: .hex(0xFBBF24)))
    static let failure = Color(nsColor: .adaptive(light: .hex(0xDC2626), dark: .hex(0xF87171)))

}

/// A vertical line through a row's height with the row's symbol on it.
struct TimelineRail: View {
    let symbol: String
    let color: Color
    var isQuiet = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: isQuiet ? 5 : 12, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: TimelineStyle.railWidth, height: 16)
            // The line passes behind the symbol, not through it.
            .background(Circle().fill(Color(nsColor: .textBackgroundColor)).padding(isQuiet ? 3 : 0))
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Rectangle().fill(Color.secondary.opacity(0.22)).frame(width: 1))
            .accessibilityHidden(true)
    }
}

/// A filled triangle that turns down when what it belongs to is open.
struct DisclosureMark: View {
    let isOpen: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .frame(width: 10)
            .accessibilityHidden(true)
    }
}
