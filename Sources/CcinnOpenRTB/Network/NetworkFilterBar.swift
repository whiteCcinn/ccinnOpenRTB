import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// "This render", then one chip per category with its live count: a click narrows the list to it.
struct NetworkFilterBar: View {
    let model: NetworkLogModel
    let snapshot: NetworkLogSnapshot
    let host: NetworkLogModel.Host

    var body: some View {
        HStack(spacing: 8) {
            NetworkChip(title: "This render", systemImage: "play.circle", count: nil, color: Theme.accent,
                        isOn: model.showsThisRenderOnly(in: host), help: thisRenderHelp) {
                model.setThisRenderOnly(!model.showsThisRenderOnly(in: host), in: host)
            }
            Divider().frame(height: 14)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if snapshot.problemCount > 0 || model.filter.failuresOnly { problems }
                    ForEach(categories, id: \.self) { category in
                        NetworkChip(title: Theme.label(for: category), systemImage: Theme.icon(for: category),
                                    count: snapshot.categoryCounts[category] ?? 0, color: Theme.color(for: category),
                                    isOn: model.filter.categories.contains(category), help: NetworkPresentation.help(for: category)) {
                            model.toggle(category)
                        }
                    }
                }
            }
            if model.isNarrowed {
                NetworkChip(title: "Show all", systemImage: "xmark", count: nil, color: .secondary, isOn: false,
                            help: "Leave out the category, mode and problem filters") { model.showAll() }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    private var categories: [TrackerCategory] {
        TrackerCategory.allCases.filter { (snapshot.categoryCounts[$0] ?? 0) > 0 || model.filter.categories.contains($0) }
    }

    private var problems: some View {
        NetworkChip(title: "Problems", systemImage: "exclamationmark.triangle", count: snapshot.problemCount, color: Theme.problem,
                    isOn: model.filter.failuresOnly, help: "Failed, not sent in Real mode, ended on a redirect, or with an unknown macro") {
            model.filter.failuresOnly.toggle()
        }
    }

    private var thisRenderHelp: String {
        let what = "Only the ad's requests since the last Render, Reset or Lose: not the ones before, nor those of the Client, Sync and Prebid tabs"
        return snapshot.play.map { what + "\n" + $0.label } ?? what
    }
}

/// A one-click filter.
struct NetworkChip: View {
    let title: String
    let systemImage: String
    let count: Int?
    let color: Color
    let isOn: Bool
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage).imageScale(.small).foregroundStyle(color)
                Text(title).foregroundStyle(isOn ? Color.primary : .secondary)
                if let count {
                    Text(count.formatted()).monospacedDigit().foregroundStyle(isOn ? Color.primary : .secondary).fontWeight(.semibold)
                }
            }
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(fill, in: Capsule(style: .circular))
            .overlay { if isOn { Capsule(style: .circular).strokeBorder(color.opacity(0.55), lineWidth: 1) } }
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private var fill: Color {
        if isOn { return color.opacity(0.16) }
        return Color.primary.opacity(isHovered ? 0.1 : 0.05)
    }
}

/// A plain symbol button of the dock and the details.
struct NetworkIconButton: View {
    let title: String
    let systemImage: String
    var isOn = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(isOn ? Theme.accent : .secondary)
                .frame(width: 24, height: 22)
                .background(Color.primary.opacity(isHovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

/// Category, mode and problems, as a menu.
struct NetworkFilterMenuItems: View {
    let model: NetworkLogModel

    var body: some View {
        Section("Category") {
            ForEach(TrackerCategory.allCases, id: \.self) { category in
                Toggle(Theme.label(for: category), isOn: Binding(get: { model.filter.categories.contains(category) }, set: { _ in model.toggle(category) }))
            }
        }
        Section("Mode") {
            ForEach(NetworkDelivery.allCases, id: \.self) { delivery in
                Toggle(delivery.label, isOn: Binding(get: { model.filter.deliveries.contains(delivery) }, set: { _ in model.toggle(delivery) }))
            }
        }
        Divider()
        Toggle("Problems Only", isOn: Binding(get: { model.filter.failuresOnly }, set: { model.filter.failuresOnly = $0 }))
        Button("Show All") { model.showAll() }
            .disabled(!model.isNarrowed)
    }

    static func systemImage(_ model: NetworkLogModel) -> String {
        model.isNarrowed ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
    }
}
