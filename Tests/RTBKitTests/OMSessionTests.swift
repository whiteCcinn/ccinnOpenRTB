import Foundation
import Testing
@testable import RTBKit

/// The OM events a render produces (pure): which sessions exist, the events of each, in order, and their payloads.
@Suite("Open Measurement sessions")
struct OMSessionTests {
    private let phone = DeviceProfile(id: "p", name: "Phone", family: .iPhone, screenWidth: 402, screenHeight: 874, scale: 3, os: "iOS",
                                      osVersion: "26.0", make: "Apple", model: "iPhone19,1", userAgent: "UA", openRTBDeviceType: 4)
    private let tv = DeviceProfile(id: "tv", name: "TV", family: .ctv, screenWidth: 1920, screenHeight: 1080, scale: 1, os: "tvOS",
                                   osVersion: "26", make: "Apple", model: "AppleTV14,1", userAgent: "TV", openRTBDeviceType: 3, input: .remote,
                                   supportsClickThrough: false)

    private var environment: OMEnvironment {
        OMEnvironment(partner: OMPartner(name: "Acme", version: "7.1"), appID: "com.example.news", device: phone, contentURL: nil)
    }

    private let full = OMGeometry(viewportWidth: 402, viewportHeight: 874, ad: OMRect(x: 41, y: 700, width: 320, height: 50),
                                  onScreen: OMRect(x: 41, y: 700, width: 320, height: 50), percentageInView: 100)
    private let half = OMGeometry(viewportWidth: 402, viewportHeight: 874, ad: OMRect(x: 41, y: 700, width: 320, height: 50),
                                  onScreen: OMRect(x: 41, y: 700, width: 320, height: 25), percentageInView: 50, reasons: [.clipped])

    private func types(_ outputs: [OMOutput]) -> [String] {
        outputs.map { output in
            switch output {
            case let .started(key): "start \(key)"
            case let .event(key, event): "\(key):\(event.type.rawValue)"
            case let .finished(key): "finish \(key)"
            }
        }
    }

    private func event(_ outputs: [OMOutput], _ type: OMEventType) -> OMEvent? {
        for case let .event(_, event) in outputs where event.type == type { return event }
        return nil
    }

    private func pod(_ count: Int = 2) -> OMRenderSessions {
        let ads = (0..<count).map { _ in OMVideoProperties(skippable: true, skipOffset: 5, autoPlay: true, position: .standalone) }
        return OMRenderSessions(kind: .vast(creativeType: .video, ads: ads), environment: environment, geometry: full)
    }

    // MARK: VAST

    @Test func eachPodAdIsASessionThatStartsLoadsAndFinishes() {
        var sessions = pod()
        #expect(types(sessions.handle(.video(.loaded, adIndex: 0), playback: nil))
            == ["start 0", "0:sessionStart", "0:geometryChange", "0:loaded"])
        #expect(types(sessions.handle(.video(.creativeView, adIndex: 0), playback: nil)) == ["0:impression"])
        #expect(types(sessions.handle(.video(.start, adIndex: 0), playback: OMPlayback(duration: 15, muted: true))) == ["0:start"])
        for quartile: VASTEvent in [.firstQuartile, .midpoint, .thirdQuartile] {
            #expect(types(sessions.handle(.video(quartile, adIndex: 0), playback: nil)).count == 1)
        }
        #expect(types(sessions.handle(.video(.complete, adIndex: 0), playback: nil)) == ["0:complete", "0:sessionFinish", "finish 0"])
        // A late event of a finished ad starts nothing again.
        #expect(sessions.handle(.video(.closeLinear, adIndex: 0), playback: nil).isEmpty)
        #expect(types(sessions.handle(.video(.loaded, adIndex: 1), playback: nil)) == ["start 1", "1:sessionStart", "1:geometryChange", "1:loaded"])
    }

    @Test func theNextAdFinishesTheOneStillRunning() {
        var sessions = pod()
        _ = sessions.handle(.video(.creativeView, adIndex: 0), playback: nil)
        #expect(types(sessions.handle(.video(.loaded, adIndex: 1), playback: nil)).prefix(3) == ["0:sessionFinish", "finish 0", "start 1"])
    }

    @Test func aFirstFrameWithoutLoadedStartsTheSessionFirst() {
        var sessions = pod(1)
        #expect(types(sessions.handle(.video(.creativeView, adIndex: 0), playback: nil))
            == ["start 0", "0:sessionStart", "0:geometryChange", "0:loaded", "0:impression"])
        #expect(sessions.handle(.video(.creativeView, adIndex: 0), playback: nil).isEmpty)
    }

    @Test func playerActionsMapToMediaEvents() {
        var sessions = pod(1)
        _ = sessions.handle(.video(.loaded, adIndex: 0), playback: nil)
        let map: [(AdLifecycleEvent, String)] = [
            (.video(.pause, adIndex: 0), "pause"), (.video(.resume, adIndex: 0), "resume"),
            (.video(.mute, adIndex: 0), "volumeChange"), (.video(.fullscreen, adIndex: 0), "playerStateChange"),
            (.videoClick(adIndex: 0), "adUserInteraction"), (.video(.acceptInvitationLinear, adIndex: 0), "adUserInteraction"),
            (.video(.progress(.seconds(3)), adIndex: 0), ""), (.video(.rewind, adIndex: 0), ""), (.video(.otherAdInteraction, adIndex: 0), ""),
            (.videoViewability(.viewable, adIndex: 0), ""), (.rendered, ""),
        ]
        for (event, type) in map {
            #expect(types(sessions.handle(event, playback: nil)) == (type.isEmpty ? [] : ["0:" + type]), "\(event)")
        }
    }

    @Test func skipAndCloseFinish() {
        var skipped = pod(1)
        _ = skipped.handle(.video(.start, adIndex: 0), playback: nil)
        #expect(types(skipped.handle(.video(.skip, adIndex: 0), playback: nil)) == ["0:skipped", "0:sessionFinish", "finish 0"])
        var closed = pod(1)
        _ = closed.handle(.video(.start, adIndex: 0), playback: nil)
        #expect(types(closed.handle(.video(.closeLinear, adIndex: 0), playback: nil)) == ["0:sessionFinish", "finish 0"])
    }

    @Test func aPlayerErrorIsASessionErrorThenTheEnd() throws {
        var sessions = pod(1)
        _ = sessions.handle(.video(.start, adIndex: 0), playback: nil)
        let outputs = sessions.handle(.error(.mediaDisplayProblem, adIndex: 0), playback: nil)
        #expect(types(outputs) == ["0:sessionError", "0:sessionFinish", "finish 0"])
        let data = try #require(event(outputs, .sessionError)?.data)
        #expect(data.serialized() == #"{"errorType":"video","message":"VAST error 405"}"#)
        // No session, no error.
        var idle = pod(1)
        #expect(idle.handle(.error(.fileNotFound, adIndex: 0), playback: nil).isEmpty)
    }

    @Test func untrustedIndicesStartNothing() {
        var sessions = pod(2)
        for index in [-1, 2, Int.max] {
            #expect(sessions.handle(.video(.loaded, adIndex: index), playback: nil).isEmpty)
            #expect(sessions.handle(.videoClick(adIndex: index), playback: nil).isEmpty)
        }
    }

    @Test func closeAndFinishAllEndEverySession() {
        var sessions = pod(2)
        _ = sessions.handle(.video(.loaded, adIndex: 0), playback: nil)
        #expect(types(sessions.handle(.closed, playback: nil)) == ["0:sessionFinish", "finish 0"])
        var ending = pod(2)
        _ = ending.handle(.video(.loaded, adIndex: 0), playback: nil)
        #expect(types(ending.finishAll()) == ["0:sessionFinish", "finish 0"])
        #expect(ending.finishAll().isEmpty)
    }

    // MARK: Display

    @Test func anHTMLSessionStartsWithTheRender() throws {
        var sessions = OMRenderSessions(kind: .display(adSessionType: .html, creativeType: .htmlDisplay, video: nil), environment: environment,
                                        geometry: full)
        #expect(sessions.geometryChanged(half).isEmpty) // nothing before the session
        let outputs = sessions.handle(.rendered, playback: nil)
        #expect(types(outputs) == ["start 0", "0:sessionStart", "0:geometryChange", "0:loaded", "0:impression"])
        let start = try #require(event(outputs, .sessionStart)?.data)
        guard case let .object(members) = start, case let .object(context)? = members["context"] else {
            Issue.record("no context")
            return
        }
        #expect(context["adSessionType"] == .string("html"))
        #expect(context["accessMode"] == .string("full"))
        #expect(members["creativeType"] == .string("htmlDisplay"))
        #expect(members["mediaType"] == .string("display"))
        #expect(event(outputs, .loaded)?.data?.serialized() == #"{"creativeType":"htmlDisplay","impressionType":"beginToRender","mediaType":"display"}"#)
        #expect(event(outputs, .geometryChange)?.data == half.payload) // the latest geometry
        #expect(sessions.handle(.rendered, playback: nil).isEmpty)
        #expect(types(sessions.geometryChanged(full)) == ["0:geometryChange"])
        #expect(sessions.geometryChanged(full).isEmpty)
        #expect(types(sessions.handle(.closed, playback: nil)) == ["0:sessionFinish", "finish 0"])
        #expect(sessions.geometryChanged(half).isEmpty)
    }

    @Test func aNativeVideoSessionHasMediaEventsButTheAdStays() {
        let video = OMVideoProperties(skippable: false, skipOffset: nil, autoPlay: true, position: .standalone)
        var sessions = OMRenderSessions(kind: .display(adSessionType: .native, creativeType: .video, video: video), environment: environment,
                                        geometry: full)
        let outputs = sessions.handle(.rendered, playback: nil)
        #expect(types(outputs) == ["start 0", "0:sessionStart", "0:geometryChange", "0:loaded", "0:impression"])
        #expect(event(outputs, .loaded)?.data?.serialized()
            == #"{"autoPlay":true,"creativeType":"video","impressionType":"beginToRender","mediaType":"video","position":"standalone","skippable":false}"#)
        #expect(sessions.handle(.video(.creativeView, adIndex: 0), playback: nil).isEmpty)
        #expect(types(sessions.handle(.video(.start, adIndex: 0), playback: nil)) == ["0:start"])
        #expect(types(sessions.handle(.video(.complete, adIndex: 0), playback: nil)) == ["0:complete"])
        #expect(sessions.handle(.video(.start, adIndex: 1), playback: nil).isEmpty)
    }

    // MARK: Payloads

    @Test func sessionStartDescribesTheIntegrationTheAppAndTheDevice() throws {
        var sessions = pod(1)
        let data = try #require(event(sessions.handle(.video(.loaded, adIndex: 0), playback: nil), .sessionStart)?.data)
        #expect(data.serialized() == #"""
        {"contentUrl":null,"context":{"accessMode":"limited","adSessionType":"native","apiVersion":"1.0","app":{"appId":"com.example.news","libraryVersion":"1.6.12-ccinnopenrtb"},"canMeasureVisibility":true,"deviceCategory":"mobile","deviceInfo":{"deviceType":"iPhone19,1","os":"iOS","osVersion":"26.0"},"environment":"app","omidJsInfo":{"omidImplementer":"omsdk","partnerName":"Acme","partnerVersion":"7.1","serviceVersion":"1.6.12-ccinnopenrtb"},"omidNativeInfo":{"partnerName":"Acme","partnerVersion":"7.1"},"supports":["clid","vlid"]},"creativeType":"video","impressionType":"beginToRender","mediaType":"video","pageUrl":null,"supportsLoadedEvent":true}
        """#)
    }

    @Test func theDeviceCategoryFollowsTheFamily() {
        #expect(OMEnvironment(partner: .simulator, appID: "a", device: tv, contentURL: "https://c.example/v").deviceCategory == "ctv")
        #expect(environment.deviceCategory == "mobile")
    }

    @Test func geometryAndMediaPayloads() {
        #expect(half.payload.serialized() == #"""
        {"adView":{"geometry":{"height":50,"pixels":16000,"width":320,"x":41,"y":700},"measuringElement":false,"onScreenGeometry":{"height":25,"obstructions":[],"pixels":8000,"width":320,"x":41,"y":700},"percentageInView":50,"pixelsInView":8000,"reasons":["clipped"]},"viewport":{"height":874,"width":402}}
        """#)
        #expect(OMMediaEvent.start(duration: 15.5, volume: 0).event.data?.serialized()
            == #"{"deviceVolume":1,"duration":15.5,"mediaPlayerVolume":0,"videoPlayerVolume":0}"#)
        #expect(OMMediaEvent.volumeChange(1).event.data?.serialized() == #"{"deviceVolume":1,"mediaPlayerVolume":1,"videoPlayerVolume":1}"#)
        #expect(OMMediaEvent.playerStateChange(.fullscreen).event.data?.serialized() == #"{"state":"fullscreen"}"#)
        #expect(OMMediaEvent.interaction(.click).event.data?.serialized() == #"{"interactionType":"click"}"#)
        #expect(OMMediaEvent.firstQuartile.event.data == nil)
        let skippable = OMVideoProperties(skippable: true, skipOffset: 5, autoPlay: true, position: .preroll)
        #expect(skippable.loadedPayload(creativeType: .video).serialized()
            == #"{"autoPlay":true,"creativeType":"video","impressionType":"beginToRender","mediaType":"video","position":"preroll","skipOffset":5,"skippable":true}"#)
    }

    @Test func geometryIsNormalised() {
        let odd = OMGeometry(viewportWidth: 402.4, viewportHeight: 874, ad: OMRect(x: 0.4, y: -10.6, width: 320.5, height: .nan),
                             onScreen: OMRect(x: 0, y: 0, width: -5, height: 10), percentageInView: 140)
        #expect(odd.percentageInView == 100)
        #expect(odd.ad == OMRect(x: 0, y: -11, width: 321, height: 0))
        #expect(odd.onScreen.width == 0)
        #expect(OMGeometry(viewportWidth: 1, viewportHeight: 1, ad: .zero, onScreen: .zero, percentageInView: -3).percentageInView == 0)
    }

    @Test func mediaStartFallsBackToTheVASTDuration() throws {
        let ads = [OMVideoProperties(skippable: false, skipOffset: nil, autoPlay: true, position: .standalone, duration: 30)]
        var sessions = OMRenderSessions(kind: .vast(creativeType: .audio, ads: ads), environment: environment, geometry: full)
        let start = try #require(event(sessions.handle(.video(.start, adIndex: 0), playback: nil), .start))
        #expect(start.data?.serialized() == #"{"deviceVolume":1,"duration":30,"mediaPlayerVolume":1,"videoPlayerVolume":1}"#)
    }

    @Test func mediaStartUsesThePlaybackDurationAndVolume() throws {
        var sessions = pod(1)
        _ = sessions.handle(.video(.loaded, adIndex: 0), playback: nil)
        let start = try #require(event(sessions.handle(.video(.start, adIndex: 0), playback: OMPlayback(duration: 12, muted: false)), .start))
        #expect(start.data?.serialized() == #"{"deviceVolume":1,"duration":12,"mediaPlayerVolume":1,"videoPlayerVolume":1}"#)
        let unmute = try #require(event(sessions.handle(.video(.mute, adIndex: 0), playback: nil), .volumeChange))
        #expect(unmute.data?.serialized() == #"{"deviceVolume":1,"mediaPlayerVolume":0,"videoPlayerVolume":0}"#)
    }

    @Test func videoPropertiesComeFromTheLinear() {
        let ad = ResolvedVASTAd(inline: VASTInline(creatives: [VASTCreative(linear: VASTLinear(duration: 20, skipOffset: .percent(25)))]))
        #expect(OMVideoProperties(ad: ad, position: .standalone)
            == OMVideoProperties(skippable: true, skipOffset: 5, autoPlay: true, position: .standalone, duration: 20))
        let plain = ResolvedVASTAd(inline: VASTInline(creatives: [VASTCreative(linear: VASTLinear(duration: 20))]))
        #expect(OMVideoProperties(ad: plain, position: .preroll)
            == OMVideoProperties(skippable: false, skipOffset: nil, autoPlay: true, position: .preroll, duration: 20))
        // A percent offset without a duration is skippable at an unknown time.
        let unknown = ResolvedVASTAd(inline: VASTInline(creatives: [VASTCreative(linear: VASTLinear(skipOffset: .percent(50)))]))
        #expect(OMVideoProperties(ad: unknown, position: .standalone).skippable)
        #expect(OMVideoProperties(ad: unknown, position: .standalone).skipOffset == nil)
    }
}
