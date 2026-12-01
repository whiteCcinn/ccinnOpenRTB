import Foundation
import RTBKit

/// One row of the Inspector outline.
struct InspectorNode: Identifiable, Hashable, Sendable {
    /// Unique among siblings and stable across rebuilds (a path of titles), so expansion survives edits.
    var id: String
    var title: String
    var detail: String?
    var symbol: String
    /// The tracker the row is, if it is one.
    var tracker: InspectorTracker?
    /// Open until the user closes it: the bid, and what leads to its trackers.
    var opensByItself: Bool
    var children: [InspectorNode]?

    init(_ title: String, detail: String? = nil, symbol: String = "circle.fill", id: String? = nil, tracker: InspectorTracker? = nil,
         opensByItself: Bool = false, children: [InspectorNode]? = nil) {
        self.id = id ?? title
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.tracker = tracker
        self.opensByItself = opensByItself
        self.children = children.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// A tracker's row: its URL is the detail.
    static func tracker(_ title: String, _ url: String, symbol: String, id: String? = nil, adIndex: Int? = nil, event: VASTEvent? = nil,
                        prefix: String = "") -> InspectorNode {
        InspectorNode(title, detail: prefix + url, symbol: symbol, id: id, tracker: InspectorTracker(template: url, adIndex: adIndex, event: event))
    }
}

/// The Inspector's outline of one bid (pure): bid → markup → Native assets / VAST chain → creatives → trackers.
enum InspectorTree {
    static func build(candidate: AdCandidate, native: NativeAd?, vastDocument: VASTDocument?, resolved: ResolvedVAST?,
                      request: BidRequestSummary? = nil) -> [InspectorNode] {
        var nodes = [bidNode(candidate), auctionNode(candidate), bannerNode(candidate)].compactMap { $0 }
        if let native { nodes.append(nativeNode(native)) }
        if let resolved {
            nodes.append(resolvedNode(resolved))
        } else if let vastDocument {
            nodes.append(documentNode(vastDocument, id: "vast", title: "VAST \(vastDocument.version ?? "")".trimmingCharacters(in: .whitespaces)))
        }
        nodes += InspectorExtensions.nodes(candidate: candidate, request: request)
        return uniquified(nodes, parent: "")
    }

    // MARK: Bid

    private static func bidNode(_ candidate: AdCandidate) -> InspectorNode {
        var fields: [InspectorNode] = [
            field("bid.id", candidate.bidID),
            field("impid", candidate.impID),
            field("seat", candidate.seat),
            field("price", "\(InputSummary.price(candidate.price)) \(candidate.currency)"),
            field("dealid", candidate.dealID),
            field("adid", candidate.adID),
            field("crid", candidate.creativeID),
            field("cid", candidate.campaignID),
            field("adomain", candidate.advertiserDomains.isEmpty ? nil : candidate.advertiserDomains.joined(separator: ", ")),
            field("bundle", candidate.bundle),
            field("size", candidate.size.map { "\($0.width)×\($0.height)" }),
            field("format", InputSummary.formatTitle(candidate.format) + (candidate.markupType.map { " (mtype \($0))" } ?? "")),
            field("exp", candidate.expirySeconds.map { "\($0) s" }),
            field("cat", candidate.declared.categories.joined(separator: ", ")),
            field("attr", candidate.declared.attributes.map(String.init).joined(separator: ", ")),
        ].compactMap { $0 }
        fields.append(InspectorNode("markup", detail: markupSummary(candidate), symbol: "doc.text"))
        if let markupURL = candidate.markupURL { fields.append(InspectorNode("display.curl", detail: markupURL, symbol: "link")) }
        if !candidate.customMacros.isEmpty {
            fields.append(InspectorNode("bid.macro", detail: "\(candidate.customMacros.count)", symbol: "curlybraces",
                                        children: candidate.customMacros.sorted { $0.key < $1.key }.map {
                                            InspectorNode($0.key, detail: $0.value, symbol: "curlybraces")
                                        }))
        }
        return InspectorNode("Bid \(candidate.id)", detail: InputSummary.title(of: candidate), symbol: "dollarsign.circle", id: "bid",
                             opensByItself: true, children: fields)
    }

    static func markupSummary(_ candidate: AdCandidate) -> String {
        switch candidate.markup {
        case let .html(html): "HTML · \(byteCount(html))"
        case let .image(banner): "Image banner · \(banner.imageURL)"
        case let .native(json): "Native JSON · \(byteCount(json))"
        case let .vast(.xml(xml)): "VAST XML · \(byteCount(xml))"
        case let .vast(.url(url)): "VAST tag · \(url)"
        case .none: candidate.markupURL != nil ? "By reference (display.curl)" : "Delivered by the win notice (nurl)"
        }
    }

    private static func auctionNode(_ candidate: AdCandidate) -> InspectorNode? {
        var children = [
            candidate.winURL.map { InspectorNode.tracker("win (nurl / purl)", $0, symbol: "trophy") },
            candidate.billingURL.map { InspectorNode.tracker("billing (burl)", $0, symbol: "dollarsign.circle") },
            candidate.lossURL.map { InspectorNode.tracker("loss (lurl)", $0, symbol: "xmark.circle") },
        ].compactMap { $0 }
        for (index, event) in candidate.adcomEvents.enumerated() {
            let method = event.method == 2 ? "JavaScript" : "image"
            children.append(InspectorNode("AdCOM event \(event.type) · \(adcomEventName(event.type))", detail: (event.url ?? event.script).map { "\(method) · \($0)" },
                                          symbol: "eye", id: "adcom-\(index)", tracker: (event.url ?? event.script).map { InspectorTracker(template: $0) }))
        }
        guard !children.isEmpty else { return nil }
        return InspectorNode("Auction notices and events", detail: "\(children.count)", symbol: "bell", id: "auction", opensByItself: true,
                             children: children)
    }

    /// AdCOM 1.0 event types.
    static func adcomEventName(_ type: Int) -> String {
        switch type {
        case 1: "loaded"
        case 2: "impression"
        case 3: "viewable MRC 50"
        case 4: "viewable MRC 100"
        case 5: "viewable video 50"
        default: type >= 500 ? "vendor-specific" : "unknown"
        }
    }

    /// An image banner (OpenRTB 3.0 `display.banner`): its link and click trackers are the bid's own.
    private static func bannerNode(_ candidate: AdCandidate) -> InspectorNode? {
        guard case let .image(banner) = candidate.markup else { return nil }
        return InspectorNode("Image banner", detail: banner.imageURL, symbol: "photo", id: "banner", opensByItself: true,
                             children: banner.link.map { [InspectorNode("link", detail: $0.url, symbol: "link", opensByItself: true, children: clickTrackers($0))] })
    }

    // MARK: Native

    private static func nativeNode(_ native: NativeAd) -> InspectorNode {
        var children = native.assets.map(assetNode)
        children.append(InspectorNode("link", detail: native.link.url, symbol: "link", opensByItself: true, children: clickTrackers(native.link)))
        children += native.impressionTrackers.enumerated().map {
            InspectorNode.tracker("imptracker", $0.element, symbol: "eye", id: "imp-\($0.offset)")
        }
        children += native.eventTrackers.enumerated().map {
            let vendor = $0.element.isOMIDVerification ? ($0.element.vendorKey.map { "vendor \($0) · " } ?? "") : ""
            return InspectorNode.tracker("eventtracker \($0.element.event) · \(nativeEventName($0.element.event))", $0.element.url, symbol: "eye.circle",
                                         id: "evt-\($0.offset)", prefix: ($0.element.method == 2 ? "JavaScript · " : "image · ") + vendor)
        }
        if let script = native.jsTracker { children.append(InspectorNode.tracker("jstracker", script, symbol: "curlybraces")) }
        if let privacy = native.privacyURL { children.append(InspectorNode("privacy", detail: privacy, symbol: "hand.raised")) }
        if let url = native.assetsURL { children.append(InspectorNode("assetsurl", detail: url, symbol: "arrow.down.doc")) }
        if let url = native.dcoURL { children.append(InspectorNode("dcourl", detail: url, symbol: "arrow.down.doc")) }
        return InspectorNode("Native \(native.version ?? "")".trimmingCharacters(in: .whitespaces),
                             detail: "\(native.assets.count) assets" + (native.wrapped ? " · wrapped" : ""), symbol: "rectangle.grid.1x2",
                             id: "native", opensByItself: true, children: children)
    }

    private static func clickTrackers(_ link: AdLink) -> [InspectorNode] {
        link.clickTrackers.enumerated().map { InspectorNode.tracker("clicktracker", $0.element, symbol: "cursorarrow.click", id: "click-\($0.offset)") }
    }

    private static func assetNode(_ asset: NativeAsset) -> InspectorNode {
        let (kind, detail): (String, String) = switch asset.content {
        case let .title(text): ("title", text)
        case let .image(url, width, height, type):
            ("image" + (type.map { " (\(imageTypeName($0)))" } ?? ""), [width.flatMap { w in height.map { "\(w)×\($0)" } }, url].compactMap { $0 }
                .joined(separator: " · "))
        case let .video(tag): ("video", "VAST tag · \(byteCount(tag))")
        case let .data(value, label, type): ("data" + (type.map { " (\(String(describing: $0)))" } ?? ""), [label, value].compactMap { $0 }
                .joined(separator: ": "))
        }
        let source = asset.typeSource == .response ? "" : " · type from \(asset.typeSource.rawValue)"
        return InspectorNode("asset \(asset.id) · \(kind)" + (asset.required ? " · required" : "") + source, detail: detail, symbol: "square.on.square",
                             id: "asset-\(asset.id)",
                             children: asset.link.map { link in
                                 [InspectorNode("link", detail: link.url, symbol: "link", opensByItself: true, children: clickTrackers(link))]
                             })
    }

    private static func imageTypeName(_ type: NativeImageType) -> String {
        switch type {
        case .icon: "icon"
        case .logo: "logo"
        case .main: "main"
        }
    }

    /// Native 1.2 event types.
    /// What an OM player does with a VAST verification: runs an `omid` JavaScriptResource (Open Measurement on), reports
    /// any other with `verificationNotExecuted`.
    static func verificationDetail(_ verification: VASTVerification) -> String {
        guard let script = verification.javaScriptResource else { return "no JavaScriptResource: verificationNotExecuted (reason 2)" }
        if verification.runsWithOpenMeasurement { return "omid · runs with Open Measurement · " + script }
        let framework = verification.apiFramework.map { "apiFramework \($0)" } ?? "no apiFramework"
        return framework + " · not OMID: verificationNotExecuted (reason 2) · " + script
    }

    static func nativeEventName(_ type: Int) -> String {
        switch type {
        case 1: "impression"
        case 2: "viewable MRC 50"
        case 3: "viewable MRC 100"
        case 4: "viewable video 50"
        case OpenMeasurement.nativeEvent: "OMID verification script"
        default: type >= 500 ? "exchange-specific" : "unknown"
        }
    }

    // MARK: VAST

    private static func resolvedNode(_ vast: ResolvedVAST) -> InspectorNode {
        let chain = vast.chain.enumerated().map { index, hop in
            InspectorNode("hop \(index + 1) · " + (hop.url == nil ? "in the bid" : "fetched"),
                          detail: [hop.url, hop.error.map { "error \($0.rawValue) \($0.title)" }].compactMap { $0 }.joined(separator: " · "),
                          symbol: hop.error == nil ? "arrow.down.circle" : "exclamationmark.triangle", id: "hop-\(index)",
                          children: hop.document.map { [documentNode($0, id: "doc", title: "VAST \($0.version ?? "")", isResolved: true)] })
        }
        var children = [InspectorNode("Wrapper chain", detail: "\(vast.chain.count) document(s)", symbol: "link", id: "chain", children: chain)]
        children += vast.ads.enumerated().map { index, ad in
            let trackers = InspectorVASTTrackers(impressions: ad.impressions, events: ad.trackingEvents, clicks: ad.clickTrackings, errors: ad.errors,
                                                 viewable: ad.viewableImpression, verifications: ad.verifications)
            return InspectorNode("Ad \(index + 1)" + (ad.sequence.map { " · sequence \($0)" } ?? ""),
                                 detail: [ad.inline.adSystem, ad.inline.adTitle].compactMap { $0 }.joined(separator: " · "), symbol: "film",
                                 id: "ad-\(index)", opensByItself: true,
                                 children: [inlineNode(ad.inline, id: "inline")] + trackers.nodes(adIndex: index))
        }
        children += vast.adFailures.enumerated().map {
            InspectorNode("Failed slot · error \($0.element.code.rawValue)", detail: $0.element.code.title, symbol: "exclamationmark.triangle",
                          id: "fail-\($0.offset)")
        }
        let failure = vast.failure.map { " · error \($0.rawValue) \($0.title)" } ?? ""
        return InspectorNode("VAST (resolved)", detail: "\(vast.ads.count) ad(s)" + failure, symbol: "play.rectangle", id: "vast", opensByItself: true, children: children)
    }

    /// - Parameter isResolved: a document of a wrapper chain: its trackers are the resolved ads' (listed there, once).
    private static func documentNode(_ document: VASTDocument, id: String, title: String, isResolved: Bool = false) -> InspectorNode {
        let ads = document.ads.enumerated().map { index, ad -> InspectorNode in
            switch ad.body {
            case let .inline(inline):
                var node = inlineNode(inline, id: "ad-\(index)", sequence: ad.sequence)
                if !isResolved { node.add(InspectorVASTTrackers(inline).nodes(adIndex: nil)) }
                node.opensByItself = !isResolved
                return node
            case let .wrapper(wrapper):
                var trackers = InspectorVASTTrackers(wrapper).nodes(adIndex: nil)
                if isResolved { for tracker in trackers.indices { trackers[tracker].withoutTrackers() } }
                return InspectorNode("Wrapper" + (ad.sequence.map { " · sequence \($0)" } ?? ""), detail: wrapper.adTagURI, symbol: "arrow.turn.down.right",
                                     id: "ad-\(index)", opensByItself: !isResolved, children: trackers)
            }
        }
        return InspectorNode(title, detail: "\(document.ads.count) ad(s)", symbol: "play.rectangle", id: id, opensByItself: !isResolved, children: ads)
    }

    private static func inlineNode(_ inline: VASTInline, id: String, sequence: Int? = nil) -> InspectorNode {
        let creatives = inline.creatives.enumerated().map { index, creative -> InspectorNode in
            var rows: [InspectorNode] = []
            if let linear = creative.linear {
                rows += linear.mediaFiles.enumerated().map { offset, file in
                    let size = file.width.flatMap { w in file.height.map { "\(w)×\($0)" } }
                    let info = [file.type, size, file.bitrate.map { "\($0) kbps" }, file.apiFramework].compactMap { $0 }.joined(separator: " · ")
                    return InspectorNode("MediaFile · \(info)", detail: file.url, symbol: "film.stack", id: "media-\(offset)")
                }
                if let click = linear.clickThrough { rows.append(InspectorNode("ClickThrough", detail: click, symbol: "arrow.up.forward.app")) }
            }
            rows += creative.companions.enumerated().map { offset, companion in
                InspectorNode("Companion \(companion.width ?? 0)×\(companion.height ?? 0)", detail: companion.clickThrough, symbol: "rectangle.on.rectangle",
                              id: "companion-\(offset)")
            }
            let kind = creative.linear.map { linear in "Linear" + (linear.duration.map { " · \(Format.duration(seconds: $0))" } ?? "") }
                ?? (creative.hasNonLinear ? "NonLinear" : "Companions")
            let skip = creative.linear?.skipOffset.map { _ in " · skippable" } ?? ""
            return InspectorNode("Creative \(index + 1) · \(kind)\(skip)", symbol: "rectangle.stack", id: "creative-\(index)", children: rows)
        }
        return InspectorNode("InLine" + (sequence.map { " · sequence \($0)" } ?? ""),
                             detail: [inline.adSystem, inline.adTitle].compactMap { $0 }.joined(separator: " · "), symbol: "film", id: id,
                             children: creatives)
    }

    // MARK: Helpers

    private static func field(_ name: String, _ value: String?) -> InspectorNode? {
        guard let value, !value.isEmpty else { return nil }
        return InspectorNode(name, detail: value, symbol: "smallcircle.filled.circle")
    }

    static func byteCount(_ text: String) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(text.utf8.count), countStyle: .file)
    }

    /// Makes every id unique and path-based (`bid/price`), so `List` never sees duplicates.
    private static func uniquified(_ nodes: [InspectorNode], parent: String) -> [InspectorNode] {
        var seen: [String: Int] = [:]
        return nodes.map { node in
            var node = node
            let count = seen[node.id, default: 0]
            seen[node.id] = count + 1
            node.id = parent + "/" + node.id + (count > 0 ? "#\(count)" : "")
            node.children = node.children.map { uniquified($0, parent: node.id) }
            return node
        }
    }
}
