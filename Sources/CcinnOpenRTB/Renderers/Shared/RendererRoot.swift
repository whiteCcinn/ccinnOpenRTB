import RTBKit
import SwiftUI

/// Picks the renderer for a request (`RendererKind`) and runs the Real-mode script trackers the host lists.
struct RendererRoot: View {
    let request: RenderRequest
    let host: any AdRenderingHost

    var body: some View {
        content
            .environment(\.minimumTouchTarget, TouchTarget.minimumSide(for: request.device))
            .environment(\.isFullScreenSurface, request.placement.isFullScreen)
            .scriptTrackers(host: host)
    }

    @ViewBuilder private var content: some View {
        switch RendererKind.resolve(request) {
        case let .html(markup):
            HTMLAdView(markup: markup, request: request, host: host)
        case let .image(banner):
            ImageBannerView(banner: banner, request: request, host: host)
        case let .native(ad):
            NativeAdView(ad: ad, request: request, host: host)
        case let .video(vast):
            VASTPlayerView(vast: vast, request: request, host: host, role: .ad(audioOnly: false))
        case let .audio(vast):
            VASTPlayerView(vast: vast, request: request, host: host, role: .ad(audioOnly: true))
        case let .message(title, detail):
            RendererMessageView(symbol: "rectangle.dashed", title: title, detail: detail)
        }
    }
}

/// A renderer's own state message (nothing to draw, a load failure, a closed ad): in the simulator's text area (never
/// under a hinge) and at its text scale (the 10-foot UI on a CTV), on an opaque ground of its own so it reads over
/// whatever the ad left there. Dark on a full-screen surface, where the ad's backdrop is black.
struct RendererMessageView: View {
    let symbol: String
    let title: String
    var detail: String?

    @Environment(\.simulatorTextScale) private var scale
    @Environment(\.isFullScreenSurface) private var isFullScreen
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        let scheme = isFullScreen ? ColorScheme.dark : appearance
        let palette = SimulatorPalette.palette(scheme)
        GeometryReader { proxy in
            ZStack {
                Rectangle().fill(Color(nsColor: palette.ground))
                SimulatorMessageLayout(message: message, size: proxy.size, scale: scale, palette: palette)
                    .simulatorStatusPlacement()
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .environment(\.colorScheme, scheme)
        .accessibilityElement(children: .combine)
    }

    private var message: SimulatorMessage {
        SimulatorMessage(symbol: symbol, title: title, detail: detail, tone: symbol.hasPrefix("exclamationmark") ? .failure : .quiet)
    }
}

extension RenderRequest {
    /// `bid 0.0` (`bid 0.0 · replay N` for a replay), the root of every network source path the renderers write.
    var sourceRoot: String { AuctionReplays.sourceRoot(candidateID: candidate.id, replay: replay) }

    /// Click-throughs exist on this device (not on CTV).
    var allowsClickThrough: Bool { device.supportsClickThrough && device.family != .ctv && placement != .ctvInstream }

    var isFullscreen: Bool { placement == .interstitial || placement == .rewarded }
}
