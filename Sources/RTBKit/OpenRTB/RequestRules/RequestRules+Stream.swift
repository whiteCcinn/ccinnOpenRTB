import Foundation

/// Video and audio as the bid declares them (its VAST: `RequestRules+VAST`).
extension RequestRules {
    func checkStream(_ bid: BidUnderTest, impression: BidRequestSummary.Impression, log: inout IssueLog) {
        guard let stream = impression.terms.stream(for: bid.candidate.format) else { return }
        let declared = bid.candidate.declared
        if let accepted = stream.mimes, !declared.mimes.isEmpty {
            checkDeclaredMIME(declared.mimes, accepted: accepted, at: bid.places.mime, log: &log)
        }
        if let accepted = stream.protocols, let subtype = declared.streamSubtype, !accepted.value.contains(subtype) {
            log.drops(.protocolUnrequested, "The creative is \(Self.list([subtype], named: AdCOMNames.streamSubtype)); the impression accepts "
                + "\(Self.list(accepted.value, named: AdCOMNames.streamSubtype)) \(Self.source(accepted.path)).", at: bid.places.subtype)
        }
        if let duration = declared.duration, let breach = stream.breach(ofDuration: duration) {
            log.drops(.durationUnrequested, "The creative lasts \(duration) s; \(breach).", at: bid.places.duration)
        }
        checkSlot(bid, stream: stream, log: &log)
    }

    /// OpenRTB 2.6 §4.2.3 `slotinpod`: "the bid response is only eligible for a specific position"; the impression's
    /// `slotinpod` is the one the seller can guarantee.
    private func checkSlot(_ bid: BidUnderTest, stream: StreamTerms, log: inout IssueLog) {
        guard let offered = stream.slotInPod, let wanted = bid.candidate.declared.slotInPod, wanted != 0, wanted != offered.value else { return }
        // 2 is the first or the last: either one guaranteed meets it.
        if wanted == 2, offered.value == 1 || offered.value == -1 { return }
        log.notes(.slotUnrequested, "The bid is for the position \(Self.list([wanted], named: AdCOMNames.slot)) of the pod; the seller guarantees "
            + "\(Self.list([offered.value], named: AdCOMNames.slot)) \(Self.source(offered.path)).", at: bid.places.slotInPod)
    }
}

extension StreamTerms {
    /// How a duration of `seconds` breaks the limits, with the one it breaks. OpenRTB 2.6 §3.2.7: `rqddurs` excludes
    /// `minduration` / `maxduration`; `maxextended` -1 lifts the maximum, above 0 is added to it.
    func breach(ofDuration seconds: Int) -> String? {
        if let required = requiredDurations {
            guard !required.value.contains(seconds) else { return nil }
            return "the impression takes \(RequestRules.list(required.value.map { "\($0) s" })) only \(RequestRules.source(required.path))"
        }
        if let minimum = minimumDuration, seconds < minimum.value {
            return "the impression takes \(minimum.value) s or more \(RequestRules.source(minimum.path))"
        }
        if let maximum = maximumDuration, let limit = longest(than: maximum.value), Double(seconds) > limit {
            let extra = limit > Double(maximum.value) ? " with \(RequestRules.number(limit - Double(maximum.value))) s more" : ""
            return "the impression takes \(maximum.value) s or less\(extra) \(RequestRules.source(maximum.path))"
        }
        if let pod = podDuration, seconds > pod.value {
            return "the whole pod lasts \(pod.value) s \(RequestRules.source(pod.path))"
        }
        return nil
    }

    private func longest(than maximum: Int) -> Double? {
        let extra = maximumExtension ?? 0
        return extra == -1 ? nil : Double(maximum) + Double(max(0, extra))
    }
}
