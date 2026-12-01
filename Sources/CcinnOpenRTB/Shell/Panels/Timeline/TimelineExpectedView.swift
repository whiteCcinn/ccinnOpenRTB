import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// What a play has not fired: not yet, only if something happens, and what cannot happen here.
struct TimelineExpectedView: View {
    let playID: Int
    let list: ExpectedList
    let model: TimelineViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ExpectedList.Group.allCases, id: \.self) { group($0, list.items($0)) }
            if list.omitted > 0 {
                Text("\(list.omitted) more events are not listed").font(.caption).foregroundStyle(.secondary).padding(.vertical, 4)
            }
        }
        .padding(.leading, TimelineStyle.gutter + TimelineStyle.timeWidth + TimelineStyle.spacing)
        .padding(.trailing, TimelineStyle.gutter)
        .padding(.bottom, 10)
    }

    @ViewBuilder private func group(_ kind: ExpectedList.Group, _ items: [ExpectedList.Item]) -> some View {
        if !items.isEmpty {
            let isOpen = model.isOpen(kind, in: playID)
            Button { model.toggle(kind, in: playID) } label: {
                ExpectedGroupTitle(title: list.title(of: kind), help: list.help(for: kind), count: items.count, isOpen: isOpen)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(list.title(of: kind)), \(items.count)")
            .accessibilityHint(isOpen ? "Closes the list" : "Opens the list")
            if isOpen {
                ForEach(items) { item in
                    ExpectedItemView(item: item, kind: kind, hasEnded: list.hasEnded, isOpen: model.isOpen(item.id, in: playID)) {
                        model.toggle(item.id, in: playID)
                    }
                }
            }
        }
    }
}

private struct ExpectedGroupTitle: View {
    let title: String
    let help: String
    let count: Int
    let isOpen: Bool

    var body: some View {
        HStack(spacing: TimelineStyle.spacing) {
            DisclosureMark(isOpen: isOpen).frame(width: TimelineStyle.railWidth)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            Text("\(count)").font(.caption).monospacedDigit().foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .help(help)
    }
}

/// An event that has not fired: what it is, when it will (or why not), what it would send.
struct ExpectedItemView: View {
    let item: ExpectedList.Item
    let kind: ExpectedList.Group
    let hasEnded: Bool
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: TimelineStyle.spacing) {
            Image(systemName: symbol)
                .font(.system(size: 10))
                .foregroundStyle(isHeldBack ? TimelineStyle.warning : Color.secondary.opacity(0.6))
                .frame(width: TimelineStyle.railWidth, height: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if item.event.requests.isEmpty {
                    heading.accessibilityElement(children: .combine)
                } else {
                    Button(action: toggle) { heading.contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(item.title), \(item.text), would send \(TimelineFormat.requests(item.event.requestCount))")
                        .accessibilityHint(isOpen ? "Closes what it would send" : "Opens what it would send")
                }
                if isOpen { ExpectedRequests(event: item.event) }
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("Copy") { Pasteboard.copy(([item.title + " — " + item.text] + item.event.requests.map(\.template)).joined(separator: "\n")) }
        }
    }

    /// Something the user could still change.
    private var isHeldBack: Bool { item.isHeldBack && !hasEnded }

    private var symbol: String {
        switch item.state {
        case .notYet, .fired: kind == .onlyIf ? "circle.dotted" : "circle"
        case .blocked: hasEnded ? "circle.slash" : "pause.circle"
        case .notApplicable: "minus"
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.title)
                    .font(.callout)
                    .foregroundStyle(kind == .notApplicable ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if !item.event.requests.isEmpty {
                    Text("\(item.event.requestCount)").font(.caption).monospacedDigit().foregroundStyle(.tertiary)
                    DisclosureMark(isOpen: isOpen)
                }
            }
            Text(item.text)
                .font(.caption)
                .foregroundStyle(isHeldBack ? AnyShapeStyle(TimelineStyle.warning) : AnyShapeStyle(.secondary))
                .multilineTextAlignment(.leading)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(tooltip)
    }

    private var tooltip: String {
        let sends = item.event.requestCount > 0 ? "\nWould send " + TimelineFormat.requests(item.event.requestCount) : ""
        return item.title + " — " + item.text + sends
    }
}

/// The templates an event would send.
private struct ExpectedRequests: View {
    let event: ExpectedEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(event.requests.enumerated()), id: \.offset) { _, request in
                VStack(alignment: .leading, spacing: 2) {
                    CategoryBadge(category: request.category)
                    Text(String(request.template.prefix(1_000)))
                        .font(Theme.monospacedSmall)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(6)
                        .fixedSize(horizontal: false, vertical: true)
                    if !request.unknownMacros.isEmpty {
                        Text("Left as is: " + request.unknownMacros.joined(separator: " "))
                            .font(.caption2)
                            .foregroundStyle(Color(nsColor: .macroUnknown))
                    }
                }
            }
            if event.requestCount > event.requests.count {
                Text("\(event.requestCount - event.requests.count) more").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }
}
