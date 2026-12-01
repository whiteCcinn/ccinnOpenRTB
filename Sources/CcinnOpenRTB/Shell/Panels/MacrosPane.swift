import RTBKit
import SwiftUI

/// The Macros panel (design D4): values substituted into tracker URLs, and the auction options. A default is dimmed and
/// says where it comes from; what was changed is marked, and goes back row by row or all at once.
struct MacrosPane: View {
    @Bindable var session: AdSession

    var body: some View {
        let shown = MacroPresentation(session.macros, candidate: session.selectedCandidate, input: session.parsed, device: session.device)
        VStack(spacing: 0) {
            MacrosSummaryBar(shown: shown) { session.macros = MacroSettings() }
            Divider()
            Form {
                MacroPriceSection(macros: $session.macros, shown: shown)
                MacroAuctionSection(macros: $session.macros, shown: shown)
                MacroOptionsSection(macros: $session.macros)
                MacroEntriesSection(title: "Custom macros", footer: "${KEY} values; they override the bid’s own bid.macro values.", keyPrompt: "KEY",
                                    entries: $session.macros.customMacros, shown: shown.customMacros, defaults: shown.bidMacros,
                                    defaultsNote: "From the bid (bid.macro)")
                MacroEntriesSection(title: "Request values (fallbacks)", footer: Self.requestValuesFooter, keyPrompt: "[NAME]",
                                    entries: $session.macros.requestValues, shown: shown.requestValues, defaults: shown.removedDefaults,
                                    defaultsNote: "Removed · the simulator’s default", restoresDefaults: true)
            }
            .formStyle(.grouped)
        }
    }

    private static let requestValuesFooter = """
    Bracketed VAST macros the pasted bid request does not supply; they replace the simulator’s own defaults. List macros such as \
    [BLOCKEDADCATEGORIES], [REGULATIONS] or [VASTVERSIONS] take comma-separated items (gdpr,coppa).
    """
}

/// How much was changed, and the way back.
private struct MacrosSummaryBar: View {
    let shown: MacroPresentation
    let reset: () -> Void
    @State private var asksBeforeReset = false

    var body: some View {
        HStack(spacing: 8) {
            MacroChangeMark(isChanged: shown.changeCount > 0)
            Text(summary).foregroundStyle(shown.changeCount > 0 ? .primary : .secondary)
            Spacer(minLength: 0)
            Button("Reset All", systemImage: "arrow.uturn.backward") {
                if shown.addedEntryCount > 0 { asksBeforeReset = true } else { reset() }
            }
            .disabled(shown.changeCount == 0)
            .help("Back to the defaults of a new window")
            .confirmationDialog("Reset every macro to its default?", isPresented: $asksBeforeReset) {
                Button("Reset All", role: .destructive, action: reset)
            } message: {
                Text(shown.addedEntryCount == 1 ? "The macro you added is removed." : "The \(shown.addedEntryCount) macros you added are removed.")
            }
        }
        .font(.callout)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var summary: String {
        switch shown.changeCount {
        case 0: "Every value is a default"
        case 1: "1 change"
        default: "\(shown.changeCount) changes"
        }
    }
}

private struct MacroChangeMark: View {
    let isChanged: Bool

    var body: some View {
        Circle()
            .fill(isChanged ? Theme.accent : .clear)
            .overlay(Circle().strokeBorder(isChanged ? .clear : Color.secondary.opacity(0.4), lineWidth: 1))
            .frame(width: 7, height: 7)
            .accessibilityLabel(isChanged ? "Changed" : "Default")
    }
}

private struct MacroResetButton: View {
    var label = "Reset to the default"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.uturn.backward")
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Fields

/// A value over its default: the macro it fills, where it comes from, and the way back.
private struct MacroFieldRow: View {
    let title: String
    let macro: String
    @Binding var text: String
    let field: MacroPresentation.Field

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            MacroChangeMark(isChanged: field.isChanged)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(macro).font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
            }
            .layoutPriority(1)
            VStack(alignment: .trailing, spacing: 2) {
                TextField(title, text: $text, prompt: Text(""))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .fontWeight(field.isChanged ? .medium : .regular)
                    .overlay(alignment: .trailing) { placeholder }
                    .accessibilityLabel("\(title), \(macro)")
                    .accessibilityHint(field.note)
                MacroNote(text: field.note, isProblem: field.problem != nil)
            }
            if field.isChanged { MacroResetButton { text = "" } }
        }
    }

    /// The default, where the value would be: a prompt of the field's own does not keep to its trailing edge.
    @ViewBuilder private var placeholder: some View {
        if text.isEmpty {
            Text(field.defaultValue ?? "none")
                .italic()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct MacroNote: View {
    let text: String
    var isProblem = false

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(isProblem ? AnyShapeStyle(TimelineStyle.warning) : AnyShapeStyle(.secondary))
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MacroPriceSection: View {
    @Binding var macros: MacroSettings
    let shown: MacroPresentation

    var body: some View {
        Section("Price") {
            MacroFieldRow(title: "Clearing price", macro: "${AUCTION_PRICE}", text: $macros.clearingPrice, field: shown.clearingPrice)
            MacroFieldRow(title: "Encrypted price", macro: "${AUCTION_PRICE} verbatim", text: $macros.encryptedPrice, field: shown.encryptedPrice)
            MacroFieldRow(title: "Minimum to win", macro: "${AUCTION_MIN_TO_WIN}", text: $macros.minimumToWin, field: shown.minimumToWin)
        }
    }
}

private struct MacroAuctionSection: View {
    @Binding var macros: MacroSettings
    let shown: MacroPresentation

    var body: some View {
        Section("Auction") {
            MacroFieldRow(title: "Auction ID", macro: "${AUCTION_ID}", text: $macros.auctionID, field: shown.auctionID)
            MacroFieldRow(title: "Seat ID", macro: "${AUCTION_SEAT_ID}", text: $macros.seatID, field: shown.seatID)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                MacroChangeMark(isChanged: shown.lossReason.isChanged)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Loss reason")
                    Text("${AUCTION_LOSS}").font(.system(.caption2, design: .monospaced)).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                Picker("Loss reason", selection: $macros.lossReason) {
                    ForEach(LossReason.lossReasons) { reason in
                        Text("\(reason.code) · \(reason.title)").tag(reason)
                    }
                }
                .labelsHidden()
                .help("${AUCTION_LOSS} for the Lose control")
                if shown.lossReason.isChanged { MacroResetButton { macros.lossReason = .lostToHigherBid } }
            }
        }
    }
}

private struct MacroOptionsSection: View {
    @Binding var macros: MacroSettings

    var body: some View {
        Section("Options") {
            row("Exchange sends the win notice (nurl)", isOn: $macros.exchangeSendsWinNotice, default: MacroSettings().exchangeSendsWinNotice)
            row("Deterministic timestamp, cache-buster and transaction id", isOn: $macros.deterministic, default: MacroSettings().deterministic)
                .help("[TIMESTAMP] 2026-01-01T00:00:00Z, [CACHEBUSTING] 12345678: two runs produce identical URLs")
        }
    }

    private func row(_ title: String, isOn: Binding<Bool>, default defaultValue: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            MacroChangeMark(isChanged: isOn.wrappedValue != defaultValue)
            Toggle(title, isOn: isOn)
        }
    }
}

// MARK: - Entries

private struct MacroEntriesSection: View {
    let title: String
    let footer: String
    let keyPrompt: String
    @Binding var entries: [MacroEntry]
    let shown: [MacroPresentation.Entry]
    /// Values in use (or gone) that the list does not hold.
    let defaults: [MacroEntry]
    let defaultsNote: String
    /// The defaults were removed from the list: each can be put back.
    var restoresDefaults = false

    /// Enough to see; a bid may name any number.
    private static let shownDefaults = 20

    var body: some View {
        Section {
            ForEach(defaults.prefix(Self.shownDefaults), id: \.key) { entry in
                MacroDefaultRow(entry: entry, note: defaultsNote, actionLabel: restoresDefaults ? "Put it back" : "Change it here") {
                    entries.append(MacroEntry(key: entry.key, value: entry.value))
                }
            }
            if defaults.count > Self.shownDefaults {
                Text("and \(defaults.count - Self.shownDefaults) more").font(.caption).foregroundStyle(.secondary)
            }
            ForEach($entries) { $entry in
                MacroEntryRow(entry: $entry, shown: status(of: entry), keyPrompt: keyPrompt) {
                    entries.removeAll { $0.id == entry.id }
                }
            }
            Button {
                entries.append(MacroEntry(key: "", value: ""))
            } label: {
                Label("Add", systemImage: "plus")
            }
            .buttonStyle(.borderless)
        } header: {
            Text(title)
        } footer: {
            Text(footer).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func status(of entry: MacroEntry) -> MacroPresentation.Entry {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }), shown.indices.contains(index) else {
            return MacroPresentation.Entry(status: .unused, isChanged: true)
        }
        return shown[index]
    }
}

/// A value that is not in the list: dimmed, with the one thing to do about it.
private struct MacroDefaultRow: View {
    let entry: MacroEntry
    let note: String
    let actionLabel: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            MacroChangeMark(isChanged: false)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(entry.key).lineLimit(1).frame(maxWidth: 170, alignment: .leading)
                    Text(entry.value).lineLimit(1).truncationMode(.middle)
                }
                .font(Theme.monospaced)
                .foregroundStyle(.tertiary)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(action: action) { Image(systemName: "plus.circle") }
                .buttonStyle(.borderless)
                .help(actionLabel)
                .accessibilityLabel("\(actionLabel): \(entry.key)")
        }
    }
}

private struct MacroEntryRow: View {
    @Binding var entry: MacroEntry
    let shown: MacroPresentation.Entry
    let keyPrompt: String
    let remove: () -> Void

    private var isChanged: Bool { shown.isChanged }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            MacroChangeMark(isChanged: isChanged)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    TextField("Key", text: $entry.key, prompt: Text(keyPrompt).foregroundStyle(.tertiary))
                        .frame(maxWidth: 170)
                        .labelsHidden()
                    TextField("Value", text: $entry.value, prompt: Text("value").foregroundStyle(.tertiary))
                        .labelsHidden()
                }
                .textFieldStyle(.plain)
                .font(Theme.monospaced)
                .fontWeight(isChanged ? .medium : .regular)
                .foregroundStyle(shown.isInUse && isChanged ? .primary : .secondary)
                .opacity(shown.isInUse ? 1 : 0.6)
                Text(shown.note)
                    .font(.caption)
                    .foregroundStyle(shown.isInVain ? AnyShapeStyle(TimelineStyle.warning) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case let .changed(value) = shown.status { MacroResetButton { entry.value = value } }
            Button(action: remove) { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .help("Remove")
                .accessibilityLabel("Remove \(entry.key)")
        }
    }
}
