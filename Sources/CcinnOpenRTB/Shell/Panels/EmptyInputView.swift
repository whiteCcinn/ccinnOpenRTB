import RTBKit
import SwiftUI

/// Below an empty editor: how to begin. The editor above it stays a plain editor to paste and type into.
struct EmptyInputView: View {
    let session: AdSession
    let workspace: InputWorkspace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Start with a bid response").font(.title3.weight(.semibold))
                    Text("OpenRTB 2.x or 3.0, Native JSON, VAST, a VAST tag URL or HTML. An envelope or a log line around it is fine. "
                        + "Nothing is rendered until you say so, and no tracker is sent in Simulated mode.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actions
                VStack(alignment: .leading, spacing: 8) {
                    Text("Or try a sample").font(.subheadline.weight(.semibold))
                    SampleCards(session: session)
                }
            }
            .padding(20)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var actions: some View {
        HStack(spacing: 10) {
            // The system's own button: it reads the pasteboard because the user pressed it, without asking.
            PasteButton(payloadType: String.self) { texts in
                guard let text = texts.first else { return }
                Task { @MainActor in session.responseText = text }
            }
            .labelStyle(.titleAndIcon)
            Button {
                workspace.openFile(into: session)
            } label: {
                Label("Open…", systemImage: "folder")
            }
            .help("Open a JSON, XML, HTML or text file (⌘O)")
            Text("or drop a file on the editor").font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// Three of the built-in samples, one of each kind; the Samples menu has them all.
struct SampleCards: View {
    let session: AdSession

    var body: some View {
        let samples = session.services.samples()
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .top)], spacing: 10) {
            ForEach(SampleCard.featured) { card in
                if let sample = samples.first(where: { $0.id == card.id }) {
                    SampleCardView(card: card) { Task { await session.load(sample) } }
                        .help(sample.title)
                }
            }
        }
    }
}

/// How a featured sample introduces itself.
struct SampleCard: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String

    static let featured = [
        SampleCard(id: "ortb25-banner-html", title: "HTML banner", detail: "320×50 in OpenRTB 2.5, with win and billing notices", symbol: "rectangle.bottomthird.inset.filled"),
        SampleCard(id: "ortb26-vast30-skippable", title: "Skippable video", detail: "VAST 3.0 with quartiles, progress and a skip button", symbol: "play.rectangle"),
        SampleCard(id: "ortb26-native12-eventtrackers", title: "Native ad", detail: "Native 1.2 with event trackers and its request", symbol: "rectangle.grid.1x2"),
    ]
}

private struct SampleCardView: View {
    let card: SampleCard
    let load: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: load) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: card.symbol).font(.title2).foregroundStyle(Theme.accent)
                Text(card.title).font(.callout.weight(.semibold))
                Text(card.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .padding(12)
            .background(Theme.accent.opacity(isHovered ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(isHovered ? 0.5 : 0.2))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Sample: \(card.title). \(card.detail)")
        .accessibilityHint("Loads it and renders it")
    }
}
