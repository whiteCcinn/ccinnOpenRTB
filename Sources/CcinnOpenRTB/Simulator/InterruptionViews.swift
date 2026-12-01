import RTBKit
import SwiftUI

/// The home screen, the lock screen or a call over the app, and the way back from each.
struct InterruptionView: View {
    let interruption: DeviceInterruption
    let layout: ScreenLayout
    let publisherApp: String
    let onReturn: () -> Void

    var body: some View {
        ZStack {
            Wallpaper(isDimmed: interruption != .home)
            switch interruption {
            case .home: HomeScreen(layout: layout, publisherApp: publisherApp, onOpen: onReturn)
            case .lock: LockScreen(layout: layout, onUnlock: onReturn)
            case .call: CallScreen(layout: layout, onEnd: onReturn)
            }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.minimumTouchTarget, TouchTarget.minimumSide(for: layout.device))
    }
}

private struct Wallpaper: View {
    let isDimmed: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.24, blue: 0.52), Color(red: 0.45, green: 0.27, blue: 0.55),
                                    Color(red: 0.86, green: 0.46, blue: 0.42)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if isDimmed { Color.black.opacity(0.35) }
        }
    }
}

// MARK: - Home

private struct HomeScreen: View {
    let layout: ScreenLayout
    let publisherApp: String
    let onOpen: () -> Void

    private struct AppIcon: Identifiable {
        var name: String
        var symbol: String
        var hue: Double
        var id: String { name }
    }

    private static let apps = [
        AppIcon(name: "Calendar", symbol: "calendar", hue: 0.02), AppIcon(name: "Photos", symbol: "photo.fill", hue: 0.12),
        AppIcon(name: "Camera", symbol: "camera.fill", hue: 0.60), AppIcon(name: "Maps", symbol: "map.fill", hue: 0.36),
        AppIcon(name: "Weather", symbol: "cloud.sun.fill", hue: 0.56), AppIcon(name: "Notes", symbol: "note.text", hue: 0.13),
        AppIcon(name: "Clock", symbol: "clock.fill", hue: 0.70),
    ]
    private static let dock = [
        AppIcon(name: "Phone", symbol: "phone.fill", hue: 0.36), AppIcon(name: "Messages", symbol: "message.fill", hue: 0.36),
        AppIcon(name: "Browser", symbol: "safari.fill", hue: 0.58), AppIcon(name: "Music", symbol: "music.note", hue: 0.95),
    ]

    private var isAndroid: Bool { layout.device.platform == .android }
    private var iconSide: CGFloat { layout.device.family == .tablet ? 68 : 58 }
    private var columns: Int { layout.canvasSize.width > 560 ? 6 : 4 }

    var body: some View {
        let safe = layout.safeArea
        VStack(spacing: 0) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 18) {
                publisher
                ForEach(Self.apps) { app in icon(app) }
            }
            .padding(.top, 24)
            Spacer(minLength: 8)
            if isAndroid { searchPill }
            HStack(spacing: 0) {
                ForEach(Self.dock) { app in
                    glyph(app).frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 14)
            .background { if !isAndroid { RoundedRectangle(cornerRadius: 30, style: .continuous).fill(.white.opacity(0.22)) } }
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 16)
        .padding(.top, CGFloat(safe.top))
        .padding(.bottom, CGFloat(safe.bottom))
        .padding(.leading, CGFloat(safe.leading))
        .padding(.trailing, CGFloat(safe.trailing))
    }

    /// The app the ad is in: the way back.
    private var publisher: some View {
        Button(action: onOpen) {
            VStack(spacing: 5) {
                shape(Image(systemName: publisherApp == MockAppNames.feed ? "heart.fill" : "newspaper.fill"),
                      color: publisherApp == MockAppNames.feed ? .blue : Color(red: 0.72, green: 0.10, blue: 0.16))
                    .overlay { mask.stroke(.white.opacity(0.9), lineWidth: 2) }
                label(publisherApp)
            }
            .frame(minWidth: 60)
            .touchTarget()
        }
        .buttonStyle(.plain)
        .help("Open \(publisherApp) again")
        .accessibilityLabel("Open \(publisherApp) again")
    }

    private func icon(_ app: AppIcon) -> some View {
        VStack(spacing: 5) {
            glyph(app)
            label(app.name)
        }
        .accessibilityHidden(true)
    }

    private func glyph(_ app: AppIcon) -> some View {
        shape(Image(systemName: app.symbol), color: Color(hue: app.hue, saturation: 0.62, brightness: 0.82))
            .accessibilityHidden(true)
    }

    private var mask: AnyShape {
        isAndroid ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: iconSide * 0.225, style: .continuous))
    }

    private func shape(_ image: Image, color: Color) -> some View {
        image.font(.system(size: iconSide * 0.42, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: iconSide, height: iconSide)
            .background(mask.fill(color.gradient))
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.white).lineLimit(1).shadow(color: .black.opacity(0.4), radius: 2)
    }

    private var searchPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
            Text("Search")
            Spacer()
            Image(systemName: "mic.fill")
        }
        .font(.system(size: 14))
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 16)
        .frame(height: 46)
        .background(Capsule().fill(.white.opacity(0.18)))
        .padding(.bottom, 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Lock screen

private struct LockScreen: View {
    let layout: ScreenLayout
    let onUnlock: () -> Void

    var body: some View {
        let safe = layout.safeArea
        Button(action: onUnlock) {
            VStack(spacing: 2) {
                Image(systemName: "lock.fill").font(.system(size: 16))
                Text("Tuesday, 17 November").font(.system(size: 18, weight: .medium)).padding(.top, 10)
                Text("9:41").font(.system(size: layout.isLandscape ? 64 : 92, weight: .semibold, design: .rounded)).monospacedDigit()
                Spacer(minLength: 0)
                HStack {
                    round("flashlight.off.fill")
                    Spacer()
                    round("camera.fill")
                }
                .padding(.horizontal, 30)
                Text("Click to unlock").font(.system(size: 14, weight: .medium)).opacity(0.85).padding(.top, 12)
            }
            .foregroundStyle(.white)
            .padding(.top, CGFloat(safe.top) + 18)
            .padding(.bottom, CGFloat(safe.bottom) + 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Unlock")
    }

    private func round(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 18)).frame(width: 46, height: 46).background(Circle().fill(.white.opacity(0.18)))
    }
}

// MARK: - Call

private struct CallScreen: View {
    let layout: ScreenLayout
    let onEnd: () -> Void

    var body: some View {
        let safe = layout.safeArea
        VStack(spacing: 6) {
            Image(systemName: "person.crop.circle.fill").font(.system(size: 76)).foregroundStyle(.white.opacity(0.9))
            Text("Unknown Caller").font(.system(size: 26, weight: .semibold))
            Text("incoming call…").font(.system(size: 15)).opacity(0.8)
            Spacer(minLength: 0)
            HStack(alignment: .top) {
                control("Decline", symbol: "phone.down.fill", color: Color(red: 1, green: 0.23, blue: 0.19))
                Spacer()
                control("Accept and Hang Up", symbol: "phone.fill", color: Color(red: 0.20, green: 0.78, blue: 0.35))
            }
            .padding(.horizontal, 46)
        }
        .foregroundStyle(.white)
        .padding(.top, CGFloat(safe.top) + (layout.isLandscape ? 8 : 60))
        .padding(.bottom, CGFloat(safe.bottom) + 34)
        .padding(.horizontal, CGFloat(max(safe.leading, safe.trailing)))
    }

    private func control(_ title: String, symbol: String, color: Color) -> some View {
        Button(action: onEnd) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 26)).frame(width: 68, height: 68).background(Circle().fill(color))
                Text(title).font(.system(size: 13)).multilineTextAlignment(.center)
            }
            .frame(width: 100)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
