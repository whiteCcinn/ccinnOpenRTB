import SwiftUI

/// What the simulator says in an ad's place: a title, why, and how pressing it is.
struct SimulatorMessage: Equatable, Sendable {
    enum Tone: CaseIterable, Sendable {
        /// Waiting for the user, or on its way.
        case neutral
        /// Nothing to show, by the bid's own doing (a no-bid).
        case quiet
        /// The user is needed, or the bid lost.
        case attention
        case failure
    }

    var symbol: String
    var title: String
    var detail: String?
    var tone: Tone = .neutral
    /// A spinner instead of the symbol.
    var isBusy = false
}

/// The colours of the simulator's own words on the device. They belong to an opaque ground, so they read the same over an
/// article, a photo, a black full-screen backdrop or a creative that failed halfway — unlike the appearance's own text
/// colours, which vanish on a ground of the other appearance.
struct SimulatorPalette: Equatable {
    let ground: NSColor
    let raisedGround: NSColor
    let hairline: NSColor
    let title: NSColor
    let detail: NSColor
    private let tints: [SimulatorMessage.Tone: NSColor]
    /// Text on a filled `action`.
    let onAction: NSColor
    let action: NSColor
    let actionHovered: NSColor
    /// A button whose press sends trackers.
    let realAction: NSColor
    let realActionHovered: NSColor
    let onRealAction: NSColor

    func tint(_ tone: SimulatorMessage.Tone) -> NSColor { tints[tone] ?? title }

    static func palette(_ scheme: ColorScheme) -> SimulatorPalette { scheme == .dark ? dark : light }

    static let light = SimulatorPalette(
        ground: .hex(0xF4F6F8), raisedGround: .hex(0xFFFFFF), hairline: .hex(0xD3DAE2), title: .hex(0x10161D), detail: .hex(0x47525F),
        tints: [.neutral: .hex(0x0E7490), .quiet: .hex(0x4B5563), .attention: .hex(0xA84C06), .failure: .hex(0xB91C1C)],
        onAction: .hex(0xFFFFFF), action: .hex(0x0E7490), actionHovered: .hex(0x0A5C73),
        realAction: .hex(0xB91C1C), realActionHovered: .hex(0x991B1B), onRealAction: .hex(0xFFFFFF))

    static let dark = SimulatorPalette(
        ground: .hex(0x14181E), raisedGround: .hex(0x1D232B), hairline: .hex(0x36404C), title: .hex(0xF4F7FA), detail: .hex(0xB4BFCB),
        tints: [.neutral: .hex(0x22D3EE), .quiet: .hex(0xA9B4C0), .attention: .hex(0xFBBF24), .failure: .hex(0xF98080)],
        onAction: .hex(0x06222A), action: .hex(0x22D3EE), actionHovered: .hex(0x67E3F5),
        realAction: .hex(0xF98080), realActionHovered: .hex(0xFCA5A5), onRealAction: .hex(0x2A0606))
}

extension EnvironmentValues {
    /// The ad is on a full-screen surface (black behind it): the simulator's own words are dark, whatever the appearance.
    @Entry var isFullScreenSurface = false
}

/// A message laid out for the room it has: a row in a banner, a column anywhere else. Draws no ground of its own.
struct SimulatorMessageLayout<Accessory: View>: View {
    /// Below this height there is room for one line.
    static var rowHeight: CGFloat { 90 }

    let message: SimulatorMessage
    let size: CGSize
    let scale: CGFloat
    let palette: SimulatorPalette
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        if size.height < Self.rowHeight {
            SimulatorMessageRow(message: message, scale: scale, palette: palette, accessory: accessory)
        } else {
            SimulatorMessageColumn(message: message, scale: scale, palette: palette, accessory: accessory)
        }
    }
}

extension SimulatorMessageLayout where Accessory == EmptyView {
    init(message: SimulatorMessage, size: CGSize, scale: CGFloat, palette: SimulatorPalette) {
        self.init(message: message, size: size, scale: scale, palette: palette, accessory: { EmptyView() })
    }
}

/// One line: what fits of symbol, title, detail and button, in that order of importance.
private struct SimulatorMessageRow<Accessory: View>: View {
    let message: SimulatorMessage
    let scale: CGFloat
    let palette: SimulatorPalette
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(detail: message.detail, lines: 1, titleLines: 1)
            row(detail: message.detail, lines: 2, titleLines: 1)
            row(detail: nil, lines: 1, titleLines: 2)
            HStack(spacing: 6 * scale) {
                symbol
                title(lines: 2)
            }
            symbol
        }
        .padding(.horizontal, 8 * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .font(.system(size: 11 * scale))
    }

    private func row(detail: String?, lines: Int, titleLines: Int) -> some View {
        HStack(spacing: 8 * scale) {
            symbol
            VStack(alignment: .leading, spacing: 1) {
                title(lines: titleLines)
                if let detail {
                    Text(detail)
                        .font(.system(size: 10 * scale))
                        .foregroundStyle(Color(nsColor: palette.detail))
                        .lineLimit(lines)
                        .fixedSize(horizontal: lines == 1, vertical: true)
                        // Two lines: what `ViewThatFits` asks for is the width of one half, not of the whole text.
                        .frame(idealWidth: lines == 1 ? nil : 150 * scale, maxWidth: lines == 1 ? nil : .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
            accessory()
        }
    }

    private func title(lines: Int) -> some View {
        Text(message.title)
            .fontWeight(.semibold)
            .foregroundStyle(Color(nsColor: palette.title))
            .lineLimit(lines)
            .fixedSize(horizontal: lines == 1, vertical: true)
    }

    private var symbol: some View {
        SimulatorMessageSymbol(message: message, pointSize: 13 * scale, palette: palette)
    }
}

private struct SimulatorMessageColumn<Accessory: View>: View {
    let message: SimulatorMessage
    let scale: CGFloat
    let palette: SimulatorPalette
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        ViewThatFits(in: .vertical) {
            column(badge: true, detailLines: nil)
            column(badge: false, detailLines: nil)
            column(badge: false, detailLines: 3)
            column(badge: false, detailLines: 1)
        }
        .padding(14 * scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func column(badge: Bool, detailLines: Int?) -> some View {
        VStack(spacing: 0) {
            if badge {
                SimulatorMessageSymbol(message: message, pointSize: 20 * scale, palette: palette)
                    .frame(width: 46 * scale, height: 46 * scale)
                    .background(Circle().fill(Color(nsColor: palette.tint(message.tone)).opacity(0.14)))
                    .padding(.bottom, 10 * scale)
            }
            Text(message.title)
                .font(.system(size: 15 * scale, weight: .semibold))
                .foregroundStyle(Color(nsColor: palette.title))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = message.detail {
                Text(detail)
                    .font(.system(size: 12 * scale))
                    .foregroundStyle(Color(nsColor: palette.detail))
                    .multilineTextAlignment(.center)
                    .lineLimit(detailLines)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4 * scale)
            }
            accessory()
        }
    }
}

private struct SimulatorMessageSymbol: View {
    let message: SimulatorMessage
    let pointSize: CGFloat
    let palette: SimulatorPalette

    var body: some View {
        let tint = Color(nsColor: palette.tint(message.tone))
        if message.isBusy {
            SimulatorSpinner(tint: tint, side: pointSize * 1.15)
        } else {
            Image(systemName: message.symbol)
                .font(.system(size: pointSize, weight: .semibold))
                .foregroundStyle(tint)
        }
    }
}

/// A turning arc in the card's own colour: the system's spinner follows the window's appearance, not the card's.
private struct SimulatorSpinner: View {
    private static let secondsPerTurn = 0.9

    let tint: Color
    let side: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reducesMotion)) { context in
            let turns = context.date.timeIntervalSinceReferenceDate / Self.secondsPerTurn
            ZStack {
                Circle().stroke(tint.opacity(0.22), lineWidth: side * 0.14)
                Circle()
                    .trim(from: 0, to: 0.3)
                    .stroke(tint, style: StrokeStyle(lineWidth: side * 0.14, lineCap: .round))
                    .rotationEffect(.degrees(turns.truncatingRemainder(dividingBy: 1) * 360))
            }
            .padding(side * 0.07)
            .frame(width: side, height: side)
        }
        .accessibilityLabel("In progress")
    }
}
