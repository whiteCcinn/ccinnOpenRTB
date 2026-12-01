import Observation
import RTBKit

/// The explanation of what is on a session's device: made anew, off the main thread, whenever something it tells changes.
@MainActor
@Observable
final class AdExplanationModel {
    private(set) var explanation = AdExplanation(kind: .nothing, title: "No ad yet", summary: "")
    /// The render `texts` belong to.
    @ObservationIgnored private var generation: Int?
    @ObservationIgnored private var texts = AdExplanationSource.Texts()

    func refresh(_ session: AdSession) async {
        if generation != session.generation {
            generation = session.generation
            if let explained = session.explainedTexts, explained.generation == session.generation {
                texts = explained.texts
            } else {
                // A text newer than what was parsed is not what was rendered: nothing is quoted from it.
                texts = session.isParsing ? .init() : .init(response: session.responseText, request: session.requestText)
                session.explainedTexts = (session.generation, texts)
            }
        }
        let input = AdExplanationSource.input(session, texts: texts)
        let explained = await Task.detached(priority: .userInitiated) { AdExplainer.explain(input) }.value
        guard !Task.isCancelled else { return }
        explanation = explained
    }
}

/// What a session's explanation depends on; the player's 4 Hz status does not change it.
struct AdExplanationKey: Equatable {
    private let generation: Int
    private let phase: RenderPhase
    private let placement: Placement
    private let deviceID: String
    private let size: [Double]
    private let mode: SessionMode
    private let switches: [Bool]
    private let kind: InputKind
    /// What the player found out: an ad's real length, and the ones it could not play.
    private let durations: [Double?]
    private let errors: [VASTErrorCode?]

    @MainActor
    init(_ session: AdSession) {
        generation = session.generation
        phase = session.phase
        placement = session.placement
        deviceID = session.device.id
        size = [Double(session.adSize.width), Double(session.adSize.height)]
        mode = session.sessionMode
        switches = [session.appsInstalled, session.openMeasurement, session.macros.exchangeSendsWinNotice, session.nativeVideoVAST != nil,
                    session.selectedCandidateID != nil]
        kind = session.parsed.kind
        let ads = 0..<min(PlayerReports.maxAds, session.prepared?.vast?.ads.count ?? 0)
        durations = ads.map { session.playback[$0]?.duration }
        errors = ads.map { PlayerReports.error(adIndex: $0, session: session) }
    }
}
