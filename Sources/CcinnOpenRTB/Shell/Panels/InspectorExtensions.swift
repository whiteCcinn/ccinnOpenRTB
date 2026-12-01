import Foundation
import RTBKit

/// The Inspector's extensions (pure): `bid.ext`, `seatbid.ext` and the request's `imp.ext` as they are, bounded, and the
/// DSA information of both sides in words.
enum InspectorExtensions {
    static func nodes(candidate: AdCandidate, request: BidRequestSummary?) -> [InspectorNode] {
        let impression = request.flatMap { request in request.impressions.first { $0.id == candidate.impID } }
        let extensions = [
            candidate.ext.map { node("bid.ext", $0) },
            candidate.declared.seatExt.map { node("seatbid.ext", $0) },
            impression?.terms.ext.map { node("imp.ext (request)", $0) },
        ].compactMap { $0 }
        var nodes: [InspectorNode] = []
        if !extensions.isEmpty {
            nodes.append(InspectorNode("Extensions", detail: extensions.map(\.title).joined(separator: ", "), symbol: "puzzlepiece.extension", id: "ext",
                                       children: extensions))
        }
        if let dsa = dsaNode(request: request?.terms.dsa, bid: candidate.declared.dsa) { nodes.append(dsa) }
        return nodes
    }

    // MARK: JSON

    /// As much of an extension as anyone reads: an extension can be megabytes.
    enum Limits {
        static let members = 100
        static let nodes = 400
        static let depth = 12
        static let characters = 300
    }

    static func node(_ title: String, _ value: JSONValue) -> InspectorNode {
        var budget = Limits.nodes
        return node(title, value, depth: 0, budget: &budget)
    }

    private static func node(_ title: String, _ value: JSONValue, depth: Int, budget: inout Int) -> InspectorNode {
        budget -= 1
        let title = title.count > Limits.characters ? title.prefix(Limits.characters) + "…" : title
        switch value {
        case let .object(members):
            let keys = members.keys.sorted()
            let children = children(keys.map { ($0, members[$0] ?? .null) }, depth: depth, budget: &budget)
            return InspectorNode(title, detail: count(keys.count, "member"), symbol: "curlybraces", children: children)
        case let .array(elements):
            let children = children(elements.prefix(Limits.members + 1).enumerated().map { ("[\($0.offset)]", $0.element) }, depth: depth, budget: &budget,
                                    total: elements.count)
            return InspectorNode(title, detail: count(elements.count, "element"), symbol: "list.number", children: children)
        default:
            return InspectorNode(title, detail: text(of: value), symbol: "smallcircle.filled.circle")
        }
    }

    private static func children(_ members: [(String, JSONValue)], depth: Int, budget: inout Int, total: Int? = nil) -> [InspectorNode] {
        guard depth < Limits.depth else { return [InspectorNode("…", detail: "deeper than \(Limits.depth) levels", symbol: "ellipsis")] }
        var nodes: [InspectorNode] = []
        for (key, value) in members.prefix(Limits.members) {
            guard budget > 0 else { break }
            nodes.append(node(key, value, depth: depth + 1, budget: &budget))
        }
        let rest = (total ?? members.count) - nodes.count
        if rest > 0 { nodes.append(InspectorNode("…", detail: "\(rest) more", symbol: "ellipsis")) }
        return nodes
    }

    private static func text(of value: JSONValue) -> String {
        let text = if case let .string(string) = value { string } else { value.serialized() }
        return text.count > Limits.characters ? text.prefix(Limits.characters) + "…" : text
    }

    private static func count(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)" + (count == 1 ? "" : "s")
    }

    // MARK: DSA

    /// IAB Tech Lab OpenRTB community extension "DSA Transparency".
    private static func dsaNode(request: RequestDSA?, bid: BidDSA?) -> InspectorNode? {
        guard request != nil || bid != nil else { return nil }
        var children: [InspectorNode] = []
        if let request {
            let fields = [coded("dsarequired", request.required, required), coded("pubrender", request.publisherRender, publisherRender),
                          coded("datatopub", request.dataToPublisher, dataToPublisher)].compactMap { $0 } + transparency(request.transparency)
            children.append(InspectorNode("Request", detail: request.required.map(required), symbol: "arrow.up.doc", children: fields))
        }
        if let bid {
            let fields = [bid.behalf.map { leaf("behalf", "shown for " + $0) }, bid.paid.map { leaf("paid", "paid by " + $0) },
                          coded("adrender", bid.adRender, adRender)].compactMap { $0 } + transparency(bid.transparency)
            children.append(InspectorNode("Bid", detail: bid.behalf ?? bid.paid, symbol: "arrow.down.doc", children: fields))
        } else {
            children.append(InspectorNode("Bid", detail: "no ext.dsa", symbol: "arrow.down.doc"))
        }
        return InspectorNode("DSA", detail: "Digital Services Act transparency", symbol: "building.columns", id: "dsa", children: children)
    }

    private static func coded(_ name: String, _ value: Int?, _ meaning: (Int) -> String) -> InspectorNode? {
        value.map { leaf(name, "\($0) · \(meaning($0))") }
    }

    private static func leaf(_ name: String, _ detail: String) -> InspectorNode {
        InspectorNode(name, detail: String(detail.prefix(Limits.characters)), symbol: "smallcircle.filled.circle")
    }

    private static func transparency(_ parties: [DSATransparency]) -> [InspectorNode] {
        parties.enumerated().map { index, party in
            InspectorNode("transparency", detail: ([party.domain] + party.parameters.map(parameter)).joined(separator: " · "), symbol: "person.text.rectangle",
                          id: "transparency-\(index)")
        }
    }

    private static func required(_ code: Int) -> String {
        switch code {
        case 0: "not required"
        case 1: "supported"
        case 2: "required"
        case 3: "required, the publisher is an online platform"
        default: "unknown"
        }
    }

    private static func publisherRender(_ code: Int) -> String {
        switch code {
        case 0: "the publisher cannot render it"
        case 1: "the publisher could render it"
        case 2: "the publisher will render it"
        default: "unknown"
        }
    }

    private static func dataToPublisher(_ code: Int) -> String {
        switch code {
        case 0: "do not send transparency data"
        case 1: "transparency data is optional"
        case 2: "send transparency data"
        default: "unknown"
        }
    }

    private static func adRender(_ code: Int) -> String {
        switch code {
        case 0: "the buyer does not render it"
        case 1: "the buyer renders it"
        default: "unknown"
        }
    }

    private static func parameter(_ code: Int) -> String {
        switch code {
        case 1: "profiling"
        case 2: "basic advertising"
        case 3: "precise geolocation"
        default: "parameter \(code)"
        }
    }
}
