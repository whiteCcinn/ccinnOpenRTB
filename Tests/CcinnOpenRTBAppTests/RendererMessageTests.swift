import AppKit
@testable import CcinnOpenRTB
import Foundation
import RTBKit
import SwiftUI
import Testing

/// What the simulator says in an ad's place can be read: in light and dark, at every size, over any ground.
@MainActor
@Suite("Renderer messages", .serialized)
struct RendererMessageTests {
    /// WCAG 2.2 §1.4.3 (AA): 4.5 : 1; the simulator's own words aim higher for titles.
    private static let readable = 4.5

    private struct Place {
        var name: String
        var size: CGSize
        var scale: CGFloat = 1
        var isFullScreen = false
    }

    private static let places = [
        Place(name: "banner", size: CGSize(width: 320, height: 50)), Place(name: "narrow banner", size: CGSize(width: 180, height: 50)),
        Place(name: "in-feed", size: CGSize(width: 300, height: 250)), Place(name: "phone", size: CGSize(width: 402, height: 300), isFullScreen: true),
        Place(name: "TV", size: CGSize(width: 480, height: 270), scale: 1.5, isFullScreen: true),
    ]

    private func message(_ place: Place, over ground: Color) -> some View {
        RendererMessageView(symbol: "exclamationmark.triangle", title: "The creative did not load", detail: "The request timed out.")
            .environment(\.simulatorTextScale, place.scale)
            .environment(\.isFullScreenSurface, place.isFullScreen)
            .background(ground)
    }

    private func drawn(_ places: [Place], over ground: Color, dark: Bool) async throws -> (picture: Readability, areas: [CGRect]) {
        try await ViewPicture.readable(places.map { AnyView(message($0, over: ground)) }, sizes: places.map(\.size), dark: dark)
    }

    @Test(arguments: [false, true])
    func readsOnEveryGround(dark: Bool) async throws {
        let (onWhite, areas) = try await drawn(Self.places, over: .white, dark: dark)
        let (onRed, _) = try await drawn(Self.places, over: .red, dark: dark)
        for (place, area) in zip(Self.places, areas) {
            #expect(onWhite.matches(onRed, in: area), "\(place.name): what is behind shows through")
            let lines = onWhite.lines(in: area)
            #expect(!lines.isEmpty, "\(place.name): nothing is drawn")
            for line in lines { #expect(line >= Self.readable, "\(place.name), dark \(dark): \(lines)") }
            #expect(lines.contains { $0 >= 10 }, "\(place.name), dark \(dark): the title is faint: \(lines)")
        }
    }

    /// A full-screen ad's backdrop is black: a light message would be a flash of white on it. An inline one follows the
    /// appearance.
    @Test func isDarkOnAFullScreenSurfaceInBothAppearances() async throws {
        let places = [Place(name: "phone", size: CGSize(width: 300, height: 400), isFullScreen: true), Place(name: "in-feed", size: CGSize(width: 300, height: 250))]
        let (light, areas) = try await drawn(places, over: .black, dark: false)
        let (dark, _) = try await drawn(places, over: .black, dark: true)
        #expect(light.matches(dark, in: areas[0]) && !light.matches(dark, in: areas[1]))
    }

    /// The renderers' root says which surface it is.
    @Test func theRootTellsTheSurface() async throws {
        let placements: [(Placement, Bool)] = [(.interstitial, true), (.rewarded, true), (.ctvInstream, true), (.inlineBanner, false), (.inFeed, false)]
        let size = CGSize(width: 320, height: 120)
        let host = RecordingHost()
        // No markup: the root's own message.
        let roots = placements.map { placement, _ -> AnyView in
            var request = RendererFixtures.request(.none)
            request.placement = placement
            request.adSize = size
            return AnyView(RendererRoot(request: request, host: host))
        }
        let sizes = placements.map { _ in size }
        let (light, areas) = try await ViewPicture.readable(roots, sizes: sizes, dark: false)
        let (dark, _) = try await ViewPicture.readable(roots, sizes: sizes, dark: true)
        for (index, (placement, isFullScreen)) in placements.enumerated() {
            #expect(light.matches(dark, in: areas[index]) == isFullScreen, "\(placement)")
        }
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func thePaletteReads(scheme: ColorScheme) {
        let palette = SimulatorPalette.palette(scheme)
        for ground in [palette.ground, palette.raisedGround] {
            #expect(Readability.contrast(palette.title, ground) >= 12)
            #expect(Readability.contrast(palette.detail, ground) >= 7)
            for tone in SimulatorMessage.Tone.allCases {
                #expect(Readability.contrast(palette.tint(tone), ground) >= Self.readable, "\(tone) in \(scheme)")
            }
        }
        for (text, fill) in [(palette.onAction, palette.action), (palette.onAction, palette.actionHovered),
                             (palette.onRealAction, palette.realAction), (palette.onRealAction, palette.realActionHovered)] {
            #expect(Readability.contrast(text, fill) >= Self.readable, "a button in \(scheme)")
        }
    }
}
