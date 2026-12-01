import AppKit
import CcinnOpenRTBKit
import Foundation
import os
import RTBKit
@testable import CcinnOpenRTB

/// A store's servers: answers by URL (data, held until released when asked to), records every request, and answers one
/// that was cancelled all the same — as an answer already on its way does.
final class StoreTransport: HTTPTransport {
    struct Answer: Sendable {
        var status = 200
        var type = "text/html; charset=utf-8"
        var body = Data()
        var isHeld = false
        var location: String?
    }

    private struct State {
        var answers: [String: Answer] = [:]
        var requests: [HTTPRequest] = []
        var cancelled: [String] = []
        var held: [String: [CheckedContinuation<Void, Never>]] = [:]
        var released: Set<String> = []
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    var requests: [HTTPRequest] { state.withLockUnchecked { $0.requests } }
    var sent: [String] { requests.map(\.url.absoluteString) }
    var cancelled: [String] { state.withLockUnchecked { $0.cancelled } }
    func count(_ url: String) -> Int { sent.filter { $0 == url }.count }

    func answer(_ url: String, _ answer: Answer) { state.withLockUnchecked { $0.answers[url] = answer } }

    func release(_ url: String) {
        let waiting = state.withLockUnchecked { state -> [CheckedContinuation<Void, Never>] in
            state.released.insert(url)
            return state.held.removeValue(forKey: url) ?? []
        }
        for continuation in waiting { continuation.resume() }
    }

    func perform(_ request: HTTPRequest) async throws -> HTTPResponse {
        let url = request.url.absoluteString
        let answer = state.withLockUnchecked { state -> Answer? in
            state.requests.append(request)
            return state.answers[url]
        }
        guard let answer else { throw URLError(.cannotFindHost) }
        if answer.isHeld { await hold(url) }
        var headers = ["Content-Type": answer.type]
        if let location = answer.location { headers["Location"] = location }
        return HTTPResponse(status: answer.status, headers: headers, body: answer.body)
    }

    private func hold(_ url: String) async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let passes = state.withLockUnchecked { state -> Bool in
                    if state.released.contains(url) { return true }
                    state.held[url, default: []].append(continuation)
                    return false
                }
                if passes { continuation.resume() }
            }
        } onCancel: {
            state.withLockUnchecked { $0.cancelled.append(url) }
        }
    }
}

/// A made-up app's listings, as the stores answer.
enum StoreAnswers {
    static let package = "com.example.paperboats"
    static let playClick = "https://play.google.com/store/apps/details?id=com.example.paperboats&referrer=utm_source%3Dad%26click%3D42"
    static let playListing = "https://play.google.com/store/apps/details?id=com.example.paperboats&hl=en"
    static let playIcon = "https://play-lh.googleusercontent.com/icon=w240-h240"
    static func playShot(_ index: Int) -> String { "https://play-lh.googleusercontent.com/shot-\(index)=w960-h540" }

    static let appStoreClick = "itms-apps://apps.apple.com/app/id1234567890?ct=ad-42&pt=9"
    static let appStoreListing = "https://itunes.apple.com/lookup?id=1234567890&country=us"

    static func playPage(name: String = "Paper Boats", shots: Int = 2, icon: String = "https://play-lh.googleusercontent.com/icon",
                         extra: String = "") -> StoreTransport.Answer {
        let pictures = (0..<shots).map { #"<img src="https://play-lh.googleusercontent.com/shot-\#($0)=w526-h296-rw" alt="Screenshot image">"# }.joined()
        let data = #"{"@type":"SoftwareApplication","name":"\#(name)","description":"Fold a boat and sail it home.","applicationCategory":"GAME_CASUAL","#
            + #""image":"\#(icon)","contentRating":"Rated for 12+","author":{"name":"Harbour & Sons"},"#
            + #""aggregateRating":{"ratingValue":"4.86","ratingCount":"12258"},"offers":[{"price":"0","priceCurrency":"USD"}]}"#
        let html = "<html><body><span>Contains ads</span><span>In-app purchases</span><div>1M+</div><div>Downloads</div>" + pictures + extra
            + #"<h2>About this game</h2><script type="application/ld+json">"# + data + "</script></body></html>"
        return StoreTransport.Answer(body: Data(html.utf8))
    }

    static func lookup(name: String = "Paper Boats | Sail", shots: Int = 3) -> StoreTransport.Answer {
        func urls(_ kind: String, _ size: String) -> String { (0..<shots).map { #""https://is1-ssl.mzstatic.com/\#(kind)\#($0).jpg/\#(size)bb.jpg""# }.joined(separator: ",") }
        let json = #"{"resultCount":1,"results":[{"kind":"software","trackId":1234567890,"trackName":"\#(name)","artistName":"Harbour & Sons Pte","#
            + #""averageUserRating":4.74,"userRatingCount":623415,"artworkUrl512":"https://is1-ssl.mzstatic.com/icon/512x512bb.jpg","#
            + #""screenshotUrls":[\#(urls("phone", "320x480"))],"ipadScreenshotUrls":[\#(urls("pad", "360x480"))],"#
            + #""price":0,"formattedPrice":"Free","contentAdvisoryRating":"12+","primaryGenreName":"Games","fileSizeBytes":"118018048","#
            + #""languageCodesISO2A":["EN","MS","ZH"],"description":"Fold a boat and sail it home.\n\nEvery paper has its own wind: newsprint drifts, cardboard charges, foil "#
            + #"flashes past the harbour wall.\n\n• 60 harbours\n• No hurry"}]}"#
        return StoreTransport.Answer(type: "text/javascript; charset=utf-8", body: Data(json.utf8))
    }

    static let appStoreIcon = "https://is1-ssl.mzstatic.com/icon/512x512bb.jpg"
    static func appStoreShot(_ index: Int) -> String { "https://is1-ssl.mzstatic.com/phone\(index).jpg/640x960bb.jpg" }
    static func appStoreTabletShot(_ index: Int) -> String { "https://is1-ssl.mzstatic.com/pad\(index).jpg/720x960bb.jpg" }

    /// A picture of its own colour, drawn once.
    static func picture(_ size: CGSize = CGSize(width: 60, height: 60), hue: CGFloat = 0.5) -> StoreTransport.Answer {
        let key = "\(size) \(hue)"
        if let drawn = pictures.withLock({ $0[key] }) { return StoreTransport.Answer(type: "image/png", body: drawn) }
        let png = draw(size, hue: hue)
        pictures.withLock { $0[key] = png }
        return StoreTransport.Answer(type: "image/png", body: png)
    }

    private static let pictures = OSAllocatedUnfairLock(initialState: [String: Data]())

    private static func draw(_ size: CGSize, hue: CGFloat) -> Data {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return Data() }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        NSGradient(starting: NSColor(hue: hue, saturation: 0.65, brightness: 0.95, alpha: 1),
                   ending: NSColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.6, alpha: 1))?
            .draw(in: NSRect(origin: .zero, size: size), angle: -60)
        return bitmap.representation(using: .png, properties: [:]) ?? Data()
    }

    /// Both stores, every picture of the app.
    static func serve(_ transport: StoreTransport, held: Bool = false) {
        func put(_ url: String, _ answer: StoreTransport.Answer) {
            var answer = answer
            answer.isHeld = held
            transport.answer(url, answer)
        }
        put(playListing, playPage(shots: 5))
        put(playIcon, picture(CGSize(width: 64, height: 64), hue: 0.55))
        put(appStoreListing, lookup(shots: 5))
        put(appStoreIcon, picture(CGSize(width: 64, height: 64), hue: 0.55))
        for index in 0..<5 {
            let hue = CGFloat(index) * 0.17 + 0.02
            put(playShot(index), picture(CGSize(width: 54, height: 96), hue: hue))
            put(appStoreShot(index), picture(CGSize(width: 46, height: 100), hue: hue))
            put(appStoreTabletShot(index), picture(CGSize(width: 75, height: 100), hue: hue))
        }
    }

    /// Requests of a listing, which a store screen sends on its own.
    static func isListing(_ url: String) -> Bool {
        url.hasPrefix("https://itunes.apple.com/lookup?id=")
            || (url.hasPrefix("https://play.google.com/store/apps/details?id=") && url.hasSuffix("&hl=en") && !url.contains("referrer"))
    }
}
