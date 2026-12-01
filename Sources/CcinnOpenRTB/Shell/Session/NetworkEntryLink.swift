import CcinnOpenRTBKit
import Foundation
import SwiftUI

/// The one place that shows a request of the timeline in the Network log.
@MainActor
enum NetworkEntryLink {
    static func show(_ id: UUID, in monitor: NetworkMonitor, openWindow: OpenWindowAction) {
        openWindow.showInNetworkLog(id, of: monitor)
    }
}
