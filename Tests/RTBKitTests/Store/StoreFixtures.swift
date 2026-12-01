import Foundation
@testable import RTBKit

/// A made-up app, as each store's public listing describes it.
enum StoreFixtures {
    static let play = StoreApp(store: .googlePlay, appID: "com.example.paperboats")
    static let appStore = StoreApp(store: .appStore, appID: "id1234567890")

    static let structuredData = #"""
        {"@context":"https://schema.org","@type":"SoftwareApplication","name":"Paper Boats: Fold&Sail",
        "url":"https://play.example/store/apps/details?id=com.example.paperboats","description":"Fold a boat. It&#39;s quick.",
        "operatingSystem":"ANDROID","applicationCategory":"GAME_ROLE_PLAYING",
        "image":"https://play-lh.googleusercontent.com/icon-token","contentRating":"Rated for 12+",
        "author":{"@type":"Person","name":"Harbour & Sons","url":"https://harbour.example/"},
        "aggregateRating":{"@type":"AggregateRating","ratingValue":"4.933962345123291","ratingCount":"12258"},
        "offers":[{"@type":"Offer","price":"0","priceCurrency":"SGD"}]}
        """#

    static let head = """
        <!doctype html><html lang="en"><head><title id="t">Paper Boats &amp; more - Apps on Google Play</title>
        <meta content="Paper Boats &amp; Sail - Apps on Google Play" property="og:title">
        <meta name="description" property="og:description" content="From the &quot;meta&quot; tags.">
        <meta property='og:image' content='https://play-lh.googleusercontent.com/og-token=s0-br30'></head>
        """

    static let visible = #"""
        <body><script>var x = {"a":["Contains ads","5B+","Downloads"]}; if (1 < 2) document.write("<div>9B+</div><div>Downloads</div>");</script>
        <h1><span>Paper Boats</span></h1><a href="/store/apps/developer?id=H"><span>Harbour</span></a>
        <div><span class="q1">Contains ads</span><span class="q1">In-app purchases</span></div>
        <div class="w"><div>4.9</div><div>12.3K reviews</div></div>
        <div class="w"><div class="c">1M+</div><div class="g">Downloads</div></div>
        <img src="https://play-lh.googleusercontent.com/shot-1=w526-h296-rw" class="T" alt="Screenshot image" itemprop="image" data-i="0" />
        <img alt='Icon image' src='https://play-lh.googleusercontent.com/other=s20'>
        <img alt="Screenshot image" src=https://play-lh.googleusercontent.com/shot-2>
        <img alt="Screenshot image" src="http://insecure.example/shot-3">
        <section><h2>About this app</h2><div>Long text</div></section>
        <section><h2>Ratings and reviews</h2><div>Contains ads</div><div>5B+</div><div>Downloads</div></section>
        """#

    static func page(head: String = head, body: String = visible, structuredData: String? = structuredData) -> Data {
        let data = structuredData.map { #"<script type="application/ld+json" nonce="n">"# + $0 + "</script>" } ?? ""
        return Data((head + body + data + "</body></html>").utf8)
    }

    static let lookup = #"""
        {"resultCount":1,"results":[{"wrapperType":"software","kind":"software","trackId":1234567890,"trackName":"Paper Boats | Sail",
        "artistName":"Harbour & Sons Pte","averageUserRating":4.74303,"userRatingCount":623415,
        "artworkUrl100":"https://is1-ssl.mzstatic.com/a/100x100bb.jpg","artworkUrl512":"https://is1-ssl.mzstatic.com/a/512x512bb.jpg",
        "screenshotUrls":["https://is1-ssl.mzstatic.com/s/1.jpg/320x480bb.jpg","https://is1-ssl.mzstatic.com/s/2.png"],
        "ipadScreenshotUrls":["https://is1-ssl.mzstatic.com/p/1.jpg/360x480bb.jpg"],
        "price":0.0,"formattedPrice":"Free","contentAdvisoryRating":"12+","primaryGenreName":"Shopping",
        "description":"Fold a boat.\n\n\n\n• Quick\r\n• Dry","fileSizeBytes":"118018048","languageCodesISO2A":["EN","MS","ZH"]}]}
        """#
}
