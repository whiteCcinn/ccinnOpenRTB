import Foundation

/// The bid's DSA information against the request's (IAB Tech Lab OpenRTB community extension "DSA Transparency").
extension RequestRules {
    /// `behalf` and `paid`: "Maximum 100 characters".
    private static let longestText = 100

    func checkDSA(_ bid: BidUnderTest, log: inout IssueLog) {
        guard let request = terms.dsa else { return }
        guard let dsa = bid.candidate.declared.dsa else {
            // `dsarequired` 2 and 3: "bid responses without DSA object will not be accepted".
            if let required = request.required, required == 2 || required == 3 {
                log.drops(.dsaMissing, "DSA information is required (`dsarequired` \(required)) \(Self.source(request.path)), and the bid has no `ext.dsa`.",
                          at: bid.places.dsa)
            }
            return
        }
        if request.required == 0 {
            log.notes(.dsaUnexpected, "The bid has DSA information; the request does not ask for it (`dsarequired` 0) \(Self.source(request.path)).",
                      at: bid.places.dsa)
        }
        checkRendering(dsa, request: request, at: bid.places.dsa, log: &log)
        checkTexts(dsa, request: request, at: bid.places.dsa, log: &log)
        checkTransparency(dsa, request: request, at: bid.places.dsa, log: &log)
    }

    /// `pubrender` 0 the publisher cannot, 2 it will; `adrender` 0 the buyer does not, 1 it does.
    private func checkRendering(_ dsa: BidDSA, request: RequestDSA, at pointer: JSONPointer, log: inout IssueLog) {
        let place = pointer.appending("adrender")
        switch (request.publisherRender, dsa.adRender) {
        case (0, 0):
            log.drops(.dsaRendering, "Nobody shows the DSA information: the publisher cannot (`pubrender` 0) and the buyer does not (`adrender` 0) "
                + "\(Self.source(request.path)).", at: place)
        case (2, 1):
            log.drops(.dsaRendering, "The DSA information is shown twice: by the publisher (`pubrender` 2) and by the buyer (`adrender` 1) "
                + "\(Self.source(request.path)).", at: place)
        default: break
        }
    }

    private func checkTexts(_ dsa: BidDSA, request: RequestDSA, at pointer: JSONPointer, log: inout IssueLog) {
        for (key, text) in [("behalf", dsa.behalf), ("paid", dsa.paid)] {
            if let text, text.unicodeScalars.count > Self.longestText {
                log.drops(.dsaTextLength, "`\(key)` has \(text.unicodeScalars.count) characters; DSA information has at most \(Self.longestText).",
                          at: pointer.appending(key))
            }
        }
        guard let required = request.required, required >= 2 else { return }
        let missing = [("behalf", dsa.behalf), ("paid", dsa.paid)].filter { $0.1 == nil }.map(\.0)
        if !missing.isEmpty {
            log.notes(.dsaIncomplete, "DSA information is required \(Self.source(request.path)), and the bid does not say "
                + missing.map { $0 == "behalf" ? "on whose behalf the ad is shown (`behalf`)" : "who paid for it (`paid`)" }.joined(separator: " or ") + ".",
                at: pointer)
        }
    }

    /// `datatopub`: 0 "do not send transparency data", 2 "send transparency data".
    private func checkTransparency(_ dsa: BidDSA, request: RequestDSA, at pointer: JSONPointer, log: inout IssueLog) {
        switch (request.dataToPublisher, dsa.transparency.isEmpty) {
        case (2, true):
            log.notes(.dsaTransparency, "The publisher asks for transparency data (`datatopub` 2) \(Self.source(request.path)), and the bid sends none.",
                      at: pointer.appending("transparency"))
        case (0, false):
            log.notes(.dsaTransparency, "The bid sends transparency data; the publisher asks not to (`datatopub` 0) \(Self.source(request.path)).",
                      at: pointer.appending("transparency"))
        default: break
        }
    }
}
