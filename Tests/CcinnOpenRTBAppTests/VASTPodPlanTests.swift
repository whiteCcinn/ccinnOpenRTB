import CoreGraphics
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

@Suite("VAST pod plan")
struct VASTPodPlanTests {
    @Test func itemsFollowThePodWithTheirLinearFacts() {
        let progress = [VASTTracking(event: .progress(.seconds(5)), url: "https://t.example/p5"),
                        VASTTracking(event: .start, url: "https://t.example/s"),
                        VASTTracking(event: .progress(.percent(80)), url: "https://t.example/p80")]
        let first = RendererFixtures.linearAd(duration: 15, skipOffset: .seconds(5), tracking: progress, sequence: 1)
        let second = RendererFixtures.linearAd(duration: 30, clickThrough: nil, sequence: 2)
        let items = VASTPodPlan.items(for: ResolvedVAST(ads: [first, second]), source: "bid 0.0 › VAST")
        #expect(items.map(\.adIndex) == [0, 1])
        #expect(items[0].declaredDuration == 15)
        #expect(items[0].skipOffset == .seconds(5))
        #expect(items[0].progressOffsets == [.seconds(5), .percent(80)])
        #expect(items[0].clickThrough == "https://adv.example/landing")
        #expect(items[1].clickThrough == nil)
        #expect(items[0].source == "bid 0.0 › VAST › ad 1 of 2 'Ad'")
        #expect(items[0].linear != nil)
    }

    @Test func companionsAreIndexedAcrossCreatives() {
        let a = VASTCompanion(id: "a", width: 300, height: 250, resources: [.staticResource(url: "https://c.example/a.png", creativeType: "image/png")])
        let b = VASTCompanion(id: "b", width: 728, height: 90, resources: [.html("<b>hi</b>")])
        let c = VASTCompanion(id: "c", width: 300, height: 60, resources: [.iframe(url: "https://c.example/frame")])
        let linear = VASTLinear(duration: 10, mediaFiles: [VASTMediaFile(url: "https://m.example/a.mp4", type: "video/mp4")])
        let inline = VASTInline(adTitle: "T", creatives: [VASTCreative(linear: linear, companions: [a]), VASTCreative(companions: [b, c])])
        let items = VASTPodPlan.items(for: ResolvedVAST(ads: [ResolvedVASTAd(inline: inline)]), source: "s")
        #expect(items[0].companions.map(\.companionIndex) == [0, 1, 2])
        #expect(items[0].companions.map(\.companion.id) == ["a", "b", "c"])
    }

    @Test func mediaIsParentedToTheHopThatDeliveredTheInlineAd() {
        let wrapperFetch = UUID()
        let inlineFetch = UUID()
        var ad = RendererFixtures.linearAd()
        ad.origin = [VASTAdOrigin(hop: 0, ad: 0), VASTAdOrigin(hop: 1, ad: 0)]
        let vast = ResolvedVAST(chain: [VASTHop(requestID: wrapperFetch), VASTHop(requestID: inlineFetch)], ads: [ad])
        #expect(VASTPodPlan.items(for: vast, source: "s").first?.mediaParentID == inlineFetch)
        ad.origin = [VASTAdOrigin(hop: 7, ad: 0)]
        #expect(VASTPodPlan.items(for: ResolvedVAST(chain: [], ads: [ad]), source: "s").first?.mediaParentID == nil, "out of range")
    }

    @Test func adsWithoutALinearCreativeAreMarked() {
        let inline = VASTInline(creatives: [VASTCreative(hasNonLinear: true)])
        let item = VASTPodPlan.items(for: ResolvedVAST(ads: [ResolvedVASTAd(inline: inline)]), source: "s")[0]
        #expect(item.linear == nil)
        #expect(item.isNonLinearOnly)
        #expect(item.missingLinearError == .unexpectedLinearity)
        let empty = VASTPodPlan.items(for: ResolvedVAST(ads: [ResolvedVASTAd(inline: VASTInline())]), source: "s")[0]
        #expect(empty.missingLinearError == .linearError)
    }
}

@Suite("Companions")
struct CompanionTests {
    private func companion(_ id: String, _ width: Int?, _ height: Int?, _ resources: [VASTCompanion.Resource]) -> IndexedCompanion {
        IndexedCompanion(companionIndex: Int(id.unicodeScalars.first?.value ?? 0), companion: VASTCompanion(id: id, width: width, height: height,
                                                                                                             resources: resources))
    }

    /// The shared rule (decisions "Renderer contract rulings"; kit-vast `VASTCompanion.displayResource` /
    /// `playerOpensClickThrough`): an image StaticResource, then HTML, then iframe, then a script StaticResource.
    @Test func resourcesFollowTheSharedDisplayRule() {
        let image = VASTCompanion.Resource.staticResource(url: "https://c.example/a.png", creativeType: "image/png")
        let script = VASTCompanion.Resource.staticResource(url: "https://c.example/a.js", creativeType: "application/x-javascript")
        let html = VASTCompanion.Resource.html("<i>x</i>")
        let iframe = VASTCompanion.Resource.iframe(url: "https://c.example/f")
        func resource(_ resources: [VASTCompanion.Resource]) -> CompanionResource? {
            CompanionPicker.resource(of: VASTCompanion(resources: resources))
        }
        #expect(resource([script, iframe, html, image]) == .image(url: "https://c.example/a.png"), "an image wins whatever the order")
        #expect(resource([script, iframe, html]) == .html("<i>x</i>"))
        #expect(resource([script, iframe]) == .iframe(url: "https://c.example/f"), "an iframe beats a script")
        #expect(resource([script]) == .script(url: "https://c.example/a.js"))
        #expect(resource([.staticResource(url: "https://c.example/a.JPG?x=1", creativeType: nil)]) == .image(url: "https://c.example/a.JPG?x=1"))
        #expect(resource([.staticResource(url: "https://c.example/a.png", creativeType: " IMAGE/PNG ")]) == .image(url: "https://c.example/a.png"),
                "creativeType is trimmed and case-insensitive")
        #expect(resource([.staticResource(url: "https://c.example/a.png", creativeType: "text/html")]) == nil,
                "a typed non-image StaticResource is not an image, whatever its extension")
        #expect(resource([.staticResource(url: "", creativeType: "image/png"), .html("  \n ")]) == nil)
        #expect(resource([]) == nil)
    }

    /// The renderer has no rule of its own: it draws exactly kit-vast's `displayResource` and navigates exactly when
    /// kit-vast's `playerOpensClickThrough` says so, the predicate the tracking plan uses for `.companionClick`.
    @Test func theRendererDrawsAndNavigatesByTheKitsRule() {
        let pool: [VASTCompanion.Resource] = [
            .staticResource(url: "https://c.example/a.png", creativeType: "image/png"),
            .staticResource(url: "https://c.example/b.gif", creativeType: nil),
            .staticResource(url: "https://c.example/s.js", creativeType: nil),
            .staticResource(url: "https://c.example/s", creativeType: "application/x-javascript"),
            .staticResource(url: "https://c.example/x.swf", creativeType: "application/x-shockwave-flash"),
            .staticResource(url: "https://c.example/noext", creativeType: nil),
            .staticResource(url: " ", creativeType: "image/png"),
            .html("<b>x</b>"), .html("  \n"),
            .iframe(url: "https://c.example/f"), .iframe(url: ""),
        ]
        var cases: [[VASTCompanion.Resource]] = [[]] + pool.map { [$0] }
        for first in pool {
            for second in pool where first != second { cases.append([first, second]) }
        }
        for resources in cases {
            let companion = VASTCompanion(id: "c", width: 300, height: 250, resources: resources, clickThrough: "https://adv.example/")
            let expected: CompanionResource? = switch companion.displayResource {
            case nil: nil
            case let .html(markup)?: .html(markup)
            case let .iframe(url)?: .iframe(url: url)
            case let .staticResource(url, _)?: companion.playerOpensClickThrough ? .image(url: url) : .script(url: url)
            }
            #expect(CompanionPicker.resource(of: companion) == expected, "\(resources)")
            if let choice = CompanionPicker.pick([IndexedCompanion(companionIndex: 0, companion: companion)], fitting: nil) {
                #expect(choice.playerOpensClickThrough == companion.playerOpensClickThrough, "\(resources)")
            } else {
                #expect(companion.displayResource == nil, "\(resources)")
            }
        }
        // An untyped `.js` StaticResource is a script companion (kit-vast's rule), drawn as `<script src>`.
        #expect(CompanionPicker.resource(of: VASTCompanion(resources: [.staticResource(url: "https://c.example/s.js", creativeType: nil)]))
            == .script(url: "https://c.example/s.js"))
    }

    /// The choice's navigation predicate is the companion's, whatever resource a caller pairs it with.
    @Test func onlyAnImageLetsThePlanOpenTheClickThrough() {
        let image = VASTCompanion(resources: [.staticResource(url: "https://c.example/a.png", creativeType: "image/png")])
        let html = VASTCompanion(resources: [.html("<b>x</b>")])
        #expect(CompanionChoice(companionIndex: 0, companion: image, resource: .image(url: "https://c.example/a.png")).playerOpensClickThrough)
        #expect(!CompanionChoice(companionIndex: 0, companion: html, resource: .html("<b>x</b>")).playerOpensClickThrough)
        #expect(!CompanionChoice(companionIndex: 0, companion: html, resource: .image(url: "u")).playerOpensClickThrough,
                "the companion decides, not the resource a caller pairs it with")
    }

    @Test func scriptsAndIframesAreDrawnInAnEscapedDocument() {
        let script = CompanionDocument.html(for: .script(url: "https://c.example/a.js?a=1&b=\"2\""))
        #expect(script.contains(#"<script src="https://c.example/a.js?a=1&amp;b=&quot;2&quot;"></script>"#))
        let iframe = CompanionDocument.html(for: .iframe(url: "https://c.example/f\"><script>x</script>"))
        #expect(!iframe.contains("<script>x</script>"))
    }

    @Test func picksTheLargestRenderableCompanionThatFits() {
        let big = companion("a", 728, 90, [.staticResource(url: "https://c.example/728.png", creativeType: "image/png")])
        let medium = companion("b", 300, 250, [.staticResource(url: "https://c.example/300.png", creativeType: "image/png")])
        let small = companion("c", 300, 50, [.html("<b>x</b>")])
        let broken = companion("d", 300, 600, [])
        let pick = CompanionPicker.pick([big, medium, small, broken], fitting: CGSize(width: 390, height: 400))
        #expect(pick?.companion.id == "b")
        #expect(CompanionPicker.pick([big, medium, small], fitting: CGSize(width: 390, height: 60))?.companion.id == "c")
        #expect(CompanionPicker.pick([big], fitting: CGSize(width: 390, height: 400)) == nil)
        #expect(CompanionPicker.pick([big, small], fitting: nil)?.companion.id == "a")
        #expect(CompanionPicker.pick([broken], fitting: nil) == nil)
    }

    private func image(_ id: String, _ width: Int, _ height: Int, _ mode: VASTCompanion.RenderingMode = .default) -> IndexedCompanion {
        var made = companion(id, width, height, [.staticResource(url: "https://c.example/\(id).png", creativeType: "image/png")])
        made.companion.renderingMode = mode
        return made
    }

    /// The end card is the one made for the screen as it is held.
    @Test func theEndCardFitsTheScreensShape() {
        let portrait = image("portrait", 320, 480), landscape = image("landscape", 480, 320), mrec = image("mrec", 300, 250)
        let phone = CGSize(width: 393, height: 759)
        for companions in [[portrait, landscape, mrec], [landscape, mrec, portrait]] {
            #expect(CompanionPicker.pickEndCard(companions, on: phone)?.companion.id == "portrait")
            #expect(CompanionPicker.pickEndCard(companions, on: CGSize(width: 759, height: 393))?.companion.id == "landscape")
        }
        #expect(CompanionPicker.pickEndCard([image("small", 160, 240), image("large", 640, 960)], on: phone)?.companion.id == "large",
                "the same shape: the larger")
        #expect(CompanionPicker.pickEndCard([image("first", 320, 480), image("second", 320, 480)], on: phone)?.companion.id == "first")
        #expect(CompanionPicker.pickEndCard([companion("none", 320, 480, [])], on: phone) == nil)
    }

    /// `renderingMode`: an end-card before any other, a concurrent one never after the video and alone beside a
    /// full-screen one.
    @Test func renderingModeDecidesWhenACompanionShows() {
        let phone = CGSize(width: 393, height: 759), below = CGSize(width: 393, height: 520)
        let concurrent = image("concurrent", 320, 480, .concurrent), any = image("any", 320, 480), end = image("end", 300, 50, .endCard)
        #expect(CompanionPicker.pickEndCard([concurrent, any, end], on: phone)?.companion.id == "end")
        #expect(CompanionPicker.pickEndCard([concurrent, any], on: phone)?.companion.id == "any")
        #expect(CompanionPicker.pickEndCard([concurrent], on: phone) == nil)
        #expect(CompanionPicker.pickBeside([any, end], fitting: below) == nil)
        #expect(CompanionPicker.pickBeside([any, end, concurrent], fitting: below)?.companion.id == "concurrent")
        #expect(CompanionPicker.pickBeside([concurrent], fitting: CGSize(width: 393, height: 400)) == nil, "it does not fit")
    }

    /// The timeline's certain companions are the ones the player shows.
    @Test func theCertainCompanionsAreThePlayers() {
        func ad(_ companions: [VASTCompanion]) -> ResolvedVASTAd { RendererFixtures.linearAd(companions: companions) }
        let portrait = image("portrait", 320, 480).companion, landscape = image("landscape", 480, 320).companion
        let concurrent = image("concurrent", 300, 250, .concurrent).companion
        var candidate = RendererFixtures.request(.vast(.xml("")), format: .video).candidate
        func certain(_ ads: [ResolvedVASTAd], on screen: CGSize, fullScreen: Bool = true) -> [Int: Set<Int>] {
            let expected = ExpectedEvents.Ad(candidate: candidate, native: nil, vast: ResolvedVAST(ads: ads), surface: .init(), exchangeSendsWinNotice: false)
            return AdSession.overlays(of: expected, on: screen, isFullScreen: fullScreen).mapValues(\.companions)
        }
        let phone = CGSize(width: 393, height: 759), turned = CGSize(width: 759, height: 393)
        #expect(certain([ad([portrait, landscape])], on: phone) == [0: [0]])
        #expect(certain([ad([portrait, landscape])], on: turned) == [0: [1]])
        #expect(certain([ad([portrait, concurrent])], on: phone) == [0: [0, 1]])
        #expect(certain([ad([portrait, concurrent])], on: phone, fullScreen: false) == [0: [0]])
        #expect(certain([ad([portrait]), ad([])], on: phone) == [0: [0], 1: []], "the last ad that has one")
        #expect(certain([ad([portrait]), ad([landscape])], on: phone) == [0: [], 1: [0]])
        candidate.format = .audio
        #expect(certain([ad([portrait]), ad([landscape])], on: phone) == [0: [0], 1: [0]], "an audio ad's artwork")
    }

    /// A picture fills the screen; a document keeps the size it was made for unless it does not fit.
    @Test func endCardsFillTheScreen() {
        let screen = CGSize(width: 390, height: 780)
        let size = CompanionArrangement.endCardSize
        #expect(size(CGSize(width: 320, height: 480), true, screen) == CGSize(width: 390, height: 585))
        #expect(size(CGSize(width: 1080, height: 1920), true, screen) == CGSize(width: 390, height: 693))
        #expect(size(CGSize(width: 320, height: 480), false, screen) == CGSize(width: 320, height: 480))
        #expect(size(CGSize(width: 640, height: 960), false, screen) == CGSize(width: 390, height: 585))
        #expect(size(nil, true, screen) == screen)
        #expect(size(CGSize(width: 0, height: CGFloat.nan), false, screen) == screen)
        #expect(CompanionArrangement.scaled(CGSize(width: CGFloat.infinity, height: 1), toFit: screen) == .zero)
    }

    @Test func belowThePlayerOnlyWhenItFits() {
        let tall = CompanionArrangement.make(container: CGSize(width: 390, height: 844), videoAspect: 16.0 / 9,
                                             companion: CGSize(width: 300, height: 250), isCTV: false)
        #expect(tall.companionFrame != nil)
        #expect(tall.playerFrame.width == 390)
        #expect(abs(tall.playerFrame.height - 219.375) < 0.001)
        let inline = CompanionArrangement.make(container: CGSize(width: 390, height: 219), videoAspect: 16.0 / 9,
                                               companion: CGSize(width: 300, height: 250), isCTV: false)
        #expect(inline.companionFrame == nil)
        #expect(inline.playerFrame == CGRect(x: 0, y: 0, width: 390, height: 219))
        let tv = CompanionArrangement.make(container: CGSize(width: 1920, height: 1080), videoAspect: 16.0 / 9,
                                           companion: CGSize(width: 300, height: 250), isCTV: true)
        #expect(tv.companionFrame == nil, "CTV plays full screen")
        let degenerate = CompanionArrangement.make(container: CGSize(width: -1, height: CGFloat.nan), videoAspect: 0, companion: nil, isCTV: false)
        #expect(degenerate.playerFrame == .zero)
    }
}
