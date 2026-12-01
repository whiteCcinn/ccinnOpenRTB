import RTBKit
import SwiftUI

/// The container chrome of a full-screen display ad (HTML, image, Native): interstitials get a close button after
/// `FullscreenChromePolicy.interstitialCloseDelay`; rewarded ads a countdown to the reward, a close button that asks
/// before it gives the reward up, then the reward. Inline placements get nothing. The timers run while the ad is shown and
/// nothing covers it. A creative that uses MRAID custom close keeps an invisible 50 × 50 close region (MRAID: the container
/// always provides one).
struct FullscreenChrome<Content: View>: View {
    let request: RenderRequest
    /// The ad is there to be seen: the timers start.
    let isShown: Bool
    var customClose = false
    let isClosed: Bool
    let host: any AdRenderingHost
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var timer = AdTimer()
    @State private var asksBeforeClosing = false
    @State private var rewardGranted = false

    private var runs: Bool { isShown && !request.covered && !asksBeforeClosing && !isClosed }

    var body: some View {
        if isClosed {
            RendererMessageView(symbol: "xmark.circle", title: "Ad closed", detail: "Render again (⌘R) to show it again.")
        } else {
            content()
                .overlay(alignment: .topTrailing) {
                    if request.placement == .interstitial || request.placement == .rewarded { chrome }
                }
                .overlay {
                    if asksBeforeClosing {
                        GiveUpRewardQuestion(platform: request.device.platform, onKeepWatching: { asksBeforeClosing = false }) {
                            asksBeforeClosing = false
                            log("Closed before the reward: none is granted")
                            onClose()
                        }
                    }
                }
                .onChange(of: runs, initial: true) { _, runs in timer.setRunning(runs, at: Date()) }
        }
    }

    private var chrome: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let phase = FullscreenChromePolicy.phase(placement: request.placement, elapsed: timer.elapsed(at: context.date))
            ChromeControls(phase: phase, isRewarded: request.placement == .rewarded, customClose: customClose) {
                if case .rewardIn = phase { asksBeforeClosing = true } else { onClose() }
            }
            .onChange(of: request.placement == .rewarded && phase == .closable, initial: true) { _, earned in
                guard earned, !rewardGranted else { return }
                rewardGranted = true
                log("Reward granted: the ad was on screen for \(Int(FullscreenChromePolicy.displayRewardDuration)) s")
            }
        }
    }

    private func log(_ message: String) {
        host.rendererLog(RendererLogEntry(.display, .info, message))
    }
}

private struct ChromeControls: View {
    let phase: FullscreenChromePhase
    let isRewarded: Bool
    let customClose: Bool
    let onClose: () -> Void

    var body: some View {
        switch phase {
        case .none:
            EmptyView()
        case let .closeIn(seconds):
            ChromePill(text: "Close in \(seconds)")
        case let .rewardIn(seconds, closable):
            HStack(alignment: .top, spacing: 0) {
                RewardBadge(state: .pending(seconds: seconds)).padding(10)
                if closable { CloseControl(label: "Close ad", action: onClose) }
            }
        case .closable:
            HStack(alignment: .top, spacing: 0) {
                if isRewarded { RewardBadge(state: .granted).padding(10) }
                if customClose {
                    // The creative draws its own close control; the container's region stays tappable.
                    CustomCloseRegion(label: "Close ad", action: onClose)
                } else {
                    CloseControl(label: "Close ad", action: onClose)
                }
            }
        }
    }
}

/// "Close in N": not a control yet.
struct ChromePill: View {
    let text: String

    var body: some View {
        Text(text)
            .monospacedDigit()
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(.black.opacity(0.6)))
            .padding(10)
    }
}
