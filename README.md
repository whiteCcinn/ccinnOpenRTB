<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="CcinnOpenRTB icon">
</p>

<h1 align="center">CcinnOpenRTB</h1>

<p align="center">
  <b>A native OpenRTB ad rendering and tracking simulator for macOS.</b><br>
  Paste a bid response, see the ad on a simulated phone, foldable, tablet or TV, and watch every tracker in a real-time network view. No tracker is sent unless you ask for it.
</p>

<p align="center">
  <a href="https://github.com/whiteCcinn/ccinnopenrtb/actions/workflows/ci.yml"><img src="https://github.com/whiteCcinn/ccinnopenrtb/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/whiteCcinn/ccinnopenrtb/releases/latest"><img src="https://img.shields.io/github/v/release/whiteCcinn/ccinnopenrtb?sort=semver" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-blue" alt="macOS 14+">
  <img src="https://img.shields.io/badge/OpenRTB-2.x%20%C2%B7%203.0-5b5bd6" alt="OpenRTB 2.x and 3.0">
  <img src="https://img.shields.io/badge/VAST-2.0%E2%80%934.2-d9480f" alt="VAST 2.0 to 4.2">
  <img src="https://img.shields.io/badge/Swift-6-orange" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-lightgrey" alt="MIT license"></a>
</p>

<p align="center">
  English · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img src="docs/images/hero.gif" width="900" alt="An app-install interstitial on a simulated iPhone: a tap opens its App Store page, Back returns to the app, and every request appears in the docked Network log as it happens">
</p>

## What it looks like

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/images/video.gif" width="200" alt="A skippable video: Skip, its end card, the landing page, Back"><br><sub>A skippable video: Skip, its end card, the landing page, Back</sub></td>
    <td align="center" width="33%"><img src="docs/images/store.gif" width="200" alt="An install ad: the tap opens its Google Play page"><br><sub>An install ad: the tap opens its Google Play page</sub></td>
    <td align="center" width="33%"><img src="docs/images/feed.gif" width="200" alt="A native ad in a feed, scrolled in and out of view"><br><sub>A native ad in a feed, scrolled in and out of view</sub></td>
  </tr>
</table>
<table>
  <tr>
    <td align="center" width="50%"><img src="docs/images/fold.gif" width="330" alt="Unfolding keeps the ad: it lays itself out anew"><br><sub>Unfolding keeps the ad: it lays itself out anew</sub></td>
    <td align="center" width="50%"><img src="docs/images/rotate.gif" width="330" alt="An MRAID interstitial turns with the device"><br><sub>An MRAID interstitial turns with the device</sub></td>
  </tr>
</table>

| | |
|:---:|:---:|
| <img src="docs/images/explain.png" width="430" alt="What kind of ad is this? The label explains it, with the fields that say so"><br><sub>What kind of ad is this? The label explains it, with the fields that say so</sub> | <img src="docs/images/assistant.png" width="430" alt="Ask your own Claude or Codex command about the render"><br><sub>Ask your own Claude or Codex command about the render</sub> |
| <img src="docs/images/timeline.png" width="430" alt="The log: what fired and when, and what has not yet"><br><sub>The log: what fired and when, and what has not yet</sub> | <img src="docs/images/network.png" width="430" alt="The Network log: a VAST wrapper chain, every tracker recorded, none sent"><br><sub>The Network log: a VAST wrapper chain, every tracker recorded, none sent</sub> |
| <img src="docs/images/light.png" width="430" alt="Light mode, with the Network log at the side"><br><sub>Light mode, with the Network log at the side</sub> | <img src="docs/images/ctv.png" width="430" alt="A two-ad VAST 4.1 pod on a simulated Apple TV 4K"><br><sub>A two-ad VAST 4.1 pod on a simulated Apple TV 4K</sub> |

Video: [a rewarded ad from its first frame to the reward, the end card and the app it returns to (MP4, 20 s)](docs/images/reward.mp4).

<sub>All of these are made by the app itself from its built-in samples, with `scripts/docs-media.sh`.</sub>

## Why CcinnOpenRTB?

Exchange, SSP, DSP and SDK engineers keep asking the same question: *what does this bid response actually render on a device, and which trackers fire, in what order?* Answering it usually means one of these:

- reading `adm` blobs by hand,
- pasting VAST into a web validator that knows nothing about OpenRTB,
- building a real SDK and pointing it at a test exchange.

CcinnOpenRTB answers it on your Mac. Paste an OpenRTB bid response, a bare `adm` or a VAST tag URL. The ad renders in a device frame the way an SDK or player would show it. Every win notice, impression, viewability event, VAST event, click and error appears in the Network window, with expanded macros, timing and the event that caused it.

By default no tracker is sent, and Offline loads nothing at all: see [Offline, Simulated and Real](#offline-simulated-and-real). The app is native SwiftUI/AppKit, with no third-party dependencies, no bundled runtime and no telemetry.

## Offline, Simulated and Real

Every session starts in **Simulated** mode. **Simulated mode never sends trackers or notices; it does load the ad's content (VAST, images, video) from the URLs in the markup, which the ad server can see. Choose Offline to load nothing.** That trackers are never sent is enforced in the structure of the code, not only by tests: the HTTP transport can only be called with a send permit, and no permit exists for a tracker in Simulated or Offline mode. (A click-through's landing link is not a tracker, but a click server counts it: Simulated requests one only when you press **Follow redirects…** and confirm that click. When a click opens a store on the device, the app's public listing is loaded from the store by its app id alone, never with the click's link.) Switch to **Real** only when you want trackers to reach their servers.

The toolbar shows **Offline · Simulated · Real**, and each segment's tooltip says what that mode loads and sends. The Simulator menu has the same choice. A window remembers Offline; it never remembers Real. **Settings ▸ Modes** has the table below in short.

| | Offline | Simulated (default) | Real |
|---|---|---|---|
| **Trackers and notices**: win `nurl`, billing `burl`, loss `lurl`, impressions, viewability, VAST events, clicks, errors | Recorded, **never sent** | Recorded, **never sent** | Sent with the simulated device's User-Agent. Status, timing, the headers actually sent and size are recorded. |
| **Tracker redirects** | Nothing is sent, so there are none | Nothing is sent, so there are none | Not followed automatically. The app follows each hop itself and records it as a child entry (at most 10 hops; loops are detected). |
| **Script trackers**: Native `jstracker`, `eventtrackers` and AdCOM events with method 2 | Recorded, not run | Recorded, not run | Recorded, then each run once in its own hidden web view; the loads it makes are its child entries |
| **OM verification scripts**: VAST `omid` resources, Native event 555 ([Open Measurement](#open-measurement)) | Recorded, not loaded | Recorded, not loaded; the OM console shows the events they would get | Each loaded in its own hidden web view with the OM service; the requests it makes are its child entries |
| **The HTML creative's own network**: scripts, pixels, `fetch`, XHR, beacons | Blocked | Blocked by a WebKit content rule list; nothing lifts the block. Loads through elements (`img`, `script`, `iframe`, `link`, media, `object`, `embed`), `fetch`, XHR, `sendBeacon`, WebSocket and WebRTC appear as `blocked`. Loads from CSS (`url()`, fonts, `@import`), `EventSource`, `<a ping>` and workers are blocked without an entry. | Not blocked |
| **The ad's content**: VAST tag and wrapper fetches, images, media, Native `assetsurl`, markup by reference (AdCOM `display.curl`) | **Not loaded.** Recorded as `offline`; the ad shows what is missing | Fetched from the URLs in the markup | Fetched from the URLs in the markup |
| **Markup delivered by the win notice** (a bid with `nurl` and no `adm`) | Not fetched | Not fetched: the win notice is a tracker. The ad slot says so; switching to Real fetches it | The `nurl` response body is the markup, and the URLs inside it hang under that request |
| **`data:` URLs and built-in sample media** (`ccinn-sample://`) | Decoded or generated on the Mac | Decoded or generated on the Mac | Decoded or generated on the Mac |
| **Click-throughs** | Recorded as navigation; the device shows what it would open (an app, a store, its in-app browser) | Same as Offline; **Follow redirects…** on the device sends one click's link and follows it, after a confirmation; **Show the page…** then shows the page it ends on, after another | The same, and the web page the device opens (the link, or the bid's fallback) is **requested and its HTTP redirects followed**, with the simulated device's User-Agent and no cookies; the device opens what they end on (a store's and an app's link are not requested). An ordinary web page they end on is **shown in the in-app browser**, from the answer already received, and loads what it loads; where it goes by itself or by a tap goes on there, and a store or app it leads to opens on the device. A click server counts this as a click. The Mac opens the page instead, and the simulator does not request it, when **Settings ▸ Network ▸ Open click-throughs in browser in Real mode** is on (off by default), in the default web browser — the app that opens web links, never an app that claims the link. Deep links never open on the Mac. |
| **The public listing of an app whose store page a click opens** (its name, icon, screenshots, rating) | **Not loaded.** Recorded as `offline`; the page shows what the link says | Fetched by the app id alone: `play.google.com/store/apps/details?id=…&hl=en` or `itunes.apple.com/lookup?id=…&country=us`, then its pictures from `*.googleusercontent.com` / `*.ggpht.com` or `*.mzstatic.com`, with the simulated device's User-Agent and no cookies. Never the click's link, its `referrer` or its parameters (they could attribute an install), and not at all when the app id is made of the pasted request's identifiers | The same |
| **A bid request you send from the [Client](#the-client-tab) tab** | Recorded as `offline`, **not sent** | Sent to the URL you entered, exactly as you typed it | Sent to the URL you entered, exactly as you typed it |
| **A cookie-sync run from the [Sync](#the-sync-tab) tab** | Recorded as `offline`, **not sent** | Sent with the window's in-memory cookie jar, every redirect followed | Sent with the window's in-memory cookie jar, every redirect followed |
| **A Prebid.js auction from the [Prebid](#the-prebid-tab) tab** | Prebid.js runs if that version was loaded before (it is cached); the bidders' requests are recorded as `offline`, **not sent** | Prebid.js fetched from jsDelivr once per version; the bidders' requests sent to their endpoints, without cookies | Same as Simulated |

- Switching to Real asks for confirmation. The sheet lists the tracker hosts of the selected bid (with Open Measurement on, the hosts of its verification scripts too), says which requests cannot be listed in advance (script trackers, verification scripts, a creative's own scripts), lists the content hosts the render already contacted, and warns when win, billing or loss notices of the same auction were already sent in this session: sending again may double-count at the DSP. Cancelling keeps the current mode.
- The confirmation lasts for the current session only, and describes exactly one bid, device and placement: if any of them changes while it is shown, it asks again.
- Leaving Real, rendering again, **Reset** and **Lose** take effect at once: trackers in flight are cancelled (a hop on the wire is finished as cancelled, one not sent yet is recorded as not sent), every Real-mode web view (script trackers, OM verification scripts, an HTML or iframe companion) stops, and a render still being prepared in Real mode is stopped, so no later wrapper hop goes out with Real-mode values.
- Rendering the same bid again replays its auction: every play after the first is numbered **replay N** in the lifecycle log and in the source of every Network entry it causes (`bid 1.1 · replay 2 › nurl`). In Real mode a replay sends the auction's notices again.
- **The pasted request's personal data stays on the Mac until you confirm Real mode.** In Simulated and Offline mode, nothing derived from it leaves the Mac (a bid request you send yourself from the Client tab goes, as you typed it, to the URL you entered; Offline sends nothing): when the player fetches a VAST tag or wrapper, `[IFA]`, `[IFATYPE]`, `[DEVICEIP]`, `[LATLONG]`, `[GDPRCONSENT]`, `[GPPSTRING]` and `[GPPSECTIONID]` are sent as `-1`, and `[DEVICEUA]` as the simulated device's User-Agent. Publisher-context macros (`[LIMITADTRACKING]`, `[DOMAIN]`, `[PAGEURL]`, `[APPBUNDLE]`, `[TRANSACTIONID]`) are still filled from the request: they describe the placement, not the user. Real mode fills every macro with the pasted request's values, device identifiers, location and consent strings included, as a device would; use it with test requests or with consent.
- Every tracker and content request carries the simulated device's User-Agent and an explicit `Accept-Language`, and no cookies or credentials; authentication challenges are refused. Video and audio are fetched by the app, never by the media player's own networking.
- The mode is shown in the toolbar and on every entry in the Network window.
- CTV devices never navigate, in any mode.
- Native 1.2 `dcourl` (dynamic creative, beta in the spec) is logged as unsupported and never fetched.
- Apart from the requests above, the only thing that leaves your Mac is the once-a-day update check against GitHub, which you can turn off.
- A bid request from the Client tab is not a tracker: leaving Real, rendering again, Reset and Lose do not cancel it; going Offline and **Clear** in the Network window do.

> [!WARNING]
> Real mode sends real trackers. To the receiving server they look like traffic from the simulated device, so they can inflate the numbers of a live campaign. Use Real mode with your own test endpoints, or with the agreement of whoever owns the trackers.

## Features

- **Send a bid request, Postman-style.** The [Client](#the-client-tab) tab sends the request you type to an endpoint, shows the response, and renders it on the device with the format and placement the request and response imply. Save requests with their responses and open them again later.
- **Run official Prebid.js.** The [Prebid](#the-prebid-tab) tab hosts any Prebid.js release on a publisher page the way the device's browser would show it, with the bid adapters you pick: their requests go to the real endpoints through the window's network gate, and their bids render on the device.
- **Debug cookie mapping.** The [Sync](#the-sync-tab) tab runs a user-sync chain as the device's browser would — WebKit blocks third-party cookies on iPhone, Chrome needs `SameSite=None; Secure` — with every hop's cookies, the ids passed along and the placeholders left unsubstituted.
- **Your coding agent and the simulator work together.** Claude Code or Codex, which has your ADX's code, reads the evidence of a render over MCP — the timeline, every tracker and whether it can report, the markup as the device received it — and you can ask it from inside the app. [Working with your coding agent](#working-with-your-coding-agent).
- **Paste what an exchange returns.** An OpenRTB 2.x or 3.0 bid response, a bare `adm` (HTML, Native JSON or VAST XML) or a VAST tag URL. The input type and version are detected automatically. Parsing is lenient: wrong types become validation issues and unknown fields are kept. A no-bid response shows "No bid" with the `nbr` reason named. Markup or a response copied out of a JSON string — a log line, an `adm` value: `<VAST version=\"3.0\">`, Go's `\u003cVAST…` — is read unescaped, and the Issues list says so. Paste it, open a file (**File ▸ Open…**, ⌘O) or drop one on the Response or Request editor: JSON, XML, HTML or text, at most 10 MB. An empty editor offers Paste, Open and three samples.
- **Whatever was pasted, the way on.** Nothing is fixed, chosen or rendered for you; you are told what is wrong and what you can do.
  - JSON that does not parse says where and why — "line 3, column 54: expected `,` or `}` after the value, found `https`; a `"` inside the string before it must be written `\"`" — and a click puts the caret there. A trailing comma, which lenient parsers let through, is a warning.
  - A bid response inside something else — an envelope (`{"data":{…}}`), an array, a string holding JSON, a log line — is found and offered: **Use the response found at /data**. The issues record the choice, their paths lead into the text you pasted, and an edit ends it. A lone bid, a `seatbid` member, VAST or Native next to other members, and a bid request in the wrong field are offered too.
  - Markup that is plainly VAST, Native or HTML although `mtype`, the impression or the AdCOM media says otherwise is rendered as the bid says, with **Render as VAST** beside it: for that bid and that input only, shown as overridden wherever the bid is.
- **Format any markup.** **Format** (⇧⌘F) in the Response, Request and Client editors pretty-prints JSON (OpenRTB, Native), VAST XML and banner HTML, and unescapes text copied out of a JSON string first (escaped twice, too). Only whitespace changes:
  - JSON keeps key order, number spelling and escapes.
  - VAST gets one element per line; an element's text and CDATA (URLs, macros) are kept as typed, so every value reads the same.
  - HTML gets line breaks only where the browser ignores whitespace with the default styles — around block elements and `<br>`, in `<head>`, before the first content of a line — so inline runs such as `<a><img><img></a>` stay on one line and the creative renders as before. `script` (a legacy `<!-- document.write('<script…></script>') -->` too), `style`, `textarea` and `pre` are kept as typed; an element's own `style` counts (`display: inline…` or `none`, `white-space: pre…`), and an element that is not rendered (`hidden`, `template`, a closed `dialog`) never breaks a line. Indentation stops deepening after 32 levels. (A stylesheet rule that makes a `div` inline-block can still show a new line break as a space; ⌘Z undoes Format.)

  The Inspector's **Markup** view shows the selected bid's markup formatted, also as the device receives it once the exchange's macros are substituted, with **Copy**; the Network window and the Client tab show JSON, XML and HTML bodies formatted too.
- **The exchange's part, too.** Like an exchange (OpenRTB 2.6 §4.4), the simulator substitutes its `${AUCTION_*}` / `${OPENRTB_*}` macros in the bid's inline `adm` — HTML, Native JSON or VAST XML — before the device sees it; VAST `[MACROS]` stay for the player and are filled when each tracker fires. Markup the DSP returns after the win (`nurl` response, `display.curl`) is used as delivered.
- **Pick the bid.** Every bid across all seats is listed under its impression, in response order: price, format, size, seat, and a dot for its worst issue. Optionally paste the bid request too: it resolves Native asset types, the impression size and placement, and request-side macros. The bid's impression names its ad unit: `imp.rwdd` (or `imp.ext.is_rewarded_inventory`, `imp.ext.prebid.is_rewarded_inventory`; AdCOM `placement.reward`) makes it rewarded, `imp.instl` or `video.plcmt` 3 (AdCOM `display.instl`) interstitial.
- **Says what kind of ad it is, and teaches it.** The label beside the device's name names the ad on the device — "Rewarded video", "Interstitial, HTML rich media (MRAID 3)", "CTV instream pod of 2" — and follows every render. Click it for that ad's own explanation; pin it to keep it open. It explains a no-bid, a lost bid and a bid that cannot be shown the same way.
  - **How you can tell**: each fact with its exact path and value in the pasted JSON or markup (`imp[0].rwdd = 1`, `<VAST version="4.2">`), and, apart from them, what was assumed because nothing said so.
  - **What happens on the phone**: three to five steps with this ad's numbers — skippable after 5 s, the reward at 15 s, the end card, what a tap opens on this device.
  - **When money changes hands**: the price, the win notice, `burl`, impressions and viewability as the tracking plan fires them, and where a specification leaves it to the exchange.
  - **Words to know**: only the terms this ad uses, with their place in the specification.
- **Render it as a device would**
  - HTML and rich media in a sandboxed web view with an MRAID 3.0 bridge. Bridge calls are logged. Clicks and navigations are recorded instead of leaving the simulator. `setOrientationProperties` turns the app for an interstitial, `expand` fills the simulated screen and `resize` draws over the app, where the ad asked to be. Turning, folding or spanning the device keeps the creative running: its page is resized and MRAID fires `sizeChange`. The page sees the simulated device, not the Mac: `screen`, `devicePixelRatio`, `navigator.platform`, languages, Chrome's `userAgentData` on Android, and the orientation with `orientationchange` (iOS keeps reporting the upright screen, Android turns it).
  - Touch, as on the device. On phones, foldables and tablets the mouse is a finger for HTML creatives and HTML companions, in every frame: they see `TouchEvent`, `ontouchstart`, `navigator.maxTouchPoints` 5 and a phone's answers to `matchMedia('(pointer: coarse)')` and `(hover: none)`, so they take their mobile path.
    - A click is a tap: `pointerdown` (`pointerType: "touch"`), `touchstart`, `pointerup`, `touchend`, then `mousemove`, `mousedown`, `mouseup` and the click, in a phone's order. A creative that cancels the tap (`preventDefault()` in `touchstart` or `touchend`) gets no click, as on a phone. If `touchend` hides what was under the finger, the click lands on what is under it then, so an accidental click-through on the link beneath shows up as it would on a phone.
    - A drag is a swipe: `touchmove` events on the element the finger went down on, and no click. It scrolls what a finger would scroll (an `overflow` carousel, a long page; CSS `touch-action` respected) unless the creative cancels it, and on release it coasts and settles on the carousel's scroll-snap point.
    - There is no hover, text selection or drag-and-drop. Events a creative dispatches itself are left alone.
    - Each gesture is a line in the log: "Tap at 120, 340", "Swipe left 180 pt in 220 ms", with what the creative did with it. A landing page opened when a swipe's finger lifts counts as a click, however long the swipe took.
    - Not emulated: two-finger gestures, long press, and CSS `@media (hover)` / `:hover` rules in stylesheets, which still see the Mac's mouse. The synthetic events have `isTrusted: false`; the click is the real one. The wheel and trackpad scroll the feed as before, and right-click still offers Inspect Element.
  - Click-throughs open what the device would open, over the publisher app, so you can see the jump to the advertiser's app:
    - A deep link (`lazada://product/123`) opens its app, shown with the link, its route and its parameters. **Device** under the device chooses whether deep links' apps are installed; when they are not, the bid's fallback opens (Native `link.fallback`, AdCOM `urlfb`), or nothing does and the device says why.
    - Android `intent://…#Intent;scheme=…;package=…;end` links open the app when installed (named by `package`, `component` or `scheme`), else their `S.browser_fallback_url`, else the bid's fallback, else the package's Google Play page; `scheme=https` is a web page, and iOS cannot open them. `javascript:`, `about:` and `data:` links open nothing, and `mraid.playVideo` is the SDK's own player, not a jump.
    - App Store links (`apps.apple.com/…/id…`, `itms-apps:`) open the App Store page on iOS and Google Play links (`play.google.com/store/apps/details?id=…`, `market:`) Google Play on Android; on the other platform they are web pages, or nothing opens them.
    - The store's page looks like the store's: on Android the Google Play app (icon, title, developer, "Contains ads", rating, downloads, age rating, **Install**, screenshots, "About this app"), on iOS the App Store (icon, name, **GET** or the price, ratings, age, category, size, screenshots, description; **Done** on the sheet an SDK presents, the App Store app's tabs when `itms-apps:` opens the app), in light and dark, on phones, foldables and tablets. It is filled from the app's public listing, which is loaded by the app id alone and read on your Mac; what the listing does not say is not shown. **Link details** at the end of the page has the click's own link and its decoded parameters (`referrer`). Offline, or when the listing does not load, the page says so and shows what the link says. The listing is a child of the click's Network entry ("store listing"), its pictures are children of the listing; Back, Render, Reset or another click cancels them, and the last few apps are remembered for the session. The app-install sample's listing is built in: it is shown in every mode and nothing is requested. Install and GET do nothing.
    - Web pages open in the in-app browser (SFSafariViewController, a Chrome Custom Tab), showing the URL and its parameters; Simulated mode does not load the page. In Real mode — or in Simulated mode with **Follow redirects…** in the browser, which asks before it sends that one click and withholds the pasted request's identifiers — the browser follows the page's redirects: HTTP ones (at most 10), and the page's own (script, `<meta>` refresh, `Refresh` header; at most 5 pages). A page's own redirect is found by running the HTML already received for at most 5 s in an isolated web view that can reach no network, and no URL is requested twice for one click: a click server that redirects to Google Play opens Google Play on Android, one that ends on a deep link opens the app, and **an ordinary web page is shown in the browser as a phone shows it** (Real mode; in Simulated mode after **Show the page…** and its confirmation). The page is drawn from the answer the chain received, never requested again; it loads its scripts and pictures and runs, with the simulated device's User-Agent, screen and touch and no cookies; where it goes by itself (at most 20 times) or with a tap stays in the browser, and a store, app or system link it reaches opens on the device without being requested. Each of its loads is a child of the click's Network entry (source `landing page`). Otherwise the browser shows the last URL and its HTTP status, or why it stopped. Each hop is a child of the click's Network entry; Back, Render, Reset, Lose, Offline and leaving Real mode stop it. Universal Links and App Links open as web pages: the simulator cannot know which domains an app claims. `tel:`, `sms:` and `mailto:` open Phone, Messages and Mail.
    - iOS shows "◀ The Daily Brief" in the status bar after a jump to another app, Android a Back control; the in-app browser and store sheets have Done or close. While something covers the publisher app the ad is not in view: viewability timers stop, MRAID exposure is 0 and its video pauses (full screen too), until you go back; then it plays on. A creative's page is hidden (`visibilitychange`) and its media stand still.
    - **Device** also shakes the device (`devicemotion`, for shake-to-open ads), sends the user Home, locks the device or lets a call come in; the ad goes to the background and comes back as it does after a click.
    - The click's Network entry and the lifecycle log say what opened and why ("Deep link: no installed app opens lazada: links → Fallback https://…: Opens in the in-app browser").
  - Open Measurement, as an app with the OM SDK runs it: verification scripts load and get the session's events. See [Open Measurement](#open-measurement).
  - Image banners (OpenRTB 3.0 `display.banner`).
  - Native 1.0, 1.1 and 1.2 in in-feed, content-stream and app-install layouts, with the privacy link and per-asset clicks.
  - VAST video and audio: skip (from `skipoffset`, else the request's `video.skip` / `skipmin` / `skipafter`), mute, pause, countdown, click-through (a tap on the video or **Learn more**, from the ad's first frame and on the last frame after its end), progress bar, companions as end cards in full screen (the one that fits the screen's shape, filling it; `renderingMode` `concurrent` shows one during the video instead), industry icons such as AdChoices, ad pods in `sequence` order, and wrapper chains up to 5 levels. An ad whose required companions (`CompanionAds@required`) cannot be shown — on CTV, none can — is not played (error 602), and a wrapper's `BlockedAdCategories` reject a matching ad (error 205).
  - Placements: inline banner, in-feed, interstitial, rewarded and CTV instream. The bid picks a sensible one (a rewarded or interstitial impression in the request first, then its `video.plcmt` / `placement`; a 320×480 bid is an interstitial, Native is in-feed, video full screen unless it is in-page or no larger than 300×250; a CTV device plays instream); you can change it. Full-screen ads have a close control with a 44 pt (Apple) or 50 pt (Android) hit area: after 5 s on a display ad, when a non-skippable video ends, 3 s into an end card. Closing the ad gives the publisher app back. Timers stand still while something covers the ad.
  - Rewarded: a countdown to the reward, "Reward granted" when the video ended (or a display ad was on screen for 15 s), and a close control from 5 s on that asks, in the platform's own dialog, before the reward is given up.
  - CTV: full-screen pod playback ("Ad 1 of 2"), remote-style focus with the arrow keys, Return, Escape and Space, and no click-through.
- **Devices.** 28 devices (the iPhone 18 Pro by default): iPhones from SE to 18 Pro Max, Android phones, foldables including the iPhone Duo (folded or unfolded), the Surface Duo (one screen or spanned across the hinge), iPads and four CTV platforms, in portrait or landscape, each with its own system chrome and mock app. See [Devices](#devices).
- **Tracking at the right moment.** Trackers fire when a real SDK or player would fire them, with OpenRTB, AdCOM and VAST macros expanded and unknown macros reported. A **Viewability** slider scrolls the ad in and out of view and drives the MRC rules: 50% for 1 s for display, 50% for 2 s for video. **Fire** buttons trigger events by hand. See [Tracking and macros](#tracking-and-macros).
- **Network log.** Every request in real time as a list, a relationship tree and a waterfall, with details, filters, HAR export and copy as curl — docked under or beside the ad, or in a window that can stay on top. See [The Network window](#the-network-window).
- **A timeline of every play.** The **Log** tab answers what happened to the ad, why, what it sent and what has not happened yet, one section per play ("Replay 1 · Pixel 8 · Interstitial · Simulated"):
  - Each row has its time since the render, the event, why it happened ("first frame", "50 % in view for 1 s", "the in-app browser covers the app", "the user") and what it produced. It opens to each request: template → value, the macros left as they are, "recorded, not sent" or the HTTP status, and a button that shows the Network log. A cause always comes before what it caused.
  - A render that fails or waits says so in one row: no bid, no markup, markup that does not load, a win notice that needs Real mode, unreadable Native, a VAST without a playable ad, an image or creative that does not load.
  - **Not yet** lists the events the ad can still produce, and when ("at 7.5 s of 15 s", "after 1 s with 50 % in view"), with the requests each would send. An event that is held back says by what (30 % in view, paused, covered by Google Play, the win notice needs Real mode), and **Not applicable** says why the rest cannot happen here (no tracker asks for it, not skippable, a CTV player has no click-through). What has not happened is never called a failure.
  - Mode and device changes are separators. Show everything, the rows that produced trackers, or problems; search by event, URL or source; copy a row, a play or the whole timeline as text. The log keeps the newest 500 rows and says how many it dropped.
- **Record it, share it.** The ● button beside the zoom (**⌥⌘R**) records the simulated device — exactly what is on it, HTML creatives and video included — as an H.264 MP4 with the ad's sound, at 30 or 60 pictures a second:
  - Record and stop at any time, or **Record a Render** from the menu beside the button: it renders, and stops a moment after the ad is closed or the video has ended (a banner or Native ad: after 15 s without a touch). The recording follows the device when it turns, zooms or scrolls, stops after 2 minutes unless you choose otherwise (never more than 10), and shows where the device was touched as a soft ring.
  - The review plays it in a loop: cut its start and end, then **Save…**, **Copy**, **Share…**, show it in Finder, or **Export GIF** (12 pictures a second, at most 480 pixels wide and 20 s, with its size). **Copy Screenshot** (⌥⌘C) and **Save Screenshot…** give the device as a PNG at 2×. Around the device: the canvas, white or black.
  - **Save Report…** writes one HTML page to hand on: the device's picture, the setup, what the ad is, the timeline with every request, what has not happened and why, issues and requests. It runs no script and loads nothing, and the pasted request's identifiers (device, user, address, location, consent) are replaced unless you tick the box.
  - No screen-recording permission is needed or asked for: macOS lets an app capture its own windows (macOS 14.4 and later; before it, the screenshots still work). While recording, macOS shows its sharing sign in the title bar. Nothing is uploaded: recordings stay in a temporary folder until you save them, and are deleted when you quit.
- **Validation.** The inspector checks the response against the detected OpenRTB, Native and VAST versions: required fields, wrong types, invalid URLs, non-HTTPS trackers when the request requires secure creatives, an `adm` the DSP escaped twice (`openrtb.bid.adm.escaped`; a device could not read it, so it is rendered as received), missing playable media, wrapper depth, and fields that belong to another version. Each issue has a severity, a code, a message and a location (a JSON pointer or a VAST element path); a click shows the place in the editor, also inside escaped JSON and inline VAST, and with several bids **This Bid** narrows the list to the selected one's.
- **Would an exchange keep this bid?** With the bid request pasted beside the response, every bid is checked against what the request asked for, as an exchange's own auction and creative rules would:
  - The auction: `bseat` / `wseat`, `bidfloor` and `bidfloorcur`, deals (their floor, seats, advertisers, and bids a private auction does not take), `cur`, unknown impressions, several bids for one.
  - The advertiser: `bcat` / `acat` with `cattax`, `badv` (an entry covers its subdomains), `bapp`, `battr`, `wlang`.
  - Display: `w` / `h` / `format` (ratios and the old ranges too), `mimes`, `api` (an MRAID creative where no MRAID is supported), `expdir`, plain HTTP where `secure` is 1.
  - Video and audio, once the VAST is resolved: `protocols`, `mimes`, `minduration` / `maxduration` / `maxextended` / `rqddurs`, `linearity`, `skip`, VPAID and Open Measurement, bit rates, `delivery`, the player's shape, companions, pods (`maxseq`, `poddur`, `mincpmpersec`, `slotinpod`).
  - Native: image sizes, event trackers, `privacy`, `assetsurl` / `dcourl`, beside the required assets and lengths. DSA: `regs.ext.dsa` (or `regs.dsa`) and the bid's `ext.dsa`. OpenRTB 3.0 and AdCOM have the same rules where they have the members.

  A warning is what an exchange would drop the bid for, a note what is worth a look; each names the request's side (`/imp/0/bidfloor`), and nothing is said where the request does not say. The answer is at the top of the issues, with the loss reason an exchange would give, and **Copy** takes it with every reason. An exchange has rules of its own that no request tells.
- **Extensions and DSA in the Inspector.** `bid.ext`, `seatbid.ext` and the request's `imp.ext` as a collapsed outline, the DSA information of both sides in words, and a search of the whole outline.
- **An inspector that opens to what matters.** The selected bid as an outline, open to the bid's fields and its trackers: the auction's notices, AdCOM events, Native trackers, and every VAST impression, event, click, error and verification, also before the first render. While a play is on the device each tracker says what became of it ("recorded", "sent", "failed", "not fired"), a closed row how many of its trackers fired, and the line on top the total. What you open or close stays so for the next bid. Arrow keys move, open and close, Return toggles, ⌘C copies a value.
- **An ad slot that says what it waits for.** Without an ad the slot is an opaque card, readable over the app in light and dark on every device: click an idle slot to render the selected bid (or press ⌘R), a failed or lost one to render it again. A slot whose markup needs the win notice offers **Switch to Real…**, which only opens the confirmation; in Real mode the button says that it sends trackers.
- **Ask an AI about the session.** The [Assistant](#the-assistant) asks your own Claude or Codex command what went wrong, whether anything clicked or redirected by itself, and who may be paying — with the ad fenced as untrusted data, no tools, and the request's identifiers redacted.
- **Samples that work offline.** Built-in samples cover every supported format and version: HTML and MRAID (one with its own OM verification script, which shows on the ad what the session sends it; one an app-install ad for an invented game), Native 1.0–1.2, VAST 2.0–4.2 (a wrapper chain, a CTV pod and an audio ad included), OpenRTB 3.0 and a no-bid. Requests that declare OMID (API framework 7) name the integration in `source.ext.omidpn` / `omidpv`. Sample media is generated on the Mac on first use and cached under `~/Library/Caches`: a 15 s 1280×720 H.264 MP4 with a timecode, a 15 s AAC tone, and PNG images.
  - **App install, MRAID interstitial to the store** (`ortb26-app-install`) shows the whole way from the ad to the store and back without any network: its Install button opens the game's page in Google Play on Android and in the App Store on iOS, with its icon, rating, description and screenshots, in every mode, Offline too. The listing is built in and the pictures are drawn on the Mac (local entries under the click in Network): no store is asked, as neither app id can be a real app's.

## The Client tab

A request composer in the right panel of every window, for sending a bid request to an exchange, SSP or DSP endpoint and seeing what comes back on the device.

- **Compose.** Method (**POST**, or **GET** for an endpoint that takes its query in the URL), the endpoint URL, headers and the body you type. New requests carry `Content-Type: application/json` and `x-openrtb-version: 2.6`; turn headers off, edit them or add your own. **Format** (⇧⌘F) pretty-prints the body (JSON, XML or HTML) without reordering it, and unescapes a body copied out of a JSON string.
- **Send** (⌘↩) makes a real request, in Simulated mode too: the line under the URL names the host it goes to, and says when Offline holds it back. It goes through the window's network gate, with the simulated device's User-Agent (the iPhone 18 Pro unless you pick another device) and an explicit `Accept-Language`, unless you set those headers yourself. The endpoint may be plain `http://` or `https://`. **Cancel** (⌘.) stops it. A request that cannot be sent says why: a URL that is not http(s), a header name that is not a token, a value with a line break, a header set twice. A body that is not JSON is sent as typed, with a warning.
- **The response**: status, time, size, headers, and the body, pretty-printed when it is JSON, XML (a VAST answer) or HTML. Any status is shown, error bodies included.
- **On the device.** A 2xx response with a body goes into the **Response** editor and the request into **Request**, so the simulator takes the bid's format from both (`mtype`, the impression's media types, the markup) and its placement from the request (rewarded, interstitial, in-feed …). Simulated and Offline windows render it at once; in Real mode the editors are filled and the device waits for **Render**, since rendering sends the bid's trackers. A 204 or an empty body is no bid and leaves the simulator alone. The tab says what the simulator made of it: "OpenRTB 2.6 · 1 bid · Video · Rewarded · iPhone 18 Pro".
- **Saved requests.** **Save** (⌘S) keeps the request with its last response and the device it was sent as; **Saved** lists them (newest first, searchable) in every window. Open one to send it again, or **Render** its saved response on its device without sending anything. Duplicate and delete from the list. A click opens a request; ⌘-click and ⇧-click select several (then **Select All**, or ⌘A), and **Delete…** in the footer, the context menu or the Delete key removes them all after one confirmation — only the requests the search lists, never one it hides. **Groups** sort them: right-click › **Move to Group** (or **Move to** in the footer for the selection) puts requests in an existing group or a **New Group…**, and each group is a section you can fold (remembered) with **Select All in Group**, **Rename Group…** and **Remove Group…** in its ⋯ menu — removing a group keeps its requests. A request is in one group at most; names ignore case ("G24" and "g24" are one group); the search matches group names, and Save, Save as New, Duplicate, export and import keep the group. Each is a JSON file in `~/Library/Application Support/CcinnOpenRTB/Requests/`, readable only by your account; it holds your headers (credentials included) and the request's personal data.
- **Move them to another Mac.** **Export All…** (in **Saved**, or the ⋯ menu) writes every saved request with its last response to one JSON file; on the other Mac, **Import…** reads it in one go. Requests are merged by id: a copy here is replaced only by a newer one, so importing twice changes nothing. A damaged entry is skipped and counted, never fatal. The export holds your headers (credentials included) and the requests' personal data, and is written readable only by your account: keep it private.
- **Copy as curl** (in the ⋯ menu) copies exactly what Send would put on the wire (with `--location --max-redirs 10` when the request follows all redirects).
- **Redirects.** Each request has its own setting, next to **Body** and **Headers** (Settings ▸ Network ▸ Client sets it for new requests):
  - **Follow redirects within the origin** (the default): hops within the endpoint's scheme, host and port are followed; a redirect anywhere else (another host, scheme or port, http↔https included) is the answer, so nothing you typed — custom credentials such as `X-Api-Key`, the request's personal data — goes where you did not point. A **Follow to ‹host› and Send** button sends that same request again following every redirect, for that send only (the request's setting stays as it is), and opens on the chain; it is offered only while the request is unchanged and only when following can go further.
  - **Follow all redirects**, as `curl -L` does: every hop, at most 10, loops detected. `Authorization`, `Proxy-Authorization` and `Cookie` stay behind on a hop to another origin; your other headers and, on 307 and 308, the POST and its body go along. A downgrade to http is followed and flagged.
  - **Don't follow redirects**: the first 3xx is the answer.

  On every hop, 307 and 308 repeat the method and body; 303 (and 301 or 302 after a POST) continue as a GET without the body.
- **The redirect chain.** The response's **Redirects** tab lists every request of the chain in order: method, URL, status, the `Location` it pointed to, time, the body it carried, what changed on the way (method, body, headers left behind, a downgrade to http) and why the chain ended (not followed, a loop, more than 10 hops). A loop, too many hops or a target that is not http(s) is an answer you can inspect, not an error. The request is a **Bid request** entry in the Network window, each hop a child entry with the same notes.

## The Sync tab

Cookie mapping (user sync) as the device's browser would run it: an SSP's sync endpoint redirects to a partner's pixel, the partner redirects back to the SSP's `setuid` URL with its user id, and each side keeps a cookie. When a match rate drops, nothing errors — this tab shows why.

- **Run** (⌘↩) a start URL — the SSP's sync endpoint or a partner's pixel — on a **page** (the publisher URL: its site decides which cookies are third party, its origin is the `Referer`). The request goes out as an image pixel would, every redirect is followed, and the window's **cookie jar** is read before and filled after every hop. The line under the URL says where the requests go, in which mode.
- **The browser** follows the simulated device (Safari on iPhone and iPad, Chrome on Android, a TV app on CTV), or pick one; it decides the third-party cookie policy *and* the User-Agent the partners see:
  - **Safari** and **iOS app web view** — WebKit blocks third-party cookies: the same chain that works in Chrome stores nothing here, and the tab says so.
  - **Chrome on Android** — `SameSite=None; Secure` required, a cookie without `SameSite` is Lax (not stored or sent cross-site), `Partitioned` cookies (CHIPS) kept per top-level site.
  - **Android app WebView** — third-party cookies are off unless the app turns on `acceptThirdPartyCookies`.
  - **Firefox** — Total Cookie Protection: kept per top-level site; cookies set first party are not visible.
  - **TV app** — no browser cookie jar shared with the web.

  A jar belongs to one browser: choosing another starts an empty one.
- **Consent macros** in the start URL are filled from the values you give: `${GDPR}`, `${GDPR_CONSENT_<id>}`, `${GDPR_PD}`, `${ADDTL_CONSENT}`, `${US_PRIVACY}`, `${GPP_STRING_<id>}`, `${GPP_SID}` (IAB TCF "URL-based services" and GPP URL macros, URL-encoded).
- **Every hop** shows the cookies sent, the ones withheld and why (`SameSite=Lax` on a cross-site request, third-party blocked, `Secure` over http, kept for another site), and what became of each `Set-Cookie`: stored with its attributes, or rejected with the reason (`SameSite=None` without `Secure`, Lax by default from a cross-site response, a public-suffix or mismatched `Domain`, `__Secure-` / `__Host-` rules, `Secure` from http, too large).
- **Verdicts**: the ids passed along (`Mapped: dsp → uid=abc123, passed to ssp.example/setuid`), "no id" answers (`uid=0`, `undefined` …: no cookie for this user, or an opt-out), placeholders a partner left unsubstituted in its own URL (`$UID`, `${UID}`, `[UID]`, `{uid}`, `{{.UID}}` — an id placeholder loses the match; a URL passed along, `redir=…` or AppNexus-style `getuid?<url>`, is the next party's template and is not flagged), cookies blocked by the browser, where the chain stopped, and — for a run that failed — what happened before it failed.
- The jar follows the browsers' storage model: a host-only and a `Domain` cookie of one name are two cookies (both sent), an http response cannot replace a `Secure` cookie, expiry is capped at 400 days, at most 180 cookies per domain, and a `Set-Cookie` with a control character is ignored. The `Referer` is the page's origin, and is dropped on a downgrade to http.
- **Run Again** reuses the jar, so a second run shows whether the mapping is stable; **Cookie Jar** lists the cookies by domain; **Clear Cookies** starts over. The jar lives in the window's memory only: it is never the Mac's browser cookies and is never written to disk.
- Sync requests are **User sync** entries in the Network window, each hop with its cookies. They are sent in Simulated and Real mode (you pressed Run), recorded and not sent when Offline.

Not modelled: a real browser's other heuristics (ITP's classification, storage-access prompts), and scripts in iframe syncs.

## The Prebid tab

Official [Prebid.js](https://prebid.org) on a simulated publisher page: choose a release and the bidders, send their requests to the real endpoints, and see the bids on the device.

- **Version.** Every release on npm; the default is the newest one at least two weeks old (a brand-new release can carry fresh regressions, or a compromised publish). Its files — the official loader `dist/bundle.js?modules=…`, its manifest and chunks — are fetched from jsDelivr through the window's network gate and cached in `~/Library/Caches/CcinnOpenRTB/prebid`, so a release once loaded also runs Offline (its bidders' requests are then recorded, not sent).
- **Bidders.** **Add Bidder** searches every bid adapter of that release, aliases included, with their IAB GVL ids (from the release's `metadata/modules.json`); each bidder's params are JSON. The page loads exactly the adapters of the bidders you added, plus the consent modules you use. A bidder the release does not have, params that are not a JSON object, or an ad unit without a code, a size or a bidder are flagged before anything loads.
- **Ad units**: code (the div id), banner, video (outstream) or native, and sizes. The tab starts empty: no bidder is asked by default. **Insert Example** adds Prebid's public AppNexus test placement (`placementId` 13144370); running it sends a real bid request to AppNexus.
- **Consent (static)**: TCF (GDPR applies or not, the TC string; purposes 1–11 and the bidders' vendors are consented), US Privacy and GPP, set with `cmpApi: 'static'` so no CMP is looked up.
- **Run Auction** (⌘↩) loads the page and calls `pbjs.requestBids` with your timeout; **Stop** (⌘.) unloads it. The line under it names the bidders it asks, and says when Offline holds the requests back.
- **The bidders see a page on the device.** The page is at your page URL (`https://news.example/article` by default): `location`, Prebid's referer detection, `pageUrl` and a secure context all say so, and nothing is fetched for it. Its requests are built by WebKit's own `Request` (method, headers, body and its `Content-Type` as Safari sends them) and carry the device browser's User-Agent, `Accept-Language`, `Origin`, `Referer` (the page's origin, under the default `strict-origin-when-cross-origin` policy) and `Sec-Fetch-*`; Chrome on Android adds its client hints (`Sec-CH-UA*`, `navigator.userAgentData`, which Prebid reads into `device.sua`). Its scripts read the device's screen (402×874 at @3x for the iPhone 18 Pro), viewport, pixel ratio, `navigator.platform`, `navigator.vendor` and touch points. Prebid runs with its production configuration (debug off), so adapters behave as on a live site.
- **The browser's rules.** A cross-origin request that needs one gets its CORS preflight (`OPTIONS`, in the Network window); a bidder whose answer does not allow the page's origin — no `Access-Control-Allow-Origin`, `*` on a credentialed request (Prebid's `withCredentials`), no `Access-Control-Allow-Credentials: true` — loses it as it would in Safari, and the **Log** says why. http from the https page is mixed content and is refused (the Mac's own `localhost` aside, for a local test bidder). The page reads only the response headers the bidder exposes.
- **Results.** **Bids** lists every bid: bidder, CPM, size, format and ad unit. **Render** shows one on the device as an OpenRTB 2.6 bid of that bidder (`${AUCTION_PRICE}` filled with its CPM, a VAST tag wrapped, Native from its ORTB response), with the simulator's placements and trackers. **Timeline** lists Prebid's events with their times: each bidder's request, response, no-bid, timeout and error. **Syncs** lists the image and iframe user syncs the adapters asked for; **Use in Sync Tab** puts one in the [Sync](#the-sync-tab) tab, on the same page, to run with its cookie jar. **Log** shows Prebid's warnings and errors: invalid params, rejected bids, consent.
- Each bidder's request is a **Bid request** entry in the Network window (source `prebid › page`) with its headers and body, sent in Simulated and Real mode (you pressed Run), recorded and not sent when Offline. Prebid's own files are **Content** entries.

**What the page can reach.** Everything goes through the network gate. `fetch`, XHR and `sendBeacon` are sent by the app. The only scripts that load are Prebid's own files of the chosen release, handed to the page from the cache as same-origin `blob:` scripts whose `integrity` WebKit still checks; any other script URL is refused and logged. User-sync images and iframes are listed, not loaded. WebRTC and WebTransport (their own sockets) are removed and workers refused, in every frame; following a link does nothing. A Content-Security-Policy and a WebKit content rule list block every other load (stylesheets, images in markup, media, WebSocket, forms …), and the page cannot navigate away. Every auction is a fresh visit (website data is emptied first; `document.cookie` lives in memory) and its requests carry no cookies — Safari, the iPhone's browser, sends no third-party cookies anyway; to see a mapped id, run the sync in the Sync tab.

Not modelled: rendering the winner inside the page (`pbjs.renderAd`, Prebid Universal Creative), ad server targeting, user ID, RTD and analytics modules, Prebid Server (`s2sConfig`), the preflight cache (each request that needs a preflight gets one), and how `Origin` and `Referer` change after a cross-origin redirect.

## The Network window

Watch the ad and its requests at the same time. The toolbar's **Network** button shows the log where it was last, or hides it (**⌃⌘N**); its menu, the **Network** menu and the log's own header move it: **Dock at Bottom**, **Dock at Right**, **Separate Window**. One place at a time, for the whole app and remembered across launches; what is selected and filtered goes with it.

- **Docked**, the log is part of each main window and shows that window's session. Drag its divider to resize it (a double click restores the size), collapse it to its header, close it. The device fits itself to the room that is left, and the ad is never reloaded.
- **In its own window** (also **Window ▸ Network**, **⌥⌘N**) it shows the session of the focused main window. **Keep on Top** (the pin, **⌃⌘T**) keeps that window above the others, in every Space and over a full-screen main window; it steps behind a window that shows a sheet (the Real-mode confirmation, an alert) until the sheet is gone.

Docked or not, the log is the same:

- **List**, updated in real time: sequence, time since Render (`+312 ms`, `+7.23 s`, `+34:42`; the exact milliseconds are in the tooltip), category, trigger, host and path, mode, status and duration; two lines a row where there is no room for columns. It follows the newest request until you scroll up; **Jump to Latest** (with the number of new requests) or scrolling back to the end resumes.
- **Sections.** Each Render, Reset, Lose and mode change is a thin separator, so a session with several plays reads in sections. Separators are not requests: exports never contain them.
- **Media files fold their requests.** The byte ranges of a video, or an HLS stream's playlists, keys and segments, are one row with their number, bytes and least good outcome; the triangle (or → and ←) unfolds them. A range the player dropped on its own reads **dropped**, not failed. Totals, search, the tree and the export still see every request.
- **This render** (on in the dock, off in the window) keeps the ad's requests since the last Render, Reset or Lose, and leaves out those of the Client, Sync and Prebid tabs. One-click **chips** narrow the list to a category, with live counts.
- **Problems stand out**: requests that failed or were answered 4xx/5xx, trackers not sent in Real mode, chains that end on a redirect, and unknown macros are marked in the list, counted in the header (`23 sent · 2 failed · 1 unknown macro`) and have a chip of their own.
- **Tree** of relationships. A request's parent is the request that delivered the document its URL is in: each VAST tracker, media file and companion (its image, an HTML or iframe companion's own loads and navigation) hangs under the wrapper or inline hop that delivered it; the trackers, clicks, navigations and creative loads of markup delivered by `nurl` or `display.curl` hang under that request; URLs written in the bid response itself (`nurl`, `burl`, `lurl`, AdCOM events, the AdCOM banner link) are roots. Redirect hops hang under their tracker. A tracker never parents a navigation: the requests of one click share its trigger.
- **Waterfall** timeline.
- **Details**: the URL template next to the expanded URL with macros highlighted, replaced and unknown macros, query parameters, request and response headers, the redirect chain, and a preview of the request and response bodies — JSON, VAST XML and HTML **Formatted** (unescaped when they hold a JSON string) or **Raw**.
- **Filters** by category, mode, problems and text. **Follow** keeps the newest entry in view. **Clear** empties the session's list.
- **Content** entries have a badge of their own colour and icon that says they are no tracker. A VAST tag or wrapper URL shows the URI as written next to the URL actually requested (the player expands VAST macros in it). The request headers are the ones actually sent.
- **Export HAR 1.2.** Entries carry custom `_ccinn` fields: `sequence`, `category`, `trigger`, `source`, `mode`, `delivery`, `parent`, `template` and `macros`. A bid request's body is its `postData`.
- **Copy URL** and **Copy as curl**. The curl command is shell-quoted and uses `--globoff`, so VAST `[MACROS]` are not read as curl globs. A bid request's body goes in `--data-raw` (never `--data-binary` or `-d`, which would read a body starting with `@` as a file to upload), with its line breaks; other control characters are written as JSON `\u00XX` escapes.
- A session keeps at most 10,000 entries. The oldest are dropped first.

| Category | What it is |
|---|---|
| `win` | Win notice: `nurl` (2.x) or `purl` (3.0) |
| `billing` | Billing notice: `burl` |
| `loss` | Loss notice: `lurl` |
| `impression` | VAST `Impression`, Native `imptrackers` and impression event trackers, AdCOM impression events |
| `viewability` | Native `eventtrackers` 2–4, AdCOM events 3–5, VAST `ViewableImpression` |
| `event` | VAST tracking events: `creativeView`, `start`, quartiles, `complete`, `progress`, `mute`, `pause`, `skip`, … |
| `click` | Native `clicktrackers`, VAST `ClickTracking` and `CompanionClickTracking` |
| `navigation` | A click-through target: Native `link.url`, VAST `ClickThrough`, `mraid.open`, `window.open`, links |
| `error` | VAST `Error` URLs with `[ERRORCODE]` |
| `verification` | VAST `AdVerifications` tracking, such as `verificationNotExecuted`, and the OM verification scripts themselves |
| `content` | What the app fetches to render the ad: VAST wrappers and tags, images, media, Native `assetsurl`, `display.curl` markup; the public listing a store page shows, and its pictures; Prebid.js's files and its version list |
| `creative` | Whatever the HTML creative loads, or tries to load |
| `bidRequest` | A bid request you sent from the Client tab, or one a Prebid.js adapter sent from the Prebid tab, with its method, headers and body |
| `userSync` | A cookie-sync request from the Sync tab, with the cookies sent and set on each hop |

In HAR exports the mode is `_ccinn.delivery`: `simulated`, `network` (Sent), `blocked`, `offline`, `local`, `renderer` or `browser`; `_ccinn.mode` is the session's tracking mode.

| Mode | Meaning |
|---|---|
| Simulated | Recorded, not sent |
| Sent | Sent by the app: a tracker in Real mode, or a content fetch |
| Blocked | The creative tried to load it, and the sandbox blocked it |
| Offline | Content the session did not load because it is Offline |
| Local | Served on the Mac: a `data:` URL or built-in sample media |
| Renderer | Loaded by the web view itself: a Real-mode creative's own loads, injected script trackers |
| Browser | A click-through opened in the default browser |

## The Assistant

Ask your own **Claude** or **Codex** command-line tool about the session: which steps of the render had anomalies, whether anything was clicked or redirected by itself, which trackers fired and which did not and why, who may be paying for the ad. Open it with the sparkles button or **⇧⌘A**; it stays beside the device, can be made wider, and pops out into a window of its own. **⌃⌘A** starts a new conversation, **⌥⌘A** lists them; Return sends, ⇧Return starts a line, Esc stops.

**What it knows.** The play on the device (or the last one): device, placement, mode, the bid, the issues, the Log's timeline with causes and offsets, what has not fired and why, every Network entry of the play (category, trigger, parent, host, path, parameters, outcome, timing, redirects), a tally per host, the click-through and blocked automatic redirects, the console, then excerpts of the markup, the request and the response. All of it within 64 KB, the most useful first; what does not fit is said. A conversation remembers its play: after another render, a follow-up stays with the first one until you tick **Include the new state**. Answers cite the timeline offset or the Network entry, and tell what is shown from what is inferred.

**What is sent, and to whom.** Nothing until you press Send. A question then goes to Anthropic or OpenAI **through your own command and your own account**; the app's network gate does not cover that command's traffic. **What is sent** (the eye) shows the exact text. The request's identifiers — user and device ids, IFA, IP address, location, consent strings, `buyeruid`, `eids` … — are redacted, also inside URLs, percent-encoded, as base64 and hashed; including them is a switch for one question, never remembered. **Offline starts nothing.** Each question is a note in the Log, never a tracker.

**The ad cannot use it.** Markup, URLs and console lines are written by strangers, and may hold instructions for an AI. They are fenced as untrusted data, and the command runs without tools: no shell, no files, no MCP servers, no web, no plugins, hooks, skills, memories or settings, in an empty folder the app makes and removes, with a clean environment; its prompt is on its standard input, never on the command line. Trying a tool anyway ends it. (Codex has no switch for "no tools at all": what can be turned off is, the rest runs read-only, and your own `~/.codex/AGENTS.md` is still read.) Answers are text: no image or URL in them is loaded, and a link asks before it opens.

**A project folder, if you want it.** Per conversation, off by default: Claude may read (only read) one folder you choose, to explain an ad with your code. Not offered for Codex, which could only read it with its shell.

**Finding the command.** As your login shell finds it, then the folders installers use; Settings ▸ Assistant shows the path and version, and lets you choose another. A version that lacks an option the safety rules need is not run; it says which.

**History.** One file per conversation, readable by you alone, in `~/Library/Application Support/CcinnOpenRTB/Assistant/`: searched, renamed, kept for good or deleted. Cleaned up at launch and once a day: 30 days, 100 conversations, 20 MB by default. The commands save nothing of their own.

## Tracking and macros

| When | What fires |
|---|---|
| Win | `nurl` (2.x) or `purl` (3.0) |
| Render, once any of an inline ad is in view | `burl`, AdCOM event types 1 (loaded) and 2 (impression), Native `imptrackers` and `eventtrackers` event 1. For Native, once the icon and main image have loaded or failed (at most 1 s after the ad is shown). For VAST, the first frame of the first ad that actually plays |
| First frame of each VAST ad | That ad's `Impression` URLs from every document in its wrapper chain, its `creativeView` tracking, and `verificationNotExecuted` (`[REASON]` 2) for the verification resources the player does not run: all of them with Open Measurement off; with it on, those without an `omid` JavaScriptResource |
| A verification script fails to load | Its `verificationNotExecuted` with `[REASON]` 3, once (Real mode, Open Measurement on) |
| Viewable | Native `eventtrackers` 2–4, AdCOM events 3–5 and VAST `ViewableImpression`, once the MRC rule is met (display: 50% in view for 1 s; video: 50% for 2 s) |
| Playback | `start`, `firstQuartile`, `midpoint`, `thirdQuartile`, `complete`, `mute`, `unmute`, `pause`, `resume`, `skip`, `fullscreen`, `close`, … once per ad; `progress` once per offset |
| Companion shown | The companion's `creativeView` (after its ad's impression), with the matching wrapper companions' tracking first |
| Icon shown / clicked | `IconViewTracking` once the icon's image is on screen; on a click `IconClickTracking`, then `IconClickThrough` is recorded as navigation |
| Click | Native `clicktrackers` (asset link first), VAST `ClickTracking` (a tap on the video or **Learn more**) or `CompanionClickTracking`; then the click-through is recorded as navigation |
| Loss | `lurl` with `${AUCTION_LOSS}` set to the reason you chose (every URL of a won bid carries 0, "Bid Won"). Bids you did not select get no automatic loss notice |
| Error | VAST `Error` URLs with `[ERRORCODE]`, for example 303 when a wrapper chain ends without an ad, 403 when no media file is playable (an ad with only VPAID media included), 205 for a blocked ad category, 602 when required companions cannot be shown |

| Family | Macros |
|---|---|
| OpenRTB | `${AUCTION_ID}`, `${AUCTION_BID_ID}`, `${AUCTION_IMP_ID}`, `${AUCTION_SEAT_ID}`, `${AUCTION_AD_ID}`, `${AUCTION_PRICE}`, `${AUCTION_CURRENCY}`, `${AUCTION_MBR}`, `${AUCTION_LOSS}`, `${AUCTION_MIN_TO_WIN}`, and their `:B64` variants (base64url) |
| OpenRTB 3.0 | `${OPENRTB_ID}`, `${OPENRTB_BID_ID}`, `${OPENRTB_ITEM_ID}`, `${OPENRTB_SEAT_ID}`, `${OPENRTB_MEDIA_ID}`, `${OPENRTB_PRICE}`, `${OPENRTB_CURRENCY}`, `${OPENRTB_LOSS}`, `${OPENRTB_MIN_TO_WIN}`, …; the bid's `bid.macro` keys as `${CUSTOM_KEY}` |
| Exchange | A bare `${KEY}` is a macro you define in the Macros panel |
| VAST 4.x | `[ERRORCODE]`, `[TIMESTAMP]`, `[CACHEBUSTING]`, `[ADPLAYHEAD]`, `[CONTENTPLAYHEAD]`, `[ASSETURI]`, `[PLAYERSIZE]`, `[PODSEQUENCE]`, `[ADSERVINGID]`, `[UNIVERSALADID]`, `[DEVICEUA]`, `[IFA]`, `[REASON]`, `[OMIDPARTNER]`, `[APIFRAMEWORKS]`, … (values are URL-encoded; list macros encode each item and keep literal commas; a known macro without a value is `-1`) |

- **Who substitutes what.** The exchange's `${…}` macros are filled only where an exchange fills them: in the bid response — inline `adm`, `nurl`, `burl`, `lurl`, OpenRTB 3.0 `purl`, AdCOM `display.event` and the banner link. VAST `[…]` macros are filled only by the player, in VAST URLs (tracking URLs and the VAST tag and `VASTAdTagURI` request URIs alike). A document fetched later — the `nurl` response, `display.curl` markup, a wrapper's response, a pasted VAST tag — keeps any `${…}` as written, and the inspector warns about it: the DSP's server should have filled it in. Native trackers fire as written.
- `[OMIDPARTNER]` is the request's `source.ext.omidpn/omidpv` (`Acme/7.1`), else `CcinnOpenRTB/1.0` while Open Measurement is on; `[APIFRAMEWORKS]` is `7` (OMID-1) while it is on and empty while it is off (the player runs no VPAID or SIMID).
- `[ASSETURI]` is the media file the player chose, `[BREAKPOSITION]` is 1 (pre-roll) in the CTV instream break and 4 (standalone) elsewhere, `[ADCOUNT]` is the number of ads that will play, and `[TIMESTAMP]` is in the device's time zone, or UTC.
- Unknown macros are left in place and reported, in the inspector and in the entry's details.
- You can edit the macro values: the clearing price (defaults to the bid price), an encrypted price (an opaque string substituted verbatim for `${AUCTION_PRICE}`), the auction id, the loss reason and custom macros. The **Macros** tab shows a default dimmed with where it comes from (the bid, the bid request, the response, the simulator), marks what you changed, says when a typed value is not used (the pasted request says another, a price that is no number), and takes back one row or everything (**Reset All**).

## Open Measurement

Apps measure ads for verification vendors (IAS, DoubleVerify, the DSP's own) with the IAB Open Measurement SDK: the ad SDK hands the vendors' scripts to the OM SDK, which runs them and sends them the session's events. The simulator does the same with its own OM service (this project's JavaScript, not the IAB's licensed `omsdk-v1.js`), which speaks the protocol of the IAB's OM verification client, so a vendor's real script can register and get events. **OM** under the device turns it on (the default) or off.

- **What runs.** VAST `AdVerifications/Verification` with a `JavaScriptResource apiFramework="omid"` (inline and every wrapper, the VAST 3 `Extension` form too) and Native 1.2 `eventtrackers` with event 555 and method 2, with `ext.vendorKey` and `ext.verification_parameters`. An HTML creative gets the OM service in its own web view, so the verification scripts it carries find it.
- **Where.** In Real mode each script loads in its own hidden web view with the device's User-Agent; it is a `verification` entry in the Network window ("OM verification script") and the requests it makes are its children. In Simulated and Offline mode the script is recorded, not loaded. Leaving Real mode, rendering again and Reset take the scripts down at once.
- **Sessions.** One per VAST ad (a pod ad each, with its own scripts), one per Native ad, one per HTML ad. A script gets `sessionStart` (the integration, `omsdk` service `1.6.12-ccinnopenrtb`, the app's bundle, the device, its own `verificationParameters`), `loaded` (skippable, skip offset, autoplay, position), `impression` (a VAST ad's first frame, a display ad's render), `geometryChange`, the media events (`start` with the duration and volume, quartiles, `complete`, `pause`, `resume`, `volumeChange`, `skipped`, `playerStateChange`, `adUserInteraction`), `sessionError` and `sessionFinish`. A script that registers late, or starts late (a Native video's VAST resolved after the ad rendered), gets the past events first: `sessionStart`, the others in order, the latest geometry.
- **Geometry.** `percentageInView` is the simulator's own fraction in view, rounded down, so OM never reports more than the viewability timers count (49.5% is 49, not the 50% that is viewable). The reason follows what hides the ad: `viewport` when the feed scrolls it out, `clipped` for an inline banner sliding out of its slot, `obstructed` under the sheet of a full-screen ad or the in-app browser, `backgrounded` after a jump to another app.
- **`verificationNotExecuted`.** At the first frame it fires only for what the player does not run (`[REASON]` 2); a script that fails to load (an HTTP or network error, or 15 s without loading) fires its own with `[REASON]` 3 and its page goes; one over the limit of 20 scripts per render is refused with `[REASON]` 1.
- **The OM console.** The console's **OM** lines show each session, every event sent (with the percentage in view), each script's load and what it registers, and anything it calls that the simulator does not support (`attest`, `injectJavaScriptResource`, a JavaScript session client).
- **The partner.** The request's `source.ext.omidpn` / `omidpv` names the integration (`[OMIDPARTNER]`, `sessionStart`); without one the simulator's own, `CcinnOpenRTB` 1.0.
- **Not simulated.** The IAB's own service script, friendly obstructions, `attest`, and JavaScript session clients driving the session from the creative.

## Working with your coding agent

You build an ADX in one terminal, where Claude Code (or Codex) has your code. The render is here. The app can be an MCP server for that agent, so the two answer one question together: the agent has the code and the tools, the app has the evidence.

1. **Settings ▸ Coding agents ▸ Let local coding agents connect** (off by default). **Also render what they send** is a second switch.
2. Copy the command from the same page and run it in your project's folder; it has the path of the app you are running:

   ```bash
   claude mcp add ccinnopenrtb -- /Applications/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB --mcp
   codex mcp add ccinnopenrtb -- /Applications/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB --mcp
   ```

   A `.mcp.json` for the project is there to copy as well. `--mcp` is the app's own program without a window: it answers MCP on stdio and passes the calls to the running app. It never opens the app; while the app is closed, or agents are off, every tool says so and how to turn it on.

**A worked example.** Your exchange wraps every `adm` and injects a billing pixel. You render its response here and it looks wrong. In your terminal:

> *Can the tracking of the delivery in the simulator report, and does anything our code embeds affect the render?*

The agent calls `get_report` (the timeline, with offsets and Network entries), `check_trackers` (every declared tracker, the URL as it would be sent, what is wrong with it, whether it fired and why not) and `get_markup` (`adm` as you sent it, and as the device received it), reads your code, and answers with both: *"T4, the billing pixel, keeps `${AUCTION_PRICE}`: `wrap.go:118` injects it after the macros are substituted. The overlay of `wrap.go:131` is above the creative, so the tap at +2.10 s opened nothing."* After the fix it builds a response and calls `validate`, or `render` in a window of its own.

Or ask from inside the app: the **Agents** button in the toolbar asks your coding agent about what is in the window, shows exactly what is shared first, and shows the answer there with the `file:line` it rests on (opened in your editor only when you click it). A connected agent is told of the question, but most act only when you say so: *“answer my questions in CcinnOpenRTB”*, or the prompt of that name (in Claude Code `/mcp__ccinnopenrtb__answer_my_questions`). Without a connection, **Copy Question with Evidence** gives plain text to paste.

| Tools | What they do |
|---|---|
| `list_sessions`, `get_session` | The app's windows: device, placement, mode, what is rendered, what is out of date |
| `validate` | Parses a response (and its request): bids and issues with JSON paths. Touches no window |
| `render` | Renders a response in a window of the agents' own, waits, and returns the report |
| `get_report`, `get_network`, `get_markup`, `get_screenshot`, `explain_issue` | The evidence: timeline, what did not fire and why, requests, redirects, blocked automatic clicks, console, markup with line numbers, a picture of the device |
| `check_trackers` | Can the tracking report? For a play, or for a response that is not rendered at all |
| `interact` | Tap, back, rotate, how much is in view, close, wait |
| `list_questions`, `claim_question`, `answer_question`, `ask_user` | The question board |

Prompts: *check this delivery*, *why did it not render*, *review my ADX code against this render*, *answer my questions from the app*.

**What no agent can do**: enter, confirm or keep Real mode; send a notice or any tracker; follow a click's redirects; leave Offline; read a file; replace what you are looking at (only windows opened for agents, or ones you allow with the Agents button). Whether a tracker's server answers is therefore never known to an agent: only Real mode, which you alone can enter, gets a status. The pasted request's identifiers are replaced by `[redacted:name]` in everything an agent reads, unless you include them until you quit. Everything an agent does is a row of the window's Log, and the page in Settings lists who is connected, with **Disconnect**.

## Compatibility

| Specification | Versions | Notes |
|---|---|---|
| OpenRTB | 2.0 – 2.6 | The version is inferred: 2.6 when `mtype` or other 2.6 fields are present, 2.5 when `burl` or `lurl` are, otherwise 2.x. |
| OpenRTB + AdCOM | 3.0 + AdCOM 1.0 | `display` (`adm`, `banner`, `native`, `event`), `video` and `audio` (`adm`, `curl`), `bid.macro`. |
| OpenRTB Native | 1.0, 1.1, 1.2 | Wrapped (`{"native": …}`) and unwrapped. Without the bid request, 1.0/1.1 data asset types are inferred and labelled "inferred". |
| VAST | 2.0, 3.0, 4.0, 4.1, 4.2 | Wrappers up to 5 levels, ad pods, companions with `required`, industry icons (image `StaticResource`), `BlockedAdCategories`. VPAID media is never chosen: an ad with only VPAID media reports error 403. OMID verification scripts (`apiFramework="omid"`) run with [Open Measurement](#open-measurement); SIMID is listed, not executed. When a wrapper with `allowMultipleAds="false"` receives a pod, the pod's first ad plays, with a warning in the inspector; stricter players treat this as no ad (error 303). |
| MRAID | 3.0 | A shim injected into HTML creatives. Every bridge call is logged. |
| Open Measurement | OM SDK JS 1.6 protocol | The simulator's own OM service, compatible with the IAB verification client (direct and `postMessage`); VAST `AdVerifications`, Native 1.2 event 555 (IAB "OpenRTB Advisory for Open Measurement SDK"), `source.ext.omidpn/omidpv`. |

CcinnOpenRTB runs on **macOS 14 Sonoma or later** (Apple silicon and Intel).

### Devices

| Family | Devices |
|---|---|
| iPhone | iPhone SE (3rd gen), 13 mini, 15, 15 Plus, 15 Pro, 15 Pro Max, 16 Pro, 16 Pro Max, 16e, 17, Air, 17 Pro, 17 Pro Max, 18 Pro, 18 Pro Max (notch, Dynamic Island or home button, each with its own safe area) |
| Android phone | Pixel 8, Galaxy S24 |
| Foldable | iPhone Duo (951×669 pt open, an iPhone-style cover screen when folded), Galaxy Z Fold5, Pixel Fold — folded or unfolded |
| Dual-screen | Surface Duo: one screen, or spanned across its 34 pt hinge |
| Tablet | iPad (10th gen), iPad Pro 11" (4th gen), iPad Pro 11" (M5) |
| CTV | Apple TV 4K, Google TV (4K TV), Fire TV Stick 4K Max (2nd gen), Roku Express (1080p): 1920×1080 pt, a remote, no click-through |

Each device carries its OpenRTB `devicetype`, OS and version (iOS / iPadOS / tvOS 27.2, Android 17 — the Surface Duo stays on 12 — Android TV 14, Fire OS 8.1.8.5, Roku OS 15.3), the User-Agent of its in-app web view (an iPad's is the desktop-class one its web view sends) and screen geometry (size, scale, corner radius, safe area, cutout, hinge or folded screen). These are used for rendering, for choosing a VAST media file, for macros such as `[DEVICEUA]`, and as the User-Agent of trackers sent in Real mode and of bid requests sent from the Client tab. CTV is landscape only. New windows start on the iPhone 18 Pro.

## Installation

1. Download `CcinnOpenRTB-<version>.dmg` (or the `.zip`) from the [latest release](https://github.com/whiteCcinn/ccinnopenrtb/releases/latest).
2. Open the disk image and drag **CcinnOpenRTB** into **Applications**.
3. The app is ad-hoc signed but not notarized. The first time, right-click the app and choose **Open**, or run:

   ```bash
   xattr -dr com.apple.quarantine /Applications/CcinnOpenRTB.app
   ```

Each release lists SHA-256 checksums in `SHA256SUMS.txt`.

### Updating

Choose **CcinnOpenRTB ▸ Check for Updates…**. If a newer release exists, CcinnOpenRTB shows what's new. **Download & Open** saves the disk image to your Downloads folder, checks it against the release's `SHA256SUMS.txt`, and opens it. Quit CcinnOpenRTB, then drag the new version onto **Applications**.

CcinnOpenRTB also checks quietly once a day; turn this off in **Settings ▸ General**. The check contacts only GitHub's public releases API, over https on every hop, and you can **Skip This Version**.

The project page, release notes and issue tracker are also in the **Help** menu, the About window and **Settings ▸ General**.

## Quick start

1. Pick a built-in sample, or paste an OpenRTB bid response, a bare `adm` or a VAST tag URL into the **Response** editor on the right.
2. Choose a device, an orientation and a placement. Click the ad slot, or press **⌘R**: the simulator on the left renders the selected bid; the label beside the device's name says what kind of ad it is and, clicked, explains it.
3. Press **⌃⌘N** (or the **Network** button) to show the Network log under the ad and watch the trackers fire. Move the **Viewability** slider, or use the **Fire** buttons, to trigger more events.
4. Optionally paste the bid request into **Request**, pick another seat or bid, and set the clearing price or other macro values.

Or start from a request: open the **Client** tab, enter your endpoint and the bid request, and press **⌘↩**. The response is shown on the device. Or from Prebid.js: open the **Prebid** tab, add your bidders and their params, and press **⌘↩**.

| Shortcut | Action |
|---|---|
| **⌘↩** | Send the request (Client tab), run the sync (Sync tab), run the auction (Prebid tab) |
| **⌘O** | Open a file in the Response editor |
| **⌘R** | Render the selected bid |
| **⌘1** … **⌘8** | The panel's tabs: Client, Sync, Prebid, Response, Request, Inspector, Macros, Log |
| **⌥⌘→** | Rotate the device (not while text is being edited) |
| **⌘S** | Save the request and its response (Client tab) |
| **⌃⌘N** | Show or hide the Network log, where it was last |
| **⌥⌘N** | Network window |
| **⌃⌘T** | Keep the Network window on top |
| **⌥⌘R** | Record the device, stop recording |
| **⌥⌘C** | Copy a screenshot of the device |
| **⌘K** | Clear the Network log |
| **⌘,** | Settings |

More shortcuts are listed in the menus.

## Settings

- **General**
  - Appearance.
  - Automatic update check, and **Check Now**.
  - Version and project links.
- **Modes**: what Offline, Simulated and Real load and send, row by row. Every session starts in Simulated mode (or Offline, if its window was Offline). This is deliberately not a setting: Real mode is switched on per session, with a confirmation.
- **Network**
  - **Request timeout**: 5, 10, 15, 30 or 60 s. The default is 15 s.
  - **Open click-throughs in browser in Real mode**: off by default: Real mode follows click-throughs on the device. While it is on, the default browser opens and follows them instead.
- **Assistant**
  - Claude or Codex, the detected path and version (**Detect Again**), a path of your own, the model (the command's own by default) and the time limit (180 s by default).
  - What is kept of conversations, and **Delete All**.

- **Coding agents**
  - **Let local coding agents connect** (off) and **Also render what they send** (off): see [Working with your coding agent](#working-with-your-coding-agent).
  - The connected agents, with **Disconnect**; the request's identifiers, left out unless you include them until you quit; the commands to add the app to Claude Code or Codex.

## Building from source

Requirements: macOS 14+, Xcode 16 or later (Swift 6).

```bash
git clone https://github.com/whiteCcinn/ccinnopenrtb.git && cd ccinnopenrtb
swift build                          # debug build
swift test                           # unit, renderer and end-to-end acceptance tests
scripts/build-app.sh --open          # build dist/CcinnOpenRTB.app and launch it
scripts/package-release.sh 1.11.0    # universal .app, .zip, .dmg and checksums in dist/
```

The bundle's `Info.plist` is `Resources/Info.plist`; the build script adds the version. It allows plain http (see [SECURITY.md](SECURITY.md)): a bundled app is held to App Transport Security and `swift run` is not, so a test checks the file.

### Launch arguments for checks

```bash
dist/CcinnOpenRTB.app/Contents/MacOS/CcinnOpenRTB --sample ortb26-vast42-verification --device iphone-17-pro \
  --snapshot /tmp/vast.png --export-har /tmp/vast.har --quit-after-snapshot
```

| Argument | Effect |
|---|---|
| `--sample <id>` | Loads a built-in sample (its id, as in `SampleLibrary`) and renders it. `--no-render` only loads it. |
| `--device <id>`, `--landscape`, `--folded`, `--spanned` | The device and its posture. |
| `--placement <name>`, `--visibility <0…1>`, `--zoom fit\|<scale>` | Placement (`in-feed`, `interstitial`, …), the ad's visible fraction, the canvas zoom. |
| `--mode offline\|simulated\|real` | The session's mode. `real` only shows the confirmation: the command line never switches Real mode on by itself. |
| `--snapshot <file.png>` | Renders the main window to a PNG after `--snapshot-delay <s>` (default 4), once it has finished drawing, with the current video frame and any sheet (such as the Real-mode confirmation) drawn in. `--quit-after-snapshot` quits afterwards, cancelling a pending confirmation. |
| `--export-har <file.har>` | Writes the window's network log (HAR 1.2 with the `_ccinn` relationships) after the snapshot. |
| `--open-network` | Opens the Network window. |
| `--network off\|bottom\|right\|window` | Where the Network log shows, for this run only. |
| `--demo-network` | Fills the Network window with synthetic entries, so it can be checked without rendering an ad. |
| `--snapshot-network <file.png>` | Renders the Network window to a PNG (with `--snapshot-delay <s>`, `--quit-after-snapshot`), without screen-recording permission. |
| `--network-layout list\|tree\|waterfall`, `--network-select <sequence>` | The layout and the selected request for that snapshot. |
| `--record <file>` | Records the device while the sample renders and quits: `.mp4`, `.gif` or `.png`. See below. |
| `--no-update-check` | Skips the automatic update check. |
| `--mcp` | No window: an MCP server on stdio for a coding agent, which passes its calls to the running app. |

#### Documentation media

`--record` makes videos, GIFs and screenshots of built-in samples, with the options above. It refuses Real mode and any input but a built-in sample, writes the file and quits; the exit status says whether it worked.

```bash
CcinnOpenRTB --sample ortb26-vast30-skippable --mode offline --no-update-check \
  --record /tmp/vast.mp4 --record-sound --record-background white \
  --record-steps "wait 3; tap 200,400; wait 2; back; wait 1; rotate; wait 2"
```

| Argument | Effect |
|---|---|
| `--record-seconds <s>` | How long (a `.png`: after how long, 3 by default). Without it, until the steps are done or, without steps, until the ad is over. |
| `--record-steps "…"` | What happens on the device, in order, separated by `;`: `wait <s>`, `tap <x>,<y>`, `drag <x>,<y> <x>,<y>` (points of the device's screen), `press <x>,<y>` (a point of the window: its toolbar, tabs and panels), `back`, `rotate`, `fold`, `scroll <points>` (the feed), `zoom fit\|<scale>`, `visibility <0…1>`, `close`, `render`. |
| `--record-background window\|white\|black` | Around the device. |
| `--record-shape device\|square\|wide` | The picture's shape (square when a step turns or folds the device). |
| `--record-area device\|window` | The device, or the whole main window. `--record-window <w>x<h>` sizes the window. |
| `--record-fps 30\|60`, `--record-sound`, `--record-no-touches` | As in the menu; without sound by default. |
| `--record-width <pixels>` | A GIF's width (480 by default, at most 1200). |

## Architecture

```
CcinnOpenRTB (SwiftUI app: shell, simulator, renderers, Network window)
 └─ CcinnOpenRTBKit   network monitor: Simulated/Real dispatch, URLSession transport without auto-redirects, HAR, curl; sample media; updates; the MCP server for coding agents
     └─ RTBKit        Foundation only: OpenRTB 2.x/3.0, Native, VAST parsing and wrapper resolution, macros, tracking plan, devices, validation, samples
```

- **A deterministic core.** RTBKit uses only Foundation and does no I/O. Parsing, wrapper merging, macro expansion and the tracking plan are pure functions of their input, so the order of trackers is covered by unit tests. VAST wrapper fetches go through a `VASTFetcher` protocol that the app implements on top of the network monitor.
- **One gate to the network.** Every request goes through one dispatch policy — trackers, content, the media player's byte ranges and HLS playlists and segments, and the bid requests you send from the Client tab or Prebid.js adapters send from the Prebid tab alike. The transport can only be called with a send permit; the policy issues none for a tracker in Simulated or Offline mode, and none for remote content when Offline. Switching back to Simulated stops a tracker's redirect chain before its next hop.
- **Every hop is visible.** The transport sends exactly one request and never follows redirects. The monitor records each 3xx and follows it itself.
- **Never crash on input.** Wrong types and missing fields become validation issues with a location; unknown fields are kept.
- **Concurrency safety.** The project builds in Swift 6 strict-concurrency mode. Network updates are batched before they reach the UI, so a burst of trackers does not stall the window.

## The ccinn series

Native macOS tools that share the same design, speed and care:

| App | What it is |
|---|---|
| [**CcinnMongo**](https://github.com/whiteCcinn/ccinnmongo) | Native MongoDB client for every server from 2.6 to 8.x, with the legacy `OP_QUERY` and the modern `OP_MSG` protocols. |
| [**CcinnStarRocks**](https://github.com/whiteCcinn/ccinnstarrocks) | Native StarRocks client: partitions, tablets and skew, materialized views, running tasks, SQL with completion and charts. |
| [**CcinnRedis**](https://github.com/whiteCcinn/ccinnredis) | Native Redis client for Redis 2.8 → 8.x and Valkey, in standalone, Sentinel, Cluster and proxy deployments. |
| [**CcinnBucket**](https://github.com/whiteCcinn/ccinnbucket) | Object storage browser for Amazon S3, S3-compatible services and Alibaba Cloud OSS. |
| [**CcinnMysql**](https://github.com/whiteCcinn/ccinnmysql) | Native MySQL, MariaDB and Percona client for 5.5 → 9.x: TLS and every auth plugin, InnoDB locks, top statements, replication, visual EXPLAIN and safe inline editing. |
| [**CcinnPsql**](https://github.com/whiteCcinn/ccinnpsql) | Native PostgreSQL client for 9.6 → 18: blocking trees, index and bloat insights, replication and slots, visual EXPLAIN ANALYZE, PgBouncer and Pgpool awareness. |
| [**CcinnClickHouse**](https://github.com/whiteCcinn/ccinnclickhouse) | Native ClickHouse client for 22.8 → 26.x: engine families, parts and compression, merges, mutations, replication, query-log analysis and cluster topology. |
| **CcinnOpenRTB** *(this project)* | Native OpenRTB ad rendering and tracking simulator: OpenRTB 2.x/3.0, Native 1.0–1.2 and VAST 2.0–4.2 on simulated phones, foldables, tablets and TVs, with a real-time view of every tracker. |

## Contributors

- [whiteCcinn](https://github.com/whiteCcinn)

<a href="https://github.com/whiteCcinn/ccinnopenrtb/graphs/contributors"><img src="https://contrib.rocks/image?repo=whiteCcinn/ccinnopenrtb" alt="Contributors"></a>

## Star history

[![Star History Chart](https://api.star-history.com/svg?repos=whiteCcinn/ccinnopenrtb&type=Date)](https://star-history.com/#whiteCcinn/ccinnopenrtb&Date)

## Contributing

Contributions are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md), and report security issues privately as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © 2026 whiteCcinn. OpenRTB, AdCOM, Native and VAST are specifications of IAB Tech Lab; this project is not affiliated with or endorsed by IAB Tech Lab.
