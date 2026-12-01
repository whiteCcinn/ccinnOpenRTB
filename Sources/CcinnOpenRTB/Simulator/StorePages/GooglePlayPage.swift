import RTBKit
import SwiftUI

/// Google Play's colours (Material 3 surfaces, Play's green).
enum GooglePlayPalette {
    static let green = Color(nsColor: .adaptive(light: .hex(0x01875F), dark: .hex(0x00A173)))
    static let onGreen = Color(nsColor: .adaptive(light: .white, dark: .hex(0x202124)))
    static let background = Color(nsColor: .adaptive(light: .white, dark: .hex(0x131314)))
    static let text = Color(nsColor: .adaptive(light: .hex(0x1F1F1F), dark: .hex(0xE3E3E3)))
    static let secondaryText = Color(nsColor: .adaptive(light: .hex(0x5F6368), dark: .hex(0x9AA0A6)))
    static let outline = Color(nsColor: .adaptive(light: .hex(0xDADCE0), dark: .hex(0x3C4043)))
}

/// An app's page in the Google Play app on Android: the bar, the app and its developer, the facts, Install, the
/// screenshots, the short description — whatever the listing has.
struct GooglePlayPage: View {
    let content: StorePageContent
    let metrics: StorePageMetrics
    let showsBack: Bool
    let onBack: () -> Void
    let onRetry: (() -> Void)?

    private var margin: CGFloat { metrics.isWide ? 32 : (metrics.width < 360 ? 16 : 24) }
    /// Wider than a phone held upright (a tablet, a phone on its side): Install and the facts keep their width.
    private var hasRoom: Bool { metrics.width >= StorePageMetrics.wideSide }
    private var leading: CGFloat { margin + metrics.insets.leading + sideSpace }
    private var trailing: CGFloat { margin + metrics.insets.trailing + sideSpace }
    /// A wide window keeps the page to a readable measure.
    private var sideSpace: CGFloat { max(0, (metrics.width - 840) / 2) }

    var body: some View {
        VStack(spacing: 0) {
            GooglePlayBar(metrics: metrics, showsBack: showsBack, onBack: onBack)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    pictures
                    about
                    link
                }
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(GooglePlayPalette.text)
        .background(GooglePlayPalette.background)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            FallbackBadge(visible: content.usedFallback)
            GooglePlayHeader(content: content, isWide: metrics.isWide)
            StoreNote(content: content, accent: GooglePlayPalette.green, onRetry: onRetry)
            GooglePlayFacts(content: content, isWide: hasRoom)
            GooglePlayInstall(price: content.listing?.price).frame(maxWidth: hasRoom ? 320 : .infinity)
        }
        .padding(.top, 8)
        .padding(.leading, leading)
        .padding(.trailing, trailing)
    }

    private var pictures: some View {
        StoreScreenshotStrip(pictures: content.pictures, isLoading: content.isLoading, height: metrics.screenshotHeight(phone: 216, wide: 280),
                             placeholderRatio: 9 / 16, cornerRadius: 10, spacing: 10, leading: leading, trailing: trailing)
            .padding(.top, 24)
    }

    @ViewBuilder private var about: some View {
        if content.isLoading || content.listing?.summary != nil || content.listing?.category != nil {
            GooglePlayAbout(content: content)
                .padding(.top, 22)
                .padding(.leading, leading)
                .padding(.trailing, trailing)
        }
    }

    private var link: some View {
        VStack(alignment: .leading, spacing: 14) {
            GooglePlayPalette.outline.frame(height: 1)
            StoreLinkSection(content: content)
        }
        .padding(.top, 24)
        .padding(.leading, leading)
        .padding(.trailing, trailing)
    }
}

/// The app bar: back, the store's name, search and more (drawn, as the mock apps' are).
private struct GooglePlayBar: View {
    let metrics: StorePageMetrics
    let showsBack: Bool
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: metrics.insets.top)
            HStack(spacing: 4) {
                if showsBack {
                    Button(action: onBack) {
                        Image(systemName: "arrow.left").font(.system(size: 19, weight: .medium)).touchTarget()
                    }
                    .buttonStyle(.plain)
                    .help("Close the store and return to the ad")
                }
                GooglePlayTriangle().frame(width: 18, height: 20)
                Text("Google Play").font(.system(size: 18, weight: .medium)).foregroundStyle(GooglePlayPalette.secondaryText).padding(.leading, 4)
                Spacer(minLength: 8)
                Group {
                    Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .medium))
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold)).rotationEffect(.degrees(90))
                }
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            }
            .padding(.leading, 6 + metrics.insets.leading)
            .padding(.trailing, 4 + metrics.insets.trailing)
            .frame(height: 56)
        }
    }
}

/// A play triangle in a run of colours: drawn here, not Google's artwork.
struct GooglePlayTriangle: View {
    var body: some View {
        PlayTriangle()
            .fill(AngularGradient(colors: [Color(red: 0.0, green: 0.66, blue: 0.45), Color(red: 0.98, green: 0.75, blue: 0.16), Color(red: 0.93, green: 0.28, blue: 0.24),
                                           Color(red: 0.25, green: 0.52, blue: 0.96), Color(red: 0.0, green: 0.66, blue: 0.45)],
                                  center: .init(x: 0.4, y: 0.5), angle: .degrees(-70)))
            .accessibilityHidden(true)
    }

    private struct PlayTriangle: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let radius = min(rect.width, rect.height) * 0.14
            let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY), CGPoint(x: rect.minX, y: rect.maxY)]
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            for (index, corner) in corners.enumerated() { path.addArc(tangent1End: corner, tangent2End: corners[(index + 1) % corners.count], radius: radius) }
            path.closeSubpath()
            return path
        }
    }
}

/// Icon, title, developer, what it earns from. As tall while it loads as with a two-line title.
struct GooglePlayHeader: View {
    let content: StorePageContent
    let isWide: Bool

    private var titleSize: CGFloat { isWide ? 28 : 22 }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            StoreIcon(content: content, side: isWide ? 96 : 72, cornerShare: 0.2)
            if content.isLoading { placeholder } else { words }
        }
        .frame(maxWidth: .infinity, minHeight: content.showsLinkDetails ? 0 : (isWide ? 116 : 94), alignment: .topLeading)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(content.name).font(.system(size: titleSize, weight: .medium)).lineLimit(isWide ? 2 : 3).minimumScaleFactor(0.8)
            if let developer = content.listing?.developer {
                Text(developer).font(.system(size: 14, weight: .medium)).foregroundStyle(GooglePlayPalette.green).lineLimit(1)
            }
            if let monetization = content.monetization {
                Text(monetization).font(.system(size: 12)).foregroundStyle(GooglePlayPalette.secondaryText).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 9) {
            StoreSkeleton().frame(maxWidth: 220).frame(height: titleSize)
            StoreSkeleton().frame(width: 120, height: 14)
            StoreSkeleton().frame(width: 88, height: 11)
        }
        .padding(.top, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "4.9★ 12.3K reviews | 1M+ Downloads | Rated for 12+".
struct GooglePlayFacts: View {
    let content: StorePageContent
    let isWide: Bool

    private static let height: CGFloat = 46

    var body: some View {
        let facts = content.googlePlayFacts
        if content.isLoading || !facts.isEmpty {
            HStack(spacing: 0) {
                if content.isLoading {
                    ForEach(0..<3, id: \.self) { index in
                        if index > 0 { divider }
                        placeholder.frame(maxWidth: isWide ? 148 : .infinity)
                    }
                } else {
                    ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                        if index > 0 { divider }
                        cell(fact).frame(maxWidth: isWide ? 148 : .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: isWide ? .leading : .center)
            .frame(height: Self.height)
        }
    }

    private var divider: some View { GooglePlayPalette.outline.frame(width: 1, height: 24) }

    private var placeholder: some View {
        VStack(spacing: 7) {
            StoreSkeleton().frame(width: 40, height: 14)
            StoreSkeleton().frame(width: 64, height: 10)
        }
    }

    private func cell(_ fact: StorePageContent.GooglePlayFact) -> some View {
        VStack(spacing: 4) {
            value(fact).frame(height: 20)
            Text(fact.label).font(.system(size: 12)).foregroundStyle(GooglePlayPalette.secondaryText).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 6)
    }

    @ViewBuilder private func value(_ fact: StorePageContent.GooglePlayFact) -> some View {
        switch fact.kind {
        case .rating:
            HStack(spacing: 2) {
                Text(fact.value)
                Image(systemName: "star.fill").font(.system(size: 10))
            }
            .font(.system(size: 15, weight: .medium))
        case .downloads:
            Text(fact.value).font(.system(size: 15, weight: .medium))
        case .contentRating:
            Text(fact.value)
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 3)
                .frame(minWidth: 18, minHeight: 17)
                .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(GooglePlayPalette.text, lineWidth: 1.2) }
        }
    }
}

private struct GooglePlayInstall: View {
    let price: String?

    var body: some View {
        Text(price ?? "Install")
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(GooglePlayPalette.onGreen)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(GooglePlayPalette.green, in: Capsule())
            .help("The simulator installs nothing")
    }
}

struct GooglePlayAbout: View {
    let content: StorePageContent

    /// Two lines: a short description has at most 80 characters.
    private static let summaryHeight: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.system(size: 17, weight: .medium))
                Spacer(minLength: 8)
                Image(systemName: "arrow.right").font(.system(size: 16, weight: .medium)).foregroundStyle(GooglePlayPalette.secondaryText)
            }
            if content.isLoading {
                VStack(alignment: .leading, spacing: 8) {
                    StoreSkeleton().frame(height: 12)
                    StoreSkeleton().frame(width: 180, height: 12)
                }
                .frame(minHeight: Self.summaryHeight, alignment: .topLeading)
                StoreSkeleton(cornerRadius: 8).frame(width: 112, height: 32)
            }
            if let summary = content.listing?.summary {
                Text(summary)
                    .font(.system(size: 14))
                    .foregroundStyle(GooglePlayPalette.secondaryText)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: Self.summaryHeight, alignment: .topLeading)
            }
            if let category = content.listing?.category {
                Text(category)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(GooglePlayPalette.secondaryText)
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(GooglePlayPalette.outline, lineWidth: 1) }
            }
        }
    }

    private var title: String { content.listing?.isGame == true ? "About this game" : "About this app" }
}
