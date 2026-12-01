import CcinnOpenRTBKit
import Observation
import SwiftUI

/// Which session's log the (single) Network window shows: the most recently focused main window's.
///
/// App-shell wiring: attach `.providesNetworkLog(log)` to each main window's root view. The modifier registers the log,
/// makes it active whenever that window becomes key, applies Settings ▸ Network ▸ Request timeout to its monitor, and
/// unregisters it when the window closes (the Network window then falls back to the next most recently focused main
/// window).
@MainActor
@Observable
final class NetworkRegistry {
    static let shared = NetworkRegistry()

    private(set) var activeLog: NetworkLogModel?
    /// Most recently activated first. Weak, so a closed window's log is never kept alive here.
    @ObservationIgnored private var recent: [WeakLog] = []

    init() {}

    var activeMonitor: NetworkMonitor? { activeLog?.monitor }

    func activate(_ log: NetworkLogModel) {
        recent.removeAll { $0.log == nil || $0.log === log }
        recent.insert(WeakLog(log: log), at: 0)
        if activeLog !== log { activeLog = log }
    }

    func unregister(_ log: NetworkLogModel) {
        recent.removeAll { $0.log == nil || $0.log === log }
        if activeLog === log { activeLog = recent.first?.log }
    }

    /// Registered logs, most recent first (tests).
    var registered: [NetworkLogModel] { recent.compactMap(\.log) }

    private struct WeakLog {
        weak var log: NetworkLogModel?
    }
}

/// See `NetworkRegistry`.
struct NetworkLogProvider: ViewModifier {
    let log: NetworkLogModel
    var registry = NetworkRegistry.shared
    @Environment(\.controlActiveState) private var activeState
    @AppStorage(NetworkPreferences.requestTimeoutKey) private var timeout = NetworkPreferences.defaultRequestTimeout

    func body(content: Content) -> some View {
        content
            .onAppear {
                log.monitor.requestTimeout = timeout
                registry.activate(log)
            }
            .onChange(of: activeState) {
                if activeState == .key { registry.activate(log) }
            }
            .onChange(of: ObjectIdentifier(log)) { old, _ in
                // The window replaced its log: forget the old one, show the new one.
                if let previous = registry.registered.first(where: { ObjectIdentifier($0) == old }) { registry.unregister(previous) }
                log.monitor.requestTimeout = timeout
                registry.activate(log)
            }
            .onChange(of: timeout) {
                log.monitor.requestTimeout = timeout
            }
            .onDisappear {
                registry.unregister(log)
            }
    }
}

extension View {
    /// Makes `log` the one the Network window shows while this (main) window is focused. See `NetworkRegistry`.
    func providesNetworkLog(_ log: NetworkLogModel) -> some View {
        modifier(NetworkLogProvider(log: log))
    }
}
