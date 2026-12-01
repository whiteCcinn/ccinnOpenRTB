import RTBKit

/// The trackers of one VAST ad, as rows of the Inspector: of a resolved ad (its wrappers' included), or of a document that
/// was not resolved yet.
struct InspectorVASTTrackers {
    var impressions: [String]
    var events: [VASTTracking]
    var clicks: [String]
    var errors: [String]
    var viewable: VASTViewableImpression
    var verifications: [VASTVerification]

    func nodes(adIndex: Int?) -> [InspectorNode] {
        func list(_ title: String, _ urls: [String], symbol: String, id: String) -> [InspectorNode] {
            urls.enumerated().map { InspectorNode.tracker(title, $0.element, symbol: symbol, id: "\(id)-\($0.offset)", adIndex: adIndex) }
        }
        var rows = list("Impression", impressions, symbol: "eye", id: "imp")
        rows += events.enumerated().map {
            InspectorNode.tracker("Tracking \($0.element.event.label)", $0.element.url, symbol: "play.circle", id: "trk-\($0.offset)", adIndex: adIndex,
                                  event: $0.element.event)
        }
        rows += list("ClickTracking", clicks, symbol: "cursorarrow.click", id: "clk")
        rows += list("Error", errors, symbol: "exclamationmark.triangle", id: "err")
        let views = list("Viewable", viewable.viewable, symbol: "eye.circle", id: "viewable")
            + list("NotViewable", viewable.notViewable, symbol: "eye.slash", id: "notViewable")
            + list("ViewUndetermined", viewable.viewUndetermined, symbol: "questionmark.circle", id: "viewUndetermined")
        if !views.isEmpty {
            rows.append(InspectorNode("ViewableImpression", detail: "\(views.count) URL\(views.count == 1 ? "" : "s")", symbol: "eye.circle", opensByItself: true,
                                      children: views))
        }
        rows += verifications.enumerated().map { index, verification in
            InspectorNode("Verification \(verification.vendor ?? "")", detail: InspectorTree.verificationDetail(verification), symbol: "checkmark.seal",
                          id: "ver-\(index)", tracker: verification.javaScriptResource.map { InspectorTracker(template: $0, adIndex: adIndex) },
                          children: list("verificationNotExecuted", verification.trackingEvents.map(\.url), symbol: "exclamationmark.triangle", id: "vne"))
        }
        return rows
    }
}

extension InspectorVASTTrackers {
    init(_ inline: VASTInline) {
        let linears = inline.creatives.compactMap(\.linear)
        self.init(impressions: inline.impressions, events: linears.flatMap(\.trackingEvents), clicks: linears.flatMap(\.clickTrackings), errors: inline.errors,
                  viewable: inline.viewableImpression ?? VASTViewableImpression(), verifications: inline.verifications)
    }

    init(_ wrapper: VASTWrapper) {
        let linears = wrapper.creatives.compactMap(\.linear)
        self.init(impressions: wrapper.impressions, events: linears.flatMap(\.trackingEvents), clicks: linears.flatMap(\.clickTrackings), errors: wrapper.errors,
                  viewable: wrapper.viewableImpression ?? VASTViewableImpression(), verifications: wrapper.verifications)
    }
}

extension InspectorNode {
    mutating func add(_ nodes: [InspectorNode]) {
        guard !nodes.isEmpty else { return }
        children = (children ?? []) + nodes
    }

    /// Trackers listed elsewhere too: no row of them twice.
    mutating func withoutTrackers() {
        tracker = nil
        guard var rows = children else { return }
        for index in rows.indices { rows[index].withoutTrackers() }
        children = rows
    }
}
