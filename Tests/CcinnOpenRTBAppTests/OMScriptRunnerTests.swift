import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// The real runner: each verification script in its own hidden web view with the OM service, its outcome, its console
/// lines under "OM", and what happens when its session finishes or everything goes. Scripts are `data:` URLs (nothing
/// leaves the machine), except the one that must fail to connect.
@MainActor
@Suite("OM script runner (WebKit)", .serialized)
struct OMScriptRunnerTests {
    private func script(_ source: String, key: Int = 0, injection: String = "inj-1") -> OMScript {
        let url = "data:text/javascript," + (source.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        return OMScript(resource: OMVerificationResource(origin: .vast(adIndex: key, verificationIndex: 0), vendorKey: "v.example-omid", scriptURL: url,
                                                         parameters: "k=v", source: "bid 0.0 › VAST › AdVerifications", parentID: nil),
                        entryID: UUID(), key: key, injectionID: injection)
    }

    /// A vendor script written to the protocol: registers an observer and an impression listener, logs what it gets.
    private static let vendor = """
    var service = window.top.omid.v1_VerificationServiceCommunication;
    var callbacks = {};
    var me = { handleExportedMessage: function (m) { if (m.omid_message_method === 'response' && callbacks[m.omid_message_guid]) { callbacks[m.omid_message_guid].apply(null, m.omid_message_args); } } };
    function send(method, guid, callback, args) { callbacks[guid] = callback;
      service.handleExportedMessage({ omid_message_guid: guid, omid_message_method: 'VerificationService.' + method, omid_message_version: '1.6.12-test', omid_message_args: args }, me); }
    send('addSessionListener', 'a', function (e) { console.log('got ' + e.type + ' ' + (e.data && e.data.verificationParameters)); }, ['v.example-omid', omidVerificationProperties.injectionId]);
    send('addEventListener', 'b', function (e) { console.log('got ' + e.type); }, ['impression', omidVerificationProperties.injectionId]);
    """

    @Test func aScriptLoadsRegistersAndGetsItsSessionsEvents() async throws {
        let host = RecordingHost()
        let runner = OMScriptRunner(host: host)
        defer { runner.teardown(reason: "test over") }
        var reports: [OMScriptReport] = []
        runner.onReport = { reports.append($0) }
        let script = script(Self.vendor)
        runner.start(script, past: nil)
        #expect(await Wait.until(timeout: .seconds(60)) { reports.contains(.loaded(script)) }, "\(reports)")
        #expect(await Wait.until(timeout: .seconds(60)) { reports.contains(.service(script, .observer(vendorKey: "v.example-omid", injectionID: "inj-1"))) })
        runner.publish(#"[{"adSessionId":"s","timestamp":1,"type":"sessionStart","data":{}},{"adSessionId":"s","timestamp":2,"type":"impression"}]"#,
                       key: 0)
        runner.publish(#"[{"adSessionId":"t","timestamp":3,"type":"impression"}]"#, key: 1) // another session's: not delivered
        #expect(await Wait.until(timeout: .seconds(60)) { host.logs.contains { $0.message == "v.example-omid: console.log: got impression" } }, "\(host.logs.map(\.message))")
        #expect(host.logs.contains { $0.origin == "OM" && $0.message == "v.example-omid: console.log: got sessionStart k=v" })
        #expect(host.logs.filter { $0.message.hasSuffix("got impression") }.count == 1)
    }

    @Test func aScriptThatCannotLoadFails() async throws {
        let host = RecordingHost()
        let runner = OMScriptRunner(host: host)
        defer { runner.teardown(reason: "test over") }
        var reports: [OMScriptReport] = []
        runner.onReport = { reports.append($0) }
        var unreachable = script("")
        unreachable.resource.scriptURL = "http://127.0.0.1:9/omid.js"
        runner.start(unreachable, past: nil)
        #expect(await Wait.until(timeout: .seconds(60)) { reports.contains { if case .failed = $0 { true } else { false } } }, "\(reports)")
        // Its page goes: a late load could not measure what was reported as not executed.
        #expect(await Wait.until(timeout: .seconds(60)) { runner.pageCount == 0 })
    }

    @Test func aScriptThatStartsLateGetsItsSessionsPastFirst() async throws {
        let host = RecordingHost()
        let runner = OMScriptRunner(host: host)
        defer { runner.teardown(reason: "test over") }
        var reports: [OMScriptReport] = []
        runner.onReport = { reports.append($0) }
        let late = script(Self.vendor)
        runner.start(late, past: #"[{"adSessionId":"s","timestamp":1,"type":"sessionStart","data":{}},{"adSessionId":"s","timestamp":2,"type":"impression"}]"#)
        let replayed = await Wait.until(timeout: .seconds(60)) { host.logs.contains { $0.message.hasSuffix("got impression") } }
        #expect(replayed, "\(host.logs.map(\.message))")
        #expect(host.logs.contains { $0.message == "v.example-omid: console.log: got sessionStart k=v" })
    }

    @Test func teardownRemovesTheScriptsStillLoading() async throws {
        let host = RecordingHost()
        let runner = OMScriptRunner(host: host)
        var reports: [OMScriptReport] = []
        runner.onReport = { reports.append($0) }
        let pending = script("")
        runner.start(pending, past: nil)
        runner.teardown(reason: "Real mode ended before the verification script loaded")
        #expect(reports == [.removed(pending, "Real mode ended before the verification script loaded")])
        #expect(runner.pageCount == 0)
        runner.start(script("", injection: "inj-2"), past: nil)
        #expect(runner.pageCount == 0, "nothing starts after teardown")
    }

    @Test func aFinishedSessionsPagesGoAfterAMoment() async throws {
        let host = RecordingHost()
        let runner = OMScriptRunner(host: host)
        defer { runner.teardown(reason: "test over") }
        var reports: [OMScriptReport] = []
        runner.onReport = { reports.append($0) }
        let first = script("void 0", key: 0, injection: "a")
        let second = script("void 0", key: 1, injection: "b")
        runner.start(first, past: nil)
        runner.start(second, past: nil)
        #expect(await Wait.until(timeout: .seconds(60)) { reports.contains(.loaded(first)) && reports.contains(.loaded(second)) })
        runner.finish(key: 0)
        #expect(runner.pageCount == 2)
        #expect(await Wait.until(timeout: .seconds(60)) { runner.pageCount == 1 })
    }
}
