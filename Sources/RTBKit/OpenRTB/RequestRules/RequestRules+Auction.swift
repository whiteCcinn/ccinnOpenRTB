import Foundation

/// Seats, floors, deals and impressions.
extension RequestRules {
    /// OpenRTB 2.6 §3.2.1 `wseat` / `bseat` (3.0 `seat` with `wseat`): once per `seatbid`. A bid without a seat cannot be
    /// compared.
    func checkSeats(_ bids: [BidUnderTest], log: inout IssueLog) {
        guard !allowedSeats.isEmpty || !blockedSeats.isEmpty else { return }
        var checked: Set<JSONPointer> = []
        for bid in bids {
            guard let seat = bid.candidate.seat?.trimmingCharacters(in: .whitespacesAndNewlines), !seat.isEmpty,
                  checked.insert(bid.places.seatbid).inserted else { continue }
            if let blocked = terms.blockedSeats, blockedSeats.contains(seat) {
                log.drops(.seatBlocked, "Seat \(Self.quote(seat)) is blocked \(Self.source(blocked.path)).", at: bid.places.seat)
            }
            if let allowed = terms.allowedSeats, !allowedSeats.contains(seat) {
                log.drops(.seatNotAllowed, "Seat \(Self.quote(seat)) is not one of the seats allowed: \(Self.list(allowed.value)) \(Self.source(allowed.path)).",
                          at: bid.places.seat)
            }
        }
    }

    /// OpenRTB 2.6 §4.2.2: "Multiple bids can relate to the same impression." One can win, but for a pod's.
    func checkSharedImpressions(_ bids: [BidUnderTest], log: inout IssueLog) {
        var groups: [String: [BidUnderTest]] = [:]
        for bid in bids {
            if let id = bid.candidate.impID { groups[id, default: []].append(bid) }
        }
        for bid in bids {
            guard let id = bid.candidate.impID, let group = groups.removeValue(forKey: id), group.count > 1,
                  let impression = impression(of: bid.candidate), !Self.isPod(impression) else { continue }
            log.notes(.impressionShared,
                      "\(group.count) bids are for impression \(Self.quote(id)) \(Self.source(impression.terms.path)): one of them can win it.",
                      at: group[1].places.impression)
        }
    }

    /// A dynamic ad pod takes several ads (OpenRTB 2.6 §3.2.7 `poddur`, `maxseq`).
    private static func isPod(_ impression: BidRequestSummary.Impression) -> Bool {
        [impression.terms.video, impression.terms.audio].compactMap { $0 }.contains {
            $0.podDuration != nil || ($0.maximumSequence?.value ?? 1) > 1
        }
    }

    // MARK: Floors

    /// A bid for an offered deal answers the deal's floor, any other the impression's (OpenRTB 2.6 §3.2.4 `bidfloor`,
    /// §3.2.12). A floor in another currency needs the exchange's rate.
    func checkPrice(_ bid: BidUnderTest, impression: BidRequestSummary.Impression, log: inout IssueLog) {
        let candidate = bid.candidate
        guard candidate.price > 0, candidate.price.isFinite else { return } // said by `ResponseChecks.price`
        let deal = deal(of: candidate, in: impression)
        let floor = deal == nil ? impression.terms.floor : deal?.floor
        if let floor {
            let currency = floor.value.currency
            if currency != candidate.currency.uppercased() {
                log.notes(.floorCurrency,
                          "The floor is \(Self.number(floor.value.cpm)) \(Self.quote(currency)) \(Self.source(floor.path)) and the bid is in "
                              + "\(Self.quote(candidate.currency)): they compare at the exchange's rate.",
                          at: bid.places.price)
            } else if candidate.price < floor.value.cpm {
                log.drops(deal == nil ? .belowFloor : .belowDealFloor,
                          "\(Self.number(candidate.price)) \(currency) is below the \(deal == nil ? "" : "deal's ")floor of "
                              + "\(Self.number(floor.value.cpm)) \(currency) \(Self.source(floor.path)).",
                          at: bid.places.price)
            }
        }
        if deal == nil { checkPodFloor(bid, impression: impression, log: &log) }
    }

    /// OpenRTB 2.6 `mincpmpersec`: "Minimum CPM per second", in the impression's floor currency; a deal has its own floor.
    private func checkPodFloor(_ bid: BidUnderTest, impression: BidRequestSummary.Impression, log: inout IssueLog) {
        guard let rate = impression.terms.stream(for: bid.candidate.format)?.minimumCPMPerSecond, let seconds = bid.candidate.declared.duration,
              seconds > 0, impression.terms.floorCurrency == bid.candidate.currency.uppercased() else { return }
        let floor = rate.value * Double(seconds)
        guard floor.isFinite, bid.candidate.price < floor else { return }
        log.drops(.belowPodFloor,
                  "\(Self.number(bid.candidate.price)) for \(seconds) s is below the pod's floor of \(Self.number(rate.value)) per second, "
                      + "\(Self.number(floor)) \(Self.source(rate.path)).",
                  at: bid.places.price)
    }

    // MARK: Deals

    private func deal(of candidate: AdCandidate, in impression: BidRequestSummary.Impression) -> DealTerms? {
        guard let id = candidate.dealID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return impression.terms.deals?.value.first { $0.id == id }
    }

    /// OpenRTB 2.6 §3.2.11 `private_auction` 1: "bids are restricted to the deals specified and the terms thereof"; §3.2.12
    /// `wseat`, `wadomain`.
    func checkDeal(_ bid: BidUnderTest, impression: BidRequestSummary.Impression, log: inout IssueLog) {
        let candidate = bid.candidate
        guard let id = candidate.dealID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
            if let isPrivate = impression.terms.isPrivateAuction, isPrivate.value {
                log.drops(.dealMissing, "The auction is private \(Self.source(isPrivate.path)): only bids for its deals are accepted, and this one names none.",
                          at: bid.places.deal)
            }
            return
        }
        guard let deal = deal(of: candidate, in: impression) else {
            if let deals = impression.terms.deals {
                log.drops(.dealUnknown, "Deal \(Self.quote(id)) is not one of the deals offered: \(Self.list(deals.value.map(\.id))) \(Self.source(deals.path)).",
                          at: bid.places.deal)
            } else {
                log.notes(.dealUnknown, "The bid is for deal \(Self.quote(id)), and the impression offers no deal \(Self.source(impression.terms.path)).",
                          at: bid.places.deal)
            }
            return
        }
        if let seats = deal.allowedSeats, let seat = candidate.seat, !seat.isEmpty, !seats.value.contains(seat) {
            log.drops(.dealSeat, "Seat \(Self.quote(seat)) may not bid on deal \(Self.quote(id)): its seats are \(Self.list(seats.value)) \(Self.source(seats.path)).",
                      at: bid.places.deal)
        }
        if let allowed = deal.allowedAdvertisers {
            let domains = AdvertiserDomains(allowed.value)
            let others = candidate.advertiserDomains.filter { domains.entry(covering: $0) == nil && !domains.hasRelative(of: $0) }
            if !others.isEmpty {
                log.drops(.dealAdvertiser,
                          "\(Self.list(others)) may not bid on deal \(Self.quote(id)): its advertisers are \(Self.list(allowed.value)) \(Self.source(allowed.path)).",
                          at: bid.places.advertisers)
            } else if candidate.advertiserDomains.isEmpty {
                log.notes(.dealAdvertiser, "Deal \(Self.quote(id)) is for some advertisers only \(Self.source(allowed.path)), and the bid has no `adomain`.",
                          at: bid.places.advertisers)
            }
        }
    }
}
