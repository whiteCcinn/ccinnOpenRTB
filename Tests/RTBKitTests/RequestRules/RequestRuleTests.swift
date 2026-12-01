import Foundation
import Testing
@testable import RTBKit

private typealias Case = RequestRuleCase

// Small functions, not `+` in the tables: a long literal of sums takes the type checker minutes.
private func html(_ members: String = "") -> String { join(RequestRuleCase.html, members) }
private func video(_ members: String = "") -> String { join(RequestRuleCase.vast, members) }
private func imp(_ members: String) -> String { join(RequestRuleCase.banner, members) }
private func w320(_ members: String = "") -> String { join(#""w":320,"h":50"#, members) }
private func at(_ member: String) -> String { "/seatbid/0/bid/0/" + member }
private func join(_ first: String, _ second: String) -> String { second.isEmpty ? first : first + "," + second }

@Suite("Request rules – the auction")
struct RequestRuleAuctionTests {
    static let seats: [RequestRuleCase] = [
        .drops(.seatBlocked, "in bseat", bid: html(), request: #""bseat":["x","s1"]"#, at: "/seatbid/0/seat", source: "/bseat"),
        .keeps(.seatBlocked, "another seat", bid: html(), request: #""bseat":["x"]"#),
        .keeps(.seatBlocked, "an empty bseat says nothing", bid: html(), request: #""bseat":[]"#),
        .keeps(.seatBlocked, "no bseat", bid: html()),
        .drops(.seatNotAllowed, "not in wseat", bid: html(), request: #""wseat":["x","y"]"#, at: "/seatbid/0/seat", source: "/wseat"),
        .keeps(.seatNotAllowed, "in wseat", bid: html(), request: #""wseat":["x","s1"]"#),
        .keeps(.seatNotAllowed, "an empty wseat says nothing", bid: html(), request: #""wseat":[]"#),
        .keeps(.seatNotAllowed, "no wseat", bid: html()),
    ]

    static let floors: [RequestRuleCase] = [
        .drops(.belowFloor, "below", bid: html(), imp: imp(#""bidfloor":1.51"#), at: at("price"), source: "/imp/0/bidfloor"),
        .keeps(.belowFloor, "at the floor", bid: html(), imp: imp(#""bidfloor":1.5,"bidfloorcur":"USD""#)),
        .keeps(.belowFloor, "above", bid: html(), imp: imp(#""bidfloor":0.2"#)),
        .keeps(.belowFloor, "0 is no floor", bid: html(), imp: imp(#""bidfloor":0"#)),
        .keeps(.belowFloor, "no floor", bid: html()),
        .notes(.floorCurrency, "another currency is not compared", bid: html(), imp: imp(#""bidfloor":9,"bidfloorcur":"JPY""#),
               at: at("price"), source: "/imp/0/bidfloor"),
        .keeps(.floorCurrency, "no floor, so no currency", bid: html(), imp: imp(#""bidfloorcur":"JPY""#)),
        .keeps(.floorCurrency, "the currency's case", bid: html(), imp: imp(#""bidfloor":1,"bidfloorcur":"usd""#)),
        .drops(.belowPodFloor, "15 s at 0.2 per second", bid: video(#""dur":15"#), imp: #""video":{"mincpmpersec":0.2}"#,
               at: at("price"), source: "/imp/0/video/mincpmpersec"),
        .keeps(.belowPodFloor, "15 s at 0.1 per second", bid: video(#""dur":15"#), imp: #""video":{"mincpmpersec":0.1}"#),
        .keeps(.belowPodFloor, "no dur", bid: video(), imp: #""video":{"mincpmpersec":9}"#),
        .keeps(.belowPodFloor, "another currency", bid: video(#""dur":15"#), imp: #""video":{"mincpmpersec":0.2},"bidfloorcur":"EUR""#),
        .drops(.belowPodFloor, "a deal it does not answer", bid: video(#""dur":15"#),
               imp: #""video":{"mincpmpersec":0.2},"pmp":{"deals":[{"id":"d1","bidfloor":1}]}"#, at: at("price"), source: "/imp/0/video/mincpmpersec"),
        .keeps(.belowPodFloor, "its deal's floor counts, not the pod's", bid: video(#""dur":15,"dealid":"d1""#),
               imp: #""video":{"mincpmpersec":0.2},"pmp":{"deals":[{"id":"d1","bidfloor":1}]}"#),
        .keeps(.belowPodFloor, "its deal has no floor", bid: video(#""dur":15,"dealid":"d1""#),
               imp: #""video":{"mincpmpersec":0.2},"pmp":{"deals":[{"id":"d1"}]}"#),
    ]

    private static func pmp(_ deal: String, isPrivate: Int = 0, more: String = "") -> String {
        join(deals(deal, isPrivate: isPrivate), more)
    }

    private static func deals(_ deal: String, isPrivate: Int) -> String {
        imp(#""pmp":{"private_auction":\#(isPrivate),"deals":[{"id":"other"},{"id":"d1"\#(deal)}]}"#)
    }

    static let deals: [RequestRuleCase] = [
        .drops(.dealUnknown, "not one of the deals", bid: html(#""dealid":"d9""#), imp: pmp(""), at: at("dealid"), source: "/imp/0/pmp/deals"),
        .notes(.dealUnknown, "no deals at all", bid: html(#""dealid":"d9""#), at: at("dealid"), source: "/imp/0"),
        .keeps(.dealUnknown, "offered", bid: html(#""dealid":"d1""#), imp: pmp("")),
        .keeps(.dealUnknown, "no deal", bid: html(), imp: pmp("")),
        .drops(.dealMissing, "a private auction", bid: html(), imp: pmp("", isPrivate: 1), at: at("dealid"), source: "/imp/0/pmp/private_auction"),
        .keeps(.dealMissing, "a private auction's deal", bid: html(#""dealid":"d1""#), imp: pmp("", isPrivate: 1)),
        .keeps(.dealMissing, "an open auction", bid: html(), imp: pmp("")),
        .drops(.belowDealFloor, "below the deal's floor", bid: html(#""dealid":"d1""#), imp: pmp(#","bidfloor":2"#), at: at("price"),
               source: "/imp/0/pmp/deals/1/bidfloor"),
        .keeps(.belowFloor, "the deal's floor counts, not the impression's", bid: html(#""dealid":"d1""#),
               imp: pmp(#","bidfloor":1"#, more: #""bidfloor":5"#)),
        .keeps(.belowDealFloor, "above the deal's floor", bid: html(#""dealid":"d1""#), imp: pmp(#","bidfloor":1"#)),
        .notes(.floorCurrency, "a deal's floor in another currency", bid: html(#""dealid":"d1""#), imp: pmp(#","bidfloor":1,"bidfloorcur":"EUR""#),
               at: at("price"), source: "/imp/0/pmp/deals/1/bidfloor"),
        .drops(.dealSeat, "another seat's deal", bid: html(#""dealid":"d1""#), imp: pmp(#","wseat":["s2"]"#), at: at("dealid"),
               source: "/imp/0/pmp/deals/1/wseat"),
        .keeps(.dealSeat, "the seat's deal", bid: html(#""dealid":"d1""#), imp: pmp(#","wseat":["s1"]"#)),
        .keeps(.dealSeat, "any seat's deal", bid: html(#""dealid":"d1""#), imp: pmp("")),
        .drops(.dealAdvertiser, "another advertiser's deal", bid: html(#""dealid":"d1","adomain":["brand.example"]"#),
               imp: pmp(#","wadomain":["other.example"]"#), at: at("adomain"), source: "/imp/0/pmp/deals/1/wadomain"),
        .notes(.dealAdvertiser, "no adomain", bid: html(#""dealid":"d1""#), imp: pmp(#","wadomain":["other.example"]"#),
               at: at("adomain"), source: "/imp/0/pmp/deals/1/wadomain"),
        .keeps(.dealAdvertiser, "the advertiser's deal", bid: html(#""dealid":"d1","adomain":["WWW.Brand.example"]"#),
               imp: pmp(#","wadomain":["brand.example"]"#)),
        .keeps(.dealAdvertiser, "its subdomain", bid: html(#""dealid":"d1","adomain":["brand.example"]"#),
               imp: pmp(#","wadomain":["shop.brand.example"]"#)),
    ]

    static let all: [RequestRuleCase] = [seats, floors, deals].flatMap { $0 }

    @Test(arguments: all)
    func rule(_ test: RequestRuleCase) {
        expect(test)
    }

    @Test func aSeatIsSaidOncePerSeatbid() {
        let bids = (1...3).map { #"{"id":"b\#($0)","impid":"\#($0)","price":1,"adm":"<div></div>"}"# }.joined(separator: ",")
        let imps = (1...3).map { #"{"id":"\#($0)","banner":{}}"# }.joined(separator: ",")
        let parsed = InputParser.parse(#"{"id":"r","seatbid":[{"seat":"s1","bid":[\#(bids)]}]}"#, request: #"{"id":"r","bseat":["s1"],"imp":[\#(imps)]}"#)
        #expect(parsed.issues.filter { $0.code == RequestRule.seatBlocked.rawValue }.count == 1)
    }

    @Test func severalBidsForOneImpressionAreNotedOnce() throws {
        func parse(_ impressions: [String], imp: String) -> [ValidationIssue] {
            let bids = impressions.enumerated().map { #"{"id":"b\#($0.offset)","impid":"\#($0.element)","price":1,"adm":"<div></div>"}"# }.joined(separator: ",")
            let parsed = InputParser.parse(#"{"id":"r","seatbid":[{"bid":[\#(bids)]}]}"#, request: #"{"id":"r","imp":[{"id":"1",\#(imp)},{"id":"2",\#(imp)}]}"#)
            return parsed.issues.filter { $0.code == RequestRule.impressionShared.rawValue }
        }
        let shared = parse(["1", "2", "1", "1"], imp: #""banner":{}"#)
        #expect(shared.map(\.path) == ["/seatbid/0/bid/2/impid"])
        #expect(shared.first?.severity == .info)
        #expect(shared.first?.message.contains("3 bids") == true)
        #expect(parse(["1", "2"], imp: #""banner":{}"#).isEmpty)
        // A dynamic pod takes several.
        #expect(parse(["1", "1"], imp: #""video":{"poddur":60}"#).isEmpty)
        #expect(parse(["1", "1"], imp: #""video":{"maxseq":3}"#).isEmpty)
        #expect(!parse(["1", "1"], imp: #""video":{"maxseq":1}"#).isEmpty)
    }

    @Test func nothingIsCheckedWithoutARequestOrAnImpression() {
        let response = Case.response(html(#""cat":["IAB25"],"attr":[1],"dealid":"x","adomain":["a.example"]"#))
        #expect(!InputParser.parse(response).issues.contains { RequestRule(issue: $0) != nil })
        let other = InputParser.parse(response, request: #"{"id":"r","imp":[{"id":"9","bidfloor":9,"banner":{"w":1,"h":1}}]}"#)
        #expect(other.issues.compactMap(RequestRule.init(issue:)) == [.impressionUnknown])
    }

    /// 8 for 15 s is below the pod's 1 per second, and above the 5 of the deal it answers.
    @Test func aDealsBidDoesNotAnswerThePodsFloor() {
        func dropped(_ deal: String) -> [RequestRule] {
            let response = #"{"id":"r","seatbid":[{"bid":[{"id":"b","impid":"1","price":8,"dur":15,\#(Case.vast)\#(deal)}]}]}"#
            let parsed = InputParser.parse(response, request: Case.request(#""video":{"mincpmpersec":1},"pmp":{"deals":[{"id":"d1","bidfloor":5}]}"#))
            return parsed.issues.filter { $0.severity == .warning }.compactMap(RequestRule.init(issue:))
        }
        #expect(dropped(#","dealid":"d1""#).isEmpty)
        #expect(dropped("") == [.belowPodFloor])
    }

    @Test func aPriceThatIsNoPriceIsNotComparedWithTheFloor() {
        for price in ["0", "-1"] {
            let response = #"{"id":"r","seatbid":[{"bid":[{"id":"b","impid":"1","price":\#(price),"adm":"<div></div>"}]}]}"#
            let parsed = InputParser.parse(response, request: Case.request(imp(#""bidfloor":2"#)))
            #expect(!parsed.issues.contains { $0.code == RequestRule.belowFloor.rawValue })
        }
    }
}

@Suite("Request rules – advertiser and labels")
struct RequestRuleAdvertiserTests {
    static let categories: [RequestRuleCase] = [
        .drops(.categoryBlocked, "in bcat", bid: html(#""cat":["IAB1","IAB25"]"#), request: #""bcat":["IAB25","IAB26"]"#, at: at("cat"), source: "/bcat"),
        .drops(.categoryBlocked, "its tier 1 is in bcat", bid: html(#""cat":["IAB25-3"]"#), request: #""bcat":["IAB25"]"#, at: at("cat"), source: "/bcat"),
        .drops(.categoryBlocked, "without case", bid: html(#""cat":["iab25"]"#), request: #""bcat":["IAB25"]"#, at: at("cat"), source: "/bcat"),
        .keeps(.categoryBlocked, "only a part of it is in bcat", bid: html(#""cat":["IAB25"]"#), request: #""bcat":["IAB25-3"]"#),
        .keeps(.categoryBlocked, "a longer code", bid: html(#""cat":["IAB250"]"#), request: #""bcat":["IAB25"]"#),
        .keeps(.categoryBlocked, "another category", bid: html(#""cat":["IAB1"]"#), request: #""bcat":["IAB25"]"#),
        .keeps(.categoryBlocked, "no cat", bid: html(), request: #""bcat":["IAB25"]"#),
        .keeps(.categoryBlocked, "no bcat", bid: html(#""cat":["IAB25"]"#)),
        .drops(.categoryBlocked, "one taxonomy, not 1.0", bid: html(#""cat":["552"],"cattax":7"#), request: #""bcat":["552"],"cattax":7"#,
               at: at("cat"), source: "/bcat"),
        .notes(.categoryTaxonomy, "the bid's taxonomy", bid: html(#""cat":["552"],"cattax":7"#), request: #""bcat":["552"]"#, at: at("cattax"),
               source: "/bcat"),
        .notes(.categoryTaxonomy, "the bid's default taxonomy", bid: html(#""cat":["IAB25"]"#), request: #""bcat":["IAB25"],"cattax":7"#,
               at: at("cat"), source: "/bcat"),
        .keeps(.categoryTaxonomy, "no categories to compare", bid: html(#""cattax":7"#), request: #""bcat":["IAB25"]"#),
        .drops(.categoryNotAllowed, "not in acat", bid: html(#""cat":["IAB3"]"#), request: #""acat":["IAB1"]"#, at: at("cat"), source: "/acat"),
        .keeps(.categoryNotAllowed, "in acat, by its tier 1", bid: html(#""cat":["IAB1-2"]"#), request: #""acat":["IAB1"]"#),
        .keeps(.categoryNotAllowed, "no acat", bid: html(#""cat":["IAB3"]"#)),
    ]

    static let advertisers: [RequestRuleCase] = [
        .drops(.advertiserBlocked, "in badv", bid: html(#""adomain":["brand.example"]"#), request: #""badv":["brand.example"]"#,
               at: at("adomain"), source: "/badv"),
        .drops(.advertiserBlocked, "without case, www. and scheme", bid: html(#""adomain":["https://WWW.Brand.Example/x"]"#),
               request: #""badv":["BRAND.example."]"#, at: at("adomain"), source: "/badv"),
        .drops(.advertiserBlocked, "a subdomain", bid: html(#""adomain":["shop.brand.co.uk"]"#), request: #""badv":["brand.co.uk"]"#,
               at: at("adomain"), source: "/badv"),
        .drops(.advertiserBlocked, "one of several, said once", bid: html(#""adomain":["ok.example","a.example","b.example"]"#),
               request: #""badv":["a.example","b.example"]"#, at: at("adomain"), source: "/badv"),
        .keeps(.advertiserBlocked, "a name that ends the same", bid: html(#""adomain":["notbrand.example"]"#), request: #""badv":["brand.example"]"#),
        .keeps(.advertiserBlocked, "a public suffix covers nobody", bid: html(#""adomain":["brand.co.uk"]"#), request: #""badv":["co.uk"]"#),
        .keeps(.advertiserBlocked, "no badv", bid: html(#""adomain":["brand.example"]"#)),
        .notes(.advertiserRelated, "another host of the site is blocked", bid: html(#""adomain":["brand.co.uk"]"#),
               request: #""badv":["shop.brand.co.uk"]"#, at: at("adomain"), source: "/badv"),
        .keeps(.advertiserRelated, "two sites of one suffix", bid: html(#""adomain":["other.co.uk"]"#), request: #""badv":["brand.co.uk"]"#),
        .notes(.advertiserMissing, "no adomain to check", bid: html(), request: #""badv":["brand.example"]"#, at: at("adomain"), source: "/badv"),
        .keeps(.advertiserMissing, "nothing to check it for", bid: html()),
        .drops(.appBlocked, "in bapp", bid: html(#""bundle":"com.Brand.app""#), request: #""bapp":["com.brand.app"]"#, at: at("bundle"), source: "/bapp"),
        .drops(.appBlocked, "an App Store id without its id", bid: html(#""bundle":"id123456""#), request: #""bapp":["123456"]"#,
               at: at("bundle"), source: "/bapp"),
        .keeps(.appBlocked, "another app", bid: html(#""bundle":"com.brand""#), request: #""bapp":["com.brand.app"]"#),
        .keeps(.appBlocked, "no bapp", bid: html(#""bundle":"com.brand.app""#)),
    ]

    static let labels: [RequestRuleCase] = [
        .drops(.attributeBlocked, "banner.battr", bid: html(#""attr":[2,8]"#), imp: #""banner":{"w":320,"h":50,"battr":[8,9]}"#, at: at("attr"),
               source: "/imp/0/banner/battr"),
        .drops(.attributeBlocked, "video.battr for a video", bid: video(#""attr":[16]"#),
               imp: #""banner":{"battr":[1]},"video":{"battr":[16]}"#, at: at("attr"), source: "/imp/0/video/battr"),
        .keeps(.attributeBlocked, "another format's battr", bid: video(#""attr":[16]"#), imp: #""banner":{"battr":[16]},"video":{}"#),
        .keeps(.attributeBlocked, "another attribute", bid: html(#""attr":[2]"#), imp: #""banner":{"w":320,"h":50,"battr":[8]}"#),
        .keeps(.attributeBlocked, "no battr", bid: html(#""attr":[8]"#)),
        .drops(.languageNotAllowed, "not in wlang", bid: html(#""language":"fr""#), request: #""wlang":["en","de"]"#, at: at("language"), source: "/wlang"),
        .keeps(.languageNotAllowed, "in wlang", bid: html(#""language":"EN""#), request: #""wlang":["en"]"#),
        .keeps(.languageNotAllowed, "no language", bid: html(), request: #""wlang":["en"]"#),
        .keeps(.languageNotAllowed, "no wlang", bid: html(#""language":"fr""#)),
        .drops(.languageNotAllowed, "not in wlangb", bid: html(#""langb":"zh-Hant""#), request: #""wlangb":["zh-Hans"]"#, at: at("langb"), source: "/wlangb"),
        .keeps(.languageNotAllowed, "a script of the language", bid: html(#""langb":"zh-Hant""#), request: #""wlangb":["zh"]"#),
    ]

    static let all: [RequestRuleCase] = [categories, advertisers, labels].flatMap { $0 }

    @Test(arguments: all)
    func rule(_ test: RequestRuleCase) {
        expect(test)
    }

    @Test func aLongListIsNamedShort() throws {
        let domains = (1...9).map { #""d\#($0).example""# }.joined(separator: ",")
        let parsed = InputParser.parse(Case.response(html(#""adomain":[\#(domains)]"#)), request: Case.request(Case.banner, #""badv":[\#(domains)]"#))
        let message = try #require(parsed.issues.first { $0.code == RequestRule.advertiserBlocked.rawValue }).message
        #expect(message.hasPrefix("d1.example, d2.example, d3.example and 6 more are blocked"))
    }

    @Test(arguments: [("https://www.Ford.com:8080/x?y#z", "ford.com"), ("ford.com.", "ford.com"), ("www.com", "www.com"), ("", ""), ("  ", ""), ("//", "")])
    func hostsAreRead(_ text: String, _ host: String) {
        #expect(AdvertiserDomains.host(text) == host)
    }

    @Test func anEndlessDomainIsComparedWhole() {
        let long = String(repeating: "a.", count: 200_000) + "example"
        let domains = AdvertiserDomains(["example", long])
        #expect(domains.entry(covering: long) != nil)
        #expect(domains.entry(covering: "b." + long) == nil)
        #expect(!domains.hasRelative(of: "b." + long))
    }
}

@Suite("Request rules – banner")
struct RequestRuleBannerTests {
    private static func banner(_ members: String, more: String = "") -> String { join(#""banner":{\#(members)}"#, more) }

    static let sizes: [RequestRuleCase] = [
        .drops(.sizeUnrequested, "neither w and h nor a format", bid: #""adm":"<div></div>","w":300,"h":250"#,
               imp: banner(#""w":320,"h":50,"format":[{"w":728,"h":90}]"#), at: at("w"), source: "/imp/0/banner/format"),
        .drops(.sizeUnrequested, "not w and h", bid: #""adm":"<div></div>","w":300,"h":250"#, imp: banner(w320()), at: at("w"), source: "/imp/0/banner/w"),
        .keeps(.sizeUnrequested, "w and h", bid: html(), imp: banner(w320())),
        .keeps(.sizeUnrequested, "a format", bid: html(), imp: banner(#""w":1,"h":1,"format":[{"w":728,"h":90},{"w":320,"h":50}]"#)),
        .keeps(.sizeUnrequested, "any size", bid: html(), imp: banner(#""format":[{"w":300,"h":250},{"w":0,"h":0}]"#)),
        .keeps(.sizeUnrequested, "no size in the bid", bid: #""adm":"<div></div>""#, imp: banner(#""w":1,"h":1"#)),
        .keeps(.sizeUnrequested, "no size in the request", bid: html(), imp: banner("")),
        .keeps(.sizeUnrequested, "a ratio", bid: html(), imp: banner(#""format":[{"wratio":32,"hratio":5,"wmin":300}]"#)),
        .drops(.sizeUnrequested, "a ratio, too narrow", bid: html(), imp: banner(#""format":[{"wratio":32,"hratio":5,"wmin":321}]"#), at: at("w"),
               source: "/imp/0/banner/format"),
        .drops(.sizeUnrequested, "another ratio", bid: html(), imp: banner(#""format":[{"wratio":16,"hratio":9}]"#), at: at("w"),
               source: "/imp/0/banner/format"),
        .keeps(.sizeUnrequested, "the bid's ratio", bid: #""adm":"<div></div>","wratio":64,"hratio":10"#, imp: banner(#""format":[{"wratio":32,"hratio":5}]"#)),
        .keeps(.sizeUnrequested, "the old range", bid: html(), imp: banner(#""wmin":300,"wmax":400,"hmin":50,"hmax":60"#)),
        .drops(.sizeUnrequested, "outside the old range", bid: html(), imp: banner(#""wmin":330,"hmax":60"#), at: at("w"), source: "/imp/0/banner/w"),
        .notes(.sizeUnrequested, "smaller than a full-screen impression", bid: #""adm":"<div></div>","w":300,"h":250"#,
               imp: banner(#""w":320,"h":480"#, more: #""instl":1"#), at: at("w"), source: "/imp/0/banner/w"),
        .drops(.sizeUnrequested, "larger than a full-screen impression", bid: #""adm":"<div></div>","w":480,"h":320"#,
               imp: banner(#""w":320,"h":480"#, more: #""instl":1"#), at: at("w"), source: "/imp/0/banner/w"),
    ]

    static let apis: [RequestRuleCase] = [
        .drops(.apiUnrequested, "api", bid: html(#""api":5"#), imp: banner(w320(#""api":[3,7]"#)), at: at("api"), source: "/imp/0/banner/api"),
        .drops(.apiUnrequested, "apis", bid: html(#""apis":[5,6]"#), imp: banner(w320(#""api":[3,7]"#)), at: at("apis"), source: "/imp/0/banner/api"),
        .notes(.apiUnrequested, "Open Measurement only", bid: html(#""apis":[7]"#), imp: banner(w320(#""api":[3]"#)), at: at("apis"),
               source: "/imp/0/banner/api"),
        .keeps(.apiUnrequested, "one in common", bid: html(#""apis":[5,6]"#), imp: banner(w320(#""api":[6]"#))),
        .keeps(.apiUnrequested, "no api in the request", bid: html(#""apis":[5]"#), imp: banner(w320())),
        .keeps(.apiUnrequested, "an empty api says nothing", bid: html(#""apis":[5]"#), imp: banner(w320(#""api":[]"#))),
        .drops(.mraidUnrequested, "mraid.js", bid: #""adm":"<script src='mraid.js'></script>""#, imp: banner(#""api":[7]"#), at: at("adm"),
               source: "/imp/0/banner/api"),
        .notes(.mraidUnrequested, "looks for mraid", bid: #""adm":"<script>if(window.mraid){mraid.open('x')}</script>""#, imp: banner(#""api":[7]"#),
               at: at("adm"), source: "/imp/0/banner/api"),
        .keeps(.mraidUnrequested, "MRAID 3", bid: #""adm":"<script src='mraid.js'></script>""#, imp: banner(#""api":[6]"#)),
        .keeps(.mraidUnrequested, "no api in the request", bid: #""adm":"<script src='mraid.js'></script>""#, imp: banner("")),
        .drops(.apiUnrequested, "said once, at the declared api", bid: #""adm":"<script src='mraid.js'></script>","apis":[5]"#, imp: banner(#""api":[7]"#),
               at: at("apis"), source: "/imp/0/banner/api"),
        .notes(.expandUnrequested, "full screen", bid: #""adm":"<a onclick='mraid.expand()'></a>""#, imp: banner(#""expdir":[1,3]"#), at: at("adm"),
               source: "/imp/0/banner/expdir"),
        .keeps(.expandUnrequested, "full screen is listed", bid: #""adm":"<a onclick='mraid.expand()'></a>""#, imp: banner(#""expdir":[5]"#)),
        .keeps(.expandUnrequested, "no expdir", bid: #""adm":"<a onclick='mraid.expand()'></a>""#, imp: banner("")),
    ]

    static let markup: [RequestRuleCase] = [
        .notes(.mimeUnrequested, "scripts where images are accepted", bid: #""adm":"<SCRIPT>x</SCRIPT>""#, imp: banner(#""mimes":["image/png"]"#),
               at: at("adm"), source: "/imp/0/banner/mimes"),
        .keeps(.mimeUnrequested, "scripts are accepted", bid: #""adm":"<script>x</script>""#, imp: banner(#""mimes":["image/png","text/javascript"]"#)),
        .keeps(.mimeUnrequested, "an image in HTML", bid: #""adm":"<img src='https://x.example/a.png'>""#, imp: banner(#""mimes":["image/png"]"#)),
        .keeps(.mimeUnrequested, "no mimes", bid: #""adm":"<script>x</script>""#, imp: banner("")),
        .drops(.insecureAsset, "a plain HTTP image", bid: #""adm":"<img src='http://x.example/a.png'>""#, imp: banner("", more: #""secure":1"#),
               at: at("adm"), source: "/imp/0/secure"),
        .keeps(.insecureAsset, "a plain HTTP link", bid: #""adm":"<a href='http://x.example/'>x</a>""#, imp: banner("", more: #""secure":1"#)),
        .keeps(.insecureAsset, "not secure", bid: #""adm":"<img src='http://x.example/a.png'>""#, imp: banner("", more: #""secure":0"#)),
        .keeps(.insecureAsset, "the request does not say", bid: #""adm":"<img src='http://x.example/a.png'>""#, imp: banner("")),
    ]

    static let all: [RequestRuleCase] = [sizes, apis, markup].flatMap { $0 }

    @Test(arguments: all)
    func rule(_ test: RequestRuleCase) {
        expect(test)
    }
}

@Suite("Request rules – video and audio, as declared")
struct RequestRuleStreamTests {
    private static func stream(_ members: String) -> String { #""video":{\#(members)}"# }
    private static func audio(_ members: String) -> String { join(#""mtype":3,"adm":"<VAST version=\"4.0\"></VAST>""#, members) }

    static let cases: [RequestRuleCase] = [
        .drops(.protocolUnrequested, "not in protocols", bid: video(#""protocol":3"#), imp: stream(#""protocols":[2,5]"#), at: at("protocol"),
               source: "/imp/0/video/protocols"),
        .keeps(.protocolUnrequested, "in protocols", bid: video(#""protocol":5"#), imp: stream(#""protocols":[2,5]"#)),
        .keeps(.protocolUnrequested, "no protocol", bid: video(), imp: stream(#""protocols":[2]"#)),
        .keeps(.protocolUnrequested, "no protocols", bid: video(#""protocol":3"#), imp: stream("")),
        .drops(.protocolUnrequested, "audio", bid: audio(#""protocol":3"#), imp: #""audio":{"protocols":[9]}"#, at: at("protocol"),
               source: "/imp/0/audio/protocols"),
        .drops(.durationUnrequested, "too short", bid: video(#""dur":4"#), imp: stream(#""minduration":5"#), at: at("dur"), source: "/imp/0/video/minduration"),
        .drops(.durationUnrequested, "too long", bid: video(#""dur":31"#), imp: stream(#""maxduration":30"#), at: at("dur"), source: "/imp/0/video/maxduration"),
        .keeps(.durationUnrequested, "at both limits", bid: video(#""dur":30"#), imp: stream(#""minduration":30,"maxduration":30"#)),
        .keeps(.durationUnrequested, "within the extension", bid: video(#""dur":40"#), imp: stream(#""maxduration":30,"maxextended":10"#)),
        .drops(.durationUnrequested, "past the extension", bid: video(#""dur":41"#), imp: stream(#""maxduration":30,"maxextended":10"#), at: at("dur"),
               source: "/imp/0/video/maxduration"),
        .keeps(.durationUnrequested, "extended without limit", bid: video(#""dur":900"#), imp: stream(#""maxduration":30,"maxextended":-1"#)),
        .drops(.durationUnrequested, "an endless extension does not overflow", bid: video(#""dur":31"#), imp: stream(#""maxduration":30,"maxextended":0"#),
               at: at("dur"), source: "/imp/0/video/maxduration"),
        .keeps(.durationUnrequested, "the largest numbers", bid: video(#""dur":31"#),
               imp: stream(#""maxduration":9223372036854775807,"maxextended":9223372036854775807"#)),
        .drops(.durationUnrequested, "not in rqddurs", bid: video(#""dur":20"#), imp: stream(#""rqddurs":[15,30]"#), at: at("dur"), source: "/imp/0/video/rqddurs"),
        .keeps(.durationUnrequested, "in rqddurs", bid: video(#""dur":15"#), imp: stream(#""rqddurs":[15,30]"#)),
        .drops(.durationUnrequested, "longer than the pod", bid: video(#""dur":61"#), imp: stream(#""poddur":60"#), at: at("dur"), source: "/imp/0/video/poddur"),
        .keeps(.durationUnrequested, "no dur", bid: video(), imp: stream(#""maxduration":1"#)),
        .keeps(.durationUnrequested, "no limits", bid: video(#""dur":900"#), imp: stream("")),
        .drops(.durationUnrequested, "audio", bid: audio(#""dur":31"#), imp: #""audio":{"maxduration":30}"#, at: at("dur"), source: "/imp/0/audio/maxduration"),
        .notes(.slotUnrequested, "the first, which is not guaranteed", bid: video(#""slotinpod":1"#), imp: stream(#""slotinpod":0"#), at: at("slotinpod"),
               source: "/imp/0/video/slotinpod"),
        .keeps(.slotUnrequested, "the first", bid: video(#""slotinpod":1"#), imp: stream(#""slotinpod":1"#)),
        .keeps(.slotUnrequested, "either end", bid: video(#""slotinpod":2"#), imp: stream(#""slotinpod":-1"#)),
        .keeps(.slotUnrequested, "any", bid: video(#""slotinpod":0"#), imp: stream(#""slotinpod":1"#)),
        .keeps(.slotUnrequested, "the request does not say", bid: video(#""slotinpod":1"#), imp: stream("")),
        .drops(.apiUnrequested, "VPAID", bid: video(#""api":2"#), imp: stream(#""api":[7]"#), at: at("api"), source: "/imp/0/video/api"),
        .keeps(.apiUnrequested, "VPAID is supported", bid: video(#""api":2"#), imp: stream(#""api":[1,2]"#)),
    ]

    @Test(arguments: cases)
    func rule(_ test: RequestRuleCase) {
        expect(test)
    }
}

@Suite("Request rules – DSA")
struct RequestRuleDSATests {
    private static func regs(_ members: String) -> String { #""regs":{"ext":{"dsa":{\#(members)}}}"# }
    private static func dsa(_ members: String) -> String { html(#""ext":{"dsa":{\#(members)}}"#) }
    private static func full(_ members: String = "") -> String { join(#""behalf":"Brand","paid":"Agency""#, members) }

    static let cases: [RequestRuleCase] = [
        .drops(.dsaMissing, "required", bid: html(), request: regs(#""dsarequired":2"#), at: at("ext/dsa"), source: "/regs/ext/dsa"),
        .drops(.dsaMissing, "required of a platform", bid: html(), request: regs(#""dsarequired":3"#), at: at("ext/dsa"), source: "/regs/ext/dsa"),
        .drops(.dsaMissing, "in regs itself", bid: html(), request: #""regs":{"dsa":{"dsarequired":3}}"#, at: at("ext/dsa"), source: "/regs/dsa"),
        .drops(.dsaMissing, "an ext without it", bid: html(#""ext":{"x":1}"#), request: regs(#""dsarequired":2"#), at: at("ext/dsa"), source: "/regs/ext/dsa"),
        .keeps(.dsaMissing, "given", bid: dsa(full()), request: regs(#""dsarequired":2"#)),
        .keeps(.dsaMissing, "supported", bid: html(), request: regs(#""dsarequired":1"#)),
        .keeps(.dsaMissing, "the request does not say", bid: html()),
        .keeps(.dsaMissing, "a dsarequired that is none", bid: html(), request: regs(#""dsarequired":"2""#)),
        .notes(.dsaUnexpected, "not required", bid: dsa(full()), request: regs(#""dsarequired":0"#), at: at("ext/dsa"), source: "/regs/ext/dsa"),
        .keeps(.dsaUnexpected, "supported", bid: dsa(full()), request: regs(#""dsarequired":1"#)),
        .keeps(.dsaUnexpected, "the request does not say", bid: dsa(full())),
        .drops(.dsaRendering, "nobody", bid: dsa(full(#""adrender":0"#)), request: regs(#""pubrender":0"#), at: at("ext/dsa/adrender"), source: "/regs/ext/dsa"),
        .drops(.dsaRendering, "both", bid: dsa(full(#""adrender":1"#)), request: regs(#""pubrender":2"#), at: at("ext/dsa/adrender"), source: "/regs/ext/dsa"),
        .keeps(.dsaRendering, "the buyer", bid: dsa(full(#""adrender":1"#)), request: regs(#""pubrender":0"#)),
        .keeps(.dsaRendering, "the publisher", bid: dsa(full(#""adrender":0"#)), request: regs(#""pubrender":2"#)),
        .keeps(.dsaRendering, "the publisher could", bid: dsa(full(#""adrender":0"#)), request: regs(#""pubrender":1"#)),
        .keeps(.dsaRendering, "nobody says", bid: dsa(full()), request: regs(#""dsarequired":1"#)),
        .drops(.dsaTextLength, "101 characters", bid: dsa(#""behalf":"\#(String(repeating: "é", count: 101))","paid":"P""#), request: regs(#""dsarequired":1"#),
               at: at("ext/dsa/behalf"), source: nil),
        .keeps(.dsaTextLength, "100 characters", bid: dsa(#""behalf":"\#(String(repeating: "é", count: 100))","paid":"P""#), request: regs(#""dsarequired":1"#)),
        .notes(.dsaIncomplete, "nobody paid", bid: dsa(#""behalf":"Brand""#), request: regs(#""dsarequired":2"#), at: at("ext/dsa"), source: "/regs/ext/dsa"),
        .keeps(.dsaIncomplete, "not required", bid: dsa(#""behalf":"Brand""#), request: regs(#""dsarequired":1"#)),
        .notes(.dsaTransparency, "asked for", bid: dsa(full()), request: regs(#""datatopub":2"#), at: at("ext/dsa/transparency"), source: "/regs/ext/dsa"),
        .notes(.dsaTransparency, "asked not to", bid: dsa(full(#""transparency":[{"domain":"a.example","dsaparams":[1]}]"#)), request: regs(#""datatopub":0"#),
               at: at("ext/dsa/transparency"), source: "/regs/ext/dsa"),
        .keeps(.dsaTransparency, "optional", bid: dsa(full()), request: regs(#""datatopub":1"#)),
        .keeps(.dsaTransparency, "sent", bid: dsa(full(#""transparency":[{"domain":"a.example","dsaparams":[1]}]"#)), request: regs(#""datatopub":2"#)),
    ]

    @Test(arguments: cases)
    func rule(_ test: RequestRuleCase) {
        expect(test)
    }

    @Test func bothSidesAreRead() throws {
        let parsed = InputParser.parse(
            Case.response(Self.dsa(Self.full(#""adrender":1,"transparency":[{"domain":"a.example","dsaparams":[1,2]},{"x":1},7]"#))),
            request: Case.request(Case.banner, Self.regs(#""dsarequired":3,"pubrender":0,"datatopub":2,"transparency":[{"domain":"p.example","params":[3]}]"#)))
        let request = try #require(parsed.request?.terms.dsa)
        #expect(request == RequestDSA(path: "/regs/ext/dsa", required: 3, publisherRender: 0, dataToPublisher: 2,
                                      transparency: [DSATransparency(domain: "p.example", parameters: [3])]))
        #expect(parsed.candidates.first?.declared.dsa
            == BidDSA(behalf: "Brand", paid: "Agency", adRender: 1, transparency: [DSATransparency(domain: "a.example", parameters: [1, 2])]))
    }
}
