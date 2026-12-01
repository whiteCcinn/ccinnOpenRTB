import Darwin
import Foundation
import WebKit

/// The process a web view's page runs in. WebKit keeps one that is stuck in a script running at full speed after the view
/// is gone, until the app quits (releasing the view, navigating away and WebKit's own private call do not end it), so
/// whoever runs a page nobody vouches for ends its process.
@MainActor
enum WebContentProcess {
    /// WebKit has no public accessor; without this one (another macOS) the process is left to WebKit.
    private static let key = "_webProcessIdentifier"

    static func identifier(of view: WKWebView) -> pid_t? {
        guard view.responds(to: NSSelectorFromString(key)), let number = view.value(forKey: key) as? NSNumber else { return nil }
        return isWebContent(number.int32Value) ? number.int32Value : nil
    }

    /// Ends the process of `view`'s page. Only for a view whose data store is its own: no other view shares its process.
    static func end(of view: WKWebView) {
        guard !view.configuration.websiteDataStore.isPersistent, let identifier = identifier(of: view) else { return }
        kill(identifier, SIGKILL)
    }

    /// Whether `identifier` is a running WebKit content process: nothing else is ever signalled.
    nonisolated static func isWebContent(_ identifier: pid_t) -> Bool {
        guard identifier > 1 else { return false }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(identifier, &path, UInt32(path.count))
        guard length > 0 else { return false }
        let text = String(decoding: path.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        // Lockdown Mode's has a suffix (`.CaptivePortal`).
        return text.split(separator: "/").last?.hasPrefix("com.apple.WebKit.WebContent") ?? false
    }
}
