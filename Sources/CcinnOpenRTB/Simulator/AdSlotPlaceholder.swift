import RTBKit
import SwiftUI

/// The outlined slot while there is no ad in it: an opaque card saying why, and what to do about it. A banner or an in-feed
/// slot is its own card; a full-screen slot carries one in the middle, over the dimmed app.
struct AdSlotPlaceholder: View {
    let slot: AdSlotMessage
    let mode: SessionMode
    /// The size the slot is drawn at (its label).
    let size: CGSize
    /// The part of the slot the card is centred in (`nil`: the whole slot).
    var labelArea: CGRect?
    let perform: (AdSlotMessage.Action) -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    /// A slot at least this large carries its card; a smaller one is the card.
    nonisolated static let floatingCardSize = CGSize(width: 300, height: 320)

    private var isFloating: Bool { size.width >= Self.floatingCardSize.width && size.height >= Self.floatingCardSize.height }

    var body: some View {
        if slot.fillsSlot, let action = slot.action {
            // The whole slot is the hit area: no smaller than the ad's.
            Button { perform(action) } label: { drawing(action: action).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .help(action.title(in: mode, isShort: false) + " (⌘R)")
                .accessibilityLabel("\(action.title(in: mode, isShort: false)): ad slot, \(Self.sizeText(size)) points")
        } else {
            drawing(action: slot.action)
                .accessibilityElement(children: .contain)
        }
    }

    private func drawing(action: AdSlotMessage.Action?) -> some View {
        let palette = SimulatorPalette.palette(scheme)
        let area = labelArea ?? CGRect(origin: .zero, size: size)
        return ZStack(alignment: .topLeading) {
            AdSlotOutline(tint: Color(nsColor: palette.tint(slot.message.tone)), isHovered: isHovered, isFloating: isFloating,
                          ground: Color(nsColor: palette.ground))
            card(action: action, area: area.size, palette: palette)
                .frame(width: max(0, area.width), height: max(0, area.height))
                .offset(x: area.minX, y: area.minY)
        }
        .frame(width: max(0, size.width), height: max(0, size.height), alignment: .topLeading)
    }

    @ViewBuilder private func card(action: AdSlotMessage.Action?, area: CGSize, palette: SimulatorPalette) -> some View {
        let scale = Self.textScale(for: size)
        if isFloating {
            AdSlotCard(slot: slot, action: action, mode: mode, palette: palette, scale: scale, isHovered: isHovered, perform: perform)
                .frame(maxWidth: max(0, min(area.width - 40 * scale, 300 * scale)))
        } else {
            AdSlotContent(slot: slot, action: action, mode: mode, palette: palette, size: area, scale: scale, isHovered: isHovered, perform: perform)
        }
    }

    /// Type size relative to the phone size: 1 up to a 360 pt short side, growing with larger slots up to 3 (a 1080 pt
    /// TV slot), so the label stays legible however the canvas is zoomed to fit.
    nonisolated static func textScale(for size: CGSize) -> CGFloat {
        let shortSide = min(size.width, size.height)
        guard shortSide.isFinite, shortSide > 0 else { return 1 }
        return min(3, max(1, shortSide / 360))
    }

    /// `W × H` in whole points.
    nonisolated static func sizeText(_ size: CGSize) -> String {
        func points(_ value: CGFloat) -> Int { value.isFinite ? Int(max(0, min(value, 100_000)).rounded()) : 0 }
        return "\(points(size.width)) × \(points(size.height))"
    }
}

/// The slot's edges; a small slot's are filled, so what is behind never mixes with the text.
private struct AdSlotOutline: View {
    let tint: Color
    let isHovered: Bool
    let isFloating: Bool
    let ground: Color

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        ZStack {
            if isFloating {
                shape.fill(tint.opacity(isHovered ? 0.12 : 0.06))
            } else {
                shape.fill(ground)
                shape.fill(tint.opacity(isHovered ? 0.10 : 0))
            }
            // Over the dimmed app, the dashes need a line of their own to be seen on.
            if isFloating { shape.strokeBorder(.black.opacity(0.4), lineWidth: 2) }
            shape.strokeBorder(tint.opacity(isHovered ? 1 : 0.75), style: StrokeStyle(lineWidth: 1.4, dash: isHovered ? [] : [5, 4]))
        }
    }
}

/// The card a full-screen slot carries.
private struct AdSlotCard: View {
    let slot: AdSlotMessage
    let action: AdSlotMessage.Action?
    let mode: SessionMode
    let palette: SimulatorPalette
    let scale: CGFloat
    let isHovered: Bool
    let perform: (AdSlotMessage.Action) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18 * scale, style: .continuous)
        AdSlotContent(slot: slot, action: action, mode: mode, palette: palette, size: CGSize(width: 300 * scale, height: 300 * scale), scale: scale,
                      isHovered: isHovered, perform: perform)
            .padding(.vertical, 8 * scale)
            .fixedSize(horizontal: false, vertical: true)
            // The shadow is the card's: on the whole it would fall from the text too.
            .background(shape.fill(Color(nsColor: palette.raisedGround)).shadow(color: .black.opacity(0.28), radius: 18 * scale, y: 8 * scale))
            .overlay(shape.strokeBorder(Color(nsColor: palette.hairline), lineWidth: max(1, scale * 0.75)))
    }
}

/// The message with the slot's size and its button.
private struct AdSlotContent: View {
    let slot: AdSlotMessage
    let action: AdSlotMessage.Action?
    let mode: SessionMode
    let palette: SimulatorPalette
    let size: CGSize
    let scale: CGFloat
    let isHovered: Bool
    let perform: (AdSlotMessage.Action) -> Void

    @Environment(\.minimumTouchTarget) private var touchTarget

    private var isRow: Bool { size.height < SimulatorMessageLayout<EmptyView>.rowHeight }

    /// How far the button's hit area reaches above and below its pill: no gap of its own in the card.
    private var slack: CGFloat { slot.fillsSlot ? 0 : max(0, (touchTarget - 29 * scale) / 2) }

    /// A one-line slot has no room for a line of its own: the size goes with the title.
    private var message: SimulatorMessage {
        guard let fact = slot.fact else { return slot.message }
        var message = slot.message
        message.title += " · " + fact
        // The button says what there is to do.
        if isRow, action != nil { message.detail = nil }
        return message
    }

    var body: some View {
        SimulatorMessageLayout(message: message, size: size, scale: scale, palette: palette) {
            if let action {
                AdSlotButton(action: action, mode: mode, palette: palette, scale: scale, isShort: isRow, isPartOfSlot: slot.fillsSlot,
                             isHovered: isHovered, perform: perform)
                    .padding(.top, isRow ? 0 : 14 * scale - slack)
                    .padding(.bottom, isRow ? 0 : -slack)
            }
        }
    }
}

/// The card's button; in a slot that is a button itself, its picture.
private struct AdSlotButton: View {
    let action: AdSlotMessage.Action
    let mode: SessionMode
    let palette: SimulatorPalette
    let scale: CGFloat
    let isShort: Bool
    let isPartOfSlot: Bool
    let isHovered: Bool
    let perform: (AdSlotMessage.Action) -> Void

    @State private var isOwnHovered = false

    var body: some View {
        if isPartOfSlot {
            pill
        } else {
            // A finger's size, whatever the pill's.
            Button { perform(action) } label: { pill.touchTarget() }
                .buttonStyle(.plain)
                .onHover { isOwnHovered = $0 }
                .accessibilityLabel(action.title(in: mode, isShort: false))
        }
    }

    private var pill: some View {
        let isReal = action.isReal(in: mode)
        let isLit = isHovered || isOwnHovered
        let fill = isReal ? (isLit ? palette.realActionHovered : palette.realAction) : (isLit ? palette.actionHovered : palette.action)
        return HStack(spacing: 5 * scale) {
            if action != .askForRealMode { Image(systemName: "play.fill").font(.system(size: 9 * scale, weight: .bold)) }
            Text(action.title(in: mode, isShort: isShort)).fontWeight(.semibold)
            if action != .askForRealMode { Text("⌘R").opacity(0.75) }
        }
        .font(.system(size: (isShort ? 11 : 12.5) * scale))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(Color(nsColor: isReal ? palette.onRealAction : palette.onAction))
        .padding(.horizontal, (isShort ? 9 : 14) * scale)
        .padding(.vertical, (isShort ? 4 : 7) * scale)
        .background(Capsule().fill(Color(nsColor: fill)))
    }
}
