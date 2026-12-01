import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTBKit

/// The Network list's rows: sections by play and mode, media files folding their requests, scope, filters and counts.
@Suite("Network rows")
struct NetworkRowsTests {
    private static let origin = Date(timeIntervalSince1970: 1_000)

    private func entry(_ sequence: Int, _ category: TrackerCategory = .event, parent: UUID? = nil, at seconds: Double = 0, source: String = "bid 0.0",
                       state: NetworkEntryState = .simulated, delivery: NetworkDelivery = .simulated, mode: TrackingMode = .simulated,
                       url: String = "https://t.example/", bytes: Int? = nil, hop: Bool = false, unknown: [String] = [],
                       media: Bool = false, cancelled: Bool = false) -> NetworkEntry {
        var entry = NetworkEntry(parentID: parent, sequence: sequence, startedAt: Self.origin.addingTimeInterval(seconds), category: category,
                                 trigger: "t\(sequence)", source: source, template: url, url: url, state: state, unknownMacros: unknown,
                                 responseBytes: bytes, redirectLocation: hop ? url : nil, delivery: delivery, sessionMode: mode)
        entry.isMedia = media
        entry.isPlayerCancelled = cancelled
        return entry
    }

    private func mark(_ id: Int, _ kind: NetworkMark.Kind = .render, after sequence: Int, at seconds: Double = 0) -> NetworkMark {
        NetworkMark(id: id, kind: kind, label: "\(kind.rawValue) \(id)", date: Self.origin.addingTimeInterval(seconds), sequence: sequence)
    }

    private func snapshot(_ entries: [NetworkEntry], _ marks: [NetworkMark] = [], filter: NetworkFilter = NetworkFilter(), thisRender: Bool = false,
                          expansion: [UUID: Bool] = [:]) -> NetworkLogSnapshot {
        NetworkLogSnapshot.make(entries: entries, marks: marks, query: NetworkLogQuery(filter: filter, thisRenderOnly: thisRender, expansion: expansion))
    }

    /// "#3" for a request, "#3.5" style depth left out: "  #4" for a folded one, "— render 1" for marks.
    private func outline(_ snapshot: NetworkLogSnapshot) -> [String] {
        snapshot.rows.map { row in
            switch row.content {
            case let .request(request): (request.isPart ? "  " : "") + "#\(request.entry.sequence)" + (request.isContext ? "?" : "")
            case let .marks(marks): "— " + marks.map(\.label).joined(separator: " · ")
            }
        }
    }

    // MARK: Media

    private func mediaLog(parts: Int = 3) -> [NetworkEntry] {
        let media = entry(2, .content, state: .completed(status: 200), delivery: .network, url: "https://cdn.example/v.mp4", media: true)
        var entries = [entry(1, .win), media, entry(3, .impression)]
        for index in 0..<parts {
            entries.append(entry(4 + index, .content, parent: media.id, state: .completed(status: 206), delivery: .network,
                                 url: "https://cdn.example/v.mp4", bytes: 1_000))
        }
        return entries
    }

    @Test func mediaRequestsAreFoldedUnderTheirFile() throws {
        let entries = mediaLog()
        let folded = snapshot(entries)
        #expect(outline(folded) == ["#1", "#2", "#3"])
        let group = try #require(folded.rows[1].request?.media)
        #expect(group.count == 3 && group.matching == 3 && group.bytes == 3_000)
        #expect(group.worst == .completed(status: 206))
        #expect(folded.rows[0].request?.media == nil)
        #expect(folded.visible.count == 6, "folding hides no request from the tree, the waterfall or the totals")
        #expect(folded.summary.total == 6)
        #expect(outline(snapshot(entries, expansion: [entries[1].id: true])) == ["#1", "#2", "  #4", "  #5", "  #6", "#3"])
    }

    /// An HLS file folds its playlists' segments too, and a range's redirect hops.
    @Test func everyDescendantOfAMediaFileIsFolded() {
        let media = entry(1, .content, media: true)
        let playlist = entry(2, .content, parent: media.id)
        let segment = entry(3, .content, parent: playlist.id)
        let hop = entry(4, .content, parent: segment.id, hop: true)
        let other = entry(5, .content)
        #expect(outline(snapshot([media, playlist, segment, hop, other])) == ["#1", "#5"])
        // Dropped from the log, or not a media file: its requests are rows of their own.
        #expect(outline(snapshot([playlist, segment, hop, other])) == ["#2", "#3", "#4", "#5"])
    }

    @Test func theWorstOutcomeStandsForTheFile() throws {
        func worst(_ states: [NetworkEntryState], cancelled: Set<Int> = []) throws -> NetworkEntryState {
            let media = entry(1, .content, state: .completed(status: 0), media: true)
            let parts = states.enumerated().map { index, state in
                entry(2 + index, .content, parent: media.id, state: state, delivery: .network, cancelled: cancelled.contains(index))
            }
            return try #require(snapshot([media] + parts).rows.first?.request?.media).worst
        }
        #expect(try worst([.completed(status: 206), .completed(status: 206)]) == .completed(status: 206))
        #expect(try worst([.completed(status: 206), .completed(status: 416)]) == .completed(status: 416))
        #expect(try worst([.completed(status: 503), .completed(status: 416)]) == .completed(status: 503))
        #expect(try worst([.completed(status: 503), .failed("timed out"), .completed(status: 206)]) == .failed("timed out"))
        // The player drops ranges it no longer needs.
        #expect(try worst([.completed(status: 206), .failed("Cancelled")], cancelled: [1]) == .completed(status: 206))
    }

    @Test func searchUnfoldsWhatItFinds() throws {
        var entries = mediaLog()
        entries[4].url = "https://cdn.example/other.mp4"
        entries[4].template = entries[4].url
        // A request folds under a file that does not match: the file is shown for context, unfolded.
        let found = snapshot(entries, filter: NetworkFilter(text: "other.mp4"))
        #expect(outline(found) == ["#2?", "  #5"])
        #expect(found.visible.map(\.sequence) == [5])
        let group = try #require(found.rows.first?.request?.media)
        #expect(group.count == 3 && group.matching == 1, "1 of 3")
        // Both match: still unfolded while searching, unless the user folds it.
        #expect(outline(snapshot(entries, filter: NetworkFilter(text: "v.mp4"))) == ["#2", "  #4", "  #6"])
        #expect(outline(snapshot(entries, filter: NetworkFilter(text: "v.mp4"), expansion: [entries[1].id: false])) == ["#2"])
        #expect(outline(snapshot(entries, filter: NetworkFilter(text: "  "))) == ["#1", "#2", "#3"], "blank is no search")
    }

    // MARK: Marks

    @Test func marksSeparatePlaysAndModes() {
        let entries = [entry(1), entry(2), entry(3)]
        let marks = [mark(1, after: 0), mark(2, .reset, after: 1), mark(3, after: 1), mark(4, .mode, after: 2)]
        #expect(outline(snapshot(entries, marks)) == ["— render 1", "#1", "— reset 2 · render 3", "#2", "— mode 4", "#3"])
        #expect(outline(snapshot(entries, marks + [mark(5, after: 3)])).last == "— render 5", "a play nothing followed yet")
        #expect(outline(snapshot([], marks)).isEmpty)
    }

    /// Sections whose requests the filter hides leave no separators behind, only the play and the mode of the row below.
    @Test func hiddenSectionsLeaveNoSeparators() {
        let entries = [entry(1, .win), entry(2, .win), entry(3, .win), entry(4, .click)]
        let marks = [mark(1, after: 0), mark(2, .mode, after: 1), mark(3, after: 2), mark(4, .mode, after: 2), mark(5, after: 3)]
        #expect(outline(snapshot(entries, marks, filter: NetworkFilter(categories: [.click]))) == ["— mode 4 · render 5", "#4"])
    }

    @Test func timeCountsFromThePlay() {
        let entries = [entry(1, at: 5), entry(2, at: 12), entry(3, at: 40)]
        let marks = [mark(1, after: 1, at: 10), mark(2, .mode, after: 2, at: 20), mark(3, .reset, after: 2, at: 39)]
        let times = snapshot(entries, marks).rows.compactMap(\.request).map(\.elapsed)
        #expect(times.map(\.sincePlay) == [nil, 2, 1], "a mode change starts no play; before the first play there is nothing to count from")
        #expect(times.map(\.sinceFirst) == [0, 7, 35])
        #expect(times.map(\.play) == [nil, .render, .reset])
    }

    @Test func marksKeepASectionPerPlayAndStayBounded() {
        var log = NetworkMarkLog()
        log.append(.render, label: "a", date: Self.origin, after: 0)
        log.append(.mode, label: "Real mode", date: Self.origin, after: 4)
        log.append(.mode, label: "Simulated mode", date: Self.origin, after: 4)
        #expect(log.marks.map(\.label) == ["a", "Simulated mode"], "no request in between: nothing happened in Real mode")
        log.append(.render, label: "b", date: Self.origin, after: 4)
        log.append(.mode, label: "Real mode", date: Self.origin, after: 4)
        #expect(log.marks.map(\.label) == ["a", "b", "Real mode"])
        log.prune(before: 5)
        #expect(log.marks.map(\.label) == ["b", "Real mode"], "every request of a's section is gone")
        for index in 0..<3_000 { log.append(.mode, label: "m\(index)", date: Self.origin, after: 5 + index) }
        #expect(log.marks.count == NetworkMarkLog.capacity)
        #expect(log.currentPlay?.label == "b")
        log.clear()
        #expect(log.marks.map(\.label) == ["b"] && log.marks.first?.sequence == 0, "emptied: the play goes on")
        #expect(Set(log.marks.map(\.id)).count == log.marks.count)
    }

    // MARK: Scope

    @Test func thisRenderIsTheAdOfTheCurrentPlay() {
        let earlier = entry(1, .impression)
        let entries = [earlier, entry(2, .content), entry(3, .impression),
                       // A hop of the last play's tracker, recorded late.
                       entry(4, .impression, parent: earlier.id, hop: true),
                       entry(5, .content, source: "prebid › library 9.0.0"), entry(6, .event, source: "prebid › page"),
                       entry(7, .bidRequest, source: "client"), entry(8, .userSync, source: "sync"), entry(9, .click, source: "bid prebid")]
        let marks = [mark(1, after: 0), mark(2, .mode, after: 1), mark(3, after: 1), mark(4, .mode, after: 2)]
        let scoped = snapshot(entries, marks, thisRender: true)
        #expect(outline(scoped) == ["— render 3", "#2", "— mode 4", "#3", "#9"])
        #expect(scoped.summary.total == 3)
        #expect(snapshot(entries, marks).summary.total == 9)
        #expect(scoped.play?.id == 3)
        // Before any play, only the other features' requests are left out.
        #expect(outline(snapshot(entries, thisRender: true)) == ["#1", "#2", "#3", "#4", "#9"])
        // A Reset is a play of its own: nothing of it yet.
        #expect(snapshot(entries, marks + [mark(5, .reset, after: 9)], thisRender: true).rows.isEmpty)
    }

    @Test func featuresAreToldApart() {
        #expect(entry(1, .bidRequest, source: "client › redirect 1").feature == .client)
        #expect(entry(1, .bidRequest, source: "prebid › page").feature == .prebid)
        #expect(entry(1, .userSync, source: "sync").feature == .sync)
        #expect(entry(1, .content, source: "prebid › npm registry").feature == .prebid)
        #expect(entry(1, .content, source: "prebidder").feature == .ad)
        #expect(entry(1, .creative, source: "creative").feature == .ad)
    }

    // MARK: Counts

    @Test func chipsCountWhatTheirClickWouldShow() {
        let entries = [entry(1, .win), entry(2, .event), entry(3, .event, state: .completed(status: 500), delivery: .network),
                       entry(4, .click, state: .failed("no"), delivery: .network)]
        let all = snapshot(entries)
        #expect(all.categoryCounts == [.win: 1, .event: 2, .click: 1])
        #expect(all.problemCount == 2)
        let events = snapshot(entries, filter: NetworkFilter(categories: [.event]))
        #expect(events.categoryCounts == all.categoryCounts, "a category chip keeps counting while another is on")
        #expect(events.problemCount == 1)
        #expect(events.visible.map(\.sequence) == [2, 3])
        let problems = snapshot(entries, filter: NetworkFilter(failuresOnly: true))
        #expect(problems.categoryCounts == [.event: 1, .click: 1])
        #expect(problems.problemCount == 2)
        #expect(snapshot(entries, filter: NetworkFilter(text: "nothing")).summary.total == 4, "totals ignore the filter")
    }

    @Test func findingsStandOut() {
        #expect(entry(1, state: .failed("no"), delivery: .network).findings == .failed)
        #expect(entry(1, state: .completed(status: 404), delivery: .network).findings == .failed)
        #expect(entry(1, state: .completed(status: 200), delivery: .network).findings.isEmpty)
        #expect(entry(1, .content, state: .failed("Cancelled"), delivery: .network, cancelled: true).findings.isEmpty)
        // Recorded and not sent is what Simulated mode does; in Real mode it is news.
        #expect(entry(1, .impression).findings.isEmpty)
        #expect(entry(1, .impression, mode: .real).findings == .notSent)
        #expect(entry(1, .navigation, mode: .real).findings.isEmpty, "a click-through the device opens is not sent in any mode")
        #expect(entry(1, .impression, unknown: ["[FOO]"]).findings == .unknownMacros)
    }

    @Test func aChainThatEndsOnARedirectIsAFinding() {
        func states(_ statuses: [Int]) -> [NetworkFindings] {
            let root = entry(1, .click, state: .completed(status: statuses[0]), delivery: .network)
            let hops = statuses.dropFirst().enumerated().map { index, status in
                entry(2 + index, .click, parent: root.id, state: .completed(status: status), delivery: .network, hop: true)
            }
            return snapshot([root] + hops).rows.compactMap(\.request).map(\.findings)
        }
        #expect(states([302, 301, 200]) == [[], [], []])
        #expect(states([302, 301]) == [[], .endedOnRedirect])
        #expect(states([302]) == [.endedOnRedirect])
        #expect(snapshot([entry(1, .click, state: .completed(status: 302), delivery: .network)]).summary.endedOnRedirect == 1)
    }

    @Test func searchFindsWordsInAnyCase() {
        func finds(_ text: String, in url: String) -> Bool { !NetworkFilter(text: text).apply([entry(1, url: url)]).isEmpty }
        #expect(finds("ADSERVER vast", in: "https://AdServer.example/VAST/1.xml"))
        #expect(finds("/vast/1.xm", in: "https://AdServer.example/VAST/1.xml"))
        #expect(!finds("vast2", in: "https://AdServer.example/VAST/1.xml"))
        #expect(finds("aab", in: "x?aaab"), "a match that starts inside a failed one")
        #expect(!finds("longer-than-the-url-and-every-other-field-of-the-entry", in: "x"))
        #expect(finds("größe", in: "https://example.de/GRÖSSE?größe=1") && finds("É", in: "caf\u{E9}"), "not ASCII")
        #expect(finds("@[`{", in: "a@[`{b") && !finds("@[`{", in: "a`{@[b"), "only letters have two cases")
        #expect(finds("  ", in: "x"))
        let bridged = NSString(string: "https://Träger.example/\u{1F600}/PATH") as String
        #expect(finds("path", in: bridged) && finds("example/", in: bridged))
    }

    @Test func parentsThatComeLaterOrAreMissingAreIgnored() {
        var first = entry(1, .content, media: true)
        let second = entry(2, .content, parent: first.id, media: true)
        first.parentID = second.id
        #expect(outline(snapshot([first, second, entry(3, parent: UUID())], thisRender: true)) == ["#1", "#2", "#3"])
    }

    /// Building is linear: 50 logs of 20,000 requests each (a quadratic builder takes minutes). The limit guards a hang.
    @Test(.timeLimit(.minutes(1)))
    func groupingTwentyThousandRequestsIsLinear() {
        var entries: [NetworkEntry] = []
        var files: [UUID] = []
        var marks: [NetworkMark] = []
        for sequence in 1...20_000 {
            if sequence % 1_000 == 1 {
                marks.append(mark(sequence, after: sequence - 1))
                let file = entry(sequence, .content, media: true)
                files.append(file.id)
                entries.append(file)
            } else {
                // Most are byte ranges of any of the files so far; some are trackers with a hop.
                let parent = sequence % 5 == 0 ? nil : files[(sequence &* 7_919) % files.count]
                entries.append(entry(sequence, parent == nil ? .event : .content, parent: parent, state: .completed(status: 206), bytes: 10))
            }
        }
        let expansion = Dictionary(uniqueKeysWithValues: files.map { ($0, true) })
        var rows = 0
        for _ in 0..<50 { rows += snapshot(entries, marks, expansion: expansion).rows.count }
        #expect(rows == 50 * 20_020)
        let folded = snapshot(entries, marks)
        var foldedParts = 0
        for row in folded.rows { foldedParts += row.request?.media?.count ?? 0 }
        #expect(foldedParts == 15_980)
        #expect(folded.rows.count == 4_040)
    }
}

@MainActor
@Suite("Network marks of a session")
struct NetworkMarksOfAMonitorTests {
    private func monitor(_ clock: ManualClock = ManualClock()) -> NetworkMonitor {
        NetworkMonitor(transport: FakeTransport(), clock: clock, publishInterval: .zero)
    }

    private func record(_ monitor: NetworkMonitor) {
        monitor.dispatch(TrackerRequest(category: .event, trigger: "t", source: "bid", template: "https://t.example/", url: "https://t.example/"),
                         userAgent: "UA")
    }

    @Test func modeChangesMarkThemselves() {
        let monitor = monitor()
        monitor.mode = .simulated
        #expect(monitor.marks.isEmpty, "no change")
        record(monitor)
        monitor.offline = true
        record(monitor)
        monitor.offline = false
        record(monitor)
        monitor.offline = true
        record(monitor)
        monitor.mode = .real
        #expect(monitor.marks.map(\.label) == ["Offline", "Simulated mode", "Offline", "Real mode"])
        #expect(monitor.marks.map(\.sequence) == [1, 2, 3, 4])
        #expect(monitor.marks.allSatisfy { $0.kind == .mode })
    }

    @Test func playsAreMarkedAndSurviveClear() {
        let clock = ManualClock()
        let monitor = monitor(clock)
        record(monitor)
        clock.advance(by: 3)
        monitor.mark(.render, label: "Render")
        let revision = monitor.revision
        record(monitor)
        #expect(monitor.revision > revision)
        #expect(monitor.marks.map(\.sequence) == [1])
        #expect(monitor.marks.first?.date == clock.now())
        monitor.clear()
        #expect(monitor.entries.isEmpty)
        #expect(monitor.marks.map(\.label) == ["Render"])
        record(monitor)
        let snapshot = NetworkLogSnapshot.make(entries: monitor.entries, marks: monitor.marks, query: NetworkLogQuery(thisRenderOnly: true))
        #expect(snapshot.visible.count == 1, "the request belongs to the play under way")
    }

    /// Marks are no requests: the export has none of them.
    @Test func exportsIgnoreMarks() throws {
        let monitor = monitor()
        record(monitor)
        let before = monitor.harSnapshot().entries
        monitor.mark(.render, label: "Render")
        #expect(monitor.harSnapshot().entries == before)
        #expect(!String(decoding: monitor.harData(), as: UTF8.self).contains("Render"))
    }

    @Test func remoteMediaIsMarkedAsMedia() async {
        let monitor = monitor()
        let remote = await monitor.prepareMedia("https://cdn.example/v.mp4", trigger: "media file", source: "VAST", parentID: nil, userAgent: "UA")
        let local = await monitor.prepareMedia("data:video/mp4;base64,AAAA", trigger: "media file", source: "VAST", parentID: nil, userAgent: "UA")
        #expect(monitor.entry(id: remote.entryID)?.isMedia == true)
        #expect(monitor.entry(id: local.entryID)?.isMedia == false)
        monitor.clear()
    }

    /// A player that drops a byte range did not fail; the server that fails did.
    @Test func aRangeThePlayerDropsIsNoFailure() async throws {
        let transport = FakeTransport()
        transport.respond("https://cdn.example/v.mp4", delay: .heldUntilCancelled)
        let monitor = NetworkMonitor(transport: transport, publishInterval: .zero)
        func part(_ url: String) throws -> MediaPartRequest {
            MediaPartRequest(url: try #require(URL(string: url)), range: nil, parentID: nil, trigger: "media file", source: "VAST", userAgent: "UA",
                             maxBodyBytes: 1_024)
        }
        let held = try part("https://cdn.example/v.mp4")
        let player = Task { await monitor.fetchMediaPart(held) }
        while transport.requests.isEmpty { await Task.yield() }
        player.cancel()
        let dropped = await player.value
        #expect(monitor.entry(id: dropped.entryID)?.isPlayerCancelled == true)
        #expect(monitor.entry(id: dropped.entryID)?.findings.isEmpty == true)
        let failed = await monitor.fetchMediaPart(try part("https://cdn.example/missing.mp4"))
        #expect(monitor.entry(id: failed.entryID)?.isPlayerCancelled == false)
        #expect(monitor.entry(id: failed.entryID)?.findings == .failed)
    }
}
