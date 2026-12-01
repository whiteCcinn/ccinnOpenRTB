import Foundation

/// Native markup against the Native request, beyond what `NativeValidator` checks (required assets, kinds, lengths).
extension RequestRules {
    /// `pointer` is where the markup is (`/seatbid/0/bid/0/adm`).
    static func checkNative(_ decoded: DecodedNative, terms: NativeTerms, at pointer: JSONPointer, log: inout IssueLog) {
        func place(_ inner: JSONPointer) -> JSONPointer { pointer.appending(pointer: inner.description) }
        checkImages(decoded, terms: terms, place: place, log: &log)
        checkEventTrackers(decoded, terms: terms, place: place, log: &log)
        let body = decoded.bodyPointer
        if let privacy = terms.privacy, !privacy.value, decoded.ad.privacyURL != nil {
            log.notes(.nativePrivacy, "The ad has a privacy link; the placement does not support one \(source(privacy.path)).", at: place(body.appending("privacy")))
        }
        // Native 1.2 §4.1 `aurlsupport` / `durlsupport`: 0, "no such support".
        if let support = terms.assetsURLSupport, !support.value, decoded.ad.assetsURL != nil {
            log.drops(.nativeAssetsURL, "The assets are given by `assetsurl`, which the request does not support \(source(support.path)).",
                      at: place(body.appending("assetsurl")))
        }
        if let support = terms.dcoURLSupport, !support.value, decoded.ad.dcoURL != nil {
            log.drops(.nativeDCOURL, "The ad is given by `dcourl`, which the request does not support \(source(support.path)).",
                      at: place(body.appending("dcourl")))
        }
    }

    /// Native 1.2 §4.4: "If only w is included, it should be considered an exact requirement", and so with `h`; `wmin` and
    /// `hmin` are the smallest accepted.
    private static func checkImages(_ decoded: DecodedNative, terms: NativeTerms, place: (JSONPointer) -> JSONPointer, log: inout IssueLog) {
        for (asset, pointer) in zip(decoded.ad.assets, decoded.assetPointers) {
            guard case let .image(_, width, height, _) = asset.content, let wanted = terms.images[asset.id] else { continue }
            guard let breach = wanted.value.breach(width: width, height: height) else { continue }
            let key = decoded.dialect == .adcom ? "image" : "img"
            log.drops(.nativeImageSize, "The image is \(width.map(String.init) ?? "?")×\(height.map(String.init) ?? "?"); the request asks for \(breach) \(source(wanted.path)).",
                      at: place(pointer.appending(key)))
        }
    }

    /// Native 1.2 §4.7: the event types and methods the placement supports; a tracker of another does not fire.
    private static func checkEventTrackers(_ decoded: DecodedNative, terms: NativeTerms, place: (JSONPointer) -> JSONPointer,
                                           log: inout IssueLog) {
        guard let supported = terms.eventTrackers else { return }
        var reported: Set<Int> = []
        for (tracker, pointer) in zip(decoded.ad.eventTrackers, decoded.eventTrackerPointers) {
            let methods = supported.value[tracker.event]
            if let methods, methods.isEmpty || methods.contains(tracker.method) { continue }
            // Once per event type.
            guard reported.insert(tracker.event).inserted else { continue }
            let what = methods == nil ? "event \(tracker.event)" : "event \(tracker.event) with method \(tracker.method)"
            log.notes(.nativeEventTracker, "The request does not support a tracker for \(what) \(source(supported.path)).", at: place(pointer))
        }
    }
}

extension NativeTerms.ImageSize {
    /// "at least 600×314", "exactly 1200 wide"; `nil` when an image of this size (as far as it says) meets it.
    func breach(width: Int?, height: Int?) -> String? {
        func isShort(_ value: Int?, exact: Int?, minimum: Int?) -> Bool {
            guard let value else { return false }
            if let minimum { return value < minimum }
            return exact.map { $0 != value } ?? false
        }
        guard isShort(width, exact: self.width, minimum: minimumWidth) || isShort(height, exact: self.height, minimum: minimumHeight) else { return nil }
        func side(_ exact: Int?, _ minimum: Int?, _ name: String) -> String? {
            minimum.map { "at least \($0) \(name)" } ?? exact.map { "\($0) \(name)" }
        }
        return [side(self.width, minimumWidth, "wide"), side(self.height, minimumHeight, "high")].compactMap { $0 }.joined(separator: " and ")
    }
}
