# Changelog

All notable changes to this project are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.11.0] - 2026-12-02

### Added

- **The page a click lands on is shown.** When a click-through's redirects end on an ordinary web page (not a store, not a deep link), the in-app browser shows it as a phone does: it loads its scripts and pictures, and where it goes by itself or with a tap goes on in the browser; a store or app link it reaches opens on the device. In Real mode at once; in Simulated mode after **Follow redirects…**, with **Show the page…** and a confirmation. The page is drawn from the answer the chain received, so nothing of the click is requested twice, and each of its loads is a child of the click's Network entry (source `landing page`). Before, the browser showed only the last URL and its HTTP status, and a page that needs its scripts to go anywhere stopped there.

## [1.10.0] - 2026-12-02

### Added

- **Would an exchange keep this bid?** With the bid request pasted, every bid is checked against it as an exchange would: seats, floors and deals, categories, advertisers, apps and attributes, sizes, MIME types and APIs, the resolved VAST's version, duration, media and pod, Native sizes and trackers, DSA. Each finding names the request's path and has a stable code; a warning is what an exchange would drop the bid for. The answer is at the top of the issues, with loss reasons, and can be copied.
- **Extensions and DSA in the Inspector**: `bid.ext`, `seatbid.ext` and `imp.ext` as outlines, the DSA information of the request and the bid in words, and a search of the outline.
- **What kind of ad it is, explained for newcomers.** A label beside the device's name says what is on the device ("Rewarded video", "CTV instream pod of 2", "Lost bid") and shrinks to its icon where there is no room. A click explains this very ad: how you can tell, with the exact path and value in the pasted JSON or markup and what was only assumed; what happens on the phone, step by step with its own numbers; when money changes hands; and the words it uses. The explanation can be pinned, follows every render, and asks the simulator's own rules, so it says what the device does. A one-line hint points at it once, until it is dismissed.
- **Rewarded ads as SDKs run them**: a countdown to the reward, "Reward granted" at the end of the video (or after 15 s of a display ad), and a close control from 5 s on that asks before the reward is given up, in an iOS or a Material dialog; the ad pauses meanwhile. A rewarded video could only be watched to its end.
- **Save Report…** (the menu beside ●, and the Simulator menu) writes one HTML page to hand on: the device's picture, the setup, what the ad is and how one can tell, the timeline with every request, what has not happened and why, issues and requests. It runs no script and loads nothing, and the pasted request's identifiers are replaced unless you tick the box.
- **Interruptions.** **Device** under the simulator (it was **Apps**) sends the user Home, locks the device or lets a call come in; the app's icon, a click or the call's buttons lead back. The ad is out of view meanwhile: viewability and impressions wait, its video pauses (`pause`, then `resume`), OM says `backgrounded`. An HTML creative's page is hidden (`visibilitychange`, `document.hidden`) and its media stand still, also under what a click opens, where its sound went on.
- **Shake, and ads that turn the app.** **Device ▸ Shake** sends `devicemotion` to an HTML creative, as a gesture of the user's: a shake-to-open ad opens its link (iOS pages can ask for the permission, and get it). MRAID's `setOrientationProperties` turns the app for an interstitial or expanded ad with `forceOrientation`, and back with the ad; `getCurrentAppOrientation().locked` says so, and `audioVolumeChange` fires when the creative is ready.
- **The request's skip.** A VAST without `skipoffset` is skippable when the request's `video.skip` is 1, after `skipafter` seconds and when longer than `skipmin`.
- **HTML creatives see the simulated device**: `screen`, `devicePixelRatio`, `navigator.platform`, `vendor` and languages, `userAgentData` on Android, `window.orientation`, `screen.orientation` and `orientationchange`, in every frame. They saw the Mac's screen and platform. MRAID's `supports('tel')` and `supports('sms')` are true on phones, whose links open the system's app.
- `Companion@renderingMode` (VAST 4.1+): `end-card`, `concurrent`, `default`.
- **Store pages that look like the stores.** A click-through that opens a store now shows the app's page as the Google Play app or the App Store draws it — icon, name, developer, rating, downloads or age and size, Install or GET, screenshots, description — instead of an initial and the raw link, in light and dark, on phones, foldables and tablets, in both orientations. It is filled from the app's public listing (Google Play's web page: its schema.org data, then its `og:` tags and visible text; Apple's iTunes Lookup), and missing facts are not shown. The click's link and its decoded parameters (`referrer`) are one tap away, under **Link details** at the end of the page; placeholders stand in while the listing loads, and nothing moves when it arrives.
  - **A new request in Simulated and Real mode**: the listing is fetched by the app id alone (never the click's URL, `referrer` or parameters, which could attribute an install; not at all in Simulated mode when the id is made of the pasted request's identifiers), through the monitor, as a child of the click's Network entry; its pictures come from the store's image hosts only and are its children. Offline loads nothing: the page says so and shows what the link says, as it does, with **Try again**, when a listing does not load. Back, Render, Reset, Lose, another device or another click cancels it; the last few apps are remembered for the session.
- **A sample that goes all the way to the store.** *App install, MRAID interstitial to the store* (`ortb26-app-install`) is a full-screen install ad for an invented game, Paper Harbor. Its Install button opens the game's page in the simulated Google Play or App Store, complete in every mode, Offline too: the listing is built in and its icon and screenshots are drawn on the Mac, so no store is asked.
- **The Log tab is a timeline.** One section per play (replay number, device, placement, mode) with how many of the expected events fired; each row has its time since the render, the event, why it happened and what it produced, and opens to every request (template → value, macros left as they are, "recorded, not sent" or the HTTP status, a button to the Network log). Filter by trackers or problems, search, copy a row, a play or the whole timeline as text. It says how many rows its limit of 500 dropped.
- **What has not happened yet.** Computed from the tracking plan for the ad, the device and the placement: the events still to come and when, the ones held back and by what (not enough in view, paused, covered, skipped, needs Real mode), and the ones that cannot happen here and why. What has not happened is never called a failure.
- **Click an empty ad slot to render.** The slot is an opaque card, readable over the app in light and dark in every phase (idle, preparing, no bid, lost, failed, needs Real), on phones, TVs and 320×50 banners; an idle one is a button, a failed or lost one has one. In Real mode it says that it sends trackers; "needs Real" only opens the confirmation.
- **The Inspector opens to the bid and its trackers** and marks each tracker with what became of it in the play on the device (recorded, sent, failed, not fired). What is opened or closed is remembered for the next bid. VAST trackers are listed before the first render too, an image banner's link and click trackers are in the outline, and ViewableImpression lists its URLs.
- **The Macros tab says where values come from.** Defaults are dimmed with their source, changed values are marked, what is typed in vain says why, and each row, or everything (**Reset All**), goes back.
- **Settings ▸ Modes**: what Offline, Simulated and Real load and send, held to the network gate by a test.
- **⌘1 … ⌘8** show the panel's tabs (View menu).
- **Client, Sync and Prebid say where they send**, beside the button: the host or the bidders, that it is a real request in Simulated too, and that Offline sends none.
- **A render that fails or waits is a row of the log**, with the reason: no bid, invalid or empty input, no markup, markup that does not load, a win notice that needs Real mode, unreadable Native, a VAST without a playable ad, an image, Native assets or a creative that does not load, Real mode ended before the ad was ready.
- **The Network log next to the ad.** It can be docked in the main window, at the bottom or at the right, or stay in its own window. The toolbar's **Network** button (⌃⌘N) shows it where it was last, or hides it; its menu moves it, and the selection and the filter go with it. The dock is resizable and collapsible, remembered for the app, and shows its own window's session; the device re-fits and the ad is never reloaded. The Network button opened the window before: choose **Separate Window** once to keep that.
- **Keep on Top** (⌃⌘T, and a pin in the window's toolbar): the Network window stays above the other windows, also over a full-screen main window, and steps behind a window that shows a sheet (the Real-mode confirmation, an alert).
- **This render** (on in the dock): only the ad's requests since the last Render, Reset or Lose, without the Client, Sync and Prebid tabs'. One-click **category chips** with live counts, a **Problems** chip, and a one-line summary ("23 sent · 2 failed · 1 unknown macro").
- `--network off|bottom|right|window`: where the log shows, for one run.
- **What to do with an input that cannot be read.** A JSON error says line, column and what is wrong (it said "The data couldn't be read"), in the response and in the request, and a click puts the caret there. A response found in an envelope, an array, a string or a log line is offered ("Use the response found at /data"), as are a lone bid, a `seatbid` member and markup next to other members; a bid request in the Response field can be moved to the Request field. Nothing is read until it is chosen; the choice is an `input.recovered` issue, and an edit ends it.
- **Issues lead to their place.** A click selects an issue's path in the editor, through envelopes, escapes, Native JSON in a string and inline VAST (`VAST/Ad[1]/InLine/Impression`). With several bids, **This Bid** hides the issues of the others.
- **Render as VAST / Native / HTML** for a bid whose markup plainly is that while `mtype`, the impression or the AdCOM media says otherwise. The default stays what the bid says; the choice is per bid, shown as overridden (the bid list, the notice, the log) and gone with the input.
- **Bid list**: bids under their impressions in response order, with price, format, size, seat and an issue dot. A long id no longer pushes the price out.
- **File ▸ Open…** (⌘O) and files dropped on (or pasted into) the Response and Request editors: JSON, XML, VAST, HTML, text and log files, at most 10 MB. An empty editor offers Paste, Open and three samples.
- Warnings for trailing commas (`input.json.trailingComma`, `request.json.trailingComma`), and for an OpenRTB 3.0 `display.adm` that is VAST or Native.
- **Record what the ad looked like, and share it.** The ● button in the simulator's header (⌥⌘R) records the simulated device — HTML creatives, video and the ad's sound included — as an H.264 MP4, and follows it when it turns, zooms or scrolls; **Record a Render** renders and stops when the ad is over. Touches show as a soft ring. The review loops the recording, cuts it, and saves, copies, shares or exports it as a GIF; **Copy Screenshot** (⌥⌘C) and **Save Screenshot…** give the device as a PNG. No screen-recording permission is needed or asked for (macOS 14.4 or later captures an app's own window without it; before, the screenshots work), and nothing is uploaded.
  - `--record <file.mp4|.gif|.png>` with scripted steps makes documentation media from built-in samples. It refuses Real mode.
- **Your coding agent and the simulator work together.** The app is an MCP server for local coding agents (Claude Code, Codex): `CcinnOpenRTB --mcp` speaks MCP (2024-11-05, 2025-03-26, 2025-06-18) on stdio and passes the calls to the running app over a socket only you can open. They read what the windows show (`list_sessions`, `get_session`, `get_report`, `get_network`, `get_markup`, `get_screenshot`, `explain_issue`), check a response without rendering it (`validate`), and answer "can the tracking of this delivery report?" (`check_trackers`: every declared tracker, the URL as it would be sent, macros nobody replaces, insecure or invalid URLs, duplicates, escaping, length, the event that fires it, whether it fired and why not). With a second consent they render what they send (`render`) and use it (`interact`) in windows of their own. Each claim carries its offset, Network entry or JSON path. **Settings ▸ Coding agents**, off by default, with the set-up commands, the connected agents and Disconnect.
  - **No agent can** enter or keep Real mode, send a notice or a tracker, follow a click's redirects, leave Offline, read a file, or replace what you are looking at. The pasted request's identifiers are redacted. What agents do is in the window's Log.
  - **Ask from inside the app**: the toolbar's **Agents** button asks your coding agent about the current render, with a preview of what is shared; the answer appears there with the code it rests on. **Copy Question with Evidence** works without a connection.
- **An AI assistant that asks your own Claude or Codex command** about the session: anomalies of the render, automatic clicks and redirects, which trackers fired and why, who may be paying. A panel beside the device (⇧⌘A) that streams its answers, with Stop, follow-ups, suggested questions, and a window of its own. It finds the command as your shell does, or uses the path you choose (Settings ▸ Assistant). The ad is untrusted data to it: the command runs without tools, in an empty folder, its prompt on standard input, identifiers of the request redacted, and **What is sent** shows every word before it goes. Offline starts nothing. Optionally, per conversation, Claude may read one project folder you choose.
  - **History** with search, rename, Keep and delete, cleaned up at launch and daily (30 days, 100 conversations, 20 MB by default).

### Changed

- The VPAID sample's request accepts VPAID: an exchange would not have let that bid through to the device.
- **Companions are end cards in full screen.** A companion shrank the player to a 16:9 band and was viewed (`creativeView`) at the start, also under a portrait video. The video now fills the screen and one companion follows, the one that fits the screen as it is held, scaled to fill it, with its close control after 3 s. `renderingMode="concurrent"` still shows one beside the video.
- **Close and reward timers stand still while something covers the ad** and start when it is shown, not when its view is created.
- **Prebid starts empty.** It started with a real bidder filled in. An ad unit and its bidders are added by hand, or with **Insert Example**.
- **The panel's tabs keep their names at every width**: each is as wide as its name, so all eight fit the panel, instead of a pop-up below 670 pt; they become icons where the Network log or the assistant takes the side of a narrow window. The assistant gives way to the panes first, and lies over the Network log in a window too narrow for all.
- **The toolbar's buttons are at the window's end**, as bright as its labels: they looked disabled.
- **Rotate is ⌥⌘→.** It was ⌘→, which an editor needs for the end of the line; its key does nothing while text is being edited.
- The empty states of Sync, Prebid and Client are pinned to the top and say what appears there; every Prebid result has one.
- **The mode switch carries its own colour**: the selected segment is red in Real mode and grey Offline. The REAL and OFFLINE badges beside it, which did not fit the toolbar, are gone; the red ribbon over the device stays.
- **The Network list reads live.** Media byte ranges (and HLS playlists, keys and segments) fold under their media file, with their number, bytes and least good outcome; nothing is lost: search, totals, the tree and the HAR see every request. Each Render, Reset, Lose and mode change is a separator. Time is counted from Render (`+7.23 s`, `+34:42`, the exact milliseconds in the tooltip). Failures, trackers not sent in Real mode, chains that end on a redirect and unknown macros stand out. The list follows the newest request until you scroll up; **Jump to Latest** resumes.
- A byte range the player dropped on its own reads **dropped**, not failed.
- One quieter badge for every category and mode, at a contrast of 4.5:1 in light and dark; CONTENT is no longer a solid, uppercase badge.
- Searching a long log no longer slows the window down.
- The controls under the device go on two rows where the pane is narrow, instead of being cut off.
- The status line and the bid list say that markup pasted on its own has no bid: no price and no win, billing or loss notice (it read "1 bid", 0.00 USD).

### Fixed

- **A renderer's message can be read.** "Ad closed", "The creative did not load" and the like took the appearance's text colour over whatever was behind, black on black in a full-screen ad in light mode. They are on an opaque ground of their own, dark on full-screen surfaces.
- Settings said that win-notice markup is fetched in both modes and that every session starts in Simulated; Prebid's bid list had a symbol that does not exist.
- **Clicks on the device land where things are drawn, at every zoom.** At any zoom but 100 % (Fit usually is one) the device's controls, taps and HTML creatives responded beside where they were drawn: 5 pt off at 95 %, 13–16 pt at 86 %, off the screen at 150 %. The canvas now zooms with a scale effect instead of the scroll view's magnification; pinching, Fit, fixed levels and scrolling work as before, and pinching keeps what is under the pointer in place.
- **Back from a store, an app or the browser works.** Android's Back lay over the page's scroll view, which took its clicks; it is a bar under the page now, and the bars' ←, ✕ and Done have full touch targets.
- **A video plays on after Back from a click.** The click itself paused the video as if the user had, so it stayed paused when the app was back. Now what the click opens pauses it (`pause`), and Back resumes it (`resume`); a click that opens nothing leaves it playing, and the user's own pause stands.
- **Turning, folding or spanning the device no longer reloads an HTML creative.** It keeps running, as on a phone: the page gets its resize, MRAID's `getScreenSize`, `getMaxSize`, positions and orientation follow, and `sizeChange` (then `exposureChange`) fires once the page is laid out in its new size; an expanded ad fills the turned screen, a resized one stays on it. In Real mode a reload requested the creative's own pixels again without a Render.
- **Closing a full-screen ad gives the publisher app back** instead of a black "Ad closed" screen.
- **No impression for an ad nobody sees.** An inline display or Native ad that loads out of view keeps its `.rendered` trackers (`burl`, impressions) until the first of it is in view; the log says that it waits. Viewability timers start then, too.
- **The video's placement is the request's.** `video.plcmt` and `placement` (AdCOM `ptype`) decide between in-feed and interstitial; without them a video no larger than 300×250 is in-feed. Every video was an interstitial.
- **MRAID `expand` and `resize` are drawn on the device**: an expanded ad fills the simulated screen (it opened a sheet on the Mac) and a resized one lies over the app where its properties put it (it was cut to its slot), in the same document, under whatever a click opens. `getDefaultPosition` and `getCurrentPosition` are where the ad really is (an inline ad was always at the top).
- **Leaving Real mode ends an HTML creative's page at once.** It went on until the sandboxed page that replaces it was ready, usually milliseconds, longer on a busy Mac.
- The Real-mode confirmation's list of content hosts missed those contacted after the Network log was cleared.
- An HTML creative's viewport is exactly the ad's size after a turn, at every zoom (it could be a point short).
- The log put an effect before its cause: "Opens in the in-app browser" came before the click that opened it. A row is now made before its requests are dispatched.
- "rendered (billing, impressions)" named what it might send, and "—" meant both a note and an event without a tracker. A row now says what went out ("billing: 1 recorded"), an event without a tracker "sends nothing", and a note claims nothing.
- A page the creative opens itself (`mraid.open`, AdChoices) is a row with its navigation; a win notice that delivers the markup is a row with its request.
- Undo and Redo in an editor reach the parsed input (on macOS 27 the editor changed and the bids did not).
- A byte order mark before a response made it unrecognised.
- An ad's page, a followed click's page and a Prebid auction keep running while WebKit does not find them in a window; on a busy Mac an auction could stop halfway.
- In Simulated mode, pasting a bid of another kind while an ad was on the device could render it by itself (the new placement rendered "the same" candidate again). The old ad is removed; Render shows the new one.

## [1.9.1] - 2026-12-01

### Fixed

- **Click-throughs whose page redirects itself.** Many click servers answer 200 with a small page whose script (`window.location.href = …`), `<meta>` refresh or `Refresh` header goes to the store; 1.9.0 followed only HTTP redirects and stopped there. The page received is now run, for at most 5 s, in an isolated web view that can reach no network, and where it goes is followed like a redirect: Google Play, the App Store, an app, or the next page. A link nothing opens is passed over (pages often try the app first, then the web); a form it submits is said, not followed. The device says when a page is running, and its process is ended with it.
- **No URL is requested twice for one click**: a page, or an intent's browser fallback, that goes back to the click server ends the chain instead of counting a second click.

## [1.9.0] - 2026-12-01

### Added

- **Click-through redirects in Real mode.** The in-app browser now follows its page's HTTP redirects, as a phone's does, and the device opens what they end on: a click server (`https://jump…/click/…`) that redirects to Google Play opens Google Play on Android, one that ends on `market:`, `intent:` or a deep link opens what the device would open for it, and otherwise the browser shows the last URL and its HTTP status, or why it stopped. Each hop is a child of the click's Network entry, with the simulated device's User-Agent and no cookies; a store's page and an app's link are not requested. JavaScript and `<meta>` redirects are not followed.
  - **Simulated mode: Follow redirects…** in the in-app browser asks, naming the host, and then sends that one click's link and follows it; the ad's trackers stay unsent, and the pasted request's identifiers are sent as `-1`. Without it Simulated requests nothing, and Offline never does.
  - **A click in Real mode now requests the landing link, which a click server counts as a click.** With "Open click-throughs in browser in Real mode" on, the Mac's browser opens and follows the link instead, and the simulator does not request it.
  - The Real-mode confirmation lists the click-through hosts, and the click trackers of image banners and the trackers of VAST icons, which it left out.

## [1.8.1] - 2026-12-01

### Fixed

- **A tap on a VAST video is a click.** Only the **Learn more** button, shown while the video played, opened the `ClickThrough`; a tap on the picture did nothing, and neither the picture nor a button was left after the end, so an ad without a companion looked unclickable. The picture is now the click area on phones, foldables and tablets, under the player's controls, icons and companions (a drag is a swipe, not a click). After the end the last frame and **Learn more** stay clickable, unless an end card replaces the player. A tap on a Native ad's video is still the Native ad's click, and CTV has none. In Real mode a tap on the video now sends the ad's `ClickTracking`.
- A VAST click counts only for an ad that is on screen: from its first frame (its impression), not while the next pod ad loads, never for an ad that failed, and never from a press that began on another pod ad.
- A click on a VAST ad without a `ClickThrough` (`ClickTracking` only) no longer pauses it: nothing opens over it.

## [1.8.0] - 2026-11-29

### Added

- **Open Measurement (OM SDK).** The simulator now runs verification scripts as an app with the IAB OM SDK does. It used to list `AdVerifications` without running them and always report `verificationNotExecuted` with reason 2, while its own sample video request declared OMID support. Its own OM service (this project's JavaScript, not the IAB's licensed `omsdk-v1.js`) speaks the protocol of the IAB's OM verification client — `omid.v1_VerificationServiceCommunication` for direct calls, `postMessage` with the `omid_v1_present` frames for cross-origin ones, `omidVerificationProperties` — so a vendor's real script registers and gets events. **OM** under the device turns it on (the default) or off.
  - **Scripts:** VAST `JavaScriptResource apiFramework="omid"` (inline, every wrapper, VAST 3 `Extension` form) and Native 1.2 `eventtrackers` event 555 with `ext.vendorKey` / `ext.verification_parameters`. In Real mode each loads in its own hidden web view; it is a `verification` entry ("OM verification script") with its own requests as children. In Simulated and Offline mode it is recorded, not loaded. An HTML creative gets the OM service in its own web view, so the verification scripts it carries find it.
  - **Sessions:** one per VAST ad (per pod ad), Native ad and HTML ad, with `sessionStart` (integration, app, device, each script's own `verificationParameters`), `loaded` (skippable, skip offset, autoplay, position), `impression`, `geometryChange`, media events (`start` with duration and volume, quartiles, `complete`, `pause`, `resume`, `volumeChange`, `skipped`, `playerStateChange`, `adUserInteraction`), `sessionError` and `sessionFinish`; scripts that register or start late (a Native video's VAST resolved after the render) get the past events first. `percentageInView` is the simulator's own fraction in view, rounded down; the reasons follow what hides the ad (`viewport`, `clipped`, `obstructed`, `backgrounded` after a jump to another app).
  - **`verificationNotExecuted`:** at the first frame only for what the player does not run (reason 2); a script that fails to load fires its own with reason 3, once, and its page goes; one over the limit of 20 scripts per render is refused (reason 1).
  - **OM console:** every session, event, script load and registration, and calls the simulator does not support (`attest`, `injectJavaScriptResource`, JavaScript session clients). The inspector says which verifications an OM player runs; the Real-mode confirmation lists verification script hosts.
- **OM signals.** `[OMIDPARTNER]` is the request's `source.ext.omidpn/omidpv`, else `CcinnOpenRTB/1.0` while Open Measurement is on; `[APIFRAMEWORKS]` is `7` while on and empty while off. Sample requests that declare API framework 7 (banner and interstitial now too, audio) name the integration in `source.ext`; the Native 1.2 sample carries an event-555 OM script; a new HTML 300×250 sample's own verification script shows on the ad what the session sends it.

### Security

- **The bridge secret could be read by the page.** The scripts injected into creatives (MRAID, the network instrumentation, touch emulation) attached their per-load secret with a property descriptor that inherits from `Object.prototype`, so a getter the page defined there (on `configurable`, say) ran while the descriptor was built and could read the secret, then forge container messages (`mraid.open` commands, network records). The descriptors now have no prototype and only fields of their own.

### Changed

- A VAST verification whose `JavaScriptResource` is not `apiFramework="omid"` gets the info `vast.verification.apiFramework.notOMID`: an OM player reports it with `verificationNotExecuted` (reason 2).

## [1.7.0] - 2026-11-25

### Added

- **Touch emulation.** On phones, foldables and tablets, the mouse is a finger for HTML creatives and HTML companions, in every frame (an ad tag's own iframes included). They used to see a Mac: no `TouchEvent`, `navigator.maxTouchPoints` 0, `pointerType: "mouse"`, so mobile creatives took their desktop path and swipe carousels, "swipe up" interstitials and buttons bound to `touchend` did not react. Now a click is a tap and a drag is a swipe, with the events a phone sends in its order (`pointerdown` with `pointerType: "touch"`, `touchstart`, `touchmove`, `touchend`, then for a tap `mousemove`, `mousedown`, `mouseup` and the real click). A creative that cancels a tap gets no click; a swipe never clicks; a click lands on what is under the finger once `touchend` ran, as a phone's does (an overlay hidden in `touchend` reveals an accidental click-through). A drag scrolls what a finger would (CSS `touch-action` respected), coasting and settling on scroll-snap points. There is no hover, text selection or drag-and-drop, and `matchMedia('(pointer: coarse)')` / `(hover: none)` answer as a phone. Each gesture is logged ("Swipe left 180 pt in 220 ms") with what the creative did with it. CTV keeps its remote.
- **Deep links and jumps to third-party apps.** A click-through now opens on the device what an SDK and the OS would open, over the publisher app: the app a deep link names (with the link, its route and parameters), the App Store or Google Play page, the in-app browser, or Phone / Messages / Mail. **Apps** under the device chooses whether deep links' apps are installed; when not, the bid's fallback (Native `link.fallback`, AdCOM `urlfb`, which now travels with the click) opens, or the device says why nothing does. Android `intent:` links use their package (or `component`) and `S.browser_fallback_url`, then the bid's fallback, then the package's Play page; store links follow the platform (`itms-apps:` and `market:` open nothing on the other one); `javascript:` / `about:` / `data:` links open nothing. iOS shows "◀ App" after a jump, Android a Back control. While something covers the publisher app, the ad is out of view (viewability, MRAID exposure; its video pauses, full screen too) until you go back. The Network entry and the log say what opened and why. In Real mode with "Open click-throughs in browser", the Mac opens the web page the device shows, the fallback included, never a deep link.
- **A swipe's release is a user gesture.** A creative that opens its landing page when the finger lifts after a swipe gets a click-through, not a blocked auto-redirect, however long the swipe took.

## [1.6.0] - 2026-11-24

### Added

- **Format VAST, Native JSON and banner HTML.** **Format** (⇧⌘F) in the Response, Request and Client editors now pretty-prints VAST / XML and HTML as well as JSON. It used to be JSON only, and disabled for anything else. Only whitespace changes: VAST gets one element per line with text and CDATA kept as typed; HTML gets line breaks only around block elements, `<br>` and the head, never inside an inline run or next to an element that is not rendered (`hidden`, `template`, `display: none`), so the creative renders as before; `script` (as a browser reads it, legacy `<!-- … -->` scripts included), `style`, `pre` and `white-space: pre` content are kept as typed. Indentation stops deepening after 32 levels, so the output stays proportional to the input. A mismatched XML tag is named with its line.
- **Markup copied out of a JSON string.** Format unescapes text copied from a log or an `adm` value first (`<VAST version=\"3.0\">`, Go's `\u003c…`, wrapped in quotes, or escaped twice), and pasting it into the Response or Request editor reads it unescaped straight away (info `input.unescaped` / `request.unescaped`), so the ad renders without editing. Pretty-printed JSON from a log (`{\n  \"id\"…`) and PHP's escaped slashes (`<\/script>`) are recognised. Real markup is never touched: only text whose every quote is escaped, and which starts escaped or has an attribute quoted with `\"` outside scripts and single-quoted values, counts. A banner's `document.write('<img src=\"…\">')` is JavaScript, not escaping.
- **Inspector ▸ Markup.** The selected bid's markup formatted, and as the device receives it once the exchange's macros are substituted, with **Copy**. Previously a bid's `adm` could only be read as one escaped line of the response.
- **Formatted bodies.** The Network window's body previews (VAST wrapper answers, bid requests and responses) have **Formatted** and **Raw**; the Client tab formats XML and HTML response bodies too.
- **Validation: `adm` escaped twice.** A bid whose `adm` is still JSON-escaped after the response is decoded (2.x `adm`, 3.0 `display.adm`, `video.adm`, `audio.adm`) gets the warning `openrtb.bid.adm.escaped`. It is rendered as received, as a device would get it.

## [1.5.0] - 2026-11-23

### Added

- **Groups for saved requests.** Right-click a saved request (or use **Move to** in the footer for a selection) › **Move to Group** › an existing group or **New Group…**, or **Remove from Group**. Once any request has a group, **Saved** shows a section per group, by name, with "No Group" last; click a header to fold it (remembered across launches; a search shows every match), and its ⋯ menu has **Select All in Group**, **Rename Group…** and **Remove Group…** (the requests stay, ungrouped). A request is in one group at most; names are trimmed and ignore case, so "G24" and "g24" are one group. The search matches group names. Save, Save as New and Duplicate keep the group; it is an optional `group` field in the request's file, so exports carry it, files from earlier versions are ungrouped, and earlier versions ignore it. Moving a request counts as a change: the newer copy wins on import. A folded group's requests are not selected by **Select All** and so never deleted by it.
- **Select and delete several saved requests.** In **Saved**, ⌘-click adds or removes a request and ⇧-click selects a range; the footer then shows how many are selected, with **Select All** (or ⌘A), **Deselect** and **Delete…**. The Delete key, the context menu of a selected row ("Delete 4 Requests…") and the footer delete them all after one confirmation. A plain click still opens a request. Only requests the search lists can be selected: searching again drops hidden ones from the selection. A request that cannot be deleted stays listed with the reason, and the others are deleted all the same; a deleted request open in a Client tab stays there as unsaved. The folder is read once for the whole selection, removing every copy of each request's file as before.

### Fixed

- **Real-mode script trackers stop the moment Real mode ends.** Leaving Real, rendering again, Reset and Lose now tear a Native `jstracker` / `eventtrackers` script page down in that same step. It used to happen at the window's next update, so with the window hidden or the Mac busy a hidden tracker page could keep beating for a few seconds after the switch to Simulated (seen on CI). The acceptance test now checks that the teardown happens in the switch's own turn.


## [1.4.1] - 2026-11-22

### Fixed

- **Plain http works in the app.** The packaged app refused every `http://` load with "The resource could not be loaded because the App Transport Security policy requires the use of a secure connection" before it reached the network: Client bid requests to http endpoints, http trackers in Real mode, http sync hops, VAST media and creative assets. Builds run with `swift run` were not affected, so it went unnoticed. The bundle now allows cleartext, and the simulator's modes decide what is sent, as they always did. The bundle's `Info.plist` is `Resources/Info.plist`, checked by a test.

### Security

- Update checks and downloads now refuse http themselves, on the first request and on every redirect; App Transport Security used to do this for them. A redirect to http fails with its reason instead of a bare 3xx status.

## [1.4.0] - 2026-11-19

### Added

- **Prebid tab — official Prebid.js:** pick any Prebid.js release from npm (by default the newest at least two weeks old), add bidders from that release's adapter catalogue (aliases and GVL ids included) with their params as JSON, ad units (banner, outstream video, native) and static consent (TCF, US Privacy, GPP), and run the auction. The page loads the official per-version loader with exactly those adapters, from jsDelivr through the window's network gate into a cache (a release once loaded also runs Offline); every chunk keeps its `integrity`, so WebKit checks Prebid's own hashes. The page is at the publisher URL you enter — Prebid's referer detection and `location` read it — and emulates the device's screen, viewport, pixel ratio and platform; bidder requests carry the browser's `Origin`, `Referer` and `Sec-Fetch-*` and the device's User-Agent, and no cookies. Results: the bids (**Render** shows one on the device as that bidder's OpenRTB 2.6 bid), a timeline of Prebid's events, the user syncs the adapters asked for (**Use in Sync Tab**), and Prebid's warnings and errors. Every bidder request is a **Bid request** entry in the Network window; any other script is refused, and a content rule list blocks every other load.
- **The browser's rules on the Prebid page:** requests are built by WebKit's own `Request` (forbidden headers dropped, the body's `Content-Type` as Safari sets it); a cross-origin request gets its CORS preflight when one is due (recorded), and a response the bidder's CORS headers do not allow is withheld from Prebid as Safari would, with the reason in the Log; http from the https page is mixed content (loopback aside); only exposed response headers are readable. Chrome on Android sends its client hints and has `navigator.userAgentData`.

### Changed

- The window's panel tabs become a menu when the panel is too narrow for them all.

### Security

- The network gate refuses any composed request whose method or header could split on the wire — a method or header name that is not an HTTP token, a value with CR, LF or NUL — and `CONNECT`, `TRACE` and `TRACK`, whichever tab composed it (the Client tab already refused them in its own form).

## [1.3.0] - 2026-11-19

### Added

- **Sync tab — cookie mapping:** run a user-sync chain from a start URL on a publisher page as the device's browser would: the image request, every redirect followed, and the window's in-memory cookie jar read and filled on every hop. The browser follows the device or is chosen — Safari or an iOS app web view (WebKit: third-party cookies blocked), Chrome on Android (`SameSite=None; Secure`, Lax by default, CHIPS), an Android app WebView (third-party cookies off by default), Firefox (partitioned), a TV app — and sets both the cookie policy and the User-Agent. IAB consent URL macros are filled. Every hop shows the cookies sent, withheld (why), stored (attributes) and rejected (why); verdicts name the ids passed along, "no id" answers (`uid=0` …), placeholders a partner left unsubstituted (`$UID`, `{{.UID}}` …; templates passed along are not flagged), cookies the browser blocked, and what happened before a run failed. The jar follows the browsers' storage model (host-only vs Domain identity, no http overlay of Secure cookies, 400-day cap, 180 per domain). Run Again reuses the jar; the jar is never the Mac's cookies and never written to disk. Network window: a **User sync** category.

## [1.2.0] - 2026-11-19

### Added

- **Redirect following in the Client:** each request has a **Redirects** setting — **Follow all** (like `curl -L`: across origins, at most 10 hops, loops detected; `Authorization`, `Proxy-Authorization` and `Cookie` stay behind on a hop to another origin, and a downgrade to http is flagged), **Within the origin** (the default, as in 1.1.0) or **Don't follow**. Settings ▸ Network ▸ Client sets it for new requests; requests saved by 1.1.0 keep their behaviour.
- **The redirect chain:** a **Redirects** tab lists every request of the chain — method, URL, status, `Location`, time, body, what changed on the way and why the chain ended. A loop, too many hops or a target that is not http(s) is now an answer to inspect instead of an error. A redirect left unfollowed by the setting offers **Follow to ‹host› and Send**: the same request, following every redirect for that send only, opening on the chain. Copy as curl adds `--location` when the request follows all redirects.

## [1.1.0] - 2026-11-19

### Added

- **Client tab:** a Postman-like request composer in every window. Enter a method (POST or GET), an endpoint URL, headers (`Content-Type: application/json` and `x-openrtb-version: 2.6` by default) and the bid request body, and press **Send** (⌘↩). The response shows its status, time, size, headers and body (pretty-printed JSON). A 2xx response with a body goes into the Response editor and the request into the Request editor, so the simulator renders the bid with the format and placement the request and response imply; in Real mode the device waits for an explicit Render. **Copy as curl** copies exactly what Send would send.
- **Saved requests:** **Save** (⌘S) keeps a request with its last response and device; open it in any window to send it again, or render the saved response without sending anything. Duplicate, delete and search. Stored as one JSON file each in `~/Library/Application Support/CcinnOpenRTB/Requests/` (0700 folder, 0600 files); unreadable files are skipped and reported.
- **Move saved requests to another Mac:** **Export All…** writes every saved request and its last response to one JSON file (created `0600`); **Import…** on the other Mac reads it in one go, merging by id (a newer copy wins, so importing twice changes nothing). Damaged entries are skipped and counted; a file of another kind, a newer format or over 256 MiB is refused with a reason.
- **The request picks the ad unit:** `imp.rwdd` (or `imp.ext.is_rewarded_inventory`, `imp.ext.prebid.is_rewarded_inventory`; AdCOM `placement.reward`) suggests the Rewarded placement and `imp.instl` or `video.plcmt` 3 (AdCOM `display.instl`) Interstitial, before the format and size rules.
- **Network window:** a **Bid request** category with the request's method, headers and body in the details; Copy as curl repeats the body (`--data-raw`, so a body starting with `@` is never read as a file) and is disabled when the body was too large to keep; HAR exports the body as `postData`.

### Changed

- The default device is the iPhone 18 Pro.
- A bid request is redirected only within its origin: 307 and 308 repeat its method and body; 303, and 301 or 302 after a POST, continue as a GET without the body; a redirect to another host, scheme or port is shown as the response and not followed. A POST answered with 303 to its own URL is no longer taken for a redirect loop.

## [1.0.0] - 2026-11-18

First public release.

### Added

- **Input.** Paste an OpenRTB 2.x (2.0–2.6) or 3.0 + AdCOM bid response, a bare `adm` (HTML, Native JSON or VAST XML) or a VAST tag URL; the type and version are detected automatically. Parsing is lenient: wrong types become validation issues and unknown fields are kept. Every bid across all seats can be picked. An optional bid request resolves Native asset types, impression sizes and placement, and request-side macros. A no-bid response shows its `nbr` reason.
- **Rendering** in a device frame:
  - HTML and rich media in a sandboxed web view with an MRAID 3.0 shim whose calls are logged;
  - OpenRTB 3.0 image banners;
  - Native 1.0–1.2 in in-feed, content-stream and app-install layouts, with the privacy link, per-asset clicks (an asset's own link replaces the main link), a video asset played through the VAST player and Native 1.2 `assetsurl` assets; the ad is rendered once its icon and main image have loaded or failed (1 s at most);
  - VAST 2.0–4.2 video and audio with skip, mute, pause, countdown, click-through, progress, companions (shown from the ad's first frame, in the shared image → HTML → iframe → script order) or an end card, industry icons such as AdChoices, ad pods and wrapper chains up to 5 levels. `CompanionAds@required` is honoured (an ad whose required companions cannot be shown — on CTV, none can — is not played: error 602), a wrapper's `BlockedAdCategories` reject a matching ad (error 205), media is chosen by pixels and delivery, VPAID media is never chosen (an ad with only VPAID reports 403), and SIMID/OMID scripts are listed but not executed;
  - placements: inline banner, in-feed, interstitial, rewarded and CTV instream, chosen from the bid and changeable, with full-screen pods and remote-style focus on CTV. Close, skip and player controls have a 44 pt (Apple) or 50 pt (Android) hit area.
- **Who substitutes what.** Like an exchange (OpenRTB 2.6 §4.4), the simulator substitutes its `${AUCTION_*}` / `${OPENRTB_*}` macros only in the bid response: the inline `adm` (HTML, Native JSON or VAST XML, before the device sees it), `nurl`, `burl`, `lurl`, `purl`, AdCOM `display.event` and the banner link. VAST `[MACROS]` are the player's, in VAST URLs only: every tracking URL when it fires, and the VAST tag and `VASTAdTagURI` request URIs when they are fetched. Documents fetched later (the `nurl` response, `display.curl` markup, a wrapper's response, a pasted tag) keep `${…}` as written, with a warning in the inspector; Native trackers fire as written.
- **Devices:** 28 devices, each with its OpenRTB `devicetype`, OS and version, in-app web view User-Agent (the desktop-class one on iPads), screen geometry, system chrome and a mock app (news article, scrollable feed, full-screen container, TV home, second-screen list):
  - iPhone SE (3rd gen), 13 mini, 15, 15 Plus, 15 Pro, 15 Pro Max, 16 Pro, 16 Pro Max, 16e, 17, Air, 17 Pro, 17 Pro Max, 18 Pro and 18 Pro Max;
  - Pixel 8 and Galaxy S24;
  - the iPhone Duo, Galaxy Z Fold5 and Pixel Fold foldables, folded or unfolded;
  - the Surface Duo, on one screen or spanned across its hinge;
  - iPad (10th gen), iPad Pro 11" (4th gen) and iPad Pro 11" (M5);
  - Apple TV 4K, Google TV, Fire TV Stick 4K Max and Roku Express (1920×1080 pt, a remote, no click-through).

  The simulator's own text (empty-slot labels, renderer messages) never sits under a dual-screen hinge and is sized for the 10-foot UI on a TV.
- **Tracking:** win `nurl`, billing `burl`, loss `lurl`, impressions, viewability, VAST events, clicks and errors fire when an SDK or player would fire them. OpenRTB 2.x `${AUCTION_*}` and 3.0 `${OPENRTB_*}` macros (with `:B64`), AdCOM `bid.macro` keys as `${CUSTOM_KEY}` and VAST 4.x `[MACROS]` (list macros encoded item by item) are expanded; unknown macros are reported. `[ADPLAYHEAD]` is the playhead the event fired at, `[ASSETURI]` the chosen media file, `[BREAKPOSITION]` 1 in the CTV instream break and 4 elsewhere, `[ADCOUNT]` the ads that play, `[TIMESTAMP]` in the device's time zone or UTC, and `${AUCTION_LOSS}` 0 ("Bid Won") on every URL of a won bid. The clearing price, encrypted price, auction id, loss reason and request-side values are editable. A viewability slider and the in-feed scroll drive the MRC rules (50% for 1 s for display, 50% for 2 s for video), and Fire buttons trigger events by hand.
- **Network relationships.** A request's parent is the request that delivered the document its URL is in: VAST trackers, media and companions (an HTML or iframe companion's own loads and navigation included) hang under their wrapper or inline hop; the trackers, clicks, navigations and creative loads of markup delivered by `nurl` or `display.curl` hang under that request; URLs written in the bid response are roots; redirect hops hang under their tracker. A tracker never parents a navigation, and the requests of one click share one trigger.
- **Offline · Simulated · Real.** **Simulated** (the default for every session) never sends trackers or notices, enforced in the structure of the code; it does load the ad's content (VAST, images, video) from the URLs in the markup, which the ad server can see. **Offline** (opt-in, remembered per window) loads nothing from the network either: only `data:` URLs and built-in samples, the rest is recorded as `offline` and the ad says what is missing. Before Real mode is confirmed, nothing derived from the pasted request's personal data leaves the Mac: a VAST tag or wrapper URI fetched to render the ad carries `-1` for `[IFA]`, `[IFATYPE]`, `[DEVICEIP]`, `[LATLONG]`, `[GDPRCONSENT]`, `[GPPSTRING]` and `[GPPSECTIONID]`, and the simulated device's User-Agent for `[DEVICEUA]`; Real mode fills them from the request. The HTML creative's own network is blocked in both, with no way to lift the block; the loads its elements, `fetch`, XHR, `sendBeacon`, WebSocket and WebRTC attempt are shown as `blocked`.
- **Replays.** Rendering the same bid again replays its auction: every play after the first is "replay N" in the lifecycle log and in every Network source it causes.
- **Real mode** after a per-session confirmation for exactly one bid, device and placement: it lists the bid's tracker hosts, the requests that cannot be listed in advance, the content hosts the render already contacted, and warns when notices of the same auction were already sent this session (sending again may double-count at the DSP). Trackers are sent with the simulated device's User-Agent and an explicit `Accept-Language`, without cookies or credentials (authentication challenges are refused); redirects are not followed automatically, and each hop (at most 10, loops detected) is recorded as a child entry with status, timing, the headers actually sent and size. Script trackers (Native `jstracker`, method-2 event trackers) run once each in a hidden web view. Leaving Real, rendering again, Reset and Lose cancel trackers in flight and stop every Real-mode web view at once. Click-throughs open only when **Settings ▸ Network ▸ Open click-throughs in browser in Real mode** is on (off by default), and only in the default web browser; CTV never navigates.
- **The creative's container.** `mraid.open` and `mraid.playVideo` need a real user gesture; every bridge message carries a per-load secret, and messages the page forges are dropped and logged. The DNS-prefetch switch is placed by the HTML parser's own rules.
- **Content** needed to render (VAST wrapper and tag fetches, images, media, Native `assetsurl`, `display.curl` markup) is fetched in Simulated and Real mode; `data:` URLs are decoded locally, and `data:` media files are deleted when the render ends. Video and audio go through the network monitor (byte ranges; HLS through a loopback-only proxy), never through the media player's own networking. Native `dcourl` (DCO, beta) is logged as unsupported and not fetched.
- **Network window** (Window ▸ Network, ⌥⌘N): a real-time table with category, trigger, mode, status and duration, content marked with a CONTENT badge; a relationship tree; a waterfall timeline; details with the URL template (for a VAST tag or wrapper, the URI as written), the expanded URL and its macros, query parameters, the headers actually sent, redirect chain and response preview; filters by category, mode and text; follow tail; clear; **Export HAR 1.2** with custom `_ccinn` fields; **Copy URL**; **Copy as curl** (shell-quoted, with `--globoff`). At most 10,000 entries per session.
- **Validation** against the detected OpenRTB, Native and VAST versions, with severity, code, message and location for every issue.
- **Built-in samples** for every supported format and version, working offline. Sample media (a 15 s 1280×720 H.264 MP4 with a timecode, a 15 s AAC tone and PNG images) is generated locally on first use and cached under `~/Library/Caches`. Each track is pulled by AVAssetWriter and finished as soon as its last sample is in, a writer that makes no progress is cancelled after 30 s, each generation writes into its own temporary directory, and leftovers older than an hour are swept at launch. Generated sample images are at most 1920×1920, made one at a time, at most 32 a minute, in a 64 MiB cache.
- **Settings:** General (appearance, automatic update check, **Check Now**, version and project links) and Network (request timeout of 5, 10, 15, 30 or 60 s, default 15 s; opening click-throughs in Real mode, default off).
- **Check for Updates…** in the app menu, a quiet daily check that can be turned off, **Skip This Version**, and **Download & Open**, which verifies the disk image against the release's `SHA256SUMS.txt`. Project links in the Help menu and the About window.
- Launch arguments for checks: `--sample`, `--device`, `--placement`, `--mode offline|simulated|real`, `--landscape`, `--folded`, `--spanned`, `--visibility`, `--zoom`, `--no-render`, `--snapshot <file.png>` (the current video frame and any sheet drawn in; `--snapshot-delay`, `--quit-after-snapshot`), `--export-har <file.har>`, `--open-network`, `--demo-network`, `--snapshot-network <file.png>` (with `--network-layout`, `--network-select`) and `--no-update-check`.

[Unreleased]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.11.0...HEAD
[1.11.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.10.0...v1.11.0
[1.10.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.9.1...v1.10.0
[1.9.1]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.9.0...v1.9.1
[1.9.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.8.1...v1.9.0
[1.8.1]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.8.0...v1.8.1
[1.8.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.7.0...v1.8.0
[1.7.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.6.0...v1.7.0
[1.6.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.5.0...v1.6.0
[1.5.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.4.1...v1.5.0
[1.4.1]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.4.0...v1.4.1
[1.4.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.3.0...v1.4.0
[1.3.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/whiteCcinn/ccinnopenrtb/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/whiteCcinn/ccinnopenrtb/releases/tag/v1.0.0
