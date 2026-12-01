import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// The input panel in a window, as the main window has it.
@MainActor
private final class PanelWindow {
    let input = InputSession()
    let workspace = InputWorkspace()
    let window: ClickWindow
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ccinn-panel-\(UUID().uuidString)")

    init(size: CGSize = CGSize(width: 600, height: 820), appearance: NSAppearance.Name = .aqua) {
        let session = input.session
        let panel = InputPanel(session: session, client: ClientModel(target: session, library: SavedRequestLibrary(store: SavedRequestStore(directory: directory))),
                               sync: SyncModel(target: session), prebid: PrebidModel(target: session), workspace: workspace)
        window = ClickWindow(panel.background(Color(nsColor: .windowBackgroundColor)), size: size)
        window.window.appearance = NSAppearance(named: appearance)
    }

    var session: AdSession { input.session }

    /// The editor with this accessibility label, when its tab is shown.
    func editor(_ label: String = "Bid response") -> NSTextView? {
        func find(_ view: NSView) -> NSTextView? {
            if let textView = view as? NSTextView, textView.accessibilityLabel() == label { return textView }
            return view.subviews.lazy.compactMap(find).first
        }
        return window.window.contentView.flatMap(find)
    }

    func waitForEditor(_ label: String = "Bid response") async -> NSTextView? {
        _ = await Wait.until(timeout: .seconds(60)) { self.editor(label) != nil }
        return editor(label)
    }

    func png() throws -> Data {
        let view = try #require(window.window.contentView)
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    func close() {
        window.close()
        try? FileManager.default.removeItem(at: directory)
    }
}

/// What a drag of `pasteboard`'s content tells a view.
@MainActor
private final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard

    init(_ urls: [URL]) {
        draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("ccinn-test-\(UUID().uuidString)"))
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    /// Nonisolated in some SDKs, main-actor in others: this satisfies both.
    nonisolated var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

@MainActor
@Suite("Input panel", .serialized)
struct InputPanelTests {
    // MARK: Issues lead to the editor

    @Test func anIssueSelectsItsPlaceInTheEditor() async throws {
        let panel = PanelWindow()
        defer { panel.close() }
        let filler = (0..<4_000).map { "  \"é🧪\($0)\": 1," }.joined(separator: "\n")
        let text = "{\n\"ext\": {\n" + filler + "\n\"z\": 1},\n" + InputTexts.response(InputTexts.bid("b1", price: "\"2\"")).dropFirst()
        await panel.input.paste(text)
        let warning = try #require(panel.session.issues.first { $0.code == "openrtb.type.mismatch" })
        let editor = try #require(await panel.waitForEditor())
        panel.workspace.show(warning, in: panel.session)
        #expect(await Wait.until(timeout: .seconds(60)) { (editor.string as NSString).substring(with: editor.selectedRange()) == #""price":"2""# },
                "\(editor.selectedRange())")
        // It is scrolled into view and has the keyboard.
        #expect(await Wait.until(timeout: .seconds(60)) { self.isVisible(editor.selectedRange(), in: editor) })
        #expect(panel.window.window.firstResponder === editor)
    }

    private func isVisible(_ range: NSRange, in editor: NSTextView) -> Bool {
        let onScreen = editor.firstRect(forCharacterRange: range, actualRange: nil)
        guard let window = editor.window, !onScreen.isEmpty else { return false }
        let inView = editor.convert(window.convertFromScreen(onScreen), from: nil)
        return editor.visibleRect.insetBy(dx: -2, dy: -2).intersects(inView)
    }

    @Test func aJSONErrorPutsTheCaretWhereItIs() async throws {
        let panel = PanelWindow()
        defer { panel.close() }
        await panel.input.paste("\n\n{\"id\":\"é🧪\",\n \"seatbid\" []}")
        let error = try #require(panel.session.issues.first { $0.code == "input.json.invalid" })
        #expect(error.position?.line == 4 && error.position?.column == 12)
        let editor = try #require(await panel.waitForEditor())
        panel.workspace.show(error, in: panel.session)
        #expect(await Wait.until(timeout: .seconds(60)) { editor.selectedRange() == NSRange(location: (editor.string as NSString).range(of: "[").location, length: 0) })
    }

    @Test func aRequestIssueShowsTheRequestTab() async throws {
        let panel = PanelWindow()
        defer { panel.close() }
        await panel.input.paste(InputTexts.response(InputTexts.bid("b1")), request: #"{"id":"r1","imp":[{"id":"1","banner":{"w":"320"}}]}"#)
        let warning = try #require(panel.session.issues.first { $0.path == "request:/imp/0/banner/w" })
        #expect(await panel.waitForEditor() != nil)
        panel.workspace.show(warning, in: panel.session)
        let editor = try #require(await panel.waitForEditor("Bid request"))
        #expect(await Wait.until(timeout: .seconds(60)) { (editor.string as NSString).substring(with: editor.selectedRange()) == #""w":"320""# })
    }

    @Test func anIssueElsewhereSaysSoAndAnEditMeanwhileWins() async throws {
        let panel = PanelWindow()
        defer { panel.close() }
        let session = panel.session
        await panel.input.paste("https://ads.example/vast")
        panel.workspace.show(ValidationIssue(.warning, code: "vast.x", message: "", path: "VAST/Ad[1]"), in: session)
        #expect(await Wait.until(timeout: .seconds(60)) { panel.workspace.message(in: session) != nil })
        #expect(panel.workspace.jump == nil)
        // The message is about this text only.
        session.responseText = "x"
        #expect(panel.workspace.message(in: session) == nil)

        await panel.input.paste(InputTexts.response(InputTexts.bid("b1", price: "\"2\"")))
        let warning = try #require(session.issues.first { $0.code == "openrtb.type.mismatch" })
        panel.workspace.show(warning, in: session)
        session.responseText = "changed"
        try await Task.sleep(for: .milliseconds(50))
        #expect(panel.workspace.jump == nil)
    }

    /// A jump is performed once: showing the tab again does not take the user's selection away.
    @Test func aJumpIsTakenOnce() {
        let jump = EditorJump(EditorSelection(NSRange(location: 1, length: 2)), side: .response)
        #expect(jump.take() && !jump.take())
        let textView = NSTextView()
        textView.string = "ab"
        EditorJump(EditorSelection(NSRange(location: 1, length: 200)), side: .response).show(in: textView)
        #expect(textView.selectedRange() == NSRange(location: 1, length: 1))
    }

    @Test func selectionsAreInUTF16() {
        let text = "aé🧪b"
        #expect(EditorSelection(utf8: 0..<text.utf8.count, in: text).range == NSRange(location: 0, length: 5))
        #expect(EditorSelection(utf8: 7..<8, in: text).range == NSRange(location: 4, length: 1))
        #expect(EditorSelection(utf8: 3..<7, in: text).range == NSRange(location: 2, length: 2))
        #expect(EditorSelection(utf8: 90..<99, in: text).range == NSRange(location: 5, length: 0))
    }

    // MARK: The editor

    @Test func theEditorKeepsItsCaretWhenTheFirstCharacterIsTyped() async throws {
        let panel = PanelWindow()
        defer { panel.close() }
        let editor = try #require(await panel.waitForEditor())
        panel.window.window.makeFirstResponder(editor)
        editor.insertText("{", replacementRange: NSRange(location: 0, length: 0))
        #expect(await Wait.until(timeout: .seconds(60)) { panel.session.responseText == "{" && !panel.session.isParsing })
        panel.window.window.contentView?.layoutSubtreeIfNeeded()
        #expect(panel.editor() === editor && panel.window.window.firstResponder === editor)
        #expect(editor.selectedRange() == NSRange(location: 1, length: 0))
        #expect(await Wait.until(timeout: .seconds(60)) { editor.enclosingScrollView.map { $0.frame.height > 140 } ?? false })
    }

    // MARK: Files

    private func withFile(_ name: String, _ text: String, _ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ccinn-drop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        try await body(url)
    }

    @Test func aDroppedFileIsTheResponseAndNothingIsRendered() async throws {
        let panel = PanelWindow()
        defer { panel.close() }
        let response = InputTexts.response(InputTexts.bid("b1"))
        let editor = try #require(await panel.waitForEditor() as? InputTextView)
        try await withFile("bid.json", response) { url in
            let drag = FakeDrag([url])
            #expect(editor.acceptableDragTypes.contains(.fileURL))
            #expect(editor.draggingEntered(drag) == .copy && editor.draggingUpdated(drag) == .copy && editor.prepareForDragOperation(drag))
            #expect(editor.performDragOperation(drag))
            #expect(await Wait.until(timeout: .seconds(60)) { panel.session.responseText == response && editor.string == response })
        }
        #expect(await panel.input.parsed { $0.candidates.count == 1 })
        #expect(panel.session.phase == .idle && panel.input.transport.requests.isEmpty)
        #expect(panel.workspace.message(in: panel.session)?.text.contains("bid.json") == true)
        // Undoable, as a paste is.
        editor.undoManager?.undo()
        #expect(await Wait.until(timeout: .seconds(60)) { panel.session.responseText.isEmpty && editor.string.isEmpty })
        editor.undoManager?.redo()
        #expect(await Wait.until(timeout: .seconds(60)) { panel.session.responseText == response && editor.string == response })
    }

    @Test func aFileOnTheRequestEditorIsTheRequest() async throws {
        let panel = PanelWindow()
        defer { panel.close() }
        let request = #"{"id":"r1","imp":[{"id":"1","banner":{}}]}"#
        #expect(await panel.waitForEditor() != nil)
        try await withFile("request.json", request) { url in
            panel.workspace.open([url], into: .request, of: panel.session)
            #expect(await Wait.until(timeout: .seconds(60)) { panel.session.requestText == request })
        }
        #expect(panel.session.responseText.isEmpty)
        #expect(await panel.waitForEditor("Bid request") != nil)
    }

    /// Opened before the panel was drawn: its tab is the one shown.
    @Test func aFileOpenedBeforeThePanelAppearsShowsItsTab() async throws {
        let panel = PanelWindow()
        defer { panel.close() }
        try await withFile("request.json", "{}") { url in
            panel.workspace.open([url], into: .request, of: panel.session)
            #expect(await Wait.until(timeout: .seconds(60)) { panel.workspace.reveal != nil })
        }
        #expect(await panel.waitForEditor("Bid request") != nil)
    }

    @Test func aRefusedFileChangesNothingAndSaysWhy() async throws {
        let panel = PanelWindow()
        defer { panel.close() }
        let session = panel.session
        await panel.input.paste("<p>mine</p>")
        try await withFile("picture.png", "x") { url in
            panel.workspace.open([url], into: .response, of: session)
            #expect(await Wait.until(timeout: .seconds(60)) { panel.workspace.message(in: session)?.isProblem == true })
        }
        #expect(session.responseText == "<p>mine</p>")
        #expect(panel.workspace.message(in: session)?.text.contains("picture.png") == true)
        panel.workspace.dismissMessage()
        #expect(panel.workspace.message(in: session) == nil)
        // What the user typed while a file was read stays.
        try await withFile("late.json", "{}") { url in
            panel.workspace.open([url, url], into: .response, of: session)
            session.responseText = "typed"
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(session.responseText == "typed")
    }

    @Test func aPastedFileIsOpenedAndPastedTextIsTyped() async throws {
        try await withFile("a.json", "{}") { url in
            let view = InputTextView()
            var opened: [URL] = []
            let pasteboard = NSPasteboard(name: NSPasteboard.Name("ccinn-paste-\(UUID().uuidString)"))
            pasteboard.clearContents()
            pasteboard.writeObjects([url as NSURL])
            #expect(!view.pasteFiles(from: pasteboard), "a viewer takes no files")
            view.onFiles = { opened = $0 }
            #expect(view.pasteFiles(from: pasteboard) && opened.map(\.lastPathComponent) == ["a.json"])
            pasteboard.clearContents()
            pasteboard.setString("https://ads.example/vast", forType: .string)
            #expect(!view.pasteFiles(from: pasteboard), "a web address is text")
        }
    }

    @Test func theFeaturedSamplesExist() {
        let ids = Set(SampleLibrary.all.map(\.id))
        #expect(SampleCard.featured.count == 3 && SampleCard.featured.allSatisfy { ids.contains($0.id) })
    }

    @Test func theOffersAreIntroducedInPlainWords() throws {
        func lead(_ text: String) -> String { RecoveryWords.lead(InputParser.parse(text).recoveries) }
        let response = InputTexts.response(InputTexts.bid("b1"))
        #expect(lead(#"{"data":"# + response + "}") == "This is not a bid response itself, but a bid response is in it.")
        #expect(lead("[\(response),\(response)]").hasPrefix("2 bid responses were found"))
        #expect(lead(#"{"request":{"imp":[{"id":"1"}]},"response":"# + response + "}").hasPrefix("2 things were found"))
        #expect(lead(InputTexts.bid("b1")).contains("a bid on its own"))
        #expect(lead(#"{"bid":["# + InputTexts.bid("b1") + "]}").contains("one member of seatbid"))
        #expect(lead(#"{"imp":[{"id":"1"}]}"#).contains("bid request"))
        #expect(lead("adm=" + InputTexts.vast).contains("a VAST document is in it") && lead("") == "")
        let wrong = try #require(InputParser.parse(InputTexts.response(InputTexts.bid("b", mtype: 2, adm: "<p>x</p>"))).candidates.first)
        #expect(MarkupMismatch.says(wrong, kind: .bidResponse(.v2("2.6"))) == "mtype 2 says it is a video")
        var other = wrong
        other.markupType = nil
        #expect(MarkupMismatch.sentence(other, kind: .bidResponse(.v2("2.6"))) == "Its impression says it is a video")
        #expect(MarkupMismatch.sentence(other, kind: .bidResponse(.v3("3.0"))) == "Its AdCOM media says it is a video")
    }

    // MARK: Pictures

    /// The panel as it is, light and dark, for looking at it: `CCINN_INPUT_SNAPSHOTS=<dir>`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CCINN_INPUT_SNAPSHOTS"] != nil))
    func snapshots() async throws {
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CCINN_INPUT_SNAPSHOTS"] ?? NSTemporaryDirectory(), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for scene in Scene.allCases {
                let panel = PanelWindow(size: CGSize(width: scene.width, height: 760), appearance: appearance)
                await scene.prepare(panel)
                try await Task.sleep(for: .seconds(1.2))
                try panel.png().write(to: directory.appendingPathComponent("\(scene.rawValue)-\(name).png"))
                panel.close()
            }
        }
    }

    private enum Scene: String, CaseIterable {
        case empty, error, envelope, recovered, array, request, mismatch, overridden, bids, narrow, file, bare, noBid

        var width: CGFloat { self == .narrow ? 420 : 600 }

        @MainActor
        func prepare(_ panel: PanelWindow) async {
            let input = panel.input
            let session = panel.session
            let mismatch = InputTexts.response(InputTexts.bid("b1", mtype: 1, adm: InputTexts.vast), InputTexts.bid("b2", impID: "2"))
            switch self {
            case .empty: break
            case .error: await input.paste("{\n  \"id\": \"r\",\n  \"seatbid\": [{\"bid\": [{\"id\": \"b1\", \"adm\": \"<a href=\"https://x.example\">x</a>\"}]}],\n}")
            case .envelope: await input.paste("2026-12-01 10:00:00 INFO resp={\"code\":0,\"data\":" + InputTexts.response(InputTexts.bid("b1")) + "} cost=12ms")
            case .recovered:
                await input.paste("{\"code\":0,\"data\":" + InputTexts.response(InputTexts.bid("b1")) + "}")
                if let offer = session.parsed.recoveries.first { session.use(offer) }
                _ = await input.parsed { $0.candidates.count == 1 }
            case .array:
                await input.paste("[" + (1...6).map { InputTexts.response(InputTexts.bid("b\($0)"), id: "r\($0)") }.joined(separator: ",\n") + "]")
            case .request: await input.paste(#"{"id":"q1","imp":[{"id":"1","banner":{"w":320,"h":50}}],"site":{"domain":"pub.example"}}"#)
            case .mismatch: await input.paste(mismatch)
            case .overridden:
                await input.paste(mismatch)
                session.render(as: .vast)
                _ = await input.rendered()
            case .bids, .narrow:
                let long = "a-very-long-bid-identifier-0123456789abcdef-0123456789abcdef-0123456789abcdef"
                await input.paste(InputTexts.response(InputTexts.bid(long + "1", price: "12.3456"), InputTexts.bid(long + "2", mtype: 2, adm: InputTexts.vast, impID: "2"),
                                                      InputTexts.bid("short", mtype: 4, adm: InputTexts.native, price: "\"0.02\""), InputTexts.bid(long + "3", impID: "2"),
                                                      InputTexts.bid("z", mtype: 9)))
                panel.workspace.issueScope = .thisBid
            case .file:
                await input.paste("<p>mine</p>")
                panel.workspace.open([URL(fileURLWithPath: "/tmp/picture.png")], into: .response, of: session)
            case .bare: await input.paste(InputTexts.vast)
            case .noBid: await input.paste(#"{"id":"r","nbr":2}"#)
            }
        }
    }
}

@Suite("Bid list")
struct BidListModelTests {
    private func model(_ text: String, choices: InputChoices = InputChoices(), rendered: AdCandidate? = nil, extra: [ValidationIssue] = []) -> BidListModel {
        let input = InputParser.parse(text)
        return BidListModel(input, issues: input.issues + extra, rendered: rendered, choices: choices)
    }

    /// Response order, under the impressions as they first appear: nothing is ranked and nothing is picked.
    @Test func bidsAreUnderTheirImpressionsInResponseOrder() {
        let text = InputTexts.response(InputTexts.bid("b1", impID: "2", price: "0.5"), InputTexts.bid("b2", impID: "1", price: "9"), InputTexts.bid("b3", impID: "2", price: "7.125"))
        let model = model(text)
        #expect(model.groups.map(\.impID) == ["2", "1"])
        #expect(model.groups.map { $0.rows.map(\.bidID) } == [["b1", "b3"], ["b2"]])
        #expect(model.groups[0].rows.map(\.price) == ["0.50 EUR", "7.125 EUR"])
        #expect(model.groups[0].rows[0].format == "Banner 320×50" && model.groups[0].rows[0].seat == "dsp")
        #expect(model.count == 3 && model.row("0.1")?.bidID == "b2" && model.row(nil) == nil && model.row("9.9") == nil)
        #expect(InputParser.parse(text).candidates.first?.bidID == "b1", "the first bid is the one selected")
    }

    @Test func theDotIsTheBidsOwnWorstIssue() {
        let text = InputTexts.response(InputTexts.bid("b1"), InputTexts.bid("b2", mtype: 9), InputTexts.bid("b3", price: "\"2\""))
        let model = model(text)
        #expect(model.row("0.0")?.severity == nil)
        #expect(model.row("0.1")?.severity == .error)
        #expect(model.row("0.2")?.severity == .warning)
        // What rendering found is the rendered bid's.
        let rendered = InputParser.parse(text).candidates[0]
        let vast = ValidationIssue(.error, code: "v", message: "", path: "VAST/Ad[1]")
        #expect(self.model(text, rendered: rendered, extra: [vast]).row("0.0")?.severity == .error)
    }

    @Test func anOverriddenBidSaysSo() {
        let text = InputTexts.response(InputTexts.bid("b1", adm: InputTexts.vast), InputTexts.bid("b2", adm: InputTexts.vast))
        let model = model(text, choices: InputChoices(readings: ["0.1": .vast]))
        #expect(model.row("0.0")?.reading == nil && model.row("0.0")?.format.hasPrefix("Banner") == true)
        #expect(model.row("0.1")?.reading == .vast && model.row("0.1")?.format.hasPrefix("Video") == true)
        #expect(model.row("0.1")?.accessibilityLabel.contains("read as VAST") == true)
    }

    @Test func markupWithoutABidHasNoPrice() {
        #expect(model(InputTexts.vast).groups.first?.rows.first?.price == nil)
        #expect(model(InputTexts.vast).groups.first?.rows.first?.bidID == "pasted without a bid")
        #expect(model(InputTexts.vast).groups.first?.title == "No impression")
        #expect(model("").count == 0)
    }

    @Test func theListIsShortAndScrolls() {
        let many = InputTexts.response(InputTexts.bid("a")).replacingOccurrences(of: #""bid":["#, with: #""bid":["# + (0..<200).map { InputTexts.bid("b\($0)") + "," }.joined())
        #expect(model(many).count == 201 && model(many).listHeight == BidListModel.maximumHeight)
        #expect(model(InputTexts.response(InputTexts.bid("a"), InputTexts.bid("b"))).listHeight < BidListModel.maximumHeight)
    }

    /// A long id or seat is truncated; the price, the format and the size are drawn as they are without it.
    @MainActor
    @Test func aLongIdNeverPushesThePriceOut() throws {
        func picture(_ bidID: String, seat: String) throws -> NSBitmapImageRep {
            let row = BidListModel.Row(id: "0.0", price: "1234.5678 EUR", format: "Banner 320×50", seat: seat, bidID: bidID, dealID: bidID, severity: .warning, reading: .vast)
            let size = CGSize(width: 380, height: 24)
            let harness = WindowHarness(BidRowView(row: row).font(.callout).background(Color.white), size: size)
            defer { harness.close() }
            harness.window.appearance = NSAppearance(named: .aqua)
            harness.hosting.layoutSubtreeIfNeeded()
            let bitmap = try #require(harness.hosting.bitmapImageRepForCachingDisplay(in: harness.hosting.bounds))
            harness.hosting.cacheDisplay(in: harness.hosting.bounds, to: bitmap)
            return bitmap
        }
        let short = try picture("b", seat: "s")
        let long = try picture(String(repeating: "0123456789", count: 40), seat: String(repeating: "seat", count: 40))
        // Dot, price, format and the badge: the first 260 points.
        let width = min(short.pixelsWide, long.pixelsWide) * 260 / 380
        var different = 0
        for x in 0..<width {
            for y in 0..<short.pixelsHigh where short.colorAt(x: x, y: y) != long.colorAt(x: x, y: y) { different += 1 }
        }
        #expect(different == 0)
    }
}
