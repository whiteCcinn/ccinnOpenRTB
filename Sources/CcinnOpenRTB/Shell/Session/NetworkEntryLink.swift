import CcinnOpenRTBKit
import Foundation
import SwiftUI

/// The one place that shows a request of the timeline in the Network log.
@MainActor
enum NetworkEntryLink {
    static func show(_ id: UUID, in monitor: NetworkMonitor, openWindow: OpenWindowAction) {
        // The Network window has no call that selects an entry: it shows this session's requests.
        NetworkRegistry.shared.activate(monitor)
        openWindow.openNetworkWindow()
    }
}
