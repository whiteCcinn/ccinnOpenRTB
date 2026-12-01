import RTBKit
import SwiftUI

/// The ad (through the renderers' `AdView`) or, while there is none, an outlined slot saying why. Both are drawn at
/// `size`, and the placeholder's label is that size: what the slot says is what it is.
///
/// The simulator's own text in the slot (the placeholder's label, a renderer's message) goes to the slot's part on one
/// screen when a dual-screen hinge crosses it, and is sized for the 10-foot UI on a CTV (`SimulatorTextLayout`).
struct AdSlotView: View {
    let session: AdSession
    let size: CGSize
    /// Where the placeholder's label goes inside the slot; `nil`: found from where the slot is on the screen.
    var labelArea: CGRect?

    var body: some View {
        GeometryReader { proxy in
            let area = textArea(in: proxy)
            slot(textArea: area)
                .environment(\.simulatorTextArea, area)
                .environment(\.simulatorTextScale, SimulatorTextLayout.scale(device: session.device, slot: size))
                .coordinateSpace(name: SimulatorTextLayout.adSpace)
        }
        .frame(width: size.width, height: size.height)
    }

    private func textArea(in proxy: GeometryProxy) -> CGRect {
        if let labelArea { return labelArea }
        let slotFrame: CGRect = proxy.frame(in: .named(SimulatorTextLayout.screenSpace))
        return AdSizing.placeholderLabelRect(slot: slotFrame, layout: session.layout)
    }

    @ViewBuilder private func slot(textArea: CGRect) -> some View {
        if let request = session.renderRequest {
            AdView(request: request, host: session.rendererHost)
                .frame(width: size.width, height: size.height)
                .clipped()
                .id(request.generation)
        } else {
            AdSlotPlaceholder(slot: AdSlotMessage(session.slotContext, size: size), mode: session.sessionMode, size: size, labelArea: textArea,
                              perform: session.perform)
                .frame(width: size.width, height: size.height)
                .environment(\.minimumTouchTarget, TouchTarget.minimumSide(for: session.device))
        }
    }
}

extension AdSession {
    var slotContext: AdSlotMessage.Context {
        AdSlotMessage.Context(phase: phase, format: slotCandidate?.format, input: parsed.kind, isParsing: isParsing,
                              hasBid: selectedCandidate != nil, mode: sessionMode)
    }

    /// The slot's button was pressed.
    func perform(_ action: AdSlotMessage.Action) {
        switch action {
        case .render, .renderAgain: render()
        case .askForRealMode: requestRealMode()
        }
    }
}
