import SwiftUI

// What both stores' pages are built from.

/// The screen a store page is drawn on, and the sizes that follow from it (device points).
struct StorePageMetrics: Equatable {
    /// Android's `sw600dp` and the iPad's regular size classes: a phone on its side is still a phone.
    static let wideSide: CGFloat = 600

    var size: CGSize
    var insets: EdgeInsets

    /// Between the safe-area insets.
    var width: CGFloat { max(0, size.width - insets.leading - insets.trailing) }
    var isWide: Bool { min(size.width, size.height) >= Self.wideSide }

    /// A strip of screenshots that leaves the rest of the page in sight.
    func screenshotHeight(phone: CGFloat, wide: CGFloat) -> CGFloat {
        min(isWide ? wide : phone, max(140, size.height * 0.55))
    }
}

/// A placeholder where the listing's words and pictures will be. It pulses by the clock, not by an animation: one started
/// while the screen slides in would carry on with the slide.
struct StoreSkeleton: View {
    var cornerRadius: CGFloat = 4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                fill(0.1)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 15)) { context in
                    fill(0.09 + 0.03 * cos(context.date.timeIntervalSinceReferenceDate * .pi / 0.9))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func fill(_ opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.primary.opacity(opacity))
    }
}

/// The app's icon: the listing's, a placeholder while it loads, or the name's initial when there is none.
struct StoreIcon: View {
    let content: StorePageContent
    let side: CGFloat
    /// A share of the side: 20% on Google Play, 22.5% on the App Store.
    let cornerShare: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * cornerShare, style: .continuous)
        Group {
            if let image = content.icon?.image {
                Image(decorative: image.cgImage, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else if content.isLoading || content.icon != nil {
                StoreSkeleton(cornerRadius: 0)
            } else {
                AppIconTile(name: content.name, size: side)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5) }
    }
}

/// The screenshots side by side, scrolled sideways to the screen's edges; as tall before they load as after.
struct StoreScreenshotStrip: View {
    let pictures: [StorePageContent.Picture]
    let isLoading: Bool
    let height: CGFloat
    /// Width over height, until a screenshot says.
    let placeholderRatio: CGFloat
    let cornerRadius: CGFloat
    let spacing: CGFloat
    let leading: CGFloat
    let trailing: CGFloat

    var body: some View {
        if isLoading || !pictures.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: spacing) {
                    if isLoading {
                        ForEach(0..<4, id: \.self) { _ in placeholder }
                    } else {
                        ForEach(pictures) { screenshot($0.image) }
                    }
                }
                .padding(.leading, leading)
                .padding(.trailing, trailing)
            }
            .frame(height: height)
        }
    }

    /// The first screenshot that loaded is as wide as the others will be.
    private var ratio: CGFloat {
        pictures.lazy.compactMap(\.image).first.map { Self.bounded($0.aspectRatio) } ?? placeholderRatio
    }

    private static func bounded(_ ratio: CGFloat) -> CGFloat { min(2.4, max(0.4, ratio)) }

    private var placeholder: some View {
        StoreSkeleton(cornerRadius: cornerRadius).frame(width: height * ratio, height: height)
    }

    @ViewBuilder private func screenshot(_ image: StoreImage?) -> some View {
        if let image {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            Image(decorative: image.cgImage, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: height * Self.bounded(image.aspectRatio), height: height)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
        } else {
            placeholder
        }
    }
}

/// Why the page shows only what the link says: said quietly, with a way to ask again.
struct StoreNote: View {
    let content: StorePageContent
    let accent: Color
    /// `nil`: not offered (Offline).
    let onRetry: (() -> Void)?

    var body: some View {
        if let note = content.note {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "info.circle").font(.system(size: 12))
                VStack(alignment: .leading, spacing: 0) {
                    Text(note).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    if content.canRetry, let onRetry {
                        Button(action: onRetry) {
                            Text("Try again").font(.system(size: 13, weight: .semibold)).foregroundStyle(accent).touchTarget()
                        }
                        .buttonStyle(.plain)
                        .help("Ask the store for the app's public listing again")
                    }
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// What an engineer needs of the click: its link, decoded. Folded away at the end of a page that has a listing.
struct StoreLinkSection: View {
    let content: StorePageContent

    @State private var choice: Bool?

    private var isExpanded: Bool { choice ?? content.showsLinkDetails }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { choice = !isExpanded } label: {
                HStack(spacing: 10) {
                    Image(systemName: "link").font(.system(size: 14)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Link details").font(.system(size: 15, weight: .semibold))
                        Text("Opened from an ad").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .touchTarget()
            }
            .buttonStyle(.plain)
            .help("The click's own link and its parameters, decoded")
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded { LinkDetails(rows: content.linkRows) }
        }
    }
}
