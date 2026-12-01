import RTBKit
import SwiftUI

/// What an ad draws outside its slot: an expanded MRAID ad over the whole app, a resized one where it asked to be. In the
/// app's own area, under whatever a click-through opens.
struct AdOverlayLayer: View {
    let presenter: AdOverlayPresenter
    let layout: ScreenLayout
    let device: DeviceProfile

    var body: some View {
        let content = layout.contentFrame
        ZStack(alignment: .topLeading) {
            if let ad = presenter.ad, !ad.isClosed {
                switch ad.presentation {
                case .slot: EmptyView()
                case let .expanded(frame): expanded(ad, in: frame)
                case let .resized(frame): resized(ad, in: frame)
                }
            }
        }
        .frame(width: content.width, height: content.height, alignment: .topLeading)
        .clipped()
        .offset(x: content.minX, y: content.minY)
        .environment(\.minimumTouchTarget, TouchTarget.minimumSide(for: device))
    }

    /// From the max-size area (the safe area), which MRAID's positions are relative to, to the app's area.
    private func placed(_ frame: MRAIDRect) -> CGRect {
        CGRect(x: frame.x + layout.safeArea.leading, y: frame.y + layout.safeArea.top, width: max(1, frame.width), height: max(1, frame.height))
    }

    private func expanded(_ ad: HTMLAdModel, in position: MRAIDRect) -> some View {
        let frame = placed(position)
        return ZStack(alignment: .topLeading) {
            Color.black
            creative(ad, in: frame) { ad.isExpanded }
            close(ad, label: "Close expanded ad", drawn: !ad.customClose, in: frame)
        }
    }

    /// The creative draws a resized ad's close control; the container keeps its region tappable (MRAID 3.0 resize()).
    private func resized(_ ad: HTMLAdModel, in position: MRAIDRect) -> some View {
        let frame = placed(position)
        return ZStack(alignment: .topLeading) {
            creative(ad, in: frame) { if case .resized = ad.presentation { true } else { false } }
            close(ad, label: "Close resized ad", drawn: false, in: frame)
        }
    }

    private func creative(_ ad: HTMLAdModel, in frame: CGRect, isActive: @escaping @MainActor () -> Bool) -> some View {
        CreativeWebViewHost(webView: ad.controller.webView, isActive: isActive)
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
    }

    private func close(_ ad: HTMLAdModel, label: String, drawn: Bool, in frame: CGRect) -> some View {
        ZStack(alignment: .topTrailing) {
            Color.clear.allowsHitTesting(false)
            if drawn {
                CloseControl(label: label) { ad.containerClose(fullscreen: false) }
            } else {
                CustomCloseRegion(label: label) { ad.containerClose(fullscreen: false) }
            }
        }
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX, y: frame.minY)
    }
}
