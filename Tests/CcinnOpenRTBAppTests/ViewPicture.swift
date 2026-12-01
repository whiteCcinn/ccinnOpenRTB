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
