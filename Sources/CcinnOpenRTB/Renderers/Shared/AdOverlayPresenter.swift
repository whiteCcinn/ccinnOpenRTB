import Observation
import SwiftUI

/// An ad drawn outside its slot, over the publisher app (MRAID `expand` and `resize`): the device's screen presents it
/// (`AdOverlayLayer`), where the slot would clip it.
@MainActor
@Observable
final class AdOverlayPresenter {
    private(set) var ad: HTMLAdModel?

    /// The app is covered by the ad.
    var isExpanded: Bool { ad?.isExpanded ?? false }

    func present(_ ad: HTMLAdModel) {
        self.ad = ad
    }

    func dismiss(_ ad: HTMLAdModel) {
        if self.ad === ad { self.ad = nil }
    }
}

private struct AdOverlayKey: EnvironmentKey {
    static let defaultValue: AdOverlayPresenter? = nil
}

extension EnvironmentValues {
    /// Set by the simulated device; `nil` elsewhere (an expanded ad is then shown in a sheet).
    var adOverlay: AdOverlayPresenter? {
        get { self[AdOverlayKey.self] }
        set { self[AdOverlayKey.self] = newValue }
    }
}
