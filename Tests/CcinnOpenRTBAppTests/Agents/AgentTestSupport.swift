import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import Testing
@testable import CcinnOpenRTB

/// The tools on sessions of a test's own: the real kit, a transport that only counts.
@MainActor
final class AgentStage {
    static let client = AgentClientLabel(name: "claude-code", version: "2.1")
    static let ifa = "6032fc13-b01d-4ff2-b874-4e42bd851b82"
    static let html = "<div style='width:320px;height:50px'>hello</div>"

    let sessions = AgentSessions()
    let board = AgentBoard(store: nil, retentionDays: { 30 })
    var access = AgentAccess.render
    var includesIdentifiers = false
    private(set) var transports: [ObjectIdentifier: CountingTransport] = [:]
    /// Windows hold their sessions; the registry does not.
    private var held: [AdSession] = []
    private(set) lazy var toolbox = AgentToolbox(sessions: sessions, board: board, access: { [unowned self] in access },
                                                 includesIdentifiers: { [unowned self] in includesIdentifiers })

    init() {
        sessions.openWindow = { [weak self] request in
            Task { @MainActor in
                guard let self else { return }
                self.sessions.register(self.newSession(), for: request)
            }
        }
    }

    func newSession(services: AdKitServices = .live) -> AdSession {
        let transport = CountingTransport()
        let session = AdSession(services: services, monitor: NetworkMonitor(transport: transport, publishInterval: .zero), clock: ManualSessionClock(),
                                browser: RecordingBrowser(), opensClickThroughs: { false }, parseDebounce: .zero, makeOMRunner: { _ in FakeOMRunner() },
                                makePageRunner: { FakePages().make() })
        transports[ObjectIdentifier(session)] = transport
        held.append(session)
        return session
    }

    /// The user's own window, with an ad rendered.
    func userSession(response: String = AgentStage.response(), request: String = "", renders: Bool = true) async -> AdSession {
        let session = newSession()
        sessions.register(session)
        session.responseText = response
        session.requestText = request
        await session.parseNow()
        if renders {
            session.render()
            _ = await Wait.until(timeout: .seconds(60)) { if case .preparing = session.phase { false } else { true } }
        }
        return session
    }

    func id(of session: AdSession) -> String { sessions.entry(of: session)?.id ?? "" }

    /// What reached the network for `session`.
    func sent(_ session: AdSession) -> [String] { transports[ObjectIdentifier(session)]?.requests.map(\.url.absoluteString) ?? [] }

    func call(_ tool: String, _ arguments: JSONValue = [:]) async -> MCPToolResult {
        // As the bridge does: a call that does not fit the tool's schema never reaches it.
        if let problem = MCPTools.tool(named: tool)?.problem(with: arguments) { return .failure(problem, code: "invalid_arguments") }
        return await toolbox.call(tool, arguments, client: Self.client)
    }

    func enterRealMode(_ session: AdSession) {
        session.requestRealMode()
        if let confirmation = session.realModeConfirmation { session.confirmRealMode(confirmation) }
    }

    // MARK: Documents

    static func response(adm: String = AgentStage.html, extra: String = "", mtype: Int = 1) -> String {
        let quoted = JSONValue.string(adm).serialized()
        return #"{"id":"r1","cur":"USD","seatbid":[{"seat":"dsp","bid":[{"id":"b1","impid":"1","price":1.5,"w":320,"h":50,"mtype":\#(mtype),"adm":\#(quoted),"nurl":"https://win.dsp.example/w?p=${AUCTION_PRICE}","burl":"https://bill.dsp.example/b?p=${AUCTION_PRICE}&u=${NO_SUCH}"\#(extra)}]}]}"#
    }

    static func request(ifa: String = AgentStage.ifa) -> String {
        #"{"id":"r1","imp":[{"id":"1","secure":1,"banner":{"w":320,"h":50}}],"app":{"bundle":"com.pub"},"device":{"ifa":"\#(ifa)","ip":"45.231.253.66","ua":"UA/1","geo":{"lat":31.230416,"lon":121.473701}},"user":{"id":"user-4711-secret","buyeruid":"buyer-0815-secret"}}"#
    }
}

extension MCPToolResult {
    var code: String? { structured?["error"]?.stringValue }
}
