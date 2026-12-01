import AppKit
import SwiftUI
import WebKit

/// An HTML / MRAID creative in the ad slot. An MRAID `expand()` moves the same web view into a sheet at the expanded
/// size (the simulator clips the slot, so the expanded ad cannot overflow it); closing the sheet is the container's close.
struct HTMLAdView: View {
    let markup: String
    let request: RenderRequest
    let host: any AdRenderingHost

    @State private var model: HTMLAdModel?

    var body: some View {
        let blocksNetwork = HTMLAdModel.blocksNetwork(host.monitor)
        let key = HTMLAdModel.loadKey(markup: markup, request: request, blocksNetwork: blocksNetwork)
        ZStack {
            if let model {
                HTMLAdContent(model: model, request: request, host: host)
            } else {
                Color.clear
            }
        }
        .task(id: key) {
            let active = activeModel()
            active.load(markup: markup, request: request, blocksNetwork: blocksNetwork)
            active.follow(request)
        }
        .onChange(of: MRAIDEnvironment(request: request)) { model?.follow(request) }
        .onChange(of: request.covered) { model?.follow(request) }
        .onChange(of: request.shakes) { model?.shake() }
        .onDisappear {
            model?.teardown()
        }
    }

    /// The model, created once per appearance (a torn-down one is replaced when the view comes back).
    private func activeModel() -> HTMLAdModel {
        if let model, !model.isTornDown { return model }
        let created = HTMLAdModel(host: host)
        model = created
        return created
    }
}

private struct HTMLAdContent: View {
    @Bindable var model: HTMLAdModel
    let request: RenderRequest
    let host: any AdRenderingHost
    @Environment(\.adOverlay) private var overlay

    var body: some View {
        FullscreenChrome(request: request, isShown: model.status == .ready, customClose: model.customClose, isClosed: model.isClosed,
                         host: host, onClose: { model.containerClose(fullscreen: true) }) {
            ZStack(alignment: .topLeading) {
                if isInSlot {
                    CreativeWebViewHost(webView: model.controller.webView) { isInSlot }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if overlay == nil {
                    RendererMessageView(symbol: "arrow.up.left.and.arrow.down.right", title: "Expanded (MRAID)",
                                        detail: "The expanded ad is shown in a sheet.")
                }
                if case let .failed(message) = model.status {
                    RendererMessageView(symbol: "exclamationmark.triangle", title: "The creative did not load", detail: message)
                }
            }
        }
        .onChange(of: model.presentation, initial: true) { _, presentation in
            if presentation == .slot { overlay?.dismiss(model) } else { overlay?.present(model) }
        }
        .onDisappear { overlay?.dismiss(model) }
        .sheet(isPresented: Binding(get: { overlay == nil && model.isExpanded && !model.isClosed },
                                    set: { presented in if !presented, model.isExpanded { model.containerClose(fullscreen: false) } })) {
            ExpandedCreativeSheet(model: model)
        }
    }

    /// The overlay draws an expanded or resized ad; without one, a resized ad stays in its slot and an expanded one is in a
    /// sheet.
    private var isInSlot: Bool {
        switch model.presentation {
        case .slot: true
        case .resized: overlay == nil
        case .expanded: false
        }
    }
}

/// The expanded MRAID creative where no device presents it, with the container's close control (an invisible 50 × 50
/// region when the creative uses custom close).
private struct ExpandedCreativeSheet: View {
    @Bindable var model: HTMLAdModel

    private var size: CGSize {
        guard case let .expanded(frame) = model.presentation else { return CGSize(width: 320, height: 480) }
        return CGSize(width: max(50, frame.width), height: max(50, frame.height))
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            CreativeWebViewHost(webView: model.controller.webView) { model.isExpanded }
                .frame(width: size.width, height: size.height)
            closeControl
        }
        .background(Color.black)
    }

    @ViewBuilder private var closeControl: some View {
        if model.customClose {
            CustomCloseRegion(label: "Close expanded ad") { model.containerClose(fullscreen: false) }
        } else {
            CloseControl(label: "Close expanded ad") { model.containerClose(fullscreen: false) }
        }
    }
}

/// Hosts a web view that lives in a model (not in the view): the same `WKWebView` moves between the slot and what is drawn
/// over the app. Only the active host owns it; dismantling never tears the creative down.
struct CreativeWebViewHost: NSViewRepresentable {
    let webView: WKWebView
    /// Asked when SwiftUI updates the host, not when its view was described: a host on its way out must not take the web
    /// view back from the one that has it now.
    let isActive: @MainActor () -> Bool

    func makeNSView(context: Context) -> CreativeContainer {
        let container = CreativeContainer()
        container.wantsLayer = true
        return container
    }

    func updateNSView(_ container: CreativeContainer, context: Context) {
        if isActive() {
            guard webView.superview !== container else { return }
            webView.removeFromSuperview()
            webView.autoresizingMask = []
            container.addSubview(webView)
            container.fit(webView)
        } else if webView.superview === container {
            webView.removeFromSuperview()
        }
    }

    static func dismantleNSView(_ container: CreativeContainer, coordinator: ()) {
        for subview in container.subviews { subview.removeFromSuperview() }
    }
}

/// Gives the web view in it whole points. Autoresizing keeps the fractions of every size it goes through, and WebKit cuts
/// a viewport's down: 360 points would become a `min-width: 360px` rule that no longer holds.
final class CreativeContainer: NSView {
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        for subview in subviews { fit(subview) }
    }

    func fit(_ view: NSView) {
        view.frame = NSRect(x: 0, y: 0, width: bounds.width.rounded(), height: bounds.height.rounded())
    }
}
