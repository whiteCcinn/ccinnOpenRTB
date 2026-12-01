import AVFoundation
import Observation
import SwiftUI

/// Plays the kept part of a recording over and over, muted until asked.
@MainActor
@Observable
final class RecordingPreviewModel {
    /// Seconds.
    private(set) var position = 0.0
    var isMuted = true { didSet { player.isMuted = isMuted } }

    @ObservationIgnored let player: AVPlayer
    @ObservationIgnored private var range = TrimRange(start: 0, end: 0)
    @ObservationIgnored private var observer: Any?

    init(file: URL) {
        player = AVPlayer(url: file)
        player.isMuted = true
        player.actionAtItemEnd = .pause
    }

    /// Loops `range` from its start.
    func play(_ range: TrimRange) {
        self.range = range
        if observer == nil {
            let interval = CMTime(value: 1, timescale: 20)
            observer = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
                // The observer's queue is the main one.
                MainActor.assumeIsolated { self?.reached(time.seconds) }
            }
        }
        seek(to: range.start)
        player.play()
    }

    func stop() {
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
    }

    private func reached(_ time: Double) {
        guard time.isFinite, observer != nil else { return }
        position = time
        // A little before the end: at the end itself the player has stopped.
        if time >= range.end - 0.03 {
            seek(to: range.start)
            player.play()
        }
    }

    private func seek(to time: Double) {
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

struct RecordingPreview: NSViewRepresentable {
    let model: RecordingPreviewModel

    func makeNSView(context: Context) -> PlayerLayerNSView {
        let view = PlayerLayerNSView()
        view.playerLayer?.player = model.player
        return view
    }

    func updateNSView(_ view: PlayerLayerNSView, context: Context) {
        if view.playerLayer?.player !== model.player { view.playerLayer?.player = model.player }
    }

    static func dismantleNSView(_ view: PlayerLayerNSView, coordinator: Coordinator) {
        view.playerLayer?.player = nil
    }
}
