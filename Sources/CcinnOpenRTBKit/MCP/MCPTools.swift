import Foundation
import RTBKit

/// What a tool does to the app; the user consents to each kind on its own.
public enum MCPToolKind: Sendable, Hashable {
    /// Reads sessions (or only what the client sends).
    case reading
    /// Renders or touches an ad in a window agents may use. Never in Real mode.
    case acting
    /// The question board.
    case board
}

/// A tool as clients see it.
public struct MCPTool: Sendable, Hashable {
    public var name: String
    public var title: String
    public var description: String
    public var kind: MCPToolKind
    public var properties: [(name: String, schema: JSONValue)] { storedProperties.map { ($0.name, $0.schema) } }
    public var required: [String]

    private struct Property: Sendable, Hashable {
        var name: String
        var schema: JSONValue
    }

    private var storedProperties: [Property]

    init(_ name: String, title: String, _ kind: MCPToolKind, _ description: String, _ properties: [(String, JSONValue)] = [], required: [String] = []) {
        self.name = name
        self.title = title
        self.kind = kind
        self.description = description
        storedProperties = properties.map { Property(name: $0.0, schema: $0.1) }
        self.required = required
    }

    public var inputSchema: JSONValue {
        var schema: [String: JSONValue] = [
            "type": "object",
            "properties": .object(Dictionary(storedProperties.map { ($0.name, $0.schema) }, uniquingKeysWith: { first, _ in first })),
            "additionalProperties": false,
        ]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        return .object(schema)
    }

    public func json(for version: MCPVersion) -> JSONValue {
        var members: [String: JSONValue] = ["name": .string(name), "description": .string(description), "inputSchema": inputSchema]
        if version.hasToolAnnotations {
            // Nothing a tool does leaves the Mac as a tracker; `render` in Simulated mode loads the ad's content.
            members["annotations"] = [
                "title": .string(title), "readOnlyHint": .bool(kind == .reading), "destructiveHint": false,
                "openWorldHint": .bool(kind == .acting),
            ]
        }
        if version.hasStructuredContent { members["title"] = .string(title) }
        return .object(members)
    }

    /// What is wrong with `arguments`, for the client to correct; `nil`: nothing.
    public func problem(with arguments: JSONValue) -> String? {
        guard case let .object(members) = arguments else { return "`arguments` must be an object." }
        for name in required where members[name] == nil || members[name] == .null { return "`\(name)` is required." }
        let known = Dictionary(storedProperties.map { ($0.name, $0.schema) }, uniquingKeysWith: { first, _ in first })
        for (name, value) in members.sorted(by: { $0.key < $1.key }) where value != .null {
            guard let schema = known[name] else {
                let names = storedProperties.map { "`\($0.name)`" }.joined(separator: ", ")
                return "`\(name.label(60))` is not an argument of \(self.name)" + (names.isEmpty ? " (it takes none)." : ": it takes \(names).")
            }
            if let problem = MCPSchema.problem(of: value, schema: schema) { return "`\(name)` \(problem)." }
        }
        return nil
    }
}

/// The small part of JSON Schema the tools use.
enum MCPSchema {
    static func string(_ description: String, values: [String] = []) -> JSONValue {
        values.isEmpty ? ["type": "string", "description": .string(description)]
            : ["type": "string", "description": .string(description), "enum": .array(values.map { .string($0) })]
    }

    static func number(_ description: String, _ range: ClosedRange<Double>) -> JSONValue {
        ["type": "number", "description": .string(description), "minimum": .double(range.lowerBound), "maximum": .double(range.upperBound)]
    }

    static func integer(_ description: String, _ range: ClosedRange<Int64>) -> JSONValue {
        ["type": "integer", "description": .string(description), "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound)]
    }

    static func flag(_ description: String) -> JSONValue { ["type": "boolean", "description": .string(description)] }

    /// A document: its text, or the JSON itself.
    static func document(_ description: String) -> JSONValue {
        ["type": ["string", "object"], "description": .string(description)]
    }

    static func list(_ description: String, of item: JSONValue, atMost count: Int) -> JSONValue {
        ["type": "array", "description": .string(description), "items": item, "maxItems": .int(Int64(count))]
    }

    static func problem(of value: JSONValue, schema: JSONValue) -> String? {
        let types = schema["type"]?.arrayValue?.compactMap(\.stringValue) ?? [schema["type"]?.stringValue].compactMap { $0 }
        guard types.contains(where: { matches(value, $0) }) else { return "must be " + types.map(article).joined(separator: " or ") }
        if let values = schema["enum"]?.arrayValue, !values.contains(value) {
            return "must be one of " + values.compactMap(\.stringValue).joined(separator: ", ")
        }
        if let number = number(value) {
            if let minimum = schema["minimum"]?.doubleValue, number < minimum { return "must be at least \(JSONValue.double(minimum).serialized())" }
            if let maximum = schema["maximum"]?.doubleValue, number > maximum { return "must be at most \(JSONValue.double(maximum).serialized())" }
        }
        if case let .array(items) = value {
            if let count = schema["maxItems"]?.intValue, items.count > count { return "has more than \(count) items" }
        }
        return nil
    }

    private static func number(_ value: JSONValue) -> Double? {
        switch value {
        case let .int(number): Double(number)
        case let .double(number): number
        default: nil
        }
    }

    private static func matches(_ value: JSONValue, _ type: String) -> Bool {
        switch (type, value) {
        case ("string", .string), ("object", .object), ("array", .array), ("boolean", .bool), ("integer", .int), ("number", .int): true
        case let ("number", .double(number)): number.isFinite
        case let ("integer", .double(number)): number.isFinite && number.rounded() == number && abs(number) < 9e15
        default: false
        }
    }

    private static func article(_ type: String) -> String {
        ["object", "array", "integer"].contains(type) ? "an \(type)" : "a \(type)"
    }
}

/// Every tool the app offers to coding agents.
public enum MCPTools {
    static let session = MCPSchema.string("The session's id from list_sessions. Left out: the window the user is looking at, or used last.")
    static let play = MCPSchema.integer("The play's number from get_report (each Render is a play). Left out: the latest.", 1...1_000_000_000)
    static let response = MCPSchema.document("The ADX's bid response (OpenRTB 2.x or 3.0 JSON, as text or as an object), or bare markup: HTML, VAST XML, Native JSON.")
    static let request = MCPSchema.document("The bid request it answers, if you have it: it decides the impression's media type, size, secure flag and macro values.")
    static let bid = MCPSchema.string("Which bid, when there are several: its candidate id (\"0.0\" is seatbid 0, bid 0) or its OpenRTB bid id. Left out: the first.")
    static let device = MCPSchema.string("The simulated device's id, e.g. iphone-18-pro, pixel-10, or a part of its name. list_sessions lists them.")
    static let placement = MCPSchema.string("Where the app shows the ad. Left out: what the bid's format, size and impression suggest.",
                                            values: ["inline-banner", "in-feed", "interstitial", "rewarded", "ctv-instream"])

    public static let all: [MCPTool] = [
        MCPTool("list_sessions", title: "List sessions", .reading,
                """
                Lists the app's windows: each is a session with one ad on one simulated phone or TV. Start here. Says which one the user is looking at, \
                its mode (Simulated: trackers are recorded, never sent; Offline: nothing is loaded either; Real: trackers are really sent), what is on the \
                device, and whether you may act in it. Also lists the devices.
                """),
        MCPTool("get_session", title: "Get a session", .reading,
                """
                One session in detail: device, placement, mode, the bids of the pasted response and which is selected, what is rendered and how far it got \
                (phase), the number of issues, and whether the render is out of date (the response was edited since).
                """, [("session", session)]),
        MCPTool("validate", title: "Validate a bid response", .reading,
                """
                Parses a bid response (and the request it answers) without rendering, loading or sending anything, and touches no window. Returns the bids \
                as the app reads them and every issue with its severity, code and JSON path. Use it after changing the code that builds the response.
                """, [("response", response), ("request", request)], required: ["response"]),
        MCPTool("render", title: "Render a bid response", .acting,
                """
                Renders a bid response on the simulated device, as an SDK on a phone would, and returns the report: what is on the device, what went wrong \
                and why, which trackers fired and with which URLs. Opens its own window (or uses one opened for agents before); it never replaces what \
                the user is looking at unless they allowed agents in that window. Trackers are recorded and never sent. In Simulated mode the ad's content \
                (images, VAST, scripts) loads from its URLs; with `offline` nothing does.
                """,
                [("response", response), ("request", request), ("device", device), ("placement", placement), ("bid", bid),
                 ("offline", MCPSchema.flag("Load nothing from the network: only data: URLs and the app's samples show. Cannot be undone in that window by an agent.")),
                 ("session", MCPSchema.string("A session agents may use (list_sessions says which). Left out: a window of the agents' own.")),
                 ("new_window", MCPSchema.flag("Open another window even if agents have one.")),
                 ("wait_for", MCPSchema.string("What to wait for before answering (bounded): the first impression, the end of the ad, or just `seconds`.",
                                               values: ["rendered", "finished", "seconds"])),
                 ("seconds", MCPSchema.number("The longest to wait. Left out: 10.", 0...AgentLimits.waitSeconds))], required: ["response"]),
        MCPTool("get_report", title: "Get the report of a play", .reading,
                """
                What happened when the ad was rendered, as evidence: a summary, what went wrong, the timeline (offset since the render, what, why, the requests \
                it produced with their URLs), the events that have not fired and why, navigations and blocked automatic clicks, and console errors. \
                Use it to explain a render the user is looking at.
                """,
                [("session", session), ("play", play),
                 ("part", MCPSchema.string("Only one part of it.", values: ["all", "summary", "timeline", "not_fired", "issues", "navigation", "console"]))]),
        MCPTool("check_trackers", title: "Check every tracker", .reading,
                """
                Answers "can the tracking of this delivery report successfully?": every tracker the delivery declares, the event that fires it, the URL as \
                written and as it would be sent, unresolved macros, invalid or insecure URLs, duplicates, double encoding, length, whether it fired in this \
                play and if not why, and its JSON path. Says what cannot be known without sending: only Real mode, which the user alone can enter, gets an \
                HTTP status. Give a `session` (a play in the app) or a `response` (nothing is rendered).
                """, [("session", session), ("play", play), ("response", response), ("request", request), ("bid", bid)]),
        MCPTool("get_network", title: "Get network entries", .reading,
                "The requests the ad made or would have made, with entry ids, parents (what caused what), states, macros and timing.",
                [("session", session),
                 ("filter", MCPSchema.string("Which entries.", values: ["all", "trackers", "content", "navigation", "problems"])),
                 ("contains", MCPSchema.string("Only entries whose URL, trigger or source contains this text.")),
                 ("entry", MCPSchema.string("One entry by its number (#12) with headers, redirects and the start of the response body.")),
                 ("limit", MCPSchema.integer("At most this many, the newest. Left out: 60.", 1...300))]),
        MCPTool("get_markup", title: "Get the ad's markup", .reading,
                "The markup of the bid on the device with line numbers: `adm` as the bid carries it, `resolved_vast` (each VAST document the player used), or `html` as the device received it (macros substituted).",
                [("session", session), ("what", MCPSchema.string("Which markup. Left out: adm.", values: ["adm", "resolved_vast", "html"])),
                 ("line", MCPSchema.integer("The first line. Left out: 1.", 1...10_000_000)),
                 ("lines", MCPSchema.integer("How many lines. Left out: 120.", 1...600)),
                 ("offset", MCPSchema.integer("Start at this character of a very long line instead.", 0...50_000_000))]),
        MCPTool("get_screenshot", title: "Picture of the device", .reading,
                "A PNG of the simulated device as it looks now, without the app's other panels.", [("session", session)]),
        MCPTool("explain_issue", title: "Explain an issue", .reading,
                "What an issue code of validate or get_report means, where the open sessions have it, and which specification says so.",
                [("code", MCPSchema.string("The code, e.g. openrtb.bid.price.missing.")), ("session", session)], required: ["code"]),
        MCPTool("interact", title: "Use the ad", .acting,
                """
                Uses the ad as a person would, in a session agents may use and never in Real mode: tap a point of the device's screen, go back from what a click \
                opened, rotate, set how much of the ad is in view, close it, or wait. Returns what that produced.
                """,
                [("session", MCPSchema.string("A session agents may use. Left out: the agents' own window.")),
                 ("action", MCPSchema.string("What to do.", values: ["tap", "back", "rotate", "set_in_view", "close", "wait"])),
                 ("x", MCPSchema.number("tap: points from the left of the device's screen.", 0...10_000)),
                 ("y", MCPSchema.number("tap: points from the top of the device's screen.", 0...10_000)),
                 ("fraction", MCPSchema.number("set_in_view: how much of the ad is in view.", 0...1)),
                 ("seconds", MCPSchema.number("How long to wait afterwards. Left out: 1.", 0...AgentLimits.waitSeconds))], required: ["action"]),
        MCPTool("list_questions", title: "List the user's questions", .board,
                """
                Questions the user asked from inside the app, for a coding agent that has their code: each comes with the evidence of the render it is about. \
                Claim one, look at the code, then answer it.
                """, [("state", MCPSchema.string("Left out: asked and claimed.", values: ["open", "asked", "claimed", "answered", "all"]))]),
        MCPTool("claim_question", title: "Claim a question", .board,
                "Says you are working on a question, and returns it with its evidence.", [("id", MCPSchema.string("The question's id."))], required: ["id"]),
        MCPTool("answer_question", title: "Answer a question", .board,
                """
                Answers a question of the board: the answer shows in the app next to the render. Say what you found in the code and cite it in `references`; \
                say what you could not verify.
                """,
                [("id", MCPSchema.string("The question's id.")), ("answer", MCPSchema.string("The answer, as Markdown text.")),
                 ("references", MCPSchema.list("The code it rests on.", of: [
                     "type": "object", "properties": ["file": ["type": "string"], "line": ["type": "integer"], "note": ["type": "string"]],
                 ], atMost: AgentLimits.references)),
                 ("confidence", MCPSchema.string("How sure you are.", values: ["low", "medium", "high"]))], required: ["id", "answer"]),
        MCPTool("ask_user", title: "Ask the user", .board,
                "Shows a question in the app, where the user answers it; waits a while, and list_questions has the answer later.",
                [("question", MCPSchema.string("What to ask.")), ("seconds", MCPSchema.number("How long to wait for the answer. Left out: 30.", 0...AgentLimits.waitSeconds))],
                required: ["question"]),
    ]

    public static func tool(named name: String) -> MCPTool? { all.first { $0.name == name } }
}
