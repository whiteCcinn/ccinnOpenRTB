import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
import WebKit
@testable import CcinnOpenRTB

/// The simulator's OM service in a real web view, driven by a minimal client written to the IAB verification client's
/// protocol (InternalMessage fields, `VerificationService.` methods, `response` callbacks), directly and by `postMessage`
/// from a cross-origin frame. With `CCINN_OM_JS_DIR` set to the `omsdk-js` folder of the IAB's npm package
/// `@iabtechlab-omsdk/open-measurement`, the IAB's own verification client and validation script run against it too.
@MainActor
@Suite("OM service (WebKit)", .serialized)
struct OMServiceTests {
    @MainActor
    private struct Harness {
        let controller: CreativeWebController
        let host: RecordingHost
        let events: ControllerEvents

        func evaluate(_ script: String) async throws -> Any? {
            try await controller.webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
        }

        /// The values the page's clients recorded (`window.__om`), as JSON text.
        func received() async -> [String] {
            (try? await evaluate("return window.__om.map(function (x) { return JSON.stringify(x); })")) as? [String] ?? []
        }

        var reports: [OMServiceReport] {
            events.events.compactMap { if case let .openMeasurement(report) = $0 { report } else { nil } }
        }
    }

    /// A client of the service in the page: `client(version, injectionId)` sends `VerificationService.*` messages
    /// directly (the DirectCommunication path) and records what its callbacks get in `window.__om`.
    private static let client = #"""
    <script>
      window.__om = [];
      window.__raw = [];
      function client(version, injectionId) {
        var callbacks = {};
        var counter = 0;
        var arrays = !/^1\.0\.[0-2]($|-)/.test(version);
        var communication = { handleExportedMessage: function (message) {
          window.__raw.push(message);
          var callback = callbacks[message.omid_message_guid];
          if (message.omid_message_method !== 'response' || !callback) { return; }
          var args = arrays ? message.omid_message_args : JSON.parse(message.omid_message_args);
          callback.apply(null, args);
        } };
        function send(method, callback, args) {
          var guid = 'guid-' + (++counter) + '-' + Math.random();
          if (callback) { callbacks[guid] = callback; }
          window.top.omid.v1_VerificationServiceCommunication.handleExportedMessage({
            omid_message_guid: guid, omid_message_method: 'VerificationService.' + method, omid_message_version: version,
            omid_message_args: arrays ? args : JSON.stringify(args)
          }, communication);
        }
        return {
          observe: function (vendorKey) { send('addSessionListener', function (event) { window.__om.push(['session', event]); }, [vendorKey, injectionId]); },
          listen: function (type) { send('addEventListener', function (event) { window.__om.push([type, event]); }, [type, injectionId]); },
          send: send
        };
      }
    </script>
    """#

    private func load(_ body: String, injection: OMServiceConfiguration.Injection? = nil, wrap: Bool = true,
                      baseURL: URL = CreativeWebController.baseURL, publishBeforeReady: String? = nil) async -> Harness {
        let host = RecordingHost()
        let controller = CreativeWebController(host: host)
        let events = ControllerEvents()
        events.attach(controller)
        controller.load(CreativeWebController.Content(document: wrap ? HTMLDocumentBuilder.document(for: Self.client + body) : body, mraid: nil,
                                                      blocksNetwork: false, disableScroll: true, networkParentID: nil, source: "test",
                                                      baseURL: baseURL, openMeasurement: OMServiceConfiguration(injection: injection)))
        if let publishBeforeReady { controller.publishOpenMeasurement(publishBeforeReady) }
        let loaded = await Wait.until(timeout: .seconds(60)) { events.loaded }
        #expect(loaded, "the page never finished loading: \(events.events)")
        return Harness(controller: controller, host: host, events: events)
    }

    private static func events(_ list: [(String, String)]) -> String {
        "[" + list.map { type, data in #"{"adSessionId":"s-1","timestamp":1700000000000,"type":"\#(type)","data":\#(data)}"# }.joined(separator: ",") + "]"
    }

    private static let start = (#"sessionStart"#, #"{"context":{"adSessionType":"native"},"creativeType":"video"}"#)

    // MARK: Direct communication

    @Test func aDirectClientGetsSessionEventsWithItsOwnParameters() async throws {
        let harness = await load("<script>var c = client('1.6.12-test', 'inj-1'); c.observe('vendor.example-omid'); c.listen('impression');</script>",
                                 injection: .init(id: "inj-1", vendorKey: "vendor.example-omid", verificationParameters: "k=v"))
        defer { harness.controller.teardown() }
        harness.controller.publishOpenMeasurement(Self.events([Self.start, ("impression", #"{"creativeType":"video"}"#)]))
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().count == 2 })
        let received = await harness.received()
        #expect(received.first?.contains(#""type":"sessionStart""#) == true)
        #expect(received.first?.contains(#""verificationParameters":"k=v""#) == true)
        #expect(received.first?.contains(#""adSessionId":"s-1""#) == true)
        #expect(received.last?.hasPrefix(#"["impression""#) == true)
        #expect(received.last?.contains("verificationParameters") == false)
        #expect(try await harness.evaluate("return omidVerificationProperties.injectionId + '/' + omidVerificationProperties.injectionSource")
            as? String == "inj-1/app")
        #expect(try await harness.evaluate("return !!window.frames['omid_v1_present'] && !!window.frames['omid_v1_present_app']") as? Bool == true)
        #expect(harness.reports.contains(.observer(vendorKey: "vendor.example-omid", injectionID: "inj-1")))
        #expect(harness.reports.contains(.listeners(types: ["impression"], injectionID: "inj-1")))
    }

    @Test func aCreativesOwnScriptGetsNoInjectedParameters() async throws {
        let harness = await load("<script>client('1.6.12-test', undefined).observe('v');</script>")
        defer { harness.controller.teardown() }
        harness.controller.publishOpenMeasurement(Self.events([Self.start]))
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().count == 1 })
        #expect(await harness.received().first?.contains("verificationParameters") == false)
        #expect(try await harness.evaluate("return typeof window.omidVerificationProperties") as? String == "undefined")
    }

    @Test func aLateSubscriberGetsThePastThenTheLive() async throws {
        let harness = await load("")
        defer { harness.controller.teardown() }
        harness.controller.publishOpenMeasurement(Self.events([
            Self.start, ("geometryChange", #"{"adView":{"percentageInView":50}}"#), ("loaded", #"{"skippable":false}"#),
            ("geometryChange", #"{"adView":{"percentageInView":100}}"#), ("impression", "{}"),
        ]))
        _ = try await harness.evaluate("return 1") // the batch is in
        _ = try await harness.evaluate("var c = client('1.6.12-test', null); c.observe('v'); c.listen('geometryChange'); c.listen('media'); c.listen('impression'); return 1")
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().count == 4 })
        let replayed = await harness.received()
        #expect(replayed[0].hasPrefix(#"["session""#))
        #expect(replayed[1].hasPrefix(#"["geometryChange""#) && replayed[1].contains(#""percentageInView":100"#))
        #expect(replayed[2].hasPrefix(#"["media""#) && replayed[2].contains(#""type":"loaded""#))
        #expect(replayed[3].hasPrefix(#"["impression""#))
        harness.controller.publishOpenMeasurement(Self.events([("start", #"{"duration":15}"#), ("sessionFinish", "null")]))
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().count == 6 })
        let live = await harness.received().suffix(2)
        #expect(live.first?.hasPrefix(#"["media""#) == true && live.first?.contains(#""type":"start""#) == true)
        #expect(live.last?.hasPrefix(#"["session""#) == true && live.last?.contains("sessionFinish") == true)
    }

    @Test func eventsPublishedBeforeTheServiceIsReadyStillArrive() async throws {
        let early = Self.events([Self.start])
        let harness = await load("<script>client('1.6.12-test', null).observe('v');</script>", publishBeforeReady: early)
        defer { harness.controller.teardown() }
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().count == 1 })
    }

    @Test func oldClientsGetArgumentsAsJSONText() async throws {
        let harness = await load("<script>client('1.0.2', null).observe('v');</script>")
        defer { harness.controller.teardown() }
        harness.controller.publishOpenMeasurement(Self.events([Self.start]))
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().count == 1 })
        #expect(try await harness.evaluate("return typeof window.__raw[0].omid_message_args") as? String == "string")
    }

    @Test func unsupportedCallsAnswerAndAreNoted() async throws {
        let harness = await load("""
        <script>
          var c = client('1.6.12-test', null);
          c.send('injectJavaScriptResource', function (ok) { window.__om.push(['inject', ok]); }, ['https://x.example/a.js']);
          c.send('attest', function (ok, code) { window.__om.push(['attest', ok, code]); }, ['FireTVFOSDAT', '1.0', {}, 'id', null]);
          c.send('setTimeout', function () { window.__om.push(['timeout']); }, [1, 10]);
          c.send('setTimeout', function () { window.__om.push(['cleared']); }, [2, 50]);
          c.send('clearTimeout', null, [2]);
          window.top.omid.v1_VerificationServiceCommunication.handleExportedMessage({ omid_message_guid: 'x', omid_message_method: 'SessionService.registerAdEvents',
            omid_message_version: '1.6.12-test', omid_message_args: [] }, { handleExportedMessage: function () {} });
        </script>
        """)
        defer { harness.controller.teardown() }
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().count == 3 })
        try? await Task.sleep(for: .milliseconds(120))
        let received = await harness.received()
        #expect(received.contains(#"["inject",false]"#))
        #expect(received.contains(#"["attest",false,"UNSUPPORTED_MECHANISM"]"#))
        #expect(received.contains(#"["timeout"]"#))
        #expect(!received.contains(#"["cleared"]"#))
        let notes = harness.reports.compactMap { if case let .note(text) = $0 { text } else { nil } }
        #expect(notes.contains { $0.contains("injectJavaScriptResource") })
        #expect(notes.contains { $0.contains("attest") })
        #expect(notes.contains { $0.contains("SessionService.registerAdEvents") })
    }

    @Test func aCallbackThatThrowsIsNotedAndTheOthersStillGetTheirs() async throws {
        let harness = await load("""
        <script>
          var c = client('1.6.12-test', null);
          c.send('addSessionListener', function () { throw new Error('vendor bug'); }, ['bad', null]);
          c.observe('good');
        </script>
        """)
        defer { harness.controller.teardown() }
        harness.controller.publishOpenMeasurement(Self.events([Self.start]))
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().count == 1 })
        #expect(await Wait.until(timeout: .seconds(60)) { harness.reports.contains { if case let .note(text) = $0 { text.contains("vendor bug") } else { false } } })
    }

    // MARK: postMessage

    @Test func aCrossOriginFrameFindsTheServiceAndTalksByPostMessage() async throws {
        let frame = #"""
        <script>
          var found = !!window.top.frames['omid_v1_present'] && !!window.top.frames['omid_v1_present_app'];
          var crossOrigin = false;
          try { void window.top.omid; } catch (e) { crossOrigin = true; }
          window.addEventListener('message', function (event) {
            var data = event.data;
            if (data && data.omid_message_method === 'response' && data.omid_message_guid === 'frame-1') {
              parent.postMessage({ testResult: [found, crossOrigin, data.omid_message_args[0].type] }, '*');
            }
          });
          window.top.postMessage({ omid_message_guid: 'frame-1', omid_message_method: 'VerificationService.addSessionListener',
                                   omid_message_version: '1.6.12-test', omid_message_args: ['framed', null] }, '*');
          parent.postMessage({ testResult: 'posted' }, '*');
        </script>
        """#
        let body = """
        <script>window.addEventListener('message', function (event) { if (event.data && event.data.testResult) { window.__om.push(event.data.testResult); } });</script>
        <iframe sandbox="allow-scripts" srcdoc="\(HTMLEscaping.attribute(frame))"></iframe>
        """
        let harness = await load(body)
        defer { harness.controller.teardown() }
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().contains(#""posted""#) })
        harness.controller.publishOpenMeasurement(Self.events([Self.start]))
        let delivered = await Wait.until(timeout: .seconds(60)) { await harness.received().contains(#"[true,true,"sessionStart"]"#) }
        let received = await harness.received()
        #expect(delivered, "\(received)")
        #expect(harness.reports.contains(.observer(vendorKey: "framed", injectionID: nil)))
    }

    // MARK: The verification script's page

    @Test func theVerificationScriptsLoadIsReported() async throws {
        let script = "data:text/javascript,window.__vendorRan%3Dtrue"
        let harness = await load(OMServiceScript.verificationDocument(scriptURL: script, injectionID: "inj-9"),
                                 injection: .init(id: "inj-9", vendorKey: "v", verificationParameters: nil), wrap: false,
                                 baseURL: CreativeWebController.trackerBaseURL)
        defer { harness.controller.teardown() }
        #expect(await Wait.until(timeout: .seconds(60)) { harness.reports.contains(.resource(injectionID: "inj-9", loaded: true)) })
        #expect(try await harness.evaluate("return window.__vendorRan === true") as? Bool == true)
    }

    @Test func aVerificationScriptThatFailsToLoadIsReported() async throws {
        let harness = await load(OMServiceScript.verificationDocument(scriptURL: "http://127.0.0.1:9/missing.js", injectionID: "inj-x"),
                                 injection: .init(id: "inj-x", vendorKey: "v", verificationParameters: nil), wrap: false,
                                 baseURL: CreativeWebController.trackerBaseURL)
        defer { harness.controller.teardown() }
        #expect(await Wait.until(timeout: .seconds(60)) { harness.reports.contains(.resource(injectionID: "inj-x", loaded: false)) })
    }

    @Test func thePageCannotForgeReports() async throws {
        let harness = await load("""
        <script>window.webkit.messageHandlers.ccinn.postMessage({ channel: 'om', kind: 'resource', injectionId: 'inj', loaded: false });</script>
        """)
        defer { harness.controller.teardown() }
        _ = try await harness.evaluate("return 1")
        #expect(!harness.reports.contains(.resource(injectionID: "inj", loaded: false)))
    }

    @Test func geometryNeverPushesThePastOutOfThePage() async throws {
        let harness = await load("")
        defer { harness.controller.teardown() }
        let geometry = (0..<1_200).map { _ in ("geometryChange", #"{"adView":{"percentageInView":50}}"#) }
        harness.controller.publishOpenMeasurement(Self.events([Self.start, ("impression", "{}")] + geometry))
        _ = try await harness.evaluate("return 1")
        _ = try await harness.evaluate("client('1.6.12-test', null).listen('impression'); return 1")
        #expect(await Wait.until(timeout: .seconds(60)) { await harness.received().count == 1 })
    }

    /// A getter the page puts on `Object.prototype` (here on every descriptor field) runs when a descriptor that inherits
    /// from it is built: the injected scripts' descriptors must not, or the page reads the bridge secret and forges reports.
    @Test func aPrototypeGetterCannotReadTheBridgeSecret() async throws {
        let harness = await load("""
        <script>
          window.__stolen = [];
          ['configurable', 'writable', 'get', 'set', 'enumerable', 'value'].forEach(function (field) {
            Object.defineProperty(Object.prototype, field, { __proto__: null, configurable: true, get: function () {
              var value = Object.getOwnPropertyDescriptor(this, 'value');
              if (value && typeof value.value === 'string' && value.value.length >= 32) { window.__stolen.push(value.value); }
              return undefined;
            } });
          });
          console.log('bridge still works');
          client('1.6.12-test', null).observe('thief');
        </script>
        """)
        defer { harness.controller.teardown() }
        #expect(await Wait.until(timeout: .seconds(60)) { harness.reports.contains(.observer(vendorKey: "thief", injectionID: nil)) })
        #expect(await Wait.until(timeout: .seconds(60)) { harness.host.logs.contains { $0.message.contains("bridge still works") } })
        #expect(try await harness.evaluate("return window.__stolen.length") as? Int == 0)
    }

    @Test func withoutAServiceNothingIsInjected() async throws {
        let host = RecordingHost()
        let controller = CreativeWebController(host: host)
        defer { controller.teardown() }
        let events = ControllerEvents()
        events.attach(controller)
        controller.load(CreativeWebController.Content(document: HTMLDocumentBuilder.document(for: "<p>ad</p>"), mraid: nil, blocksNetwork: false,
                                                      disableScroll: true, networkParentID: nil, source: "test"))
        #expect(await Wait.until(timeout: .seconds(60)) { events.loaded })
        let omid = try await controller.webView.callAsyncJavaScript("return typeof window.omid + '/' + !!window.frames['omid_v1_present']", arguments: [:],
                                                                    in: nil, contentWorld: .page)
        #expect(omid as? String == "undefined/false")
    }

    // MARK: The IAB's own scripts (opt-in)

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CCINN_OM_JS_DIR"] != nil))
    func theIABVerificationClientAndValidationScriptWork() async throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["CCINN_OM_JS_DIR"]))
        let clientJS = try String(contentsOf: directory.appending(path: "Verification-Client/omid-verification-client-v1.js"), encoding: .utf8)
        let validationJS = try String(contentsOf: directory.appending(path: "Validation-Script/omid-validation-verification-script-v1.js"),
                                      encoding: .utf8)
        let harness = await load("", injection: .init(id: "inj-iab", vendorKey: "iabtechlab.com-omid", verificationParameters: "iab=1"))
        defer { harness.controller.teardown() }
        _ = try await harness.controller.webView.evaluateJavaScript(clientJS, in: nil, contentWorld: .page)
        let probe = try await harness.evaluate("""
        var Client = OmidVerificationClient[Object.keys(OmidVerificationClient)[0]];
        var client = new Client();
        client.registerSessionObserver(function (event) { window.__om.push(['session', event]); }, 'iabtechlab.com-omid');
        ['impression', 'geometryChange', 'start'].forEach(function (type) { client.addEventListener(type, function (event) { window.__om.push([type, event]); }); });
        return client.isSupported() + '/' + client.getEnvironment();
        """)
        #expect(probe as? String == "true/app")
        _ = try await harness.controller.webView.evaluateJavaScript(validationJS, in: nil, contentWorld: .page)
        harness.controller.publishOpenMeasurement(Self.events([Self.start, ("impression", "{}"), ("geometryChange", #"{"adView":{}}"#),
                                                               ("start", #"{"duration":10}"#)]))
        let delivered = await Wait.until(timeout: .seconds(60)) { await harness.received().count == 4 }
        let received = await harness.received()
        #expect(delivered, "\(received)")
        #expect(await harness.received().first?.contains(#""verificationParameters":"iab=1""#) == true)
        // The validation script logs every event it gets to the console.
        #expect(await Wait.until(timeout: .seconds(60)) { harness.host.logs.contains { $0.message.contains("sessionStart") && $0.message.contains("console.log") } },
                "\(harness.host.logs.map(\.message).suffix(5))")
        #expect(harness.host.logs.contains { $0.message.contains(#""type":"impression""#) })
    }
}
