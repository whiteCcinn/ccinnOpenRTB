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

    var body: some View {
        FullscreenChrome(request: request, isShown: model.status == .ready, customClose: model.customClose, isClosed: model.isClosed,
                         host: host, onClose: { model.containerClose(fullscreen: true) }) {
            ZStack(alignment: .topLeading) {
                if model.isExpanded {
                    expandedPlaceholder
                } else {
                    CreativeWebViewHost(webView: model.controller.webView, isActive: true)
                        .frame(width: model.resizedSize.map { CGFloat($0.width) }, height: model.resizedSize.map { CGFloat($0.height) })
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if case let .failed(message) = model.status {
                    RendererMessageView(symbol: "exclamationmark.triangle", title: "The creative did not load", detail: message)
                }
            }
        }
        .sheet(isPresented: Binding(get: { model.isExpanded && !model.isClosed },
                                    set: { presented in if !presented, model.isExpanded { model.containerClose(fullscreen: false) } })) {
            ExpandedCreativeSheet(model: model)
        }
    }

    private var expandedPlaceholder: some View {
        RendererMessageView(symbol: "arrow.up.left.and.arrow.down.right", title: "Expanded (MRAID)",
                            detail: "The expanded ad is shown in a sheet.")
    }
}

/// The expanded MRAID creative at its expanded size, with the container's close control (an invisible 50 × 50 region
/// when the creative uses custom close).
private struct ExpandedCreativeSheet: View {
    @Bindable var model: HTMLAdModel

    var body: some View {
        let size = model.expandedSize ?? MRAIDSize(width: 320, height: 480)
        ZStack(alignment: .topTrailing) {
            CreativeWebViewHost(webView: model.controller.webView, isActive: model.isExpanded)
                .frame(width: max(50, CGFloat(size.width)), height: max(50, CGFloat(size.height)))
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

/// Hosts a web view that lives in a model (not in the view): the same `WKWebView` can move between the slot and the
/// expanded sheet. Only an active host owns it; dismantling never tears the creative down.
struct CreativeWebViewHost: NSViewRepresentable {
    let webView: WKWebView
    let isActive: Bool

    func makeNSView(context: Context) -> CreativeContainer {
        let container = CreativeContainer()
        container.wantsLayer = true
        return container
    }

    func updateNSView(_ container: CreativeContainer, context: Context) {
        if isActive {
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
