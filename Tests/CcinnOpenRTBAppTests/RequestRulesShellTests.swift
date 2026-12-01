import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// A response and a request that disagree.
private enum Pair {
    static let vast = #"<VAST version="3.0"><Ad id="1"><InLine><AdSystem>A</AdSystem><AdTitle>T</AdTitle><Impression>https://t.example/imp</Impression><Creatives><Creative><Linear><Duration>00:00:40</Duration><MediaFiles><MediaFile delivery="progressive" type="video/mp4" width="640" height="360">https://cdn.example/a.mp4</MediaFile></MediaFiles></Linear></Creative></Creatives></InLine></Ad></VAST>"#

    static let videoResponse = #"{"id":"q1","cur":"USD","seatbid":[{"seat":"dsp","bid":[{"id":"b1","impid":"1","price":4,"mtype":2,"adm":\#(JSONValue.string(vast).serialized()),"w":640,"h":360}]}]}"#
    static let videoRequest = #"{"id":"q1","imp":[{"id":"1","video":{"mimes":["video/mp4"],"maxduration":30,"protocols":[2,3],"w":640,"h":360}}]}"#

    static let bannerResponse = #"""
    {"id":"q1","cur":"USD","seatbid":[{"seat":"dsp-7","ext":{"tier":"gold"},"bid":[{"id":"bid-1","impid":"1","price":1.2,"adm":"<script src='mraid.js'></script><p>Hi</p>",
     "adomain":["shop.brand.example"],"crid":"cr-1","cat":["IAB25-3"],"w":300,"h":250,
     "ext":{"prebid":{"type":"banner","meta":{"networkName":"net-a","dchain":["n1","n2"]}},"dsa":{"behalf":"Brand Ltd","paid":"Agency Ltd","adrender":1,"transparency":[{"domain":"dsp.example","dsaparams":[1,3]}]}}}]}]}
    """#
    static let bannerRequest = #"""
    {"id":"q1","bcat":["IAB25"],"badv":["brand.example"],"regs":{"ext":{"dsa":{"dsarequired":3,"pubrender":2,"datatopub":2}}},
     "imp":[{"id":"1","bidfloor":1.5,"secure":1,"banner":{"w":320,"h":50,"api":[7]},"ext":{"gpid":"/1111/home#top","tid":"t-1"}}]}
    """#
}

@MainActor
@Suite("Request rules in the app", .serialized)
struct RequestRulesShellTests {
    // MARK: Session

    @Test func theVASTIsCheckedOnceItIsResolved() async throws {
        let input = InputSession()
        await input.paste(Pair.videoResponse, request: Pair.videoRequest)
        let before = try #require(input.session.bidVerdict)
        #expect(before.awaitsVAST)
        #expect(before.reasons.isEmpty)
        input.session.render()
        #expect(await input.rendered())
        #expect(input.session.renderIssues.contains { $0.code == RequestRule.vastDuration.rawValue })
        let after = try #require(input.session.bidVerdict)
        #expect(!after.awaitsVAST)
        #expect(after.reasons.map(\.title) == ["Duration not accepted"])
        // Nothing of the next render's: a new one starts without.
        await input.paste(Pair.videoResponse, request: Pair.videoRequest.replacingOccurrences(of: "\"maxduration\":30,", with: ""))
        input.session.render()
        #expect(await Wait.until(timeout: .seconds(60)) {
            input.session.phase == .ready && !input.session.renderIssues.contains { $0.code == RequestRule.vastDuration.rawValue }
        })
    }

    @Test func aNativeVideoIsCheckedOnceItIsResolved() async throws {
        let input = InputSession()
        let native = JSONValue.string(#"{"assets":[{"id":1,"title":{"text":"T"}},{"id":4,"video":{"vasttag":\#(JSONValue.string(Pair.vast).serialized())}}],"link":{"url":"https://a.example"}}"#)
        let wanted = JSONValue.string(#"{"assets":[{"id":1,"title":{"len":9}},{"id":4,"video":{"mimes":["video/mp4"],"maxduration":30}}]}"#)
        await input.paste(#"{"id":"q1","seatbid":[{"bid":[{"id":"b1","impid":"1","price":4,"mtype":4,"adm":\#(native.serialized())}]}]}"#,
                          request: #"{"id":"q1","imp":[{"id":"1","native":{"request":\#(wanted.serialized())}}]}"#)
        input.session.render()
        #expect(await input.rendered())
        let source = try #require(input.session.prepared?.native?.assets.compactMap(\.vastSource).first)
        _ = await input.session.resolveVAST(source)
        let issue = try #require(input.session.renderIssues.first { $0.code == RequestRule.vastDuration.rawValue })
        #expect(issue.message.contains("`/imp/0/native/request/assets/1/video/maxduration`"))
    }

    @Test func withoutARequestThereIsNoVerdict() async {
        let input = InputSession()
        await input.paste(Pair.bannerResponse)
        #expect(input.session.bidVerdict == nil)
        #expect(!input.session.issues.contains { RequestRule(issue: $0) != nil })
    }

    @Test func aBidThatKeepsEveryRuleStillHasItsAnswer() async throws {
        let input = InputSession()
        await input.paste(#"{"id":"q1","seatbid":[{"bid":[{"id":"b1","impid":"1","price":4,"adm":"<p>x</p>","w":320,"h":50}]}]}"#,
                          request: #"{"id":"q1","imp":[{"id":"1","banner":{"w":320,"h":50}}]}"#)
        #expect(input.session.issues.isEmpty)
        #expect(input.session.showsIssues)
        #expect(input.session.bidVerdict?.answer == "Nothing in the request rules it out")
        input.session.responseText = ""
        await input.session.parseNow()
        #expect(!input.session.showsIssues)
    }

    @Test func theAnswerNamesEachReasonOnce() async throws {
        let input = InputSession()
        await input.paste(Pair.bannerResponse, request: Pair.bannerRequest)
        let verdict = try #require(input.session.bidVerdict)
        #expect(BidVerdictRow.summary(of: verdict.reasons)
            == "Blocked category (loss 209) · Blocked advertiser (loss 205) · DSA information shown by nobody, or twice (loss 200) · Below the floor (loss 100) · MRAID not supported (loss 200) · Size not offered (loss 203)")
        #expect(BidVerdictRow.summary(of: verdict.reasons + verdict.reasons) == BidVerdictRow.summary(of: verdict.reasons))
        #expect(BidVerdictRow.summary(of: []) == "")
    }

    // MARK: Inspector

    @Test func theInspectorShowsTheExtensionsAndDSAOfBothSides() async throws {
        let input = InputSession()
        await input.paste(Pair.bannerResponse, request: Pair.bannerRequest)
        let candidate = try #require(input.session.selectedCandidate)
        let nodes = InspectorTree.build(candidate: candidate, native: nil, vastDocument: nil, resolved: nil, request: input.session.parsed.request)
        let extensions = try #require(nodes.first { $0.title == "Extensions" })
        #expect(extensions.children?.map(\.title) == ["bid.ext", "seatbid.ext", "imp.ext (request)"])
        let meta = extensions.children?.first?.children?.first { $0.title == "prebid" }?.children?.first { $0.title == "meta" }
        #expect(meta?.children?.map(\.title) == ["dchain", "networkName"])
        #expect(meta?.children?.last?.detail == "net-a")
        #expect(meta?.children?.first?.children?.map(\.detail) == ["n1", "n2"])
        let dsa = try #require(nodes.first { $0.title == "DSA" })
        #expect(dsa.children?.map(\.title) == ["Request", "Bid"])
        #expect(dsa.children?.first?.children?.map(\.detail) == ["3 · required, the publisher is an online platform", "2 · the publisher will render it", "2 · send transparency data"])
        #expect(dsa.children?.last?.children?.map(\.detail) == ["shown for Brand Ltd", "paid by Agency Ltd", "1 · the buyer renders it", "dsp.example · profiling · precise geolocation"])
    }

    @Test func withoutExtensionsThereAreNoRows() {
        let candidate = Fixtures.candidate(.html("<p>x</p>"))
        #expect(InspectorExtensions.nodes(candidate: candidate, request: nil).isEmpty)
        let asked = InputParser.parse("", request: #"{"id":"q","regs":{"dsa":{"dsarequired":2}},"imp":[{"id":"1","banner":{}}]}"#).request
        let nodes = InspectorExtensions.nodes(candidate: candidate, request: asked)
        #expect(nodes.map(\.title) == ["DSA"])
        #expect(nodes.first?.children?.last?.detail == "no ext.dsa")
    }

    @Test func aHugeExtensionIsBounded() {
        func count(_ node: InspectorNode) -> Int { 1 + (node.children ?? []).reduce(0) { $0 + count($1) } }
        func depth(_ node: InspectorNode) -> Int { 1 + ((node.children ?? []).map(depth).max() ?? 0) }
        let wide = JSONValue.array((0..<5000).map { .object(["k": .int($0), "v": .string(String(repeating: "x", count: 900))]) })
        let wideNode = InspectorExtensions.node("bid.ext", wide)
        #expect(count(wideNode) <= 2 * InspectorExtensions.Limits.nodes)
        #expect(wideNode.detail == "5000 elements")
        #expect(wideNode.children?.last?.title == "…")
        var deep = JSONValue.int(1)
        for _ in 0..<100 { deep = .object(["a": deep]) }
        #expect(depth(InspectorExtensions.node("bid.ext", deep)) <= InspectorExtensions.Limits.depth + 3)
        let many = JSONValue.object(Dictionary(uniqueKeysWithValues: (0..<300).map { ("k\($0)", JSONValue.string("v")) }))
        #expect(InspectorExtensions.node("bid.ext", many).children?.last?.detail == "200 more")
        let long = InspectorExtensions.node(String(repeating: "t", count: 9000), .string(String(repeating: "x", count: 9000)))
        #expect(long.title.count <= InspectorExtensions.Limits.characters + 1)
        #expect((long.detail ?? "").count <= InspectorExtensions.Limits.characters + 1)
    }

    @Test func theSearchFindsTitlesAndValuesWithWhereTheyAre() async throws {
        let input = InputSession()
        await input.paste(Pair.bannerResponse, request: Pair.bannerRequest)
        let candidate = try #require(input.session.selectedCandidate)
        let nodes = InspectorTree.build(candidate: candidate, native: nil, vastDocument: nil, resolved: nil, request: input.session.parsed.request)
        let found = InspectorSearch.matches("GPID", in: nodes)
        #expect(found.map(\.node.title) == ["gpid"])
        #expect(found.first?.parents == "Extensions › imp.ext (request)")
        #expect(InspectorSearch.matches("net-a", in: nodes).map(\.node.title) == ["networkName"])
        #expect(InspectorSearch.matches("network net-a", in: nodes).count == 1)
        #expect(InspectorSearch.matches("network nothing", in: nodes).isEmpty)
        #expect(InspectorSearch.matches("   ", in: nodes).isEmpty)
        #expect(found.allSatisfy { $0.node.children == nil })
        let many = (0..<900).map { InspectorNode("row \($0)") }
        #expect(InspectorSearch.matches("row", in: many).count == InspectorSearch.maximumMatches)
    }

    // MARK: Pictures

    /// The answer, the issues and the Inspector, light and dark, for looking at them: `CCINN_RULES_SNAPSHOTS=<dir>`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CCINN_RULES_SNAPSHOTS"] != nil))
    func snapshots() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CCINN_RULES_SNAPSHOTS"] ?? NSTemporaryDirectory(), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for (scene, response, request) in [("dropped", Pair.bannerResponse, Pair.bannerRequest), ("video", Pair.videoResponse, Pair.videoRequest),
                                               ("kept", SampleLibrary.all[0].response, SampleLibrary.all[0].request ?? "")] {
                let input = InputSession()
                await input.paste(response, request: request)
                let workspace = InputWorkspace()
                let nodes = input.session.selectedCandidate.map {
                    InspectorTree.build(candidate: $0, native: nil, vastDocument: nil, resolved: nil, request: input.session.parsed.request)
                } ?? []
                let panes: [(String, AnyView)] = [("search", AnyView(InspectorSearchResults(nodes: nodes, search: "ds"))),
                                                  ("nothing", AnyView(InspectorSearchResults(nodes: nodes, search: "no such"))),
                                                  ("response", AnyView(ResponsePane(session: input.session, workspace: workspace))),
                                                  ("inspector", AnyView(InspectorPane(session: input.session, workspace: workspace)))]
                for (pane, view) in panes {
                    for width in [CGFloat(560), 360] {
                        let harness = WindowHarness(view.background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: width, height: 720))
                        harness.window.appearance = NSAppearance(named: appearance)
                        try await Task.sleep(for: .seconds(1))
                        harness.hosting.layoutSubtreeIfNeeded()
                        let bitmap = try #require(harness.hosting.bitmapImageRepForCachingDisplay(in: harness.hosting.bounds))
                        harness.hosting.cacheDisplay(in: harness.hosting.bounds, to: bitmap)
                        try #require(bitmap.representation(using: .png, properties: [:]))
                            .write(to: directory.appendingPathComponent("\(scene)-\(pane)-\(Int(width))-\(name).png"))
                        harness.close()
                    }
                }
            }
        }
    }
}
