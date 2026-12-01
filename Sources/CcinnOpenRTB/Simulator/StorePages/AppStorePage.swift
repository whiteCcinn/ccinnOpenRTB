import RTBKit
import SwiftUI

/// The App Store's colours (UIKit's system colours).
enum AppStorePalette {
    static let blue = Color(nsColor: .adaptive(light: .hex(0x007AFF), dark: .hex(0x0A84FF)))
    static let background = Color(nsColor: .adaptive(light: .white, dark: .black))
    static let sheetBackground = Color(nsColor: .adaptive(light: .white, dark: .hex(0x1C1C1E)))
    static let text = Color(nsColor: .adaptive(light: .black, dark: .white))
    static let secondaryText = Color(nsColor: .adaptive(light: .hex(0x8A8A8E), dark: .hex(0x8D8D93)))
    static let separator = Color(nsColor: .adaptive(light: .hex(0xD1D1D6), dark: .hex(0x38383A)))
}

/// An app's product page on the App Store: in the sheet an SDK presents over the publisher app (Done), or in the App Store
/// app (its tabs; the status bar leads back).
struct AppStorePage: View {
    let content: StorePageContent
    let metrics: StorePageMetrics
    let isSheet: Bool
    let onDone: () -> Void
    let onRetry: (() -> Void)?

    private var margin: CGFloat { metrics.isWide ? 40 : 20 }
    private var leading: CGFloat { margin + metrics.insets.leading }
    private var trailing: CGFloat { margin + metrics.insets.trailing }
    private var showsTabBar: Bool { !isSheet && !metrics.isWide }

    var body: some View {
        VStack(spacing: 0) {
            AppStoreBar(metrics: metrics, isSheet: isSheet, onDone: onDone)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    facts
                    pictures
                    description
                    link
                }
                .padding(.bottom, 24 + (showsTabBar ? 0 : metrics.insets.bottom))
            }
            if showsTabBar { AppStoreTabBar(metrics: metrics) }
        }
        .foregroundStyle(AppStorePalette.text)
        .background(isSheet ? AppStorePalette.sheetBackground : AppStorePalette.background)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            FallbackBadge(visible: content.usedFallback)
            AppStoreHeader(content: content, isWide: metrics.isWide)
            StoreNote(content: content, accent: AppStorePalette.blue, onRetry: onRetry)
        }
        .padding(.top, 12)
        .padding(.leading, leading)
        .padding(.trailing, trailing)
    }

    @ViewBuilder private var facts: some View {
        if content.isLoading || !content.appStoreFacts.isEmpty {
            AppStoreFacts(content: content, leading: leading, trailing: trailing, isWide: metrics.isWide).padding(.top, 16)
        }
    }

    private var pictures: some View {
        StoreScreenshotStrip(pictures: content.pictures, isLoading: content.isLoading, height: metrics.screenshotHeight(phone: 430, wide: 520),
                             placeholderRatio: metrics.isWide ? 0.75 : 0.46, cornerRadius: metrics.isWide ? 14 : 20, spacing: 10, leading: leading, trailing: trailing)
            .padding(.top, 18)
    }

    @ViewBuilder private var description: some View {
        if content.isLoading || content.listing?.details != nil || content.listing?.developer != nil {
            AppStoreDescription(content: content)
                .padding(.top, 20)
                .padding(.leading, leading)
                .padding(.trailing, trailing)
        }
    }

    private var link: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppStorePalette.separator.frame(height: 0.5)
            StoreLinkSection(content: content)
        }
        .padding(.top, 20)
        .padding(.leading, leading)
        .padding(.trailing, trailing)
    }
}

/// The sheet's bar with Done, or the App Store app's top: on a wide screen its tabs.
private struct AppStoreBar: View {
    let metrics: StorePageMetrics
    let isSheet: Bool
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: metrics.insets.top)
            if isSheet {
                sheetBar
            } else if metrics.isWide {
                AppStoreTopTabs().frame(height: 52)
            } else {
                Color.clear.frame(height: 8)
            }
        }
    }

    private var sheetBar: some View {
        HStack {
            Button(action: onDone) {
                Text("Done").font(.system(size: 17, weight: .semibold)).touchTarget()
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppStorePalette.blue)
            .help("Close the store and return to the ad")
            Spacer(minLength: 8)
            Text("App Store").font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 8)
            Color.clear.frame(width: 44, height: 1)
        }
        .padding(.leading, 16 + metrics.insets.leading)
        .padding(.trailing, 16 + metrics.insets.trailing)
        .frame(height: 44)
        .overlay(alignment: .bottom) { AppStorePalette.separator.frame(height: 0.5) }
    }
}

private enum AppStoreTabs {
    static let items: [(symbol: String, title: String)] = [
        ("doc.text.image", "Today"), ("gamecontroller.fill", "Games"), ("square.stack.3d.up.fill", "Apps"), ("arcade.stick", "Arcade"), ("magnifyingglass", "Search"),
    ]
}

/// The App Store app's tabs under the page (drawn, as the mock apps' are).
private struct AppStoreTabBar: View {
    let metrics: StorePageMetrics

    var body: some View {
        MockTabBar(accent: AppStorePalette.blue, items: AppStoreTabs.items, bottomInset: metrics.insets.bottom, leadingInset: metrics.insets.leading,
                   trailingInset: metrics.insets.trailing)
    }
}

/// iPadOS puts the tabs at the top.
private struct AppStoreTopTabs: View {
    var body: some View {
        HStack(spacing: 22) {
            ForEach(Array(AppStoreTabs.items.enumerated()), id: \.offset) { index, item in
                Text(item.title)
                    .font(.system(size: 14, weight: index == 0 ? .semibold : .medium))
                    .foregroundStyle(index == 0 ? AppStorePalette.blue : AppStorePalette.text)
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 38)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

/// Icon, name, developer, GET and share: as tall as the icon, loading or not.
struct AppStoreHeader: View {
    let content: StorePageContent
    let isWide: Bool

    private var side: CGFloat { isWide ? 160 : 118 }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            StoreIcon(content: content, side: side, cornerShare: 0.225)
            VStack(alignment: .leading, spacing: 3) {
                if content.isLoading { placeholder } else { words }
                Spacer(minLength: 4)
                buttons
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: side)
    }

    @ViewBuilder private var words: some View {
        Text(content.name).font(.system(size: isWide ? 28 : 20, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.85)
        if let developer = content.listing?.developer {
            Text(developer).font(.system(size: 15)).foregroundStyle(AppStorePalette.secondaryText).lineLimit(1)
        }
    }

    @ViewBuilder private var placeholder: some View {
        StoreSkeleton().frame(maxWidth: 180).frame(height: 18).padding(.top, 3)
        StoreSkeleton().frame(width: 110, height: 13).padding(.top, 5)
    }

    private var buttons: some View {
        HStack {
            Text(content.listing?.price ?? "GET")
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minWidth: 74)
                .frame(height: 30)
                .background(AppStorePalette.blue, in: Capsule())
                .help("The simulator installs nothing")
            Spacer(minLength: 8)
            Image(systemName: "square.and.arrow.up").font(.system(size: 19)).foregroundStyle(AppStorePalette.blue).accessibilityHidden(true)
        }
    }
}

/// The strip of facts between two hairlines, scrolled sideways.
struct AppStoreFacts: View {
    let content: StorePageContent
    let leading: CGFloat
    let trailing: CGFloat
    let isWide: Bool

    private static let height: CGFloat = 84

    var body: some View {
        VStack(spacing: 0) {
            line
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    if content.isLoading { placeholders } else { cells }
                }
                .padding(.leading, max(0, leading - 10))
                .padding(.trailing, max(0, trailing - 10))
            }
            .frame(height: Self.height)
            line
        }
    }

    private var line: some View {
        AppStorePalette.separator.frame(height: 0.5).padding(.leading, leading).padding(.trailing, trailing)
    }

    private var divider: some View { AppStorePalette.separator.frame(width: 0.5, height: 34) }
    private var cellWidth: CGFloat { isWide ? 128 : 106 }

    private var placeholders: some View {
        ForEach(0..<5, id: \.self) { index in
            if index > 0 { divider }
            VStack(spacing: 8) {
                StoreSkeleton().frame(width: 56, height: 9)
                StoreSkeleton().frame(width: 34, height: 18)
                StoreSkeleton().frame(width: 48, height: 9)
            }
            .frame(width: cellWidth)
        }
    }

    private var cells: some View {
        ForEach(Array(content.appStoreFacts.enumerated()), id: \.offset) { index, fact in
            if index > 0 { divider }
            AppStoreFactCell(fact: fact).frame(width: cellWidth)
        }
    }
}

private struct AppStoreFactCell: View {
    let fact: StorePageContent.AppStoreFact

    var body: some View {
        VStack(spacing: 5) {
            Text(fact.title.uppercased()).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            value.frame(height: 24)
            caption.frame(height: 14)
        }
        .foregroundStyle(AppStorePalette.secondaryText)
        .padding(.horizontal, 6)
    }

    @ViewBuilder private var value: some View {
        switch fact.value {
        case let .rating(rating): Text(StoreCount.rating(rating)).font(.system(size: 20, weight: .bold, design: .rounded))
        case let .text(text): Text(text).font(.system(size: 20, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
        case let .symbol(name): Image(systemName: name).font(.system(size: 19, weight: .medium))
        }
    }

    @ViewBuilder private var caption: some View {
        if case let .rating(rating) = fact.value {
            StoreStars(rating: rating)
        } else {
            Text(fact.caption ?? " ").font(.system(size: 12)).lineLimit(1)
        }
    }
}

/// Five stars, filled to the rating.
private struct StoreStars: View {
    let rating: Double

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { index in
                Image(systemName: symbol(index))
            }
        }
        .font(.system(size: 10))
        .accessibilityHidden(true)
    }

    private func symbol(_ index: Int) -> String {
        let part = rating - Double(index)
        return part >= 0.75 ? "star.fill" : (part >= 0.25 ? "star.leadinghalf.filled" : "star")
    }
}

/// Three lines of the description with "more", and the developer.
private struct AppStoreDescription: View {
    let content: StorePageContent

    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if content.isLoading { placeholder }
            if let details = content.listing?.details { text(details) }
            if let developer = content.listing?.developer {
                VStack(alignment: .leading, spacing: 1) {
                    Text(developer).font(.system(size: 15)).foregroundStyle(AppStorePalette.blue).lineLimit(1)
                    Text("Developer").font(.system(size: 13)).foregroundStyle(AppStorePalette.secondaryText)
                }
            }
        }
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 9) {
            StoreSkeleton().frame(height: 12)
            StoreSkeleton().frame(height: 12)
            StoreSkeleton().frame(width: 160, height: 12)
        }
    }

    @ViewBuilder private func text(_ details: String) -> some View {
        if showsAll {
            lines(details, limit: nil)
        } else {
            Button { showsAll = true } label: {
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    lines(details, limit: 3)
                    Text("more").font(.system(size: 15)).foregroundStyle(AppStorePalette.blue)
                }
                .touchTarget()
            }
            .buttonStyle(.plain)
            .help("The whole description")
        }
    }

    private func lines(_ details: String, limit: Int?) -> some View {
        Text(details)
            .font(.system(size: 15))
            .lineSpacing(3)
            .lineLimit(limit)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
