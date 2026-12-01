import AppKit
import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// Visual language: one accent ("signal teal"), adaptive colours per request category and delivery, consistent metrics.
enum Theme {
    static let accent = Color(nsColor: .appAccent)

    enum Metrics {
        static let cornerRadius: CGFloat = 10
        static let smallCornerRadius: CGFloat = 6
        static let cardPadding: CGFloat = 14
    }

    static let monospaced = Font.system(size: 12, design: .monospaced)
    static let monospacedSmall = Font.system(size: 11, design: .monospaced)

    // MARK: Request categories

    /// Read as text on the badge's own tint, on every row of the Network list (`BadgeContrastTests`).
    static func color(for category: TrackerCategory) -> Color {
        let color: NSColor = switch category {
        case .win: .adaptive(light: .hex(0x166534), dark: .hex(0x4ADE80))
        case .billing: .adaptive(light: .hex(0x115E59), dark: .hex(0x2DD4BF))
        case .loss: .adaptive(light: .hex(0x4B5563), dark: .hex(0xB6BDC9))
        case .impression: .adaptive(light: .hex(0x1D4ED8), dark: .hex(0x93C5FD))
        case .viewability: .adaptive(light: .hex(0x155E75), dark: .hex(0x22D3EE))
        case .event: .adaptive(light: .hex(0x4338CA), dark: .hex(0xA5B4FC))
        case .click: .adaptive(light: .hex(0xA83A0A), dark: .hex(0xFDA560))
        case .navigation: .adaptive(light: .hex(0x9D174D), dark: .hex(0xF9A8D4))
        case .error: .adaptive(light: .hex(0xB91C1C), dark: .hex(0xFCA5A5))
        case .verification: .adaptive(light: .hex(0x7E22CE), dark: .hex(0xD8B4FE))
        case .content: .adaptive(light: .hex(0x78350F), dark: .hex(0xFBBF24))
        case .creative: .adaptive(light: .hex(0x065F46), dark: .hex(0x6EE7B7))
        case .bidRequest: .adaptive(light: .hex(0x334155), dark: .hex(0xCBD5E1))
        case .userSync: .adaptive(light: .hex(0x7C5A06), dark: .hex(0xFDE047))
        }
        return Color(nsColor: color)
    }

    static func icon(for category: TrackerCategory) -> String {
        switch category {
        case .win: "trophy"
        case .billing: "dollarsign.circle"
        case .loss: "xmark.circle"
        case .impression: "eye"
        case .viewability: "eye.circle"
        case .event: "play.circle"
        case .click: "cursorarrow.click"
        case .navigation: "arrow.up.forward.app"
        case .error: "exclamationmark.triangle"
        case .verification: "checkmark.seal"
        case .content: "doc.richtext"
        case .creative: "paintbrush"
        case .bidRequest: "paperplane"
        case .userSync: "link"
        }
    }

    static func label(for category: TrackerCategory) -> String {
        switch category {
        case .win: "Win"
        case .billing: "Billing"
        case .loss: "Loss"
        case .impression: "Impression"
        case .viewability: "Viewability"
        case .event: "Event"
        case .click: "Click"
        case .navigation: "Navigation"
        case .error: "Error"
        case .verification: "Verification"
        case .content: "Content"
        case .creative: "Creative"
        case .bidRequest: "Bid request"
        case .userSync: "User sync"
        }
    }

    // MARK: Delivery (the "mode" column)

    static func color(for delivery: NetworkDelivery) -> Color {
        switch delivery {
        case .simulated: Color(nsColor: .adaptive(light: .hex(0x6D28D9), dark: .hex(0xC4B5FD)))
        case .network: Color(nsColor: .adaptive(light: .hex(0xB91C1C), dark: .hex(0xFCA5A5)))
        case .blocked: Color(nsColor: .adaptive(light: .hex(0x9A3412), dark: .hex(0xFDBA74)))
        case .local: Color(nsColor: .adaptive(light: .hex(0x075985), dark: .hex(0x7DD3FC)))
        case .renderer: Color(nsColor: .adaptive(light: .hex(0x115E59), dark: .hex(0x5EEAD4)))
        case .browser: Color(nsColor: .adaptive(light: .hex(0x9D174D), dark: .hex(0xF9A8D4)))
        case .offline: Color(nsColor: .adaptive(light: .hex(0x475569), dark: .hex(0xCBD5E1)))
        }
    }

    static func icon(for delivery: NetworkDelivery) -> String {
        switch delivery {
        case .simulated: "circle.dashed"
        case .network: "antenna.radiowaves.left.and.right"
        case .blocked: "nosign"
        case .local: "internaldrive"
        case .renderer: "play.rectangle"
        case .browser: "safari"
        case .offline: "wifi.slash"
        }
    }

    // MARK: States

    static func color(for state: NetworkEntryState) -> Color {
        switch state {
        case .simulated: .secondary
        case .blocked: warning
        case .pending: pending
        case let .completed(status): status >= 400 ? problem : status >= 300 ? warning : success
        case .failed: problem
        }
    }

    static let success = Color(nsColor: .adaptive(light: .hex(0x166534), dark: .hex(0x86EFAC)))
    static let pending = Color(nsColor: .adaptive(light: .hex(0x1D4ED8), dark: .hex(0x93C5FD)))

    static func statusText(for entry: NetworkEntry) -> String {
        entry.isPlayerCancelled ? "dropped" : statusText(for: entry.state)
    }

    static func statusText(for state: NetworkEntryState) -> String {
        switch state {
        case .simulated: "—"
        case .blocked: "blocked"
        case .pending: "pending"
        case let .completed(status): status > 0 ? "\(status)" : "loaded"
        case .failed: "failed"
        }
    }

    /// Failed, refused, not sent.
    static let problem = Color(nsColor: .adaptive(light: .hex(0xB91C1C), dark: .hex(0xFCA5A5)))
    /// An unknown macro, a redirect not followed.
    static let warning = Color(nsColor: .adaptive(light: .hex(0x8A4B08), dark: .hex(0xFBBF24)))
}

extension NSColor {
    static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil ? dark : light
        }
    }

    static func hex(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static let appAccent = adaptive(light: .hex(0x0E7490), dark: .hex(0x22D3EE))
    static let macroReplaced = adaptive(light: .hex(0x15803D), dark: .hex(0x86EFAC))
    static let macroUnknown = adaptive(light: .hex(0xC2410C), dark: .hex(0xFDBA74))
}

enum Format {
    static func bytes(_ value: Int?) -> String {
        guard let value else { return "—" }
        guard value > 0 else { return "0 B" }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .binary)
    }

    static func duration(milliseconds: Double) -> String {
        guard milliseconds.isFinite else { return "—" }
        if milliseconds < 1 { return "<1 ms" }
        if milliseconds < 1000 { return "\(Int(milliseconds.rounded())) ms" }
        if milliseconds < 60_000 { return String(format: "%.2f s", milliseconds / 1000) }
        let seconds = Int(min(milliseconds / 1000, Double(Int32.max)))
        return "\(seconds / 60)m \(seconds % 60)s"
    }

    static func duration(seconds: Double?) -> String {
        guard let seconds else { return "—" }
        return duration(milliseconds: seconds * 1000)
    }

    /// "+1,234": milliseconds, exactly.
    static func offset(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "—" }
        let milliseconds = Int(min(max(seconds * 1000, -Double(Int32.max)), Double(Int32.max)).rounded())
        return (milliseconds < 0 ? "−" : "+") + milliseconds.magnitude.formatted(.number)
    }

    /// Time since something, to read at a glance: "+312 ms", "+7.23 s", "+34:42", "+1:02:05".
    static func elapsed(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "—" }
        let sign = seconds <= -0.0005 ? "−" : "+"
        let value = min(abs(seconds), Double(Int32.max))
        // The unit is chosen for the rounded value: 59.996 s is a minute, not "60.00 s".
        if (value * 1000).rounded() < 1000 { return "\(sign)\(Int((value * 1000).rounded())) ms" }
        if (value * 100).rounded() < 6000 { return sign + String(format: "%.2f s", value) }
        let total = Int(value.rounded())
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        return sign + (hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest))
    }
}

/// Small rounded label used for categories, modes and states: a tinted capsule, or the tinted text alone where a capsule
/// next to it already carries the row.
struct Badge: View {
    enum Style {
        case capsule, plain
    }

    let text: String
    var color: Color = .secondary
    var systemImage: String?
    var style: Style = .capsule

    /// How strongly the capsule is tinted (`BadgeContrastTests` holds the text's contrast on it).
    static let fillOpacity = 0.1

    var body: some View {
        HStack(spacing: 3.5) {
            if let systemImage { Image(systemName: systemImage).imageScale(.small) }
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .lineLimit(1)
        .padding(.horizontal, style == .capsule ? 6 : 0)
        .padding(.vertical, 2)
        .foregroundStyle(color)
        .background { if style == .capsule { Capsule().fill(color.opacity(Self.fillOpacity)) } }
        .fixedSize()
    }
}

struct CategoryBadge: View {
    let category: TrackerCategory

    var body: some View {
        Badge(text: Theme.label(for: category), color: Theme.color(for: category), systemImage: Theme.icon(for: category))
    }
}

struct DeliveryBadge: View {
    let delivery: NetworkDelivery
    var style: Badge.Style = .plain

    var body: some View {
        Badge(text: delivery.label, color: Theme.color(for: delivery), systemImage: Theme.icon(for: delivery), style: style)
    }
}

enum Pasteboard {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The app mark (a phone showing an ad, with network waves), drawn in SwiftUI to match the app icon.
struct AppLogo: View {
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.05, green: 0.62, blue: 0.72), Color(red: 0.10, green: 0.16, blue: 0.45)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                .fill(.white.opacity(0.95))
                .frame(width: size * 0.34, height: size * 0.6)
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.03)
                        .fill(Color(red: 0.98, green: 0.72, blue: 0.16))
                        .frame(width: size * 0.24, height: size * 0.13)
                        .overlay(Text("AD").font(.system(size: size * 0.08, weight: .heavy)).foregroundStyle(Color(red: 0.1, green: 0.16, blue: 0.45)))
                }
                .offset(x: -size * 0.1)
            ForEach(0..<3) { ring in
                Circle()
                    .trim(from: 0.38, to: 0.62)
                    .stroke(.white.opacity(0.9 - Double(ring) * 0.22), style: StrokeStyle(lineWidth: size * 0.045, lineCap: .round))
                    .frame(width: size * (0.22 + CGFloat(ring) * 0.16), height: size * (0.22 + CGFloat(ring) * 0.16))
                    .rotationEffect(.degrees(180))
                    .offset(x: size * 0.12)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.15), radius: size * 0.08, y: size * 0.04)
    }
}

/// Settings ▸ General ▸ Appearance.
enum AppearancePreference: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    static let key = "appearance"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Applies the appearance setting and the accent; use on every window's root view.
struct AppAppearance: ViewModifier {
    @AppStorage(AppearancePreference.key) private var appearance = AppearancePreference.system.rawValue

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(AppearancePreference(rawValue: appearance)?.colorScheme)
            .tint(Theme.accent)
    }
}

extension View {
    func appAppearance() -> some View { modifier(AppAppearance()) }
}
