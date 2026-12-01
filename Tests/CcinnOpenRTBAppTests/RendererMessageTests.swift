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
        Place(name: "in-feed", size: CGSize(width: 300, height: 250)), Place(name: "phone", size: CGSize(width: 402, height: 500), isFullScreen: true),
        Place(name: "TV", size: CGSize(width: 640, height: 360), scale: 2, isFullScreen: true),
    ]

    private func message(_ place: Place, over ground: Color) -> some View {
        RendererMessageView(symbol: "exclamationmark.triangle", title: "The creative did not load", detail: "The request timed out.")
            .environment(\.simulatorTextScale, place.scale)
            .environment(\.isFullScreenSurface, place.isFullScreen)
            .background(ground)
    }

    @Test(arguments: [false, true])
    func readsOnEveryGround(dark: Bool) async throws {
        for place in Self.places {
            let onWhite = try Readability(try await ViewPicture.bitmap(of: message(place, over: .white), size: place.size, dark: dark))
            let onRed = try Readability(try await ViewPicture.bitmap(of: message(place, over: .red), size: place.size, dark: dark))
            #expect(onWhite.matches(onRed), "\(place.name): what is behind shows through")
            let lines = onWhite.lines()
            #expect(!lines.isEmpty, "\(place.name): nothing is drawn")
            for line in lines { #expect(line >= Self.readable, "\(place.name), dark \(dark): \(lines)") }
            #expect(lines.contains { $0 >= 10 }, "\(place.name), dark \(dark): the title is faint: \(lines)")
        }
    }

    /// A full-screen ad's backdrop is black: a light message would be a flash of white on it.
    @Test func isDarkOnAFullScreenSurfaceInBothAppearances() async throws {
        let place = Place(name: "phone", size: CGSize(width: 402, height: 778), isFullScreen: true)
        let light = try Readability(try await ViewPicture.bitmap(of: message(place, over: .black), size: place.size, dark: false))
        let dark = try Readability(try await ViewPicture.bitmap(of: message(place, over: .black), size: place.size, dark: true))
        #expect(light.matches(dark))
        let inline = Place(name: "in-feed", size: CGSize(width: 300, height: 250))
        let inlineLight = try Readability(try await ViewPicture.bitmap(of: message(inline, over: .black), size: inline.size, dark: false))
        let inlineDark = try Readability(try await ViewPicture.bitmap(of: message(inline, over: .black), size: inline.size, dark: true))
        #expect(!inlineLight.matches(inlineDark), "an inline message follows the appearance")
    }

    /// The renderers' root says which surface it is.
    @Test(arguments: [(Placement.interstitial, true), (.rewarded, true), (.ctvInstream, true), (.inlineBanner, false), (.inFeed, false)])
    func theRootTellsTheSurface(placement: Placement, isFullScreen: Bool) async throws {
        // No markup: the root's own message.
        let size = CGSize(width: 320, height: 250)
        var request = RendererFixtures.request(.none)
        request.placement = placement
        request.adSize = size
        let host = RecordingHost()
        let light = try Readability(try await ViewPicture.bitmap(of: RendererRoot(request: request, host: host), size: size, dark: false))
        let dark = try Readability(try await ViewPicture.bitmap(of: RendererRoot(request: request, host: host), size: size, dark: true))
        #expect(light.matches(dark) == isFullScreen, "\(placement)")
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
