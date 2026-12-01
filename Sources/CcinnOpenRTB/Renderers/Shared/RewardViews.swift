import RTBKit
import SwiftUI

/// A rewarded ad's reward: the time left, then granted.
struct RewardBadge: View {
    enum State: Equatable {
        case pending(seconds: Int)
        case granted
    }

    let state: State
    var fontSize: CGFloat = 12

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: state == .granted ? "checkmark.circle.fill" : "gift.fill")
            Text(text).monospacedDigit()
        }
        .font(.system(size: fontSize, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(state == .granted ? Color(red: 0.13, green: 0.55, blue: 0.28) : .black.opacity(0.6)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private var text: String {
        switch state {
        case let .pending(seconds): "Reward in \(seconds) s"
        case .granted: "Reward granted"
        }
    }
}

/// "Close the ad?" before the reward, over the paused ad, as rewarded SDKs ask it.
struct GiveUpRewardQuestion: View {
    let platform: DevicePlatform
    let onKeepWatching: () -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .contentShape(Rectangle())
                // The ad under the question takes no taps.
                .onTapGesture {}
            if platform == .android { material } else { alert }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    /// An iOS alert: centred, its buttons side by side.
    private var alert: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Text("Close the ad?").font(.system(size: 17, weight: .semibold))
                Text("You will lose your reward.").font(.system(size: 13))
            }
            .foregroundStyle(.black)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 19)
            Rectangle().fill(.black.opacity(0.18)).frame(height: 0.5)
            HStack(spacing: 0) {
                button("Close Ad", weight: .regular, color: Self.iOSRed, action: onClose)
                Rectangle().fill(.black.opacity(0.18)).frame(width: 0.5, height: 44)
                button("Keep Watching", weight: .semibold, color: Self.iOSBlue, action: onKeepWatching)
            }
        }
        .frame(width: 270)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.96)))
    }

    private func button(_ title: String, weight: Font.Weight, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: weight))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: TouchTarget.apple)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A Material dialog: text left, text buttons right.
    private var material: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Close the ad?").font(.system(size: 22)).foregroundStyle(Color(white: 0.1))
            Text("You will lose your reward.").font(.system(size: 14)).foregroundStyle(Color(white: 0.28))
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                materialButton("Close ad", action: onClose)
                materialButton("Keep watching", action: onKeepWatching)
            }
        }
        .padding(.init(top: 24, leading: 24, bottom: 12, trailing: 16))
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color(red: 0.95, green: 0.93, blue: 0.97)))
    }

    private func materialButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color(red: 0.40, green: 0.31, blue: 0.64))
                .padding(.horizontal, 10)
                .frame(minHeight: TouchTarget.android)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static let iOSBlue = Color(red: 0, green: 0.48, blue: 1)
    private static let iOSRed = Color(red: 1, green: 0.23, blue: 0.19)
}
