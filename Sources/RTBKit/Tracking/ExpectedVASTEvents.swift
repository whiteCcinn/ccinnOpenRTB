import Foundation

extension ExpectedEventsBuilder {
    /// - Parameter isBidVAST: the bid's own VAST reports `.rendered`, shows companions and is clicked on its picture; a Native
    ///   ad's video asset does none of these.
    mutating func addVAST(isBidVAST: Bool) {
        guard let vast = ad.vast else { return }
        if isBidVAST { add(.rendered, .automatic, .rendered("at the first frame of the first ad that plays")) }
        if let failure = vast.failure {
            add(.error(failure, adIndex: nil), .automatic, .shown("when the VAST has no ad to play"), cost: vast.failureErrorURLs.count)
        }
        for (index, resolved) in vast.ads.prefix(ExpectedEvents.Limits.ads).enumerated() {
            addAd(resolved, at: index, isBidVAST: isBidVAST)
        }
        omit(vast.ads.count - ExpectedEvents.Limits.ads)
    }

    private mutating func addAd(_ resolved: ResolvedVASTAd, at index: Int, isBidVAST: Bool) {
        let linear = resolved.inline.playedLinear
        let trackings = resolved.trackingEvents
        // Every planned event reads the ad's merged lists.
        let cost = trackings.count + resolved.impressions.count + resolved.errors.count + 1
        let reported = Self.playerEvents(of: trackings, duration: linear?.duration)
        for event in reported.prefix(ExpectedEvents.Limits.eventsPerAd) {
            let (trigger, moment) = occurrence(of: event, linear: linear)
            add(.video(event, adIndex: index), trigger, moment, duration: linear?.duration, cost: cost)
        }
        omit(reported.count - ExpectedEvents.Limits.eventsPerAd)
        addViewability(adIndex: index, cost: cost)
        addCompanions(of: resolved, at: index, isBidVAST: isBidVAST)
        addIcons(of: resolved, at: index)
        addVideoClick(at: index, linear: linear, isBidVAST: isBidVAST, cost: cost)
        addVerifications(of: resolved, at: index)
        add(.error(.undefinedError, adIndex: index), .conditional, .onlyIf("only if the ad cannot play"), cost: cost)
    }

    // MARK: Player events

    /// The events of an ad's player, as the plan names them (`VASTPlanner.event(_:answers:)`): the standard ones always, the
    /// others when a tracker asks for them; in the order they happen.
    static func playerEvents(of trackings: [VASTTracking], duration: Double? = nil) -> [VASTEvent] {
        let standard: [VASTEvent] = [.creativeView, .start, .firstQuartile, .midpoint, .thirdQuartile, .complete]
        var seen = Set<VASTEvent>()
        var events: [VASTEvent] = []
        for event in standard + trackings.map({ canonical($0.event) }) where seen.insert(event).inserted { events.append(event) }
        return events.enumerated()
            .sorted { (order(of: $0.element, duration), $0.offset) < (order(of: $1.element, duration), $1.offset) }
            .map(\.element)
    }

    /// VAST 4 renamed some player actions; the player reports one name and the plan fires both.
    static func canonical(_ event: VASTEvent) -> VASTEvent {
        switch event {
        case .fullscreen: .playerExpand
        case .exitFullscreen: .playerCollapse
        case .close: .closeLinear
        case .acceptInvitation: .acceptInvitationLinear
        default: event
        }
    }

    /// Position in an ad's life, in hundredths of it: what comes before the first frame, the playhead's milestones, the end, the
    /// user's actions, and what this player never reports. Offsets in seconds come after the quartiles, by time, while the
    /// duration is unknown.
    private static func order(of event: VASTEvent, _ duration: Double?) -> Double {
        switch event {
        case .loaded: -3
        case .creativeView: -2
        case .start: -1
        case .firstQuartile: 25
        case .midpoint: 50
        case .thirdQuartile: 75
        case let .progress(.percent(value)): value.isFinite ? min(100, max(0, value)) : 100
        case let .progress(.seconds(value)): secondsOrder(value, duration)
        case .complete: 1_000
        case .mute, .unmute, .pause, .resume, .skip, .closeLinear: 2_000
        default: 3_000
        }
    }

    private static func secondsOrder(_ value: Double, _ duration: Double?) -> Double {
        guard value.isFinite else { return 999 }
        let position = max(0, value)
        guard let duration, duration.isFinite, duration > 0 else { return 101 + min(800, position / 1_000) }
        return min(999, position / duration * 100)
    }

    private func occurrence(of event: VASTEvent, linear: VASTLinear?) -> (ExpectedEvent.Trigger, ExpectedEvent.Moment) {
        switch event {
        case .loaded: (.automatic, .mediaReady)
        case .creativeView, .start: (.automatic, .firstFrame)
        case .firstQuartile: (.automatic, .playhead(.percent(25)))
        case .midpoint: (.automatic, .playhead(.percent(50)))
        case .thirdQuartile: (.automatic, .playhead(.percent(75)))
        case .complete: (.automatic, .adEnd)
        case let .progress(offset): (.automatic, .playhead(offset))
        case .mute: (.user, .action("when the user mutes it"))
        case .unmute: (.user, .action("when the user unmutes it"))
        case .pause: (.user, .action("when it pauses: the user, out of view, or another screen over it"))
        case .resume: (.user, .action("when it plays again after a pause"))
        case .skip: skipOccurrence(linear)
        case .closeLinear:
            (.user, ad.surface.closesWhilePlaying ? .action("when the user goes Back while it plays")
                : ad.surface.closesBeforeReward ? .action("when the user closes it and gives the reward up")
                : .never("this player closes only after the ad has ended"))
        case .rewind: (.user, .never("this player cannot seek"))
        case .playerExpand, .playerCollapse: (.user, .never("this player has no full-screen control"))
        default: (.conditional, .never("this player does not report it"))
        }
    }

    private func skipOccurrence(_ linear: VASTLinear?) -> (ExpectedEvent.Trigger, ExpectedEvent.Moment) {
        guard ad.surface.allowsSkip else { return (.user, .never("a rewarded ad is watched to the end")) }
        guard let offset = linear?.skipOffset ?? requestedSkip(linear) else { return (.user, .never("the ad has no skipoffset")) }
        if let duration = linear?.duration, duration > 0, offset.seconds(inAdOf: duration) >= duration {
            return (.user, .never("its skipoffset is not before the end"))
        }
        return (.user, .action("when the user skips it, from " + ExpectedEventText.time(of: offset, duration: linear?.duration)))
    }

    /// OpenRTB `video.skip`, when the video is longer than `skipmin`.
    private func requestedSkip(_ linear: VASTLinear?) -> VASTOffset? {
        guard let skip = ad.surface.requestedSkip, let duration = linear?.duration, duration > skip.minimumDuration else { return nil }
        return .seconds(skip.after)
    }

    // MARK: Viewability

    private mutating func addViewability(adIndex: Int, cost: Int) {
        // A Native ad's video is measured as the ad's own event 4 (`.viewable(.video50)`).
        if ad.native != nil { return }
        if ad.candidate.format == .audio {
            add(.videoViewability(.undetermined, adIndex: adIndex), .automatic, .adEnd, cost: cost)
            add(.videoViewability(.viewable, adIndex: adIndex), .conditional, .never("an audio ad cannot be seen"), cost: cost)
            add(.videoViewability(.notViewable, adIndex: adIndex), .conditional, .never("an audio ad cannot be seen"), cost: cost)
            return
        }
        add(.videoViewability(.viewable, adIndex: adIndex), .automatic, .inView(percent: 50, seconds: 2, adIndex: adIndex), cost: cost)
        add(.videoViewability(.notViewable, adIndex: adIndex), .conditional, .onlyIf("only if the ad ends before 2 s with 50 % in view"), cost: cost)
        add(.videoViewability(.undetermined, adIndex: adIndex), .conditional, .never("only for audio: the simulator sees this ad"), cost: cost)
    }

    // MARK: Clicks

    private mutating func addVideoClick(at adIndex: Int, linear: VASTLinear?, isBidVAST: Bool, cost: Int) {
        let moment: ExpectedEvent.Moment
        if !ad.surface.opensClickThroughs {
            moment = .never(Self.noClickThroughs)
        } else if isBidVAST {
            moment = .action("when the user taps the video or Learn more")
        } else if linear?.clickThrough != nil {
            moment = .action("when the user taps Learn more")
        } else {
            moment = .never("a tap on the video is the Native ad's click")
        }
        add(.videoClick(adIndex: adIndex), .user, moment, cost: cost)
    }

    // MARK: Companions and icons

    private mutating func addCompanions(of resolved: ResolvedVASTAd, at adIndex: Int, isBidVAST: Bool) {
        let companions = resolved.inline.creatives.flatMap(\.companions)
        for (index, companion) in companions.prefix(ExpectedEvents.Limits.overlaysPerAd).enumerated() {
            let hidden = hiddenReason(of: companion, isBidVAST: isBidVAST)
            let isCertain = ad.surface.overlays[adIndex]?.companions.contains(index) ?? false
            let shown: ExpectedEvent.Moment = isCertain ? .shown("when the companion shows, with the ad or as its end card")
                : .onlyIf("only if it is the largest that fits beside the player")
            let tapped: ExpectedEvent.Moment = ad.surface.opensClickThroughs ? .action("when the user taps the companion") : .never(Self.noClickThroughs)
            add(.companionView(adIndex: adIndex, companionIndex: index), isCertain ? .automatic : .conditional, hidden.map { .never($0) } ?? shown)
            add(.companionClick(adIndex: adIndex, companionIndex: index), .user, hidden.map { .never($0) } ?? tapped)
        }
        omit(2 * max(0, companions.count - ExpectedEvents.Limits.overlaysPerAd))
    }

    private func hiddenReason(of companion: VASTCompanion, isBidVAST: Bool) -> String? {
        if !isBidVAST { return "a Native ad's video shows no companions" }
        if !ad.surface.showsCompanions { return "this player shows no companions" }
        return companion.displayResource == nil ? "it has no resource the player can show" : nil
    }

    private mutating func addIcons(of resolved: ResolvedVASTAd, at adIndex: Int) {
        let icons = resolved.icons
        let drawn = ad.surface.overlays[adIndex]?.icons ?? []
        for (index, icon) in icons.prefix(ExpectedEvents.Limits.overlaysPerAd).enumerated() {
            guard drawn.contains(index) else {
                let hidden = ExpectedEvent.Moment.never("this player does not draw this icon")
                add(.iconView(adIndex: adIndex, iconIndex: index), .automatic, hidden)
                add(.iconClick(adIndex: adIndex, iconIndex: index), .user, hidden)
                continue
            }
            let offset = icon.offset.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let when = "when the icon shows, " + (offset.map { "from " + ExpectedEventText.seconds($0) } ?? "with the ad")
            add(.iconView(adIndex: adIndex, iconIndex: index), .automatic, .shown(when))
            add(.iconClick(adIndex: adIndex, iconIndex: index), .user,
                ad.surface.opensClickThroughs ? .action("when the user taps the icon") : .never(Self.noClickThroughs))
        }
        omit(2 * max(0, icons.count - ExpectedEvents.Limits.overlaysPerAd))
    }

    // MARK: Verifications

    /// The scripts the player does not run report at the first frame, with `creativeView`; these only if they do not load.
    private mutating func addVerifications(of resolved: ResolvedVASTAd, at adIndex: Int) {
        guard ad.surface.runsOpenMeasurement else { return }
        let run = resolved.verifications.enumerated().filter(\.element.runsWithOpenMeasurement)
        for (index, _) in run.prefix(ExpectedEvents.Limits.overlaysPerAd) {
            add(.verificationNotExecuted(adIndex: adIndex, verificationIndex: index, reason: .loadFailed), .conditional,
                .onlyIf("only if the verification script fails to load"))
        }
        omit(run.count - ExpectedEvents.Limits.overlaysPerAd)
    }
}
