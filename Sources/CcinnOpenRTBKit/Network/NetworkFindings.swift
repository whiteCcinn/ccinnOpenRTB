import Foundation
import RTBKit

/// What should stand out about a request.
public struct NetworkFindings: OptionSet, Sendable, Hashable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Failed, or answered 4xx / 5xx.
    public static let failed = NetworkFindings(rawValue: 1 << 0)
    /// A tracker recorded in Real mode that never left the Mac.
    public static let notSent = NetworkFindings(rawValue: 1 << 1)
    /// A macro was left in the URL.
    public static let unknownMacros = NetworkFindings(rawValue: 1 << 2)
    /// The chain ended on a 3xx (only the log knows: it takes the requests after this one).
    public static let endedOnRedirect = NetworkFindings(rawValue: 1 << 3)

    /// About what became of the request, not about its URL.
    public var isAboutOutcome: Bool { !isDisjoint(with: [.failed, .notSent, .endedOnRedirect]) }
}

extension NetworkEntry {
    /// What the request alone shows (`NetworkFindings.endedOnRedirect` needs its chain).
    public var findings: NetworkFindings {
        var findings: NetworkFindings = []
        if isFailure {
            // A player drops byte ranges it no longer needs: nothing failed.
            if !isPlayerCancelled { findings.insert(.failed) }
        } else if sessionMode == .real, category.isTracker, delivery == .simulated || delivery == .blocked || delivery == .offline {
            findings.insert(.notSent)
        }
        if !unknownMacros.isEmpty { findings.insert(.unknownMacros) }
        return findings
    }

    /// Answered with a 3xx.
    var isRedirectAnswer: Bool { status.map { (300..<400).contains($0) } ?? false }
}

/// Which part of the app a request is for.
public enum NetworkFeature: String, Sendable, Hashable, CaseIterable {
    /// The ad on the device: its markup, content, trackers, clicks.
    case ad
    /// A bid request from the Client tab.
    case client
    /// A cookie-sync run from the Sync tab.
    case sync
    /// The Prebid page: Prebid.js's files and its adapters' requests.
    case prebid
}

extension NetworkEntry {
    static let prebidSource = "prebid"

    public var feature: NetworkFeature {
        if category == .userSync { return .sync }
        if source == Self.prebidSource || source.hasPrefix(Self.prebidSource + " ") { return .prebid }
        return category == .bidRequest ? .client : .ad
    }
}

/// Counts of a set of requests: every request counts, also the ones a group folds.
public struct NetworkSummary: Sendable, Hashable {
    public var total = 0
    public var deliveries: [NetworkDelivery: Int] = [:]
    public var pending = 0
    public var failed = 0
    public var notSent = 0
    public var endedOnRedirect = 0
    /// Requests with a macro left in them.
    public var unknownMacros = 0
    /// Requests with any finding.
    public var problems = 0

    public init() {}

    mutating func add(_ entry: NetworkEntry, findings: NetworkFindings) {
        total += 1
        deliveries[entry.delivery, default: 0] += 1
        if entry.state == .pending { pending += 1 }
        if !findings.isEmpty { problems += 1 }
        if findings.contains(.failed) { failed += 1 }
        if findings.contains(.notSent) { notSent += 1 }
        if findings.contains(.endedOnRedirect) { endedOnRedirect += 1 }
        if findings.contains(.unknownMacros) { unknownMacros += 1 }
    }
}
