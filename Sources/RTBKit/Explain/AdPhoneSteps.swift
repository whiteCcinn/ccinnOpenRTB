import Foundation

/// "What happens on the phone": this ad, step by step, with its own numbers.
struct AdPhoneSteps {
    let facts: AdFacts
    private var rules: AdPresentation.Rules { facts.rules }
    private var slot: AdPresentation.Slot { facts.slot }

    func steps() -> [String] {
        switch (slot, facts.media) {
        case (.ctv, .video), (.ctv, .audio): tvVideo()
        case (.ctv, _): tvDisplay()
        case (.interstitial, .video), (.rewarded, .video): fullScreenVideo()
        case (_, .video): inlineVideo()
        case (_, .audio): audio()
        case (.interstitial, _), (.rewarded, _): fullScreenDisplay()
        case (.banner, _), (.inFeed, _): inlineDisplay()
        }
    }

    // MARK: Display

    private var size: String { AdWording.size(facts.presentation.size) + " pt" }

    private var covers: String { "It covers the app: \(size), the screen between the system's bars." }

    private var place: String {
        slot == .inFeed ? "It is one of the posts of the feed, \(size)." : "The app keeps \(size) of its screen for it, at the top or the bottom."
    }

    private func inlineDisplay() -> [String] {
        var steps = [place, loads, "Half of it in view for \(AdWording.seconds(rules.displayViewable)) makes it viewable; hidden for a moment, it starts again."]
        steps.append(displayClick)
        if facts.media.isMRAID {
            steps.append("It may grow over the app (`mraid.expand`) or go away (`mraid.close`); the app goes on underneath.")
        } else if case let .native(video) = facts.media, video, facts.bid.nativeVideo?.ads.isEmpty != true {
            steps.append("Its video plays by itself, without sound, while at least \(AdWording.percent(rules.inlinePlayerThreshold)) is in view.")
        }
        return steps
    }

    private func fullScreenDisplay() -> [String] {
        let close = if slot == .rewarded {
            "A countdown runs: after \(AdWording.seconds(rules.displayReward)) on screen the reward is granted. "
                + "✕ appears after \(AdWording.seconds(rules.closeDelay)), and asks first: closing before the reward loses it."
        } else {
            "✕ appears after \(AdWording.seconds(rules.closeDelay)); until then the user has to wait."
        }
        return [covers, loads, close, displayClick, "✕ gives the app back."]
    }

    private var loads: String {
        switch facts.media {
        case .html: "The creative loads in a web view. Loaded and in view, it counts as shown: the impression."
        case .image: "The picture loads. Loaded and in view, it counts as shown: the impression."
        case .native:
            "The app lays out \(Self.parts(of: facts.bid.native)). With its main pictures (or after \(AdWording.seconds(rules.nativeImageWait))) "
                + "and in view, it counts as shown: the impression."
        case .video, .audio: "It starts to play."
        }
    }

    /// "a title, an icon and 2 texts".
    static func parts(of native: NativeAd?) -> String {
        var names: [String] = []
        var texts = 0
        for asset in native?.assets ?? [] {
            switch asset.content {
            case .title: names.append("a title")
            case .image(_, _, _, .icon): names.append("an icon")
            case .image: names.append("a picture")
            case .video: names.append("a video")
            case .data(_, _, .callToAction): names.append("a button")
            case .data: texts += 1
            }
        }
        if texts > 0 { names.append(AdWording.count(texts, "text")) }
        return names.isEmpty ? "its parts" : AdWording.list(names)
    }

    private var displayClick: String {
        guard facts.presentation.allowsClickThrough else { return "A click opens nothing on this device." }
        switch facts.media {
        case .html:
            return facts.media.isMRAID ? "A tap opens what the creative asks for (`mraid.open`, or a link): its address is only known then."
                : "A tap on its link opens what the link names: its address is inside the creative."
        case .image:
            guard case let .image(banner) = facts.candidate.markup, let link = banner.link else { return "A tap opens nothing: the bid has no link." }
            return "A tap opens " + destination(link.url, fallback: link.fallback) + "."
        case .native:
            guard let native = facts.bid.native else { return "A tap opens its link." }
            let own = native.assets.contains { $0.link != nil } ? " Some parts have their own link." : ""
            return "A tap anywhere opens " + destination(native.link.url, fallback: native.link.fallback) + "." + own
        case .video, .audio:
            return ""
        }
    }

    /// What the device opens for `url` (`ClickThroughResolver`, the rule the simulator uses).
    func destination(_ url: String, fallback: String? = nil) -> String {
        let resolution = ClickThroughResolver.resolve(url, fallback: fallback, platform: facts.presentation.device.platform,
                                                      appsInstalled: facts.presentation.appsInstalled)
        switch resolution.screen {
        case let .browser(page)?:
            let redirects = facts.presentation.mode == .real ? ", and where that redirects to" : ""
            return (page.host.isEmpty ? "a page" : "a page of " + AdWording.quoted(page.host)) + " in the in-app browser" + redirects
        case let .store(page)?: return page.store.rawValue + (page.appID.isEmpty ? "" : " (\(AdWording.quoted(page.appID)))")
        case let .app(app)?: return "the app \(AdWording.quoted(app.name))"
        case let .system(app, _)?: return app.rawValue
        case nil: return "nothing (\(AdWording.quoted(resolution.steps.last ?? "no app opens it")))"
        }
    }

    // MARK: Video

    /// "15 s", "2 ads, 30 s in all", and the ads that do not play.
    private var length: String {
        let played = facts.playedAds
        let total = facts.totalDuration.map(AdWording.seconds)
        var text = if played.count > 1 { "\(played.count) ads" + (total.map { ", \($0) in all" } ?? "") } else { total ?? "its length is not declared" }
        let failed = facts.presentation.ads.filter { $0.error != nil }
        if let code = failed.first?.error {
            text += "; \(AdWording.count(failed.count, "more ad")) cannot play (VAST error \(code.rawValue))"
        }
        return text
    }

    private func fullScreenVideo() -> [String] {
        ["It covers the app and plays with sound: \(length).", slot == .rewarded ? rewardedWayOut : skip(otherwise: "It cannot be skipped: ✕ comes at the end."),
         slot == .rewarded ? reward : nil, videoClick, videoEnd].compactMap { $0 }
    }

    private var rewardedWayOut: String {
        let asks = "There is no Skip. ✕ appears after \(AdWording.seconds(rules.closeDelay)), and asks first: closing now loses the reward."
        guard let total = facts.totalDuration, total <= rules.closeDelay else { return asks }
        return "There is no Skip, and no ✕ before the end."
    }

    private var reward: String {
        let when = facts.totalDuration.map { "after \(AdWording.seconds($0))" } ?? "at its end"
        return "Watched to the end (\(when)), the reward is granted."
    }

    private func skip(otherwise: String) -> String {
        let skips = facts.playedAds.map(\.ad.skipAfter)
        guard let after = skips.compactMap({ $0 }).first else { return otherwise }
        let which = skips.contains(nil) ? "Some of its ads can be skipped: " : ""
        return which + (after > 0 ? "Skip appears after \(AdWording.seconds(after))." : "Skip is there from the start.")
    }

    private var videoClick: String {
        guard facts.presentation.allowsClickThrough else { return "A click opens nothing on this device." }
        let links = facts.playedAds.compactMap { played in
            facts.vastAds.indices.contains(played.index) ? facts.vastAds[played.index].inline.playedLinear?.clickThrough?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        }
        guard let link = links.first(where: { !$0.isEmpty }) else { return "A tap on the picture is counted, but opens nothing: the VAST has no ClickThrough." }
        return "A tap on the picture, or Learn more, opens " + destination(link) + "."
    }

    private var videoEnd: String {
        if let card = facts.presentation.endCard {
            let size = card.width.flatMap { width in card.height.map { " \(width)×\($0)" } } ?? ""
            let close = slot.isFullScreen ? ", and ✕ after \(AdWording.seconds(rules.endCardCloseDelay)) gives the app back." : "."
            return "Then its end card\(size) takes the video's place\(close)"
        }
        return slot.isFullScreen ? "At the end the last frame stays, and ✕ gives the app back." : "At the end the last frame stays."
    }

    private func inlineVideo() -> [String] {
        let place = slot == .inFeed ? "It is one of the posts of the feed" : "The app keeps \(size) of its screen for it"
        return ["\(place), and starts by itself without sound: \(length).",
                "It pauses when less than \(AdWording.percent(rules.inlinePlayerThreshold)) of it is in view, and plays on when it is back.",
                skip(otherwise: "It cannot be skipped: scrolling on is the way out."), videoClick, videoEnd]
    }

    // MARK: Audio

    private func audio() -> [String] {
        let artwork = facts.presentation.companionBeside
        var steps = ["A player card with sound\(artwork == nil ? "" : " and a picture"): \(length)."]
        if slot == .rewarded {
            steps.append("There is no way out before the end; then the reward is granted.")
        } else {
            steps.append(skip(otherwise: "It cannot be skipped."))
        }
        if let artwork, facts.presentation.allowsClickThrough {
            let link = artwork.clickThrough?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            steps.append(artwork.playerOpensClickThrough && !link.isEmpty ? "A tap on the picture opens \(destination(link))."
                : "A tap on the picture opens what it asks for, if anything.")
        } else {
            steps.append("There is nothing to tap.")
        }
        if slot.isFullScreen {
            steps.append("At the end, Close gives the app back.")
        } else {
            steps.append("It pauses when less than \(AdWording.percent(rules.inlinePlayerThreshold)) of it is in view.")
        }
        return steps
    }

    // MARK: TV

    private func tvVideo() -> [String] {
        let more = facts.playedAds.count > 1 ? " They play one after the other." : ""
        let hasCompanion = facts.vastAds.contains { $0.inline.creatives.contains { !$0.companions.isEmpty } }
        return ["The programme stops, and the ad fills the TV with sound: \(length).\(more)",
                "The remote pauses it. " + skip(otherwise: "There is no Skip."),
                "Nothing opens: a remote has no click." + (hasCompanion ? " Its companions are not shown either." : ""),
                "After the last ad the programme would go on; Back ends the break at once."]
    }

    private func tvDisplay() -> [String] {
        ["It fills the TV: \(size).", loads, "Nothing opens: a remote has no click, and there is no ✕."]
    }
}
