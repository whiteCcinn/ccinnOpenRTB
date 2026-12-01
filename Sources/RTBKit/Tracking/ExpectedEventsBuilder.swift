import Foundation

/// Collects an ad's expected events (`ExpectedEvents.catalogue`): the auction's and the display formats' here, VAST's in
/// `ExpectedVASTEvents.swift`. Bounded by `ExpectedEvents.Limits`.
struct ExpectedEventsBuilder {
    let ad: ExpectedEvents.Ad
    private let plan: (AdLifecycleEvent) -> [TrackerRequest]
    private var events: [ExpectedEvent] = []
    private var omitted = 0
    /// Tracker entries the plan may still visit.
    private var budget = ExpectedEvents.Limits.plannedTrackers

    init(ad: ExpectedEvents.Ad, plan: @escaping (AdLifecycleEvent) -> [TrackerRequest]) {
        self.ad = ad
        self.plan = plan
    }

    var catalogue: ExpectedEvents.Catalogue {
        ExpectedEvents.Catalogue(events: events, omitted: omitted, adCount: ad.vast?.ads.count ?? 0)
    }

    // MARK: Adding

    /// - Parameter cost: how many trackers the plan reads to answer.
    mutating func add(_ event: AdLifecycleEvent, _ trigger: ExpectedEvent.Trigger, _ moment: ExpectedEvent.Moment, duration: Double? = nil,
                      cost: Int = 1, aliases: [AdLifecycleEvent] = []) {
        let spent = max(1, cost)
        guard budget >= spent, events.count < ExpectedEvents.Limits.events else {
            omitted += 1
            return
        }
        budget -= spent
        let requests = plan(event)
        events.append(ExpectedEvent(subject: .lifecycle(event), trigger: trigger, moment: moment,
                                    requests: requests.prefix(ExpectedEvents.Limits.requestsPerEvent).map(ExpectedEvent.Request.init),
                                    requestCount: requests.count, duration: duration, aliases: aliases))
    }

    /// Trackers no player fires, listed with why.
    mutating func addUnreported(_ name: String, _ requests: [ExpectedEvent.Request], why: String) {
        guard events.count < ExpectedEvents.Limits.events else {
            omitted += 1
            return
        }
        events.append(ExpectedEvent(subject: .unreported(name), trigger: .conditional, moment: .never(why),
                                    requests: Array(requests.prefix(ExpectedEvents.Limits.requestsPerEvent)), requestCount: requests.count))
    }

    mutating func omit(_ count: Int) {
        omitted += max(0, count)
    }

    // MARK: Auction

    mutating func addAuction() {
        add(.won, .automatic, ad.exchangeSendsWinNotice ? .win : .never("the simulator does not send the win notice (Macros)"))
    }

    /// The reason does not change which notice is sent.
    mutating func addLoss() {
        add(.loss(reason: OpenRTBMacro.bidWonLossReason), .conditional, .never("only a bid that loses sends it (Lose)"))
    }

    // MARK: Display

    /// Markup the bid does not carry: what else the ad does is known once it is delivered.
    mutating func addUndelivered() {
        add(.rendered, .automatic, .rendered("once the markup is delivered and on screen"))
    }

    mutating func addHTML() {
        addDisplay(rendered: "when the creative's document has loaded")
        add(.click(assetID: nil), .user, .never("an HTML creative opens its own links: its click trackers are in its markup"))
    }

    mutating func addImage() {
        addDisplay(rendered: "when the image is on screen")
        addClick(assetID: nil, "when the user taps the image")
    }

    private mutating func addDisplay(rendered: String) {
        add(.rendered, .automatic, .rendered(rendered))
        add(.viewable(.mrc50), .automatic, .inView(percent: 50, seconds: 1, adIndex: nil))
        add(.viewable(.mrc100), .automatic, .inView(percent: 100, seconds: 1, adIndex: nil))
        addUnreportedAdcomEvents()
    }

    private mutating func addClick(assetID: Int?, _ when: String, aliases: [AdLifecycleEvent] = []) {
        add(.click(assetID: assetID), .user, ad.surface.opensClickThroughs ? .action(when) : .never(Self.noClickThroughs), aliases: aliases)
    }

    static let noClickThroughs = "a connected TV opens no click-throughs"
    private static let vendorEvent = "an exchange's own event type: the simulator does not know when it happens"

    /// AdCOM 1.0 "Event Types" 1–5 are the plan's; the rest are vendor-specific.
    private mutating func addUnreportedAdcomEvents() {
        let vendor = ad.candidate.adcomEvents.enumerated().filter { !(1...5).contains($0.element.type) }
        for (type, group) in Self.grouped(vendor, by: { $0.element.type }) {
            let requests = group.map { index, event in
                ExpectedEvent.Request(category: .event, template: event.url ?? event.script ?? "",
                                      source: "bid \(ad.candidate.id) › display › event[\(index)]", isScript: event.method == 2)
            }
            addUnreported("AdCOM event \(type)", requests, why: Self.vendorEvent)
        }
    }

    // MARK: Native

    mutating func addNative() {
        guard let native = ad.native else { return }
        addDisplay(rendered: "when the icon and the main image have loaded, 1 s after they show at the latest")
        let hasVideo = native.assets.contains { if case .video = $0.content { true } else { false } }
        add(.viewable(.video50), .automatic, hasVideo ? .inView(percent: 50, seconds: 2, adIndex: 0) : .never("the ad has no video asset"))
        if ad.vast != nil { addVAST(isBidVAST: false) }
        let unlinked = native.assets.filter { $0.link == nil }.prefix(ExpectedEvents.Limits.nativeAssets)
        addClick(assetID: nil, "when the user taps the ad", aliases: unlinked.map { .click(assetID: $0.id) })
        let linked = native.assets.filter { $0.link != nil }
        for asset in linked.prefix(ExpectedEvents.Limits.nativeAssets) {
            addClick(assetID: asset.id, "when the user taps asset \(asset.id)")
        }
        omit(linked.count - ExpectedEvents.Limits.nativeAssets)
        addUnreportedNativeEvents(native)
    }

    /// Native 1.2 §7.6 event types 1–4 are the plan's; 555 is Open Measurement's; the other 500+ are exchange-specific.
    private mutating func addUnreportedNativeEvents(_ native: NativeAd) {
        let other = native.eventTrackers.enumerated().filter { !(1...4).contains($0.element.event) }
        for (type, group) in Self.grouped(other, by: { $0.element.event }) {
            let requests = group.map { index, tracker in
                ExpectedEvent.Request(category: tracker.isOMIDVerification ? .verification : .event, template: tracker.url,
                                      source: "bid \(ad.candidate.id) › native › eventtrackers[\(index)]", isScript: tracker.method == 2)
            }
            let isOM = type == OpenMeasurement.nativeEvent
            addUnreported("Native event \(type)", requests, why: isOM ? "an Open Measurement script: run in Real mode, no event of the ad" : Self.vendorEvent)
        }
    }

    /// `values` by `key`, in order of first appearance.
    private static func grouped<Value>(_ values: [Value], by key: (Value) -> Int) -> [(key: Int, values: [Value])] {
        var order: [Int] = []
        var groups: [Int: [Value]] = [:]
        for value in values {
            let group = key(value)
            if groups[group] == nil { order.append(group) }
            groups[group, default: []].append(value)
        }
        return order.prefix(ExpectedEvents.Limits.eventsPerAd).map { ($0, groups[$0] ?? []) }
    }
}
