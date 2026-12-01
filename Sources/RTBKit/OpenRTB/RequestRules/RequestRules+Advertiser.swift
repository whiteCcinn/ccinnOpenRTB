import Foundation

/// Categories, advertisers, apps, creative attributes and languages.
extension RequestRules {
    static func category(_ code: String) -> String {
        code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    /// A store id as lists write it: without case, and an App Store id without its `id`.
    static func app(_ bundle: String) -> String {
        let id = bundle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard id.hasPrefix("id"), id.count > 2, id.dropFirst(2).allSatisfy({ $0.isASCII && $0.isNumber }) else { return id }
        return String(id.dropFirst(2))
    }

    func checkAdvertiser(_ bid: BidUnderTest, impression: BidRequestSummary.Impression?, log: inout IssueLog) {
        checkCategories(bid, log: &log)
        checkDomains(bid, log: &log)
        if let blocked = terms.blockedApps, let bundle = bid.candidate.bundle, blockedApps.contains(Self.app(bundle)) {
            log.drops(.appBlocked, "App \(Self.quote(bundle)) is blocked \(Self.source(blocked.path)).", at: bid.places.bundle)
        }
        checkAttributes(bid, impression: impression, log: &log)
        checkLanguage(bid, log: &log)
    }

    // MARK: Categories

    /// OpenRTB 2.6 §3.2.1 `bcat` / `acat` with `cattax`, §4.2.3 `cat` with `cattax`: "If no cattax field is supplied IAB
    /// Content Category Taxonomy 1.0 is assumed."
    private func checkCategories(_ bid: BidUnderTest, log: inout IssueLog) {
        let declared = bid.candidate.declared
        guard !declared.categories.isEmpty, let lists = terms.blockedCategories ?? terms.allowedCategories else { return }
        let taxonomy = terms.categoryTaxonomy ?? 1
        let bidTaxonomy = declared.categoryTaxonomy ?? 1
        guard taxonomy == bidTaxonomy else {
            log.notes(.categoryTaxonomy,
                      "The bid's categories are from taxonomy \(bidTaxonomy) and the request's from \(taxonomy) \(Self.source(lists.path)): "
                          + "the exchange has to map them.",
                      at: declared.categoryTaxonomy == nil ? bid.places.categories : bid.places.categoryTaxonomy)
            return
        }
        if let blocked = terms.blockedCategories {
            let hits = declared.categories.filter { Self.entry(covering: $0, in: blockedCategories, taxonomy: taxonomy) != nil }
            if !hits.isEmpty {
                log.drops(.categoryBlocked, "\(describe(hits, taxonomy: taxonomy)) blocked \(Self.source(blocked.path)).", at: bid.places.categories)
            }
        }
        if let allowed = terms.allowedCategories {
            let others = declared.categories.filter { Self.entry(covering: $0, in: allowedCategories, taxonomy: taxonomy) == nil }
            if !others.isEmpty {
                log.drops(.categoryNotAllowed, "\(Self.list(others)): not in the categories allowed \(Self.source(allowed.path)).", at: bid.places.categories)
            }
        }
    }

    /// "Category IAB25-3 (in IAB25) is".
    private func describe(_ hits: [String], taxonomy: Int) -> String {
        let names = hits.map { code -> String in
            guard let entry = Self.entry(covering: code, in: blockedCategories, taxonomy: taxonomy), entry != Self.category(code) else { return code }
            return "\(code) (in \(entry))"
        }
        return (hits.count == 1 ? "Category " : "Categories ") + Self.list(names) + (hits.count == 1 ? " is" : " are")
    }

    /// The list's entry for a category: itself, or in taxonomy 1.0, whose codes say so, its tier 1 (`IAB25` of `IAB25-3`).
    private static func entry(covering code: String, in list: Set<String>, taxonomy: Int) -> String? {
        let code = category(code)
        if list.contains(code) { return code }
        guard taxonomy == 1, code.hasPrefix("IAB"), let dash = code.firstIndex(of: "-") else { return nil }
        let parent = String(code[..<dash])
        return list.contains(parent) ? parent : nil
    }

    // MARK: Advertisers

    /// OpenRTB 2.6 §3.2.1 `badv`: "Block list of advertisers by their domains"; §4.2.3 `adomain`: "Advertiser domain for
    /// block list checking".
    private func checkDomains(_ bid: BidUnderTest, log: inout IssueLog) {
        guard let blocked = terms.blockedAdvertisers else { return }
        let domains = bid.candidate.advertiserDomains.filter { !AdvertiserDomains.host($0).isEmpty }
        guard !domains.isEmpty else {
            log.notes(.advertiserMissing, "The request blocks advertisers \(Self.source(blocked.path)), and the bid has no `adomain` to check.",
                      at: bid.places.advertisers)
            return
        }
        let hits = domains.filter { blockedAdvertisers.entry(covering: $0) != nil }
        if !hits.isEmpty {
            let names = hits.map { domain -> String in
                guard let entry = blockedAdvertisers.entry(covering: domain), entry != AdvertiserDomains.host(domain) else { return domain }
                return "\(domain) (of \(entry))"
            }
            log.drops(.advertiserBlocked, "\(Self.list(names)) \(hits.count == 1 ? "is" : "are") blocked \(Self.source(blocked.path)).",
                      at: bid.places.advertisers)
        } else if let relative = domains.first(where: blockedAdvertisers.hasRelative) {
            log.notes(.advertiserRelated, "\(Self.quote(relative)) is of the same site as a blocked advertiser \(Self.source(blocked.path)).",
                      at: bid.places.advertisers)
        }
    }

    // MARK: Attributes and languages

    /// `battr` of the impression's media object (AdCOM `restrictions.battr`), and the bid's `attr`.
    private func checkAttributes(_ bid: BidUnderTest, impression: BidRequestSummary.Impression?, log: inout IssueLog) {
        let attributes = bid.candidate.declared.attributes
        guard !attributes.isEmpty,
              let blocked = impression?.terms.blockedAttributes(for: bid.candidate.format) ?? terms.blockedAttributes else { return }
        let list = Set(blocked.value)
        let hits = attributes.filter(list.contains)
        guard !hits.isEmpty else { return }
        log.drops(.attributeBlocked,
                  "Creative attribute\(hits.count == 1 ? "" : "s") \(Self.list(hits, named: AdCOMNames.attribute)) blocked \(Self.source(blocked.path)).",
                  at: bid.places.attributes)
    }

    /// OpenRTB 2.6 §3.2.1 `wlang` / `wlangb`: "Allowed list of languages for creatives"; a tag covers its regions and scripts.
    private func checkLanguage(_ bid: BidUnderTest, log: inout IssueLog) {
        let declared = bid.candidate.declared
        let pairs = [(declared.language, terms.allowedLanguages, bid.places.language),
                     (declared.languageTag, terms.allowedLanguageTags, bid.places.languageTag)]
        for case let (language?, allowed?, place) in pairs {
            let tag = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let isAllowed = allowed.value.contains { entry in
                let entry = entry.lowercased()
                return tag == entry || tag.hasPrefix(entry + "-")
            }
            if !isAllowed {
                log.drops(.languageNotAllowed, "The creative is in \(Self.quote(language)); the request accepts \(Self.list(allowed.value)) \(Self.source(allowed.path)).",
                          at: place)
            }
        }
    }
}
