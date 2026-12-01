import RTBKit
import SwiftUI

/// What kind of ad is on the device, beside the device's name; a click explains it. It shrinks to its icon.
struct AdExplanationChip: View {
    let session: AdSession

    @State private var model = AdExplanationModel()
    @State private var isPresented = false
    @State private var isPinned = false
    @AppStorage(AdExplanationHint.dismissedKey) private var hintDismissed = false

    var body: some View {
        Button {
            isPresented.toggle()
            hintDismissed = true
        } label: {
            AdExplanationChipLabel(explanation: model.explanation)
        }
        .buttonStyle(.plain)
        .help("What this ad is, how one can tell, and when it pays: \(model.explanation.title)")
        .accessibilityLabel("What this ad is: \(model.explanation.title)")
        .background {
            PinnablePopover(isPresented: $isPresented, isPinned: isPinned) {
                AdExplanationPopover(model: model, isPinned: $isPinned) { isPresented = false }
                    .appAppearance()
            }
        }
        .task(id: AdExplanationKey(session)) { await model.refresh(session) }
    }
}

/// The popover's content, which follows every render.
private struct AdExplanationPopover: View {
    let model: AdExplanationModel
    @Binding var isPinned: Bool
    let onClose: () -> Void

    var body: some View {
        AdExplanationView(explanation: model.explanation, isPinned: $isPinned, onClose: onClose)
    }
}

/// The whole title where it fits, else the short one, else the icon.
struct AdExplanationChipLabel: View {
    let explanation: AdExplanation

    var body: some View {
        ViewThatFits(in: .horizontal) {
            chip(explanation.title)
            chip(explanation.shortTitle)
            chip(nil)
        }
        .contentShape(Capsule())
    }

    private func chip(_ title: String?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: explanation.kind.symbol).imageScale(.small)
            if let title { Text(title).lineLimit(1).fixedSize() }
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.7)
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(explanation.kind.tint)
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(explanation.kind.tint.opacity(0.14), in: Capsule())
    }
}

/// Says once, under the device's header, that the chip explains the ad; gone for good when dismissed or when the chip was
/// clicked. A row of its own: a control over the canvas would not get its clicks.
struct AdExplanationHint: View {
    static let dismissedKey = "adExplanation.hintDismissed"

    let session: AdSession
    @AppStorage(AdExplanationHint.dismissedKey) private var isDismissed = false

    var body: some View {
        if Self.isShown(phase: session.phase, isDismissed: isDismissed) {
            HStack(spacing: 8) {
                Image(systemName: "graduationcap").foregroundStyle(Theme.accent)
                Text("New to ad formats? The label beside the device's name says what this ad is; click it to learn how you can tell.")
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button("Got It") { isDismissed = true }
                    .buttonStyle(.link)
                    .help("Never show this again")
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 5)
            .background(Theme.accent.opacity(0.08))
            Divider()
        }
    }

    /// With the first ad on the device, until it is dismissed.
    nonisolated static func isShown(phase: RenderPhase, isDismissed: Bool) -> Bool {
        !isDismissed && phase == .ready
    }
}
