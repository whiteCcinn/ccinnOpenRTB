import Foundation
import RTBKit

/// A request's id: MCP allows strings and integers, never null (MCP 2025-06-18 "Requests").
public enum JSONRPCID: Sendable, Hashable {
    case number(Int64)
    case string(String)

    public init?(_ value: JSONValue?) {
        switch value {
        case let .int(number)?: self = .number(number)
        case let .string(text)?: self = .string(text)
        default: return nil
        }
    }

    public var json: JSONValue {
        switch self {
        case let .number(number): .int(number)
        case let .string(text): .string(text)
        }
    }
}

/// An error answer (JSON-RPC 2.0 §5.1).
public struct JSONRPCError: Error, Sendable, Hashable {
    public var code: Int
    public var message: String

    public init(code: Int, message: String) {
        self.code = code
        self.message = message
    }

    public static func parse(_ message: String) -> JSONRPCError { JSONRPCError(code: -32700, message: message) }
    public static func invalidRequest(_ message: String) -> JSONRPCError { JSONRPCError(code: -32600, message: message) }
    public static func methodNotFound(_ method: String) -> JSONRPCError { JSONRPCError(code: -32601, message: "Method not found: \(method)") }
    public static func invalidParams(_ message: String) -> JSONRPCError { JSONRPCError(code: -32602, message: message) }
    /// MCP "Resource not found".
    public static func resourceNotFound(_ uri: String) -> JSONRPCError { JSONRPCError(code: -32002, message: "Resource not found: \(uri)") }
    /// A bound of the server's own.
    public static func busy(_ message: String) -> JSONRPCError { JSONRPCError(code: -32000, message: message) }
}

/// One JSON-RPC 2.0 message, as read: whatever is wrong with it is a value, never a failure.
public enum JSONRPCMessage: Sendable, Hashable {
    case request(id: JSONRPCID, method: String, params: JSONValue)
    case notification(method: String, params: JSONValue)
    case response(id: JSONRPCID, result: JSONValue?, error: JSONRPCError?)
    case invalid(id: JSONRPCID?, JSONRPCError)

    public init(_ value: JSONValue) {
        guard case let .object(members) = value else {
            self = .invalid(id: nil, .invalidRequest("A message is a JSON object."))
            return
        }
        let id = JSONRPCID(members["id"])
        guard members["jsonrpc"]?.stringValue == "2.0" else {
            self = .invalid(id: id, .invalidRequest("`jsonrpc` must be \"2.0\"."))
            return
        }
        if let method = members["method"] {
            self = Self.call(method, id: id, members)
            return
        }
        guard let id else {
            self = .invalid(id: nil, .invalidRequest("A message has a `method`, or an `id` with a `result` or an `error`."))
            return
        }
        if let error = members["error"], case .object = error {
            let code = error["code"]?.intValue.flatMap { Int(exactly: $0) } ?? -32603
            self = .response(id: id, result: nil, error: JSONRPCError(code: code, message: error["message"]?.stringValue ?? ""))
        } else if let result = members["result"] {
            self = .response(id: id, result: result, error: nil)
        } else {
            self = .invalid(id: id, .invalidRequest("A message has a `method`, a `result` or an `error`."))
        }
    }

    private static func call(_ method: JSONValue, id: JSONRPCID?, _ members: [String: JSONValue]) -> JSONRPCMessage {
        guard case let .string(name) = method, !name.isEmpty else { return .invalid(id: id, .invalidRequest("`method` must be a string.")) }
        let params = members["params"] ?? .object([:])
        guard params.objectValue != nil else { return .invalid(id: id, .invalidRequest("`params` must be an object.")) }
        if let id { return .request(id: id, method: name, params: params) }
        if members["id"] != nil { return .invalid(id: nil, .invalidRequest("`id` must be a string or an integer.")) }
        return .notification(method: name, params: params)
    }

    public static func request(_ id: JSONRPCID, _ method: String, _ params: JSONValue) -> JSONValue {
        ["jsonrpc": "2.0", "id": id.json, "method": .string(method), "params": params]
    }

    public static func notification(_ method: String, _ params: JSONValue) -> JSONValue {
        ["jsonrpc": "2.0", "method": .string(method), "params": params]
    }

    public static func result(_ id: JSONRPCID, _ result: JSONValue) -> JSONValue {
        ["jsonrpc": "2.0", "id": id.json, "result": result]
    }

    /// A message whose id could not be read is answered with a null one (JSON-RPC 2.0 §5).
    public static func failure(_ id: JSONRPCID?, _ error: JSONRPCError) -> JSONValue {
        ["jsonrpc": "2.0", "id": id?.json ?? .null, "error": ["code": .int(Int64(error.code)), "message": .string(error.message)]]
    }
}

/// The MCP revisions this server speaks, newest first.
public enum MCPVersion: String, Sendable, CaseIterable, Comparable {
    case v20250618 = "2025-06-18"
    case v20250326 = "2025-03-26"
    case v20241105 = "2024-11-05"

    public static let latest = MCPVersion.v20250618

    /// The version a client asks for when it is spoken here, else the latest (MCP "Version Negotiation").
    public static func negotiated(_ requested: String?) -> MCPVersion { requested.flatMap(MCPVersion.init(rawValue:)) ?? latest }

    /// Revisions are dates.
    public static func < (lhs: MCPVersion, rhs: MCPVersion) -> Bool { lhs.rawValue < rhs.rawValue }

    /// JSON-RPC batches were received until 2025-03-26 and removed in 2025-06-18.
    public var allowsBatches: Bool { self < .v20250618 }
    public var hasToolAnnotations: Bool { self >= .v20250326 }
    /// `structuredContent` and `title`.
    public var hasStructuredContent: Bool { self >= .v20250618 }
}
