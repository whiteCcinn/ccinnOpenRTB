import Foundation

/// One verification script an OM SDK player loads for an ad: a VAST `Verification` with an `omid` JavaScriptResource or a
/// Native event-555 tracker (`TrackingPlan.vastVerificationResources` / `nativeVerificationResources`).
public struct OMVerificationResource: Sendable, Hashable {
    public enum Origin: Sendable, Hashable {
        /// `ads[adIndex].verifications[verificationIndex]` of the resolved VAST (wrappers first): the index
        /// `.verificationNotExecuted` takes.
        case vast(adIndex: Int, verificationIndex: Int)
        /// `eventtrackers[trackerIndex]` of the Native ad.
        case native(trackerIndex: Int)
    }

    public var origin: Origin
    /// The OM vendor key (VAST `vendor`, Native `ext.vendorKey`).
    public var vendorKey: String?
    /// The script URL, trimmed.
    public var scriptURL: String
    /// VAST `VerificationParameters`, Native `ext.verification_parameters`: handed to the script in `sessionStart`.
    public var parameters: String?
    /// The network source of the script's request, in the tracking plan's notation.
    public var source: String
    /// The request that delivered the document the resource is written in (its VAST hop, the Native markup's request).
    public var parentID: UUID?

    public init(origin: Origin, vendorKey: String?, scriptURL: String, parameters: String?, source: String, parentID: UUID?) {
        self.origin = origin
        self.vendorKey = vendorKey
        self.scriptURL = scriptURL
        self.parameters = parameters
        self.source = source
        self.parentID = parentID
    }

    /// The vendor key, else the script's host, else the URL: how logs name the script.
    public var displayName: String {
        if let vendorKey, !vendorKey.isEmpty { return vendorKey }
        return URLComponents(string: scriptURL)?.host.flatMap { $0.isEmpty ? nil : $0 } ?? scriptURL
    }
}

/// VAST 4.1 §3.16.2 `verificationNotExecuted` `[REASON]` codes.
public enum VASTVerificationFailure: Int, Sendable, Hashable, CaseIterable {
    /// "Verification resource rejected": the player refused to load it.
    case rejected = 1
    /// "Verification not supported": the player cannot run its API framework.
    case notSupported = 2
    /// "Error during resource load".
    case loadFailed = 3
}
