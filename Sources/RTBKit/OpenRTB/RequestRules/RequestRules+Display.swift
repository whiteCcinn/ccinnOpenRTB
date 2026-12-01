import Foundation

/// Banners, and the API frameworks of every format.
extension RequestRules {
    /// "API Frameworks": the MRAID versions.
    private static let mraid: Set<Int> = [3, 5, 6]
    private static let omid = 7

    // MARK: APIs

    /// OpenRTB 2.6 §4.2.3 `apis` (older `api`) and the impression's `api`: one in common is enough. A creative that uses
    /// only Open Measurement is still shown without it.
    func checkAPIs(_ bid: BidUnderTest, impression: BidRequestSummary.Impression, log: inout IssueLog) {
        guard let supported = impression.terms.apis(for: bid.candidate.format) else { return }
        let declared = bid.candidate.declared.apis
        if !declared.isEmpty, Set(declared).isDisjoint(with: supported.value) {
            let message = "The creative's API is \(Self.list(declared, named: AdCOMNames.api)); the impression supports "
                + "\(Self.list(supported.value, named: AdCOMNames.api)) \(Self.source(supported.path))."
            if Set(declared) == [Self.omid] {
                log.notes(.apiUnrequested, message, at: bid.places.apis)
            } else {
                log.drops(.apiUnrequested, message, at: bid.places.apis)
                return
            }
        }
        guard bid.candidate.format == .banner, case let .html(html) = bid.candidate.markup,
              Self.mraid.isDisjoint(with: supported.value) else { return }
        // An MRAID creative asks for `mraid.js` itself; one that only looks for `mraid` may do without it.
        if html.range(of: "mraid.js", options: .literal) != nil {
            log.drops(.mraidUnrequested, "The creative loads `mraid.js`; the impression supports \(Self.list(supported.value, named: AdCOMNames.api)), no MRAID "
                + "\(Self.source(supported.path)).", at: bid.places.markup)
        } else if html.range(of: "mraid.", options: .literal) != nil {
            log.notes(.mraidUnrequested, "The creative uses `mraid`; the impression supports \(Self.list(supported.value, named: AdCOMNames.api)), no MRAID "
                + "\(Self.source(supported.path)).", at: bid.places.markup)
        }
    }

    // MARK: Banner

    func checkBanner(_ bid: BidUnderTest, impression: BidRequestSummary.Impression, log: inout IssueLog) {
        guard let banner = impression.terms.banner else { return }
        checkSize(bid, banner: banner, isInterstitial: impression.isInterstitial, log: &log)
        checkMIME(bid, banner: banner, log: &log)
        checkSubtype(bid, banner: banner, log: &log)
        checkExpansion(bid, banner: banner, log: &log)
        if impression.secure { checkSecureMarkup(bid, at: impression.terms.securePath, log: &log) }
    }

    /// A creative smaller than a full-screen impression is often accepted, so there it is only noted.
    private func checkSize(_ bid: BidUnderTest, banner: BannerTerms, isInterstitial: Bool, log: inout IssueLog) {
        let declared = bid.candidate.declared
        guard let term = banner.sizes, !term.value.accepts(declared.size, ratio: declared.ratio) else { return }
        let size = declared.size.map { "\($0.width)×\($0.height)" } ?? declared.ratio.map { "\($0.width):\($0.height)" } ?? ""
        let message = "The creative is \(size); the impression accepts \(Self.list(term.value.names)) \(Self.source(term.path))."
        let fits = isInterstitial && declared.size.map { size in
            term.value.exact.contains { size.width <= $0.width && size.height <= $0.height }
        } == true
        if fits {
            log.notes(.sizeUnrequested, message, at: bid.places.width)
        } else {
            log.drops(.sizeUnrequested, message, at: bid.places.width)
        }
    }

    /// A 2.x bid does not give its MIME type, so only markup that no image type can be is noted.
    private func checkMIME(_ bid: BidUnderTest, banner: BannerTerms, log: inout IssueLog) {
        guard let accepted = banner.mimes else { return }
        let declared = bid.candidate.declared.mimes
        if !declared.isEmpty {
            checkDeclaredMIME(declared, accepted: accepted, at: bid.places.mime, log: &log)
        } else if case let .html(html) = bid.candidate.markup {
            let types = accepted.value.map(Self.mimeType)
            let acceptsMarkup = types.contains { $0.contains("html") || $0.contains("javascript") || $0.contains("ecmascript") }
            guard !acceptsMarkup, html.range(of: "<script", options: [.literal, .caseInsensitive]) != nil else { return }
            log.notes(.mimeUnrequested, "The creative is HTML with scripts; the impression accepts \(Self.list(accepted.value)) \(Self.source(accepted.path)).",
                      at: bid.places.markup)
        }
    }

    func checkDeclaredMIME(_ declared: [String], accepted: RequestTerm<[String]>, at place: JSONPointer, log: inout IssueLog) {
        let types = Set(accepted.value.map(Self.mimeType))
        guard types.isDisjoint(with: declared.map(Self.mimeType)) else { return }
        log.drops(.mimeUnrequested, "The creative is \(Self.list(declared)); the impression accepts \(Self.list(accepted.value)) \(Self.source(accepted.path)).",
                  at: place)
    }

    /// Without case and parameters; the two names of HLS and of JPEG and MP3 in use are one each.
    static func mimeType(_ text: String) -> String {
        let type = text.prefix { $0 != ";" }.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return switch type {
        case "application/vnd.apple.mpegurl", "application/mpegurl", "audio/mpegurl", "audio/x-mpegurl": "application/x-mpegurl"
        case "image/jpg": "image/jpeg"
        case "audio/mp3": "audio/mpeg"
        case "audio/x-m4a", "audio/m4a": "audio/mp4"
        default: type
        }
    }

    /// AdCOM `ctype`, declared or plain from the markup.
    private func checkSubtype(_ bid: BidUnderTest, banner: BannerTerms, log: inout IssueLog) {
        guard let accepted = banner.subtypes else { return }
        var subtype = bid.candidate.declared.displaySubtype
        if subtype == nil, case .image = bid.candidate.markup { subtype = 3 }
        guard let subtype, !accepted.value.contains(subtype) else { return }
        log.drops(.subtypeUnrequested, "The creative is \(Self.list([subtype], named: AdCOMNames.displaySubtype)); the placement accepts "
            + "\(Self.list(accepted.value, named: AdCOMNames.displaySubtype)) \(Self.source(accepted.path)).", at: bid.places.subtype)
    }

    /// `expdir` without 5 (full screen): MRAID's `expand()` opens the ad over the screen.
    private func checkExpansion(_ bid: BidUnderTest, banner: BannerTerms, log: inout IssueLog) {
        guard let directions = banner.expandDirections, !directions.value.contains(5), case let .html(html) = bid.candidate.markup,
              html.range(of: "mraid.expand(", options: .literal) != nil else { return }
        log.notes(.expandUnrequested, "The creative expands to the full screen (`mraid.expand`), which `expdir` does not list \(Self.source(directions.path)).",
                  at: bid.places.markup)
    }

    /// `imp.secure` 1 (OpenRTB 2.6 §3.2.4): "secure HTTPS URL creative assets and markup". What an HTML creative loads by
    /// plain HTTP, as far as its tags say.
    private func checkSecureMarkup(_ bid: BidUnderTest, at path: String, log: inout IssueLog) {
        guard case let .html(html) = bid.candidate.markup else { return }
        let insecure = ["src=\"http://", "src='http://", "src=http://"].contains { html.range(of: $0, options: [.literal, .caseInsensitive]) != nil }
        guard insecure else { return }
        log.drops(.insecureAsset, "The impression requires HTTPS \(Self.source(path)), and the creative loads something by plain HTTP (`src=\"http://…\"`).",
                  at: bid.places.markup)
    }
}

extension BannerSizes {
    /// Nothing stated by the bid breaks nothing.
    func accepts(_ size: AdSize?, ratio: AdSize?) -> Bool {
        if acceptsAny || (size == nil && ratio == nil) { return true }
        if let size {
            if exact.contains(size) || range?.contains(size) == true { return true }
            if ratios.contains(where: { $0.accepts(size) }) { return true }
        }
        if let ratio { return ratios.contains { $0.isSame(as: ratio) } }
        return false
    }

    var names: [String] {
        var names: [String] = []
        for size in exact where !names.contains("\(size.width)×\(size.height)") {
            names.append("\(size.width)×\(size.height)")
            if names.count > 8 { break }
        }
        names += ratios.prefix(8).map { "\($0.width):\($0.height)" + ($0.minimumWidth > 0 ? " from \($0.minimumWidth) wide" : "") }
        if let range {
            let low = "\(range.minimumWidth.map(String.init) ?? "…")×\(range.minimumHeight.map(String.init) ?? "…")"
            let high = "\(range.maximumWidth.map(String.init) ?? "…")×\(range.maximumHeight.map(String.init) ?? "…")"
            names.append("\(low) to \(high)")
        }
        return names
    }
}

extension BannerSizes.Range {
    func contains(_ size: AdSize) -> Bool {
        (minimumWidth ?? 0) <= size.width && (minimumHeight ?? 0) <= size.height
            && size.width <= (maximumWidth ?? .max) && size.height <= (maximumHeight ?? .max)
    }
}

extension BannerSizes.Ratio {
    /// Of the ratio, to the pixel.
    func accepts(_ size: AdSize) -> Bool {
        guard size.width >= minimumWidth else { return false }
        return abs(Double(size.width) * Double(height) / Double(width) - Double(size.height)) < 1
    }

    func isSame(as ratio: AdSize) -> Bool {
        Double(width) * Double(ratio.height) == Double(ratio.width) * Double(height)
    }
}
