import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
import WebKit
@testable import CcinnOpenRTB

/// A page that redirects itself, run for real (WebKit), and what it can reach: nothing.
@MainActor
@Suite("Page redirects (WebKit)", .serialized)
struct PageRedirectRunnerTests {
    @MainActor
    private final class Run {
        var redirects: [PageRedirect] = []
        var ended = 0
        let runner: PageRedirectRunner

        init(_ html: String, url: String = "https://jump.example/click/1", limit: Duration = .seconds(60), device: DeviceProfile = RendererFixtures.android,
             takes: @escaping (PageRedirect) -> Bool = { _ in true }) {
            runner = PageRedirectRunner(limit: limit)
            runner.run(NavigationDocument(url: url, html: html), on: device, onRedirect: { [weak self] redirect in
                self?.redirects.append(redirect)
                return takes(redirect)
            }, onEnd: { [weak self] in self?.ended += 1 })
        }

        func eventually(_ condition: () -> Bool) async -> Bool { await Wait.until(timeout: .seconds(60), condition) }
    }

    private static let play = "https://play.google.com/store/apps/details?id=com.example.shorts&referrer=a%3D1%26b%3D2"

    /// The reported page, shortened.
    @Test func theReportedPageGoesToGooglePlay() async throws {
        let run = Run(#"""
        <!doctype html><html><head><meta charset="utf-8"><title>Opening</title></head><body><p>Opening…</p><script>(function(){
        var url="https://play.google.com/store/apps/details?id=com.example.shorts\u0026referrer=a%3D1%26b%3D2";
        try{window.location.href=url;}catch(e){try{window.location.replace(url);}catch(e){}}})();</script></body></html>
        """#)
        #expect(await run.eventually { !run.redirects.isEmpty })
        #expect(run.redirects == [PageRedirect(url: Self.play, method: "GET")])
        try await Task.sleep(for: .milliseconds(200))
        #expect(run.ended == 0 && run.redirects.count == 1, "taken: nothing more")
    }

    @Test(arguments: [
        "<meta http-equiv=\"refresh\" content=\"0;url=https://next.example/a\">", "<script>location.replace('https://next.example/a')</script>",
        "<script>location = 'https://next.example/a'</script>", "<script>location.assign('https://next.example/a')</script>",
        "<script>setTimeout(function(){ top.location.href = 'https://next.example/a' }, 50)</script>",
        "<script>addEventListener('load', function () { location.href = 'https://next.example/a' })</script>",
        "<a id=l href=\"https://next.example/a\">x</a><script>document.getElementById('l').click()</script>",
        "<a id=l href=\"https://next.example/a\">x</a><script>document.getElementById('l').dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true}))</script>",
        "<a id=l href=\"https://next.example/a\"><b id=b>x</b></a><script>document.getElementById('b').click()</script>",
        "<base href=\"https://next.example/b/\"><script>location.href = document.querySelector('base') ? '/a' : ''</script>",
    ])
    func everyWayAPageRedirectsItselfIsSeen(html: String) async throws {
        let run = Run(html)
        #expect(await run.eventually { !run.redirects.isEmpty }, "\(html)")
        #expect(run.redirects.first?.url == "https://next.example/a", "\(run.redirects)")
    }

    @Test func aRelativeTargetIsResolvedAgainstThePage() async throws {
        let run = Run("<script>location.href = '../next?x=1'</script>", url: "https://jump.example/a/b/c")
        #expect(await run.eventually { !run.redirects.isEmpty })
        #expect(run.redirects.first?.url == "https://jump.example/a/next?x=1")
    }

    /// A page that tries the app first and the web when that did nothing: what is not taken is passed over.
    @Test func whatIsNotTakenIsPassedOver() async throws {
        let run = Run("<script>location.href='shop://p/1'; setTimeout(function(){ location.href='https://next.example/' }, 50)</script>",
                      takes: { $0.url.hasPrefix("https") })
        #expect(await run.eventually { run.redirects.count == 2 })
        #expect(run.redirects.map(\.url) == ["shop://p/1", "https://next.example/"])
    }

    @Test func aFormIsSeenAsAPost() async throws {
        let run = Run("<form method=post action=\"https://next.example/f\"><input name=a value=b></form><script>document.forms[0].submit()</script>")
        #expect(await run.eventually { !run.redirects.isEmpty })
        #expect(run.redirects == [PageRedirect(url: "https://next.example/f", method: "POST")])
    }

    @Test(arguments: ["<p>a page</p>", "<script>location.hash = 'x'</script>", "<script>while (false) {}</script><a href=#top>x</a>", "",
                      "<iframe src=\"https://frame.example/\"></iframe>",
                      "<a id=l href=\"https://next.example/\">x</a><script>l.onclick = function (e) { e.preventDefault() }; l.click()</script>", "<script>open('https://popup.example/')</script>", "<script>throw 1</script>"])
    func aPageThatStaysEnds(html: String) async throws {
        let run = Run(html, limit: .milliseconds(1500))
        #expect(await run.eventually { run.ended == 1 }, "\(html)")
        #expect(run.redirects.isEmpty, "\(run.redirects)")
    }

    @Test func aPageThatNeverStopsTryingIsLeftAlone() async throws {
        let run = Run("<script>var i = 0; setInterval(function(){ location.href = 'shop://' + (i++) }, 5)</script>", takes: { _ in false })
        #expect(await run.eventually { run.ended == 1 })
        #expect(run.redirects.count == PageRedirectRunner.maxAttempts)
    }

    /// A busy loop blocks its own process, not the app: the limit ends it, and the process with it (WebKit leaves it running
    /// at full speed). So does stopping a page that behaves.
    @Test(arguments: ["<script>setTimeout(function () { while (true) {} }, 20)</script>", "<p>a page</p>"])
    func thePagesProcessEndsWithIt(html: String) async throws {
        let busy = html.contains("while")
        let run = Run(html, limit: busy ? .seconds(2) : .seconds(60))
        var process: pid_t?
        try #require(await run.eventually {
            process = run.runner.webView.flatMap(WebContentProcess.identifier)
            return process != nil
        })
        let other = WKWebView(frame: .zero, configuration: {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            return configuration
        }())
        other.loadHTMLString("<p>x</p>", baseURL: nil)
        try #require(await run.eventually { WebContentProcess.identifier(of: other) != nil })
        let identifier = try #require(process)
        #expect(WebContentProcess.isWebContent(identifier))
        if busy {
            #expect(await run.eventually { run.ended == 1 })
        } else {
            run.runner.stop()
        }
        #expect(await run.eventually { !WebContentProcess.isWebContent(identifier) }, "the process goes on")
        #expect(WebContentProcess.identifier(of: other) != nil, "another web view's does not end with it")
    }

    /// Nothing but a WebKit content process is ever signalled.
    @Test func onlyWebKitContentProcessesAreRecognised() {
        for identifier: pid_t in [-1, 0, 1, getpid(), getppid(), .max] { #expect(!WebContentProcess.isWebContent(identifier), "\(identifier)") }
    }

    @Test func nothingIsReportedAfterStop() async throws {
        let run = Run("<script>setTimeout(function(){ location.href = 'https://next.example/' }, 300)</script>", limit: .milliseconds(800))
        run.runner.stop()
        try await Task.sleep(for: .milliseconds(1500))
        #expect(run.redirects.isEmpty && run.ended == 0)
    }

    /// What a page stores is gone with it: the next one, on the same site, sees nothing.
    @Test func nothingAPageStoresOutlivesIt() async throws {
        let html = """
        <script>var seen = ''; try { seen += localStorage.getItem('k') || '' } catch (e) {} seen += document.cookie;
        try { localStorage.setItem('k', 'stored') } catch (e) {} document.cookie = 'c=stored; max-age=600';
        location.href = 'https://next.example/?seen=' + encodeURIComponent(seen) + '&now=' + encodeURIComponent(localStorage.getItem('k') || '')</script>
        """
        for _ in 0..<2 {
            let run = Run(html, url: "https://store.example/")
            #expect(await run.eventually { !run.redirects.isEmpty })
            #expect(run.redirects.first?.url == "https://next.example/?seen=&now=stored", "\(run.redirects)")
        }
    }

    @Test func thePageSeesTheDevicesUserAgentAndItsOwnURL() async throws {
        let run = Run("<script>location.href = 'https://next.example/?ua=' + encodeURIComponent(navigator.userAgent) + '&u=' + encodeURIComponent(location.href)</script>")
        #expect(await run.eventually { !run.redirects.isEmpty })
        let items = URLComponents(string: run.redirects.first?.url ?? "")?.queryItems ?? []
        #expect(items.first { $0.name == "ua" }?.value == RendererFixtures.android.userAgent)
        #expect(items.first { $0.name == "u" }?.value == "https://jump.example/click/1", "the page has its own URL")
    }

    /// Everything a page can try to send with; `fetch(location.href)` would be a second click.
    @Test func thePageReachesNothing() async throws {
        let server = try EchoServer()
        let port = try #require(await server.start())
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)"
        let run = Run("""
        <html><head><link rel="preconnect" href="\(base)"><link rel="prefetch" href="\(base)/prefetch"><link rel="preload" as="script" href="\(base)/preload">
        <link rel="stylesheet" href="\(base)/a.css"><style>@import url(\(base)/i.css); @font-face{font-family:x;src:url(\(base)/f)} body{font-family:x;background:url(\(base)/b)}</style>
        </head><body>x<img src="\(base)/img"><iframe src="\(base)/frame"></iframe><iframe srcdoc="<img src='\(base)/srcdoc'>"></iframe><video src="\(base)/v"></video>
        <object data="\(base)/o"></object><embed src="\(base)/e"><script src="\(base)/s.js"></script><a id=p ping="\(base)/ping" href="#x">a</a><a id=q href="\(base)/link">b</a>
        <script>
        function t(f){ try { f() } catch (e) {} }
        t(function(){ fetch(location.href) }); t(function(){ fetch('\(base)/fetch', {mode: 'no-cors', method: 'POST', body: 'x', keepalive: true}) });
        t(function(){ var x = new XMLHttpRequest(); x.open('GET', location.href); x.send() }); t(function(){ navigator.sendBeacon('\(base)/beacon', 'x') });
        t(function(){ new WebSocket('ws://127.0.0.1:\(port)/ws') }); t(function(){ new EventSource('\(base)/es') }); t(function(){ new Image().src = '\(base)/img2' });
        t(function(){ new Worker('\(base)/w.js') }); t(function(){ import('\(base)/m.js') });
        t(function(){ new Worker(URL.createObjectURL(new Blob(["fetch('\(base)/blob')"]))) });
        t(function(){ document.getElementById('p').click() }); t(function(){ document.getElementById('q').click() }); t(function(){ open('\(base)/popup') });
        t(function(){ document.body.insertAdjacentHTML('beforeend', '<form target=f action="\(base)/form"></form><iframe name=f></iframe>'); document.forms[0].submit() });
        setTimeout(function(){ location.href = 'https://done.example/?rtc=' + typeof window.RTCPeerConnection + '&wt=' + typeof window.WebTransport }, 800);
        </script></body></html>
        """, url: base + "/click/1", takes: { $0.url.contains("done.example") })
        #expect(await run.eventually { run.redirects.contains { $0.url.contains("done.example") } }, "\(run.redirects)")
        #expect(run.redirects.last?.url == "https://done.example/?rtc=undefined&wt=undefined")
        try await Task.sleep(for: .milliseconds(500))
        #expect(server.connectionCount == 0, "\(server.requests.map(\.target))")
    }
}
