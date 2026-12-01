import AppKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB
@testable import CcinnOpenRTBKit

@Suite("Network presentation: time and summary")
struct NetworkSummaryTests {
    @Test func timeReadsAtAGlance() {
        #expect(Format.elapsed(0) == "+0 ms")
        #expect(Format.elapsed(0.312) == "+312 ms")
        #expect(Format.elapsed(0.99949) == "+999 ms")
        #expect(Format.elapsed(0.9996) == "+1.00 s")
        #expect(Format.elapsed(7.234) == "+7.23 s")
        #expect(Format.elapsed(59.994) == "+59.99 s")
        #expect(Format.elapsed(59.996) == "+1:00", "never “60.00 s”")
        #expect(Format.elapsed(2_082.24) == "+34:42")
        #expect(Format.elapsed(3_725) == "+1:02:05")
        #expect(Format.elapsed(-0.2) == "−200 ms", "the clock was set back")
        #expect(Format.elapsed(-0.0001) == "+0 ms")
        #expect(Format.elapsed(.nan) == "—" && Format.elapsed(.infinity) == "—")
        #expect(Format.elapsed(1e300).hasPrefix("+"))
    }

    @Test func theExactTimeStaysInTheTooltip() {
        let elapsed = NetworkElapsed(sincePlay: 2_082.24, play: .render, sinceFirst: 2_090)
        #expect(NetworkPresentation.elapsed(elapsed) == "+34:42")
        let exact = NetworkPresentation.exactElapsed(elapsed)
        #expect(exact.contains("ms since Render") && exact.contains("ms since the first request"))
        #expect(exact.filter(\.isNumber) == "20822402090000")
        let before = NetworkElapsed(sincePlay: nil, play: nil, sinceFirst: 3)
        #expect(NetworkPresentation.elapsed(before) == "+3.00 s")
        #expect(!NetworkPresentation.exactElapsed(before).contains("Render"))
    }

    @Test func theSummarySaysWhatHappened() {
        func parts(_ summary: NetworkSummary) -> String { NetworkPresentation.summary(summary).map(\.text).joined(separator: " · ") }
        var summary = NetworkSummary()
        #expect(parts(summary) == "No requests")
        summary.total = 26
        summary.deliveries = [.network: 23, .local: 3]
        summary.failed = 2
        summary.unknownMacros = 1
        #expect(parts(summary) == "23 sent · 2 failed · 1 unknown macro")
        #expect(NetworkPresentation.summary(summary).map(\.tone) == [.quiet, .problem, .warning])
        #expect(NetworkPresentation.summaryHelp(summary) == "26 requests: 23 sent, 3 local")
        summary = NetworkSummary()
        summary.total = 2
        summary.deliveries = [.local: 2]
        #expect(parts(summary) == "2 requests")
        summary.notSent = 1
        summary.endedOnRedirect = 2
        summary.unknownMacros = 3
        #expect(parts(summary) == "2 requests · 1 not sent · 2 ended on redirects · 3 unknown macros")
    }
}

/// What the dock and the window share of a session's log.
@MainActor
@Suite("Network log model")
struct NetworkLogModelTests {
    @Test func theDockWatchesTheRenderAndTheWindowTheSession() async {
        let fixture = NetworkLogFixture()
        await fixture.populate()
        let log = fixture.log
        #expect(log.showsThisRenderOnly(in: .dock) && !log.showsThisRenderOnly(in: .window))
        let dock = log.shown(in: .dock).snapshot, window = log.shown(in: .window).snapshot
        #expect(window.visible.count == fixture.monitor.entries.count)
        #expect(dock.visible.count < window.visible.count)
        #expect(dock.visible.allSatisfy { $0.feature == .ad })
        // Filter, search and selection go with the log; the scope is each place's own.
        log.filter.text = "impression"
        log.toggle(.impression)
        let selected = dock.visible.last?.id
        log.selection = selected
        #expect(log.query(in: .dock).filter == log.query(in: .window).filter)
        log.setThisRenderOnly(false, in: .dock)
        #expect(!log.showsThisRenderOnly(in: .dock))
        #expect(log.selection == selected)
    }

    @Test func aSnapshotIsBuiltOncePerPublishAndQuery() {
        let fixture = NetworkLogFixture()
        fixture.tracker(.win, "win", "https://dsp.example.com/win")
        let first = fixture.log.shown(in: .window).version
        #expect(fixture.log.shown(in: .window).version == first)
        fixture.log.selection = UUID()
        #expect(fixture.log.shown(in: .window).version == first, "the selection shows the same rows")
        fixture.tracker(.billing, "billing", "https://dsp.example.com/bill")
        let second = fixture.log.shown(in: .window).version
        #expect(second != first)
        fixture.log.filter.text = "win"
        #expect(fixture.log.shown(in: .window).version != second)
    }

    @Test func newRequestsAreCountedWhileTheUserReadsAbove() {
        let fixture = NetworkLogFixture()
        fixture.tracker(.win, "win", "https://dsp.example.com/win")
        #expect(fixture.log.newCount(in: fixture.log.shown(in: .window).snapshot) == 0)
        fixture.log.followsLatest = false
        fixture.tracker(.event, "start", "https://track.example.com/start")
        fixture.tracker(.click, "click", "https://track.example.com/click")
        #expect(fixture.log.newCount(in: fixture.log.shown(in: .window).snapshot) == 2)
        fixture.log.toggle(.click)
        #expect(fixture.log.newCount(in: fixture.log.shown(in: .window).snapshot) == 1, "only what the filter shows")
        fixture.log.jumpToLatest()
        #expect(fixture.log.followsLatest && fixture.log.newCount(in: fixture.log.shown(in: .window).snapshot) == 0)
    }

    @Test func revealingAFoldedRequestUnfoldsItsFile() async throws {
        let fixture = NetworkLogFixture()
        let file = await fixture.media(ranges: 3)
        let part = try #require(fixture.monitor.entries.last)
        #expect(fixture.log.shown(in: .window).snapshot.rows.count == 1)
        fixture.log.reveal(part.id)
        #expect(fixture.log.selection == part.id)
        #expect(fixture.log.shown(in: .window).snapshot.rows.count == 4)
        let row = try #require(fixture.log.shown(in: .window).snapshot.rows.first?.request)
        #expect(row.entry.id == file)
        fixture.log.toggleExpansion(of: row)
        #expect(fixture.log.shown(in: .window).snapshot.rows.count == 1)
    }

    /// "Show in Network" from elsewhere: wherever the log is, nothing hides the request.
    @Test func aRequestIsShownFromElsewhere() async throws {
        let settings = NetworkPanelSettings(defaults: try #require(UserDefaults(suiteName: "ccinn-reveal-\(UUID().uuidString)")))
        let fixture = NetworkLogFixture(), other = NetworkLogFixture(), registry = NetworkRegistry()
        registry.activate(fixture.log)
        registry.activate(other.log)
        let earlier = fixture.tracker(.win, "win", "https://dsp.example.com/win")
        await fixture.media(ranges: 2)
        let part = try #require(fixture.monitor.entries.last).id
        fixture.monitor.mark(.render, label: "Render")
        let current = fixture.tracker(.click, "click", "https://track.example.com/click")

        #expect(!registry.reveal(current, of: fixture.monitor, settings: settings), "docked: no window to open")
        #expect(settings.surface == .bottom && registry.activeLog === fixture.log && fixture.log.selection == current)
        #expect(fixture.log.showsThisRenderOnly(in: .dock), "nothing hid it")
        settings.isCollapsed = true
        fixture.log.filter.text = "click"
        #expect(!registry.reveal(earlier, of: fixture.monitor, settings: settings))
        #expect(!settings.isCollapsed && !fixture.log.showsThisRenderOnly(in: .dock) && fixture.log.filter.text.isEmpty)
        #expect(fixture.log.selection == earlier)
        settings.choose(.window)
        #expect(registry.reveal(part, of: fixture.monitor, settings: settings))
        #expect(fixture.log.shown(in: .window).snapshot.rows.contains { $0.request?.isPart == true && $0.request?.entry.id == part }, "unfolded")
        // Gone, or of a window that closed: nothing moves.
        settings.choose(.off)
        #expect(!registry.reveal(UUID(), of: fixture.monitor, settings: settings))
        #expect(!registry.reveal(current, of: NetworkLogFixture().monitor, settings: settings))
        #expect(settings.surface == .off)
    }

    @Test func clearingEmptiesTheLogAndItsState() async {
        let fixture = NetworkLogFixture()
        await fixture.media(ranges: 2)
        fixture.log.selection = fixture.monitor.entries.first?.id
        fixture.log.followsLatest = false
        fixture.log.filter.text = "kept"
        fixture.log.clear()
        #expect(fixture.monitor.entries.isEmpty && fixture.log.selection == nil && fixture.log.followsLatest)
        #expect(fixture.log.filter.text == "kept")
    }

    @Test func anEmptyListSaysWhyAndHowToSeeMore() async {
        let fixture = NetworkLogFixture()
        func reason() -> NetworkEmptyReason? {
            NetworkEmptyReason(model: fixture.log, snapshot: fixture.log.shown(in: .dock).snapshot, host: .dock)
        }
        #expect(reason() == .noRequests)
        fixture.tracker(.win, "win", "https://dsp.example.com/win")
        #expect(reason() == nil)
        fixture.monitor.mark(.reset, label: "Reset")
        #expect(reason() == .noneInThisRender(play: "Reset", others: 1))
        reason()?.resolve(fixture.log, .dock)
        #expect(reason() == nil)
        fixture.log.filter.text = "nowhere"
        #expect(reason() == .noMatch(search: "nowhere"))
        reason()?.resolve(fixture.log, .dock)
        #expect(reason() == nil && fixture.log.filter.text.isEmpty)
    }

    /// The session marks what the user does; "This render" follows it.
    @Test func rendersResetsLossesAndModesAreMarked() async {
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.html("<b>ad</b>"))]))
        await harness.paste()
        await harness.renderAndWait()
        harness.enterRealMode()
        await harness.renderAndWait()
        harness.session.useSimulatedMode()
        harness.session.reset()
        harness.session.lose(LossReason.lossReasons[0])
        #expect(harness.monitor.marks.map(\.kind) == [.render, .mode, .render, .mode, .reset, .loss], "\(harness.monitor.marks.map(\.label))")
        #expect(harness.monitor.marks.first?.label.hasPrefix("Render · bid 0.0 · ") == true)
        #expect(harness.monitor.marks[2].label.hasSuffix("replay 1"))
        let log = NetworkLogModel(monitor: harness.monitor)
        #expect(log.shown(in: .dock).snapshot.visible.map(\.category) == [.loss])
    }
}

@Suite("Network row changes")
struct NetworkRowChangeTests {
    private func rows(_ names: String) -> [NetworkRow] {
        names.map { character in
            NetworkRow.marks([NetworkMark(id: Int(character.unicodeScalars.first?.value ?? 0), kind: .render, label: "", date: .distantPast, sequence: 0)])
        }
    }

    private func change(_ old: String, _ new: String) -> NetworkRowChange { NetworkRowChange.between(rows(old), rows(new)) }

    @Test func oneStretchChanges() {
        #expect(change("abc", "abc").isEmpty)
        #expect(change("abc", "abcde") == NetworkRowChange(removed: 3..<3, inserted: 3..<5))
        #expect(change("abc", "abcde").isAppend(to: 3))
        #expect(change("abe", "abcde") == NetworkRowChange(removed: 2..<2, inserted: 2..<4))
        #expect(change("abcde", "abe") == NetworkRowChange(removed: 2..<4, inserted: 2..<2))
        #expect(change("", "ab") == NetworkRowChange(removed: 0..<0, inserted: 0..<2))
        #expect(change("ab", "") == NetworkRowChange(removed: 0..<2, inserted: 0..<0))
        #expect(change("aXa", "aYYa") == NetworkRowChange(removed: 1..<2, inserted: 1..<3))
        #expect(change("aa", "aaa") == NetworkRowChange(removed: 2..<2, inserted: 2..<3), "repeated rows")
    }
}

/// The live list itself, in a window.
@MainActor
@Suite("Network list", .serialized)
struct NetworkListTests {
    @MainActor
    private final class List {
        let fixture = NetworkLogFixture()
        let window: WindowHarness
        let host: NetworkLogModel.Host

        init(width: CGFloat = 1_000, height: CGFloat = 260, host: NetworkLogModel.Host = .window) {
            self.host = host
            window = WindowHarness(NetworkLogContent(model: fixture.log, host: host), size: CGSize(width: width, height: height))
        }

        var table: NetworkLogNSTableView? { Self.find(NetworkLogNSTableView.self, in: window.hosting) }
        var scroll: NSScrollView? { table?.enclosingScrollView }
        var origin: CGFloat { scroll?.contentView.bounds.origin.y ?? -1 }
        var isAtEnd: Bool { table?.controller?.isAtEnd ?? false }

        static func find<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
            if let match = view as? View { return match }
            return view.subviews.lazy.compactMap { find(type, in: $0) }.first
        }

        func fill(_ count: Int) {
            for index in 0..<count { fixture.tracker(.event, "event \(index)", "https://track.example.com/e?i=\(index)") }
        }

        /// The user's own scroll: AppKit tells it apart from the list's.
        func userScrolls(to y: CGFloat) {
            guard let scroll else { return }
            scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        }
    }

    /// The details take their part of a list: what was selected stays in view, also where columns give way to two lines.
    @Test func theSelectedRequestStaysInViewAsTheDetailsOpen() async throws {
        let list = List(width: 1_000, height: 300)
        defer { list.window.close() }
        list.fill(80)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 80 && list.table?.numberOfColumns == NetworkListColumn.wide.count })
        list.fixture.log.selection = list.fixture.monitor.entries[40].id
        #expect(await Wait.until(timeout: .seconds(60)) {
            guard let table = list.table, table.numberOfColumns == 1 else { return false }
            return table.selectedRow == 40 && table.rows(in: table.visibleRect).contains(40)
        })
        #expect(await Wait.until(timeout: .seconds(60)) { !list.fixture.log.followsLatest }, "reading above the end")
    }

    @Test func rowsFoldMarksSeparateAndSelectionGoesBothWays() async throws {
        let list = List(width: 1_500, height: 700)
        defer { list.window.close() }
        let fixture = list.fixture
        fixture.monitor.mark(.render, label: "Render · bid 0.0")
        fixture.tracker(.win, "win", "https://dsp.example.com/win")
        let file = await fixture.media(ranges: 4)
        fixture.tracker(.impression, "impression", "https://track.example.com/i")
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 4 })
        let table = try #require(list.table)
        let controller = try #require(table.controller)
        #expect(controller.tableView(table, isGroupRow: 0) && !controller.tableView(table, shouldSelectRow: 0), "the mark")
        #expect(controller.tableView(table, heightOfRow: 0) == NetworkListStyle.markHeight)
        #expect(!controller.tableView(table, isGroupRow: 1) && controller.tableView(table, shouldSelectRow: 1))

        table.selectRowIndexes([2], byExtendingSelection: false)
        #expect(fixture.log.selection == file)
        #expect(controller.fold(true))
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 8 })
        #expect(table.selectedRow == 2, "the selection stays on its request")
        // ← from a folded request goes to its file, then folds it.
        table.selectRowIndexes([4], byExtendingSelection: false)
        #expect(controller.fold(false))
        #expect(await Wait.until(timeout: .seconds(60)) { table.selectedRow == 2 })
        #expect(controller.fold(false))
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 4 })

        let first = try #require(fixture.monitor.entries.first?.id)
        fixture.log.selection = first
        let isSelected = await Wait.until(timeout: .seconds(60)) { list.table?.selectedRow == 1 }
        #expect(isSelected, """
        row \(list.table?.selectedRow ?? -2) of \(list.table?.numberOfRows ?? -1), the same table: \(list.table === table), \
        selected in the log: \(fixture.log.selection == first), row 1 is it: \(list.table?.controller?.rows.dropFirst().first?.request?.entry.id == first)
        """)
        #expect(list.table?.controller?.clearSelection() == true)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.selectedRow == -1 })
        #expect(fixture.log.selection == nil)
    }

    /// A row that stays is redrawn when its request changes, also while others arrive below it.
    @Test func aRowShowsWhatItsRequestBecame() async throws {
        let list = List()
        defer { list.window.close() }
        list.fixture.monitor.mode = .real
        let id = list.fixture.tracker(.error, "jstracker", "https://track.example.com/tag.js", script: true)
        func status(_ row: Int) -> String? {
            guard let table = list.table, row < table.numberOfRows else { return nil }
            let cell = table.view(atColumn: table.column(withIdentifier: NSUserInterfaceItemIdentifier(NetworkListColumn.status.rawValue)), row: row,
                                  makeIfNecessary: true) as? NSTableCellView
            return cell?.textField?.stringValue
        }
        // The mark of Real mode, then the request the renderer has not reported yet.
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 2 && status(1) == "pending" }, "\(status(1) ?? "-")")
        list.fixture.monitor.finishRendererLoad(id, status: 404)
        list.fill(2)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 4 && status(1) == "404" }, "\(status(1) ?? "-")")
    }

    @Test func theListFollowsUntilTheUserScrollsUp() async throws {
        let list = List()
        defer { list.window.close() }
        list.fill(60)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 60 && list.isAtEnd && list.origin > 0 })
        list.fill(5)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 65 && list.isAtEnd })

        list.userScrolls(to: 120)
        #expect(!list.fixture.log.followsLatest)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.controller?.isAtEnd == false })
        let before = list.origin
        list.fill(40)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 105 })
        // Something to move it would have by now: the rows are in.
        list.window.hosting.layoutSubtreeIfNeeded()
        #expect(abs(list.origin - before) < 1, "what the user reads does not move")
        #expect(list.fixture.log.newCount(in: list.fixture.log.shown(in: .window).snapshot) == 40)

        list.fixture.log.jumpToLatest()
        #expect(await Wait.until(timeout: .seconds(60)) { list.isAtEnd })
        list.fill(3)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 108 && list.isAtEnd }, "following again")
        // Back at the end by the user's own scrolling resumes as well.
        list.userScrolls(to: 0)
        #expect(!list.fixture.log.followsLatest)
        list.userScrolls(to: 1_000_000)
        #expect(list.fixture.log.followsLatest)
    }

    /// "Jump to Latest" takes its own place under the list: a control over a scroll view gets no clicks.
    @Test func jumpToLatestIsBesideTheList() async throws {
        let list = List(height: 300)
        defer { list.window.close() }
        list.fill(60)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 60 })
        let full = try #require(list.scroll).frame.height
        list.userScrolls(to: 0)
        #expect(await Wait.until(timeout: .seconds(60)) { (list.scroll?.frame.height ?? full) <= full - JumpToLatestBar.height + 1 })
        list.fixture.log.jumpToLatest()
        #expect(await Wait.until(timeout: .seconds(60)) { list.scroll?.frame.height == full && list.isAtEnd })
    }

    @Test func jumpToLatestTakesAClick() async {
        var jumps = 0
        let window = ClickWindow(JumpToLatestBar(count: 12) { jumps += 1 }, size: CGSize(width: 300, height: JumpToLatestBar.height))
        defer { window.close() }
        #expect(await Wait.until(timeout: .seconds(60)) {
            if jumps == 0 { window.click(x: 150, y: 13) }
            return jumps > 0
        })
    }

    /// The flexible column takes the rest: the last one is in view at every width, and narrow lists have none.
    @Test(arguments: [720.0, 1_000, 1_600] as [CGFloat])
    func columnsFillTheList(width: CGFloat) async throws {
        let list = List(width: width)
        defer { list.window.close() }
        list.fill(3)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 3 })
        let table = try #require(list.table)
        #expect(table.numberOfColumns == NetworkListColumn.wide.count)
        #expect(await Wait.until(timeout: .seconds(60)) {
            abs(table.rect(ofColumn: table.numberOfColumns - 1).maxX - (table.enclosingScrollView?.contentView.bounds.width ?? 0)) < 2
        }, "\(table.rect(ofColumn: table.numberOfColumns - 1)) in \(width)")
    }

    @Test func aNarrowListHasTwoLinesARow() async throws {
        let list = List(width: 380, host: .dock)
        defer { list.window.close() }
        list.fill(3)
        #expect(await Wait.until(timeout: .seconds(60)) { list.table?.numberOfRows == 3 && list.table?.numberOfColumns == 1 })
        let table = try #require(list.table)
        #expect(table.headerView == nil)
        #expect(table.controller?.tableView(table, heightOfRow: 0) == NetworkListStyle.compact.rowHeight)
        list.fixture.log.layout = .waterfall
        try await Task.sleep(for: .milliseconds(50))
        #expect(list.table != nil, "no room for a waterfall: the list stands in")
    }

    /// Ten thousand requests: published, diffed and shown, with one screen of rows made. The limit guards a hang.
    @Test(.timeLimit(.minutes(1)))
    func thousandsOfRequestsStayInAScreenOfViews() async throws {
        let monitor = NetworkMonitor(transport: PathTransport(), publishInterval: .milliseconds(20))
        let log = NetworkLogModel(monitor: monitor)
        let window = WindowHarness(NetworkLogContent(model: log, host: .window), size: CGSize(width: 1_000, height: 400))
        defer { window.close() }
        for index in 0..<10_000 {
            monitor.dispatch(TrackerRequest(category: .event, trigger: "e", source: "bid", template: "https://t.example/\(index)", url: "https://t.example/\(index)"),
                             userAgent: "UA")
            if index % 500 == 0 { await Task.yield() }
        }
        #expect(await Wait.until(timeout: .seconds(50)) { List.find(NetworkLogNSTableView.self, in: window.hosting)?.numberOfRows == 10_000 })
        let table = try #require(List.find(NetworkLogNSTableView.self, in: window.hosting))
        var made = 0
        table.enumerateAvailableRowViews { _, _ in made += 1 }
        #expect(made < 100, "\(made)")
    }
}

/// The dock in the main window.
@MainActor
@Suite("Network dock", .serialized)
struct NetworkDockTests {
    private struct Probe: NSViewRepresentable {
        @MainActor final class Counter { var made = 0 }
        let counter: Counter

        func makeNSView(context: Context) -> NSView {
            counter.made += 1
            return NSView()
        }

        func updateNSView(_ view: NSView, context: Context) {}
    }

    private func settings(_ surface: NetworkSurface = .off) throws -> NetworkPanelSettings {
        let settings = NetworkPanelSettings(defaults: try #require(UserDefaults(suiteName: "ccinn-dock-\(UUID().uuidString)")))
        settings.override(surface)
        return settings
    }

    /// Opening, moving, folding and closing the dock never makes the content again: the ad on the device is not reloaded
    /// (its trackers would fire again).
    @Test func theContentSurvivesEveryMove() async throws {
        let counter = Probe.Counter()
        let settings = try settings()
        let fixture = NetworkLogFixture()
        let harness = WindowHarness(HSplitView { Probe(counter: counter).frame(minWidth: 300); Color.gray.frame(minWidth: 200) }
            .networkDock(fixture.log, settings: settings), size: CGSize(width: 1_200, height: 800))
        defer { harness.close() }
        #expect(await Wait.until(timeout: .seconds(60)) { counter.made == 1 })
        func dockShown() -> Bool { Self.find(DockDividerGripView.self, in: harness.hosting) != nil }
        for surface in [NetworkSurface.bottom, .right, .bottom, .off, .right, .off] {
            settings.override(surface)
            #expect(await Wait.until(timeout: .seconds(60)) { dockShown() == (surface != .off) })
        }
        settings.override(.bottom)
        #expect(await Wait.until(timeout: .seconds(60)) { dockShown() })
        settings.isCollapsed = true
        #expect(await Wait.until(timeout: .seconds(60)) { !dockShown() })
        settings.isCollapsed = false
        #expect(await Wait.until(timeout: .seconds(60)) { dockShown() })
        #expect(counter.made == 1)
    }

    /// The device canvas re-fits as the dock opens.
    @Test func theDeviceRefits() async throws {
        let settings = try settings()
        let fixture = NetworkLogFixture()
        let harness = SessionHarness(Fixtures.input([Fixtures.candidate(.html("<b>ad</b>"))]))
        let window = WindowHarness(SimulatorPane(session: harness.session).networkDock(fixture.log, settings: settings),
                                   size: CGSize(width: 1_200, height: 900))
        defer { window.close() }
        func canvas() -> CanvasScrollView? { Self.find(CanvasScrollView.self, in: window.hosting) }
        #expect(await Wait.until(timeout: .seconds(60)) { canvas().map { $0.bounds.height > 500 } ?? false })
        let full = try #require(canvas()).appliedScale
        settings.override(.bottom)
        #expect(await Wait.until(timeout: .seconds(60)) { (canvas()?.appliedScale ?? full) < full * 0.8 })
        #expect(await Wait.until(timeout: .seconds(60)) { abs(harness.session.canvasMagnification - Double(canvas()?.appliedScale ?? 0)) < 0.01 })
        settings.override(.off)
        #expect(await Wait.until(timeout: .seconds(60)) { abs((canvas()?.appliedScale ?? 0) - full) < 0.01 })
    }

    @Test(arguments: [(NetworkSurface.bottom, NetworkDockEdge.bottom), (.right, .right)])
    func theDividerResizesTheDock(surface: NetworkSurface, edge: NetworkDockEdge) async throws {
        let settings = try settings(surface)
        let fixture = NetworkLogFixture()
        let size = CGSize(width: 1_300, height: 900)
        let window = ClickWindow(Color.gray.networkDock(fixture.log, settings: settings), size: size)
        defer { window.close() }
        let root = try #require(window.window.contentView)
        #expect(await Wait.until(timeout: .seconds(60)) { Self.find(DockDividerGripView.self, in: root)?.window != nil })
        let grip = try #require(Self.find(DockDividerGripView.self, in: root))
        #expect(await Wait.until(timeout: .seconds(60)) { grip.bounds.width > 0 && grip.bounds.height > 0 })
        func center() -> CGPoint {
            let frame = grip.convert(grip.bounds, to: nil)
            return CGPoint(x: frame.midX, y: size.height - frame.midY)
        }
        let available = edge == .bottom ? size.height : size.width
        let before = settings.extentShown(edge, available: available)
        let start = center()
        let end = edge == .bottom ? CGPoint(x: start.x, y: start.y - 60) : CGPoint(x: start.x - 60, y: start.y)
        window.drag(from: start, to: end)
        #expect(settings.extent(edge) == before + 60)
        // Beyond what the content leaves: the edge holds.
        #expect(await Wait.until(timeout: .seconds(60)) { edge == .bottom ? center().y < start.y : center().x < start.x })
        window.drag(from: center(), to: CGPoint(x: 5, y: 5))
        #expect(settings.extent(edge) == available - NetworkDockGeometry.minimumContent(edge) - NetworkDockGeometry.dividerThickness)
    }

    /// The session's log, its header and the details, in both docks and folded: nothing overflows or fails to lay out.
    @Test(arguments: [(NetworkSurface.bottom, false), (.bottom, true), (.right, false), (.right, true)])
    func theDockShowsTheLog(surface: NetworkSurface, collapsed: Bool) async throws {
        let settings = try settings(surface)
        settings.isCollapsed = collapsed
        let fixture = NetworkLogFixture()
        await fixture.populate()
        fixture.log.selection = fixture.monitor.entries.last?.id
        let window = WindowHarness(Color.gray.networkDock(fixture.log, settings: settings), size: CGSize(width: 1_100, height: 720))
        defer { window.close() }
        if collapsed {
            try await Task.sleep(for: .milliseconds(100))
            #expect(Self.find(NetworkLogNSTableView.self, in: window.hosting) == nil)
        } else {
            let rows = fixture.log.shown(in: .dock).snapshot.rows.count
            #expect(await Wait.until(timeout: .seconds(60)) { Self.find(NetworkLogNSTableView.self, in: window.hosting)?.numberOfRows == rows })
        }
    }

    static func find<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        if let match = view as? View { return match }
        return view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }
}
