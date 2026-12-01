import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// The Inspector opens to what matters, remembers what was opened, and says which trackers fired.
@Suite("Inspector outline")
struct InspectorOutlineTests {
    private static let secret = "secret-7f3a"

    private static func inline(impression: String = "https://imp.example/i") -> VASTInline {
        let linear = VASTLinear(duration: 15, mediaFiles: [VASTMediaFile(url: "https://media.example/a.mp4", type: "video/mp4", width: 640, height: 360)],
                                trackingEvents: [VASTTracking(event: .start, url: "https://event.example/start"),
                                                 VASTTracking(event: .complete, url: "https://event.example/complete")],
                                clickTrackings: ["https://click.example/c"])
        return VASTInline(adSystem: secret, adTitle: secret, impressions: [impression], errors: ["https://err.example/e"],
                          creatives: [VASTCreative(linear: linear)],
                          viewableImpression: VASTViewableImpression(viewable: ["https://view.example/v"], notViewable: ["https://view.example/n"]),
                          verifications: [VASTVerification(vendor: secret, javaScriptResource: "https://omid.example/v.js",
                                                           trackingEvents: [VASTTracking(event: .other("verificationNotExecuted"), url: "https://vne.example/")])])
    }

    private static var document: VASTDocument { VASTDocument(version: "4.2", ads: [VASTAd(body: .inline(inline()))]) }

    private static func tree(_ candidate: AdCandidate? = nil, document: VASTDocument? = document, resolved: ResolvedVAST? = nil) -> [InspectorNode] {
        var bid = candidate ?? Fixtures.candidate(.vast(.xml("<VAST/>")), format: .video)
        bid.customMacros = [secret: secret]
        return InspectorTree.build(candidate: bid, native: nil, vastDocument: document, resolved: resolved)
    }

    private func rows(_ nodes: [InspectorNode], _ expansion: InspectorExpansion = InspectorExpansion(), _ firings: InspectorFirings? = nil) -> [InspectorOutline.Row] {
        InspectorOutline.rows(nodes, expansion: expansion, firings: firings)
    }

    private func node(_ title: String, in nodes: [InspectorNode]) -> InspectorNode? {
        for node in nodes {
            if node.title == title { return node }
            if let found = self.node(title, in: node.children ?? []) { return found }
        }
        return nil
    }

    // MARK: What is open

    @Test func opensToTheBidAndItsTrackers() {
        let titles = rows(Self.tree()).map(\.node.title)
        for expected in ["Bid 0.0", "price", "win (nurl / purl)", "billing (burl)", "Impression", "Tracking start", "ClickTracking", "Error", "Viewable"] {
            #expect(titles.contains(expected), "\(expected) is not in view: \(titles)")
        }
        // What is there to be looked up stays closed.
        for closed in ["MediaFile · video/mp4 · 640×360", Self.secret, "verificationNotExecuted"] { #expect(!titles.contains(closed)) }
    }

    /// A resolved ad shows its trackers once: those of the chain's documents are the same.
    @Test func aResolvedAdListsEachTrackerOnce() throws {
        var resolved = ResolvedVAST(ads: [ResolvedVASTAd(inline: Self.inline(), impressions: ["https://imp.example/i", "https://wrapper.example/i"])])
        resolved.chain = [VASTHop(url: "https://wrapper.example/vast",
                                  document: VASTDocument(ads: [VASTAd(body: .wrapper(VASTWrapper(adTagURI: "https://a/", impressions: ["https://wrapper.example/i"])))])),
                          VASTHop(url: nil, document: Self.document)]
        let nodes = Self.tree(resolved: resolved)
        let vast = try #require(node("VAST (resolved)", in: nodes))
        func templates(_ node: InspectorNode) -> [String] { [node.tracker?.template].compactMap { $0 } + (node.children ?? []).flatMap(templates) }
        #expect(templates(vast).filter { $0 == "https://wrapper.example/i" }.count == 1)
        let titles = rows(nodes).map(\.node.title)
        #expect(titles.contains("Ad 1") && titles.contains("Impression") && titles.contains("Wrapper chain") && !titles.contains("hop 1 · fetched"))
    }

    @Test func whatTheUserOpensStaysOpenForTheNextBid() throws {
        var expansion = InspectorExpansion()
        let first = Self.tree()
        expansion.toggle(try #require(node("Bid 0.0", in: first)))
        expansion.toggle(try #require(node("bid.macro", in: first)))
        var other = Fixtures.candidate(.vast(.xml("<VAST/>")), format: .video, id: "3.1")
        other.bidID = "other"
        let titles = rows(Self.tree(other), expansion).map(\.node.title)
        #expect(titles.contains("Bid 3.1") && !titles.contains("price"), "the bid stays closed: \(titles)")
        // Back to what it would be by itself: no choice is left.
        expansion.toggle(try #require(node("Bid 0.0", in: first)))
        expansion.toggle(try #require(node("bid.macro", in: first)))
        #expect(expansion == InspectorExpansion())
    }

    @Test func everythingOpensAndCloses() {
        let nodes = Self.tree()
        var expansion = InspectorExpansion()
        func count(_ nodes: [InspectorNode]) -> Int { nodes.reduce(0) { $0 + 1 + count($1.children ?? []) } }
        expansion.setAll(nodes, open: true)
        #expect(rows(nodes, expansion).count == count(nodes))
        expansion.setAll(nodes, open: false)
        #expect(rows(nodes, expansion).count == nodes.count)
        expansion.reset()
        #expect(rows(nodes, expansion) == rows(nodes))
    }

    /// What is kept on disk: a bounded list of places in the outline, nothing of what was pasted.
    @Test func whatIsRememberedIsBoundedAndSaysNothingOfTheBid() throws {
        var expansion = InspectorExpansion()
        expansion.setAll(Self.tree(), open: true)
        #expect(!expansion.choices.isEmpty && !expansion.rawValue.contains(Self.secret) && !expansion.rawValue.contains("example"))
        #expect(InspectorExpansion(rawValue: expansion.rawValue) == expansion)
        for index in 0..<(InspectorExpansion.capacity * 2) {
            expansion.set(InspectorNode("n", id: "/asset-\(index)", children: [InspectorNode("leaf")]), open: true)
        }
        #expect(expansion.choices.count == InspectorExpansion.capacity && expansion.choices.last?.id == "/asset-\(InspectorExpansion.capacity * 2 - 1)")
        // A row with nothing under it is never a choice.
        let before = expansion
        expansion.set(InspectorNode("leaf", id: "/" + Self.secret), open: true)
        #expect(expansion == before)
        for broken in ["", "{", "[1]", "null", #"[{"id":1}]"#] { #expect(InspectorExpansion(rawValue: broken) == nil) }
    }

    @Test func theParentIsTheRowAbove() {
        let rows = rows(Self.tree())
        let price = rows.first { $0.node.title == "price" }
        #expect(InspectorOutline.parent(of: price?.id ?? "", in: rows)?.node.title == "Bid 0.0")
        #expect(InspectorOutline.parent(of: rows[0].id, in: rows) == nil && InspectorOutline.parent(of: "nowhere", in: rows) == nil)
    }

    // MARK: What fired

    private func firings(_ list: [(String, VASTEvent?, Int?, RequestOutcome.Kind)]) -> InspectorFirings {
        var firings = InspectorFirings(play: "First play")
        for (template, event, adIndex, kind) in list { firings.add(template, .init(kind: kind, adIndex: adIndex, event: event)) }
        return firings
    }

    @Test func aTrackerWithTheSameURLForAnotherEventDidNotFire() throws {
        let url = "https://event.example/same"
        let linear = VASTLinear(trackingEvents: [VASTTracking(event: .start, url: url), VASTTracking(event: .complete, url: url)])
        let inline = VASTInline(impressions: [], creatives: [VASTCreative(linear: linear)])
        let nodes = Self.tree(document: VASTDocument(ads: [VASTAd(body: .inline(inline))]))
        let firings = firings([(url, .start, 0, .recorded)])
        #expect(InspectorOutline.tally(of: try #require(node("Tracking start", in: nodes)), firings).fired == 1)
        #expect(InspectorOutline.tally(of: try #require(node("Tracking complete", in: nodes)), firings).fired == 0)
    }

    @Test func anotherAdsTrackerDidNotFire() throws {
        let ad = ResolvedVASTAd(inline: Self.inline(), impressions: ["https://imp.example/i"])
        let nodes = Self.tree(resolved: ResolvedVAST(ads: [ad, ad]))
        let firings = firings([("https://imp.example/i", nil, 1, .sent)])
        #expect(InspectorOutline.tally(of: try #require(node("Ad 1", in: nodes)), firings).fired == 0)
        let second = InspectorOutline.tally(of: try #require(node("Ad 2", in: nodes)), firings)
        #expect(second.fired == 1 && second.worst == .sent)
    }

    /// A closed row tells what is under it, an open one the same.
    @Test func aRowsTallyIsItsWholeSubtreesOpenOrClosed() {
        let nodes = Self.tree()
        let fired = firings([("https://imp.example/i", nil, 0, .recorded), ("https://view.example/v", nil, 0, .recorded)])
        var closed = InspectorExpansion()
        closed.setAll(nodes, open: false)
        var open = InspectorExpansion()
        open.setAll(nodes, open: true)
        for expansion in [closed, open, InspectorExpansion()] {
            for row in rows(nodes, expansion, fired) { #expect(row.tally == InspectorOutline.tally(of: row.node, fired), "\(row.node.title)") }
        }
        let firedOfClosed: [Int] = rows(nodes, closed, fired).map(\.tally.fired)
        let firedInAll: Int = firedOfClosed.reduce(0, +)
        #expect(firedInAll == 2)
    }

    @Test func theSummaryAndTheBadgesSayIt() throws {
        let nodes = Self.tree()
        let none = nodes.map { InspectorOutline.tally(of: $0, nil) }.reduce(InspectorOutline.Tally(), +)
        #expect(InspectorSummary.text(none, firings: nil) == "\(none.total) trackers · render the bid to see which fire" && none.total > 8)
        let fired = firings([("https://imp.example/i", nil, 0, .recorded), ("https://imp.example/i", nil, 0, .failed)])
        let tally = nodes.map { InspectorOutline.tally(of: $0, fired) }.reduce(InspectorOutline.Tally(), +)
        #expect(InspectorSummary.text(tally, firings: fired) == "First play: 1 of \(none.total) trackers fired")
        #expect(InspectorSummary.badge(InspectorOutline.tally(of: try #require(node("Impression", in: nodes)), fired)) == "failed ×2")
        #expect(InspectorSummary.badge(InspectorOutline.tally(of: try #require(node("Error", in: nodes)), fired)) == nil)
        #expect(InspectorSummary.text(InspectorOutline.Tally(), firings: nil) == "No trackers")
    }
}

/// The marks against a play: every tracker the session recorded is marked in the outline, and no other.
@MainActor
@Suite("Inspector: a play", .serialized)
struct InspectorPlayTests {
    private func nodes(_ session: AdSession) -> [InspectorNode] {
        guard let candidate = session.selectedCandidate else { return [] }
        return InspectorTree.build(candidate: session.prepared?.candidate ?? candidate, native: session.prepared?.native ?? session.inspectedNative,
                                   vastDocument: session.inspectedVAST, resolved: session.prepared?.vast)
    }

    private func trackers(_ nodes: [InspectorNode]) -> [InspectorTracker] {
        nodes.flatMap { [$0.tracker].compactMap { $0 } + trackers($0.children ?? []) }
    }

    @Test(arguments: ["ortb26-vast30-skippable", "ortb26-vast30-wrapper-chain", "ortb26-vast41-ctv-pod", "ortb26-vast30-vpaid-only", "ortb25-banner-html", "ortb30-display-banner", "ortb26-native12-eventtrackers"])
    func everyRecordedTrackerIsMarked(sampleID: String) async throws {
        let sample = try #require(SampleLibrary.sample(id: sampleID))
        let harness = AcceptanceSession(transport: CountingTransport())
        try await harness.render(sample)
        let session = harness.session
        let candidate = try #require(session.selectedCandidate)
        session.fireManually(.rendered)
        session.fireManually(.viewable(.mrc50))
        session.fireManually(session.isVAST ? .video(.start, adIndex: 0) : .click(assetID: nil))
        await harness.waitUntilSettled()

        let firings = try #require(session.inspectorFirings(of: candidate))
        let all = trackers(nodes(session))
        let marked = Set(all.filter { !firings.firings(of: $0).isEmpty }.map(\.template))
        let recorded = Set(session.monitor.liveEntries.filter { $0.category.isTracker }.map(\.template))
        #expect(!recorded.isEmpty && marked == recorded, "\(sampleID): marked \(marked.subtracting(recorded)), not marked \(recorded.subtracting(marked))")
        #expect(marked.count < Set(all.map(\.template)).count, "some have not fired")
        // Simulated: none of them was sent.
        #expect(all.flatMap(firings.firings).allSatisfy { $0.kind == .recorded })
    }

    /// The outline's keys, as the table it is drawn with gets them.
    @Test func theKeysOpenAndClose() async throws {
        let harness = AcceptanceSession(transport: CountingTransport())
        await harness.session.load(try #require(SampleLibrary.sample(id: "ortb25-banner-html")), render: false)
        let nodes = nodes(harness.session)
        let window = ClickWindow(InspectorOutlineView(nodes: nodes, firings: nil), size: CGSize(width: 420, height: 700))
        defer { window.close() }
        func find(_ view: NSView) -> NSTableView? { (view as? NSTableView) ?? view.subviews.lazy.compactMap(find).first }
        func table() -> NSTableView? { window.window.contentView.flatMap(find) }
        let all = InspectorOutline.rows(nodes, expansion: InspectorExpansion(), firings: nil).count
        let closed = all - (nodes.first?.children?.count ?? 0)
        #expect(await Wait.until(timeout: .seconds(60)) { table()?.numberOfRows == all }, "\(table()?.numberOfRows ?? -1) of \(all)")
        let outline = try #require(table())
        window.window.makeFirstResponder(outline)
        outline.selectRowIndexes([0], byExtendingSelection: false)
        func press(_ key: String, code: UInt16, until rows: Int) async -> Bool {
            for _ in 0..<3 {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: code == 36 ? [] : [.function, .numericPad], timestamp: 0,
                                                   windowNumber: window.window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                                                   isARepeat: false, keyCode: code) else { return false }
                window.window.sendEvent(event)
                if await Wait.until(timeout: .seconds(60), { outline.numberOfRows == rows }) { return true }
            }
            return false
        }
        #expect(await press("\u{F702}", code: 123, until: closed), "← closes")
        #expect(await press("\u{F703}", code: 124, until: all), "→ opens")
        #expect(await press("\r", code: 36, until: closed), "Return toggles")
    }

    @Test func fitsTheNarrowestPanel() async throws {
        let harness = AcceptanceSession(transport: CountingTransport())
        try await harness.render(#require(SampleLibrary.sample(id: "ortb25-banner-html")))
        let size = NSHostingController(rootView: InspectorPane(session: harness.session, workspace: InputWorkspace())).sizeThatFits(in: CGSize(width: 420, height: 700))
        #expect(size.width <= 420)
    }

    @Test func noPlayOfTheBidMarksNothing() async throws {
        let harness = AcceptanceSession(transport: CountingTransport())
        await harness.session.load(try #require(SampleLibrary.sample(id: "ortb25-banner-html")), render: false)
        let candidate = try #require(harness.session.selectedCandidate)
        #expect(harness.session.inspectorFirings(of: candidate) == nil)
        harness.session.render()
        await harness.waitUntilSettled()
        #expect(harness.session.inspectorFirings(of: candidate) != nil)
        var other = candidate
        other.id = "9.9"
        #expect(harness.session.inspectorFirings(of: other) == nil, "another bid is not on the device")
        harness.session.reset()
        #expect(harness.session.inspectorFirings(of: candidate) == nil)
    }
}
