/// An app-install ad whose click opens a store page that is complete without any network (`SampleStoreListings`).
enum AppInstallSample {
    /// A full-screen MRAID creative for the invented game Paper Harbor: the harbour at dawn fills the screen in either
    /// orientation, and the whole ad is the click.
    static let html = #"""
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <script src="mraid.js"></script>
    <style>
      html, body { margin: 0; height: 100%; overflow: hidden; background: #35386b; }
      body { font-family: -apple-system, Roboto, Helvetica, Arial, sans-serif; color: #fff; -webkit-user-select: none; user-select: none; }
      #ad { position: relative; height: 100%; overflow: hidden; cursor: pointer; }
      #art { position: absolute; width: 100%; height: calc(100% - 130px); overflow: visible; }
      #boat { animation: bob 4s ease-in-out infinite; transform-origin: 180px 420px; }
      .wave { animation: drift 7s ease-in-out infinite alternate; }
      .wave.near { animation-duration: 5s; animation-direction: alternate-reverse; }
      #card { position: absolute; left: 0; right: 0; bottom: 0; box-sizing: border-box; padding: 70px 22px 26px;
              background: linear-gradient(rgba(38, 40, 84, 0), rgba(38, 40, 84, .92) 55%); }
      #app { display: flex; align-items: center; gap: 14px; }
      #app img { width: 76px; height: 76px; border-radius: 18px; box-shadow: 0 4px 14px rgba(0, 0, 0, .35); }
      h1 { margin: 0; font-size: 25px; line-height: 1.15; letter-spacing: -.2px; }
      .rating { margin-top: 5px; font-size: 14px; color: #ffe7b3; }
      .stars { letter-spacing: 1px; color: transparent; background: linear-gradient(90deg, #ffd45e 92%, rgba(255, 255, 255, .4) 92%);
               -webkit-background-clip: text; background-clip: text; }
      p { margin: 14px 0 18px; font-size: 16px; line-height: 1.35; color: rgba(255, 255, 255, .92); }
      button { position: relative; overflow: hidden; display: block; width: 100%; padding: 16px; border: 0; border-radius: 16px; cursor: pointer;
               font: 700 19px/1.2 -apple-system, Roboto, Helvetica, Arial, sans-serif; color: #3b1d10; background: linear-gradient(#ffd98a, #ffb04f);
               box-shadow: 0 6px 18px rgba(0, 0, 0, .3); animation: pulse 2.4s ease-in-out infinite; }
      button::after { content: ""; position: absolute; top: 0; bottom: 0; left: -40%; width: 30%; transform: skewX(-20deg);
                      background: rgba(255, 255, 255, .45); animation: shine 2.4s ease-in-out infinite; }
      @media (min-width: 600px) { #card { padding: 90px max(22px, calc(50% - 250px)) 40px; } }
      @media (orientation: landscape) {
        #art { width: 52%; height: 100%; }
        #card { left: auto; top: 0; width: 48%; padding: 20px 28px; display: flex; flex-direction: column; justify-content: center;
                background: linear-gradient(90deg, rgba(38, 40, 84, 0), rgba(38, 40, 84, .9) 35%); }
      }
      @keyframes bob { 0%, 100% { transform: rotate(-3deg) translateY(2px); } 50% { transform: rotate(3deg) translateY(-5px); } }
      @keyframes drift { from { transform: translateX(-24px); } to { transform: translateX(24px); } }
      @keyframes pulse { 0%, 100% { transform: scale(1); } 50% { transform: scale(1.035); } }
      @keyframes shine { 0%, 45% { left: -40%; } 85%, 100% { left: 120%; } }
      @media (prefers-reduced-motion: reduce) { #boat, .wave, button, button::after { animation: none; } }
    </style>
    </head>
    <body>
    <div id="ad">
      <svg id="art" viewBox="0 0 360 640" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
        <defs>
          <linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3b4a86"/><stop offset=".55" stop-color="#c9738f"/><stop offset="1" stop-color="#ffc48a"/></linearGradient>
          <linearGradient id="sea" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#e39a86"/><stop offset=".4" stop-color="#8a5c85"/><stop offset="1" stop-color="#35386b"/></linearGradient>
          <radialGradient id="glow"><stop offset="0" stop-color="#fff0c4" stop-opacity=".75"/><stop offset="1" stop-color="#fff0c4" stop-opacity="0"/></radialGradient>
        </defs>
        <rect x="-600" width="1560" height="300" fill="url(#sky)"/>
        <circle cx="180" cy="262" r="190" fill="url(#glow)"/>
        <circle cx="180" cy="262" r="58" fill="#fff0c4"/>
        <g fill="#fff" opacity=".42"><path d="M28 140a13 13 0 0 1 12-16 22 22 0 0 1 42-4 16 16 0 0 1 24 20z"/><path d="M262 112a12 12 0 0 1 12-15 20 20 0 0 1 38-3 15 15 0 0 1 22 18z"/></g>
        <g fill="none" stroke="#fff" stroke-width="2" stroke-linecap="round" opacity=".85"><path d="M108 206q5-5 9 0q4-5 9 0"/><path d="M132 190q5-5 9 0q4-5 9 0"/><path d="M262 198q5-5 9 0q4-5 9 0"/></g>
        <path d="M-660 300v-44q110-44 220 0t220 0 220 0 220 0 220 0 220 0 220 0v44z" fill="#a76a8c"/>
        <path d="M-700 300v-28q90-30 180 0t180 0 180 0 180 0 180 0 180 0 180 0 180 0 180 0v28z" fill="#7a4f7e"/>
        <path d="M-640 300v-12q140-18 280 0t280 0 280 0 280 0 280 0v12z" fill="#53406f"/>
        <g><path d="M306 300v-62h22v62z" fill="#fffdf6"/><path d="M306 252h22v-12h-22zm0 28h22v-12h-22z" fill="#d9564a"/><path d="M303 238h28v-4h-28z" fill="#3a4a5e"/><path d="M310 234v-13h14v13z" fill="#fff3c9"/><path d="M306 221l11-12 11 12z" fill="#c2473d"/></g>
        <g><path d="M20 300v-14h22v14z" fill="#fff6e6"/><path d="M17 286l14-11 14 11z" fill="#d9644f"/><path d="M50 300v-19h22v19z" fill="#fbe3c8"/><path d="M47 281l14-11 14 11z" fill="#4e7fa8"/><path d="M80 300v-14h22v14z" fill="#f6efe4"/><path d="M77 286l14-11 14 11z" fill="#c98243"/></g>
        <rect x="-600" y="300" width="1560" height="400" fill="url(#sea)"/>
        <g fill="#fff0c4"><rect x="148" y="310" width="64" height="3" rx="1.5" opacity=".55"/><rect x="160" y="324" width="50" height="3" rx="1.5" opacity=".48"/><rect x="138" y="338" width="78" height="3" rx="1.5" opacity=".4"/><rect x="146" y="354" width="82" height="4" rx="2" opacity=".32"/></g>
        <g id="boat">
          <ellipse cx="180" cy="452" rx="92" ry="15" fill="#35386b" opacity=".35"/>
          <path d="M179 308h3v34h-3z" fill="#8b6b4a"/><path d="M182 308l33 10-33 12z" fill="#e5573f"/>
          <path d="M82 378l78 10 20 24zM278 378l-78 10-20 24z" fill="#dccbb0"/>
          <path d="M180 336l-42 60 42 16z" fill="#fffdf5"/><path d="M180 336l42 60-42 16z" fill="#f1e6d2"/>
          <path d="M82 378l40 78h58v-44z" fill="#faf3e3"/><path d="M278 378l-40 78h-58v-44z" fill="#f1e6d2"/>
          <path d="M180 412l-33 44h33z" fill="#fffdf5"/><path d="M180 412l33 44h-33z" fill="#dccbb0"/>
        </g>
        <path class="wave" d="M-640 440q45-14 90 0t90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0 90 0v300h-1640z" fill="#35386b" fill-opacity=".6" stroke="#fff" stroke-opacity=".4" stroke-width="2"/>
        <path class="wave near" d="M-690 476q55-16 110 0t110 0 110 0 110 0 110 0 110 0 110 0 110 0 110 0 110 0 110 0 110 0 110 0 110 0 110 0v260h-1650z" fill="#2c2f5e" fill-opacity=".8" stroke="#fff" stroke-opacity=".35" stroke-width="2"/>
      </svg>
      <div id="card">
        <div id="app">
          <img src="ccinn-sample://image/game-icon.png" alt="">
          <div>
            <h1>Paper Harbor</h1>
            <div class="rating"><span class="stars" aria-hidden="true">★★★★★</span> 4.6 · Free</div>
          </div>
        </div>
        <p>Fold a paper boat and sail it home.</p>
        <button type="button">Install</button>
      </div>
    </div>
    <img src="https://tracker.example/creative/pixel?cr=cr-paper-harbor&price=${AUCTION_PRICE}" width="1" height="1" alt="" style="position:absolute;left:-10000px">
    <script>
      var store = /Android/i.test(navigator.userAgent)
        ? "\#(SampleStoreListings.googlePlayLink)"
        : "\#(SampleStoreListings.appStoreLink)";
      function start(open) {
        document.getElementById("ad").addEventListener("click", function () {
          new Image().src = "https://tracker.example/creative/click?cr=cr-paper-harbor";
          open(store);
        });
      }
      if (window.mraid) {
        var ready = function () { start(function (url) { mraid.open(url); }); };
        if (mraid.getState() === "loading") { mraid.addEventListener("ready", ready); } else { ready(); }
      } else {
        start(function (url) { window.open(url); });
      }
    </script>
    </body>
    </html>
    """#

    static let response = #"""
    {
      "id": "ccinn-req-app-install-26",
      "bidid": "ccinn-resp-app-install-26",
      "cur": "USD",
      "seatbid": [
        {
          "seat": "ccinn-dsp",
          "bid": [
            {
              "id": "bid-app-install-1",
              "impid": "1",
              "price": 8.2,
              "mtype": 1,
              "adid": "ad-paper-harbor",
    \#(SampleJSON.auctionNotices)
              "adm": \#(SampleJSON.string(html)),
              "adomain": ["advertiser.example"],
              "bundle": "\#(SampleStoreListings.package)",
              "cid": "cmp-8",
              "crid": "cr-paper-harbor",
              "cat": ["IAB9-30"],
              "w": 320,
              "h": 480
            }
          ]
        }
      ]
    }
    """#

    static let request = #"""
    {
      "id": "ccinn-req-app-install-26",
      "imp": [{"id": "1", "instl": 1, "banner": {"w": 320, "h": 480, "api": [5, 6, 7]}, "secure": 1, "bidfloor": 3, "bidfloorcur": "USD"}],
    \#(SampleJSON.requestContext(deviceType: 4, omid: true, android: true))
    }
    """#
}
