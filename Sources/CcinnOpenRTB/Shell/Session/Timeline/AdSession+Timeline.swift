import CcinnOpenRTBKit
import Foundation
import RTBKit

/// How the session tells its timeline what happens.
extension AdSession {
    static let notRenderedLabel = "not rendered"
    static let waitingLabel = "waiting"

    func beginTimelinePlay(_ kind: TimelinePlay.Kind, candidateID: String?) {
        timeline.begin(kind, candidateID: candidateID, replay: replay, device: device.name, placement: placement, mode: sessionMode)
    }

    func endTimelinePlay() {
        guard let play = timeline.currentPlay else { return }
        timeline.endPlay(timelineProgress(of: play))
    }

    // MARK: How a render goes

    /// One row per way a render fails or waits: every one of them is a phase.
    func timelinePhaseChanged() {
        switch phase {
        case .idle, .lost:
            return
        case let .preparing(step):
            timeline.setStage(.preparing)
            if step != Self.preparingStep { log(step, origin: "simulator", outcome: .note) }
            return
        case .ready:
            timeline.setStage(.onDevice)
            switch prepared?.vast {
            case nil: log("on the device", origin: "simulator", outcome: .note)
            // With a failure, its error event says so; with ads, the resolution's row.
            case let vast?: if vast.ads.isEmpty, vast.failure == nil { noteNotRendered("the VAST has no ad") }
            }
        case let .noBid(reason):
            noteNotRendered(reason.map { "no bid (nbr \($0), \(NoBidReason.title(for: $0)))" } ?? "no bid")
        case let .needsRealMode(reason):
            timeline.setStage(.waiting(reason))
            log(Self.waitingLabel, origin: "simulator", outcome: .waiting(reason))
        case let .failed(reason):
            noteNotRendered(reason)
        }
        expectEvents()
    }

    func noteNotRendered(_ reason: String) {
        timeline.setStage(.notRendered(reason))
        log(Self.notRenderedLabel, origin: "simulator", outcome: .notRendered(reason))
    }

    /// A renderer's own failure before the ad rendered. A creative's `console.error` is the creative's business; the player
    /// and Open Measurement report theirs as events.
    func noteRendererFailure(_ entry: RendererLogEntry) {
        guard entry.level == .error, phase == .ready, !hasFired(.rendered), !entry.message.hasPrefix("console.") else { return }
        switch RendererLogOrigin(rawValue: entry.origin) {
        case .html?, .native?, .display?: noteNotRendered(entry.message)
        default: break
        }
    }

    /// Every ad of the bid's VAST failed before the first frame of any.
    private func noteVASTFailure(_ code: VASTErrorCode) {
        guard let vast = prepared?.vast, !hasFired(.rendered), let fired = timeline.currentPlay?.progress.fired else { return }
        let failed = Set(fired.keys.compactMap { key -> Int? in if case let .error(_, adIndex) = key { adIndex } else { nil } })
        guard vast.ads.indices.allSatisfy(failed.contains) else { return }
        noteNotRendered("no ad of the VAST could play: error \(code.rawValue), \(code.title)")
    }

    /// The device or placement changed under the ad.
    func noteContextChange() {
        log("\(device.name) · \(placement.rawValue)", origin: LifecycleLogEntry.modeOrigin, outcome: .note)
    }

    // MARK: Rows

    func log(_ label: String, origin: String, outcome: LifecycleLogEntry.Outcome, event: AdLifecycleEvent? = nil, requests: [UUID] = []) {
        timeline.append(label, origin: origin, outcome: outcome, event: event, mode: sessionMode, requests: requests.compactMap { monitor.entry(id: $0) })
    }

    /// A row for `event`, before anything is dispatched for it.
    func reserve(_ event: AdLifecycleEvent, origin: String, why: String? = nil) -> Int {
        timeline.reserve(event.label, origin: origin, event: event, why: why ?? EventCause.text(for: event, origin: origin, in: causeContext(of: event)),
                         mode: sessionMode)
    }

    /// A row for a VAST resolution: the documents it fetched and the error trackers of the ads it dropped.
    func reserveResolution(_ vast: ResolvedVAST) -> Int {
        let ads = vast.ads.count == 1 ? "1 ad" : "\(vast.ads.count) ads"
        let documents = vast.chain.count == 1 ? "1 document" : "\(vast.chain.count) documents, wrapper by wrapper"
        return timeline.reserve("VAST resolved: " + ads + (vast.failure.map { ", error \($0.rawValue)" } ?? ""), origin: "VAST", why: documents,
                                mode: sessionMode)
    }

    /// A row for a page the creative opens itself.
    func reserveNavigation(_ trigger: String) -> Int {
        timeline.reserve(trigger, origin: "creative", why: "the creative", mode: sessionMode)
    }

    /// The requests row `row` produced, by their Network entries.
    func settle(_ row: Int, _ ids: [UUID]) {
        timeline.settle(row, requests: ids.prefix(LifecycleLogEntry.requestLimit).compactMap { monitor.entry(id: $0) }, count: ids.count)
        if case let .error(code, _)? = timeline.entry(row)?.event, timeline.entry(row)?.origin != LifecycleLogEntry.manualOrigin { noteVASTFailure(code) }
    }

    /// The same for a request the render awaits, whose entry is the first recorded as `trigger` after `sequence`.
    func settle(_ row: Int, fetchedAs trigger: String, after sequence: Int) {
        settle(row, monitor.liveEntries.first { $0.sequence > sequence && $0.trigger == trigger }.map { [$0.id] } ?? [])
    }

    private func causeContext(of event: AdLifecycleEvent) -> EventCause.Context {
        let status = event.vastAdIndex.flatMap { playback[$0] }
        let declared = event.vastAdIndex.flatMap { playedVAST?.ads[safe: $0]?.inline.creatives.lazy.compactMap(\.linear).first?.duration }
        return EventCause.Context(markup: prepared?.candidate.markup ?? .none, playhead: status?.playhead, duration: status?.duration ?? declared,
                                  coveredBy: coverName, fractionInView: visibleFraction, pausesOutOfView: !placement.isFullScreen,
                                  pausedWhy: pausedWhy(adIndex: event.vastAdIndex), holdsImpression: impressionAwaitsView)
    }

    /// What covers the publisher app, by name.
    private var coverName: String? { interruption?.name ?? foreground?.name }

    private func pausedWhy(adIndex: Int?) -> String? {
        guard let adIndex else { return nil }
        return timeline.entries.last { $0.event == .video(.pause, adIndex: adIndex) && $0.playID == timeline.currentPlay?.id }?.why
    }

    private var playedVAST: ResolvedVAST? {
        prepared?.native != nil ? nativeVideoVAST : prepared?.vast
    }

    // MARK: Expected events

    /// What happened in `play` so far.
    func timelineProgress(of play: TimelinePlay) -> ExpectedEvents.Progress {
        guard play.endedAfter == nil else { return play.progress }
        var progress = play.progress
        progress.playback = playback.mapValues {
            ExpectedEvents.Progress.Playback(playhead: $0.playhead, duration: $0.duration, isPlaying: $0.isPlaying)
        }
        progress.fractionInView = visibleFraction
        progress.coveredBy = coverName
        progress.holdsImpression = impressionAwaitsView
        return progress
    }

    /// Finds out, off the main actor, what the play's ad can produce.
    func expectEvents() {
        guard let play = timeline.currentPlay, let prepared else { return }
        let ad = ExpectedEvents.Ad(candidate: prepared.candidate, native: prepared.native, vast: playedVAST, surface: expectedSurface,
                                   exchangeSendsWinNotice: macros.exchangeSendsWinNotice || prepared.markupFromWinNotice)
        let context = macroContext(for: prepared.candidate, input: renderInput, adIndex: nil)
        let options = TrackingPlanOptions(exchangeSendsWinNotice: ad.exchangeSendsWinNotice, markupRequestID: prepared.markupEntryID,
                                          runsOMIDVerifications: openMeasurement)
        let revision = timeline.nextCatalogueRevision()
        let expectedEvents = services.expectedEvents
        let screen = adSize, isFullScreen = placement.isFullScreen
        Task { [timeline] in
            let catalogue = await Task.detached(priority: .userInitiated) {
                var drawn = ad
                if ad.surface.showsCompanions { drawn.surface.overlays = Self.overlays(of: ad, on: screen, isFullScreen: isFullScreen) }
                return expectedEvents(drawn, context, options)
            }.value
            timeline.expect(catalogue, revision: revision, in: play.id)
        }
    }

    /// What this device and placement let the ad do, by the renderers' own rules.
    private var expectedSurface: ExpectedEvents.Surface {
        let isCTV = device.family == .ctv || placement == .ctvInstream
        return ExpectedEvents.Surface(opensClickThroughs: device.supportsClickThrough && !isCTV, allowsSkip: placement != .rewarded,
                                      requestedSkip: renderRequest?.videoSkip, closesWhilePlaying: isCTV,
                                      closesBeforeReward: placement == .rewarded, showsCompanions: !isCTV, runsOpenMeasurement: openMeasurement)
    }

    /// What a phone's player draws with each VAST ad: an audio ad's artwork is its largest companion, a video pod's end card
    /// the last ad's that has one, and beside a full-screen video only a companion made for it (`VASTPlayerModel`,
    /// `CompanionPicker`).
    nonisolated static func overlays(of expected: ExpectedEvents.Ad, on screen: CGSize, isFullScreen: Bool) -> [Int: ExpectedEvents.Overlays] {
        let isAudio = expected.candidate.format == .audio
        let showsCompanions = expected.native == nil
        var overlays: [Int: ExpectedEvents.Overlays] = [:]
        var endCard: (adIndex: Int, companion: Int)?
        for (index, ad) in (expected.vast?.ads ?? []).enumerated() {
            var drawn = ExpectedEvents.Overlays()
            if !isAudio { drawn.icons = Set(VASTIconPlan.icons(ad.icons).map(\.iconIndex)) }
            let companions = ad.inline.creatives.flatMap(\.companions).enumerated().map { IndexedCompanion(companionIndex: $0.offset, companion: $0.element) }
            if showsCompanions, isAudio, let artwork = CompanionPicker.pick(companions, fitting: nil)?.companionIndex {
                drawn.companions.insert(artwork)
            }
            if showsCompanions, !isAudio {
                if let card = CompanionPicker.pickEndCard(companions, on: screen)?.companionIndex { endCard = (index, card) }
                if isFullScreen, let room = CompanionArrangement.roomBelowPlayer(in: screen),
                   let beside = CompanionPicker.pickBeside(companions, fitting: room)?.companionIndex { drawn.companions.insert(beside) }
            }
            overlays[index] = drawn
        }
        if let endCard { overlays[endCard.adIndex]?.companions.insert(endCard.companion) }
        return overlays
    }
}

extension DeviceForeground {
    /// What covers the publisher app, by name.
    var name: String {
        switch screen {
        case let .app(app): app.name
        case let .store(page): page.store.rawValue
        case .browser: "the in-app browser"
        case let .system(app, _): app.rawValue
        }
    }
}
