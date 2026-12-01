import AppKit
@testable import CcinnOpenRTB
import Foundation
import SwiftUI
import Testing

/// A view drawn offscreen, for looking at it and for measuring what can be read on it.
@MainActor
enum ViewPicture {
    static func bitmap(of view: some View, size: CGSize, dark: Bool = false, settling: Duration = .zero) async throws -> NSBitmapImageRep {
        // Drawing holds the main actor, which web views in other tests wait for: a turn for them before each picture.
        try await Task.sleep(for: .milliseconds(5))
        let harness = WindowHarness(view.tint(Theme.accent), size: size)
        defer { harness.close() }
        harness.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        harness.hosting.layoutSubtreeIfNeeded()
        if settling > .zero { try await Task.sleep(for: settling) }
        harness.hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(harness.hosting.bitmapImageRepForCachingDisplay(in: harness.hosting.bounds))
        harness.hosting.cacheDisplay(in: harness.hosting.bounds, to: bitmap)
        return bitmap
    }

    /// Several views in one picture, one under the other (a window and a drawing for each would hold the main actor for
    /// long), as what can be read on them, and where each is (pixels).
    static func readable(_ views: [AnyView], sizes: [CGSize], dark: Bool = false) async throws -> (picture: Readability, areas: [CGRect]) {
        let width = sizes.map(\.width).max() ?? 1
        let height = sizes.map(\.height).reduce(0, +)
        let stack = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(views.enumerated()), id: \.offset) { index, view in
                view.frame(width: sizes[index].width, height: sizes[index].height)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        let bitmap = try await bitmap(of: stack, size: CGSize(width: width, height: height), dark: dark)
        let scale = CGFloat(bitmap.pixelsWide) / width
        var top: CGFloat = 0
        let areas = sizes.map { size -> CGRect in
            defer { top += size.height }
            return CGRect(x: 0, y: top * scale, width: size.width * scale, height: size.height * scale)
        }
        return (try await Readability.of(bitmap), areas)
    }

    /// Where pictures go when `CCINN_POLISH_SNAPSHOTS=<dir>` is set.
    nonisolated static var directory: URL? {
        ProcessInfo.processInfo.environment["CCINN_POLISH_SNAPSHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func write(_ view: some View, size: CGSize, dark: Bool, name: String) async throws {
        guard let directory else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bitmap = try await bitmap(of: view.background(Color(nsColor: .windowBackgroundColor)), size: size, dark: dark, settling: .milliseconds(400))
        let file = directory.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: file)
    }
}
