import CcinnOpenRTBKit
import Foundation
import Observation
import RTBKit

/// What happened in a session, row by row, grouped by play. Bounded: the newest `rowCapacity` rows of the newest
/// `playCapacity` plays; what was dropped is counted.
///
/// A row is reserved before its requests are dispatched (`reserve`, then `settle`), so a cause always comes before what it
/// caused, whatever dispatching logs in between.
@MainActor
@Observable
final class SessionTimeline {
    nonisolated static let rowCapacity = 500
    nonisolated static let playCapacity = 50

    private(set) var entries: [LifecycleLogEntry] = []
    /// Oldest first.
    private(set) var plays: [TimelinePlay] = []
    /// Rows the log no longer keeps.
    private(set) var droppedRows = 0

    @ObservationIgnored private let clock: any SessionClock
    @ObservationIgnored private var lastRowID = 0
    @ObservationIgnored private var lastPlayID = 0
    @ObservationIgnored private var playStart = 0.0
    @ObservationIgnored private var lastCatalogueRevision = 0
    /// The revision of the catalogue each play shows.
    @ObservationIgnored private var shownRevisions: [Int: Int] = [:]

    init(clock: any SessionClock) {
        self.clock = clock
    }

    /// The play on the device (or being prepared for it).
    var currentPlay: TimelinePlay? { plays.last.flatMap { $0.endedAfter == nil ? $0 : nil } }

    func entry(_ id: Int) -> LifecycleLogEntry? { index(ofRow: id).map { entries[$0] } }

    // MARK: Plays

    func begin(_ kind: TimelinePlay.Kind, candidateID: String?, replay: Int, device: String, placement: Placement, mode: SessionMode) {
        lastPlayID &+= 1
        playStart = clock.now()
        plays.append(TimelinePlay(id: lastPlayID, kind: kind, candidateID: candidateID, replay: replay, deviceName: device, placement: placement, mode: mode,
                                  startedAt: Date(), progress: ExpectedEvents.Progress(stage: kind == .lose ? .lost : .preparing)))
        if plays.count > Self.playCapacity { forgetOldestPlay() }
    }

    /// The play on the device is over: `progress` is all it came to.
    func endPlay(_ progress: ExpectedEvents.Progress) {
        guard currentPlay != nil, let index = plays.indices.last else { return }
        plays[index].progress = progress
        plays[index].progress.hasEnded = true
        plays[index].endedAfter = elapsed
        summarise(index)
    }

    func setStage(_ stage: ExpectedEvents.Progress.Stage) {
        guard currentPlay != nil, let index = plays.indices.last else { return }
        plays[index].progress.stage = stage
    }

    /// A number for a catalogue in the making: two can be at once, and a play shows the newest asked for.
    func nextCatalogueRevision() -> Int {
        lastCatalogueRevision &+= 1
        return lastCatalogueRevision
    }

    /// What the ad of play `playID` can produce, also when the play ended meanwhile.
    func expect(_ catalogue: ExpectedEvents.Catalogue, revision: Int, in playID: Int) {
        guard let index = plays.firstIndex(where: { $0.id == playID }), revision > shownRevisions[playID] ?? 0 else { return }
        shownRevisions[playID] = revision
        plays[index].catalogue = catalogue
        summarise(index)
    }

    /// An ended play's summary never changes again.
    private func summarise(_ index: Int) {
        guard plays[index].endedAfter != nil, let catalogue = plays[index].catalogue else { return }
        plays[index].endedSummary = ExpectedEvents.summary(of: catalogue.events, in: plays[index].progress)
    }

    // MARK: Rows

    /// A row whose requests are about to be dispatched: `settle` adds them.
    func reserve(_ label: String, origin: String, event: AdLifecycleEvent? = nil, why: String?, mode: SessionMode) -> Int {
        append(label, origin: origin, outcome: .fired(requests: 0), event: event, why: why, mode: mode)
    }

    /// The requests row `id` produced; its event counts as fired in its play.
    func settle(_ id: Int, requests: [NetworkEntry], count: Int) {
        guard let index = index(ofRow: id) else { return }
        entries[index].outcome = .fired(requests: count)
        entries[index].requests = Array(requests.prefix(LifecycleLogEntry.requestLimit))
        guard let event = entries[index].event, let play = plays.firstIndex(where: { $0.id == entries[index].playID }) else { return }
        plays[play].progress.fired[event, default: 0] += 1
        // A creative that failed to load and then did (a reload after a rotation) is on the device after all.
        if event == .rendered { plays[play].progress.stage = .onDevice }
    }

    @discardableResult
    func append(_ label: String, origin: String, outcome: LifecycleLogEntry.Outcome, event: AdLifecycleEvent? = nil, why: String? = nil,
                mode: SessionMode, requests: [NetworkEntry] = []) -> Int {
        lastRowID &+= 1
        entries.append(LifecycleLogEntry(id: lastRowID, playID: plays.last?.id, time: Date(), offset: plays.isEmpty ? nil : elapsed, label: label,
                                         origin: origin, event: event, why: why, mode: mode, outcome: outcome,
                                         requests: Array(requests.prefix(LifecycleLogEntry.requestLimit))))
        if entries.count > Self.rowCapacity { dropRows(entries.count - Self.rowCapacity) }
        return lastRowID
    }

    /// Empties the log; the play on the device stays, with what it fired.
    func clear() {
        entries.removeAll()
        droppedRows = 0
        plays.removeAll { $0.endedAfter != nil }
        for index in plays.indices { plays[index].droppedRows = 0 }
        forgetRevisions()
    }

    private var elapsed: Double { max(0, clock.now() - playStart) }

    /// Rows are numbered in order, and only the oldest go.
    private func index(ofRow id: Int) -> Int? {
        guard let first = entries.first?.id, id >= first, id - first < entries.count else { return nil }
        return id - first
    }

    private func dropRows(_ count: Int) {
        for entry in entries.prefix(count) {
            guard let play = plays.firstIndex(where: { $0.id == entry.playID }) else { continue }
            plays[play].droppedRows += 1
        }
        entries.removeFirst(count)
        droppedRows += count
        // An ended play without a row left tells nothing.
        let shown = Set(entries.compactMap(\.playID))
        plays.removeAll { $0.id != lastPlayID && !shown.contains($0.id) }
        forgetRevisions()
    }

    private func forgetOldestPlay() {
        guard let oldest = plays.first else { return }
        let rows = entries.prefix { $0.playID == nil || $0.playID == oldest.id }.count
        entries.removeFirst(rows)
        droppedRows += rows
        plays.removeFirst()
        forgetRevisions()
    }

    private func forgetRevisions() {
        let shown = Set(plays.map(\.id))
        shownRevisions = shownRevisions.filter { shown.contains($0.key) }
    }
}
