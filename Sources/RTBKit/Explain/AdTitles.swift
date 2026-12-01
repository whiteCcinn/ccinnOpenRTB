import Foundation

/// What a person would call the ad, and one line saying what it is: by where it is shown and what is drawn there.
enum AdTitles {
    struct Name: Hashable {
        var kind: AdExplanation.Kind
        var title: String
        var short: String
    }

    static func name(_ facts: AdFacts, mraidVersion: String) -> Name {
        let pod = facts.media == .video || facts.media == .audio ? facts.vastAds.count : 1
        return name(slot: facts.slot, media: facts.media, size: facts.candidate.size ?? facts.presentation.size, ads: pod, mraidVersion: mraidVersion)
    }

    static func name(slot: AdPresentation.Slot, media: AdFacts.Media, size: AdSize, ads: Int, mraidVersion: String) -> Name {
        let size = AdWording.size(size)
        let rich = media.isMRAID ? "rich media (MRAID \(mraidVersion))" : ""
        let pod = ads > 1 ? " pod of \(ads)" : ""
        let displayKind: AdExplanation.Kind = media.isMRAID ? .richMedia : .banner
        switch (slot, media) {
        case (.banner, .html):
            return Name(kind: displayKind, title: "Banner \(size)" + (rich.isEmpty ? "" : ", " + rich), short: rich.isEmpty ? "Banner" : "Rich media banner")
        case (.banner, .image): return Name(kind: .image, title: "Image banner \(size)", short: "Image banner")
        case (.banner, .native): return Name(kind: .native, title: "Native ad in a banner slot", short: "Native ad")
        case (.banner, .video): return Name(kind: ads > 1 ? .pod : .video, title: "In-banner video" + pod, short: "In-banner video")
        case (.banner, .audio): return Name(kind: .audio, title: "Audio ad" + pod, short: "Audio ad")

        case (.inFeed, .html):
            return Name(kind: displayKind, title: "In-feed banner \(size)" + (rich.isEmpty ? "" : ", " + rich), short: "In-feed banner")
        case (.inFeed, .image): return Name(kind: .image, title: "In-feed image banner \(size)", short: "In-feed banner")
        case let (.inFeed, .native(video)):
            return Name(kind: .native, title: video ? "In-feed native video ad" : "In-feed native ad", short: "In-feed native")
        case (.inFeed, .video): return Name(kind: ads > 1 ? .pod : .video, title: "In-feed video" + pod, short: "In-feed video")
        case (.inFeed, .audio): return Name(kind: .audio, title: "In-feed audio ad" + pod, short: "Audio ad")

        case (.interstitial, .html):
            return Name(kind: .interstitial, title: "Interstitial, HTML" + (rich.isEmpty ? "" : " " + rich), short: "Interstitial")
        case (.interstitial, .image): return Name(kind: .interstitial, title: "Interstitial, image", short: "Interstitial")
        case let (.interstitial, .native(video)):
            return Name(kind: .interstitial, title: video ? "Interstitial native video ad" : "Interstitial native ad", short: "Interstitial")
        case (.interstitial, .video): return Name(kind: ads > 1 ? .pod : .interstitial, title: "Interstitial video" + pod, short: "Interstitial")
        case (.interstitial, .audio): return Name(kind: .audio, title: "Audio ad" + pod, short: "Audio ad")

        case (.rewarded, .html): return Name(kind: .rewarded, title: "Rewarded, HTML" + (rich.isEmpty ? "" : " " + rich), short: "Rewarded")
        case (.rewarded, .image): return Name(kind: .rewarded, title: "Rewarded, image", short: "Rewarded")
        case let (.rewarded, .native(video)):
            return Name(kind: .rewarded, title: video ? "Rewarded native video ad" : "Rewarded native ad", short: "Rewarded")
        case (.rewarded, .video): return Name(kind: .rewarded, title: "Rewarded video" + pod, short: "Rewarded")
        case (.rewarded, .audio): return Name(kind: .rewarded, title: "Rewarded audio ad" + pod, short: "Rewarded")

        case (.ctv, .html): return Name(kind: .tv, title: "CTV display ad, HTML" + (rich.isEmpty ? "" : " " + rich), short: "CTV ad")
        case (.ctv, .image): return Name(kind: .tv, title: "CTV image ad", short: "CTV ad")
        case (.ctv, .native): return Name(kind: .tv, title: "CTV native ad", short: "CTV ad")
        case (.ctv, .video): return Name(kind: .tv, title: "CTV instream" + (ads > 1 ? pod : " video"), short: "CTV instream")
        case (.ctv, .audio): return Name(kind: .tv, title: "CTV audio ad" + pod, short: "CTV ad")
        }
    }

    static func summary(_ facts: AdFacts) -> String {
        what(facts) + " " + place(facts)
    }

    private static func what(_ facts: AdFacts) -> String {
        let several = facts.vastAds.count
        return switch facts.media {
        case let .html(traits):
            traits.isMRAID ? "A small web page that can also ask the app to open a link, expand or close."
                : "A small web page the app shows in a web view."
        case .image: "A picture with a link."
        case .native: "The advertiser sends the parts (title, pictures, text); the app draws them in its own style."
        case .video: several > 1 ? "\(several) video ads, one after the other." : "A video ad."
        case .audio: several > 1 ? "\(several) sound ads, one after the other." : "A sound ad, with a picture at most."
        }
    }

    private static func place(_ facts: AdFacts) -> String {
        switch facts.slot {
        case .banner: "It keeps a part of the app's screen while the app is used."
        case .inFeed: "It sits between the app's own posts and scrolls with them."
        case .interstitial: "It covers the whole screen at a break in the app, until it is closed."
        case .rewarded: "The user chooses to watch it, and gets something in the app for it."
        case .ctv: "It plays full screen on a TV, in a break of the programme."
        }
    }
}
