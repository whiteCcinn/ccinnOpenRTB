import Foundation
import RTBKit

/// What a tool answers: readable text, the same as data, and pictures.
public struct MCPToolResult: Sendable, Hashable {
    public var text: String
    public var structured: JSONValue?
    /// PNG data.
    public var pictures: [Data]
    public var isError: Bool

    public init(_ text: String, structured: JSONValue? = nil, pictures: [Data] = [], isError: Bool = false) {
        self.text = text
        self.structured = structured
        self.pictures = pictures
        self.isError = isError
    }

    public static func failure(_ text: String, code: String? = nil) -> MCPToolResult {
        MCPToolResult(text, structured: code.map { ["error": .string($0)] }, isError: true)
    }

    /// The `tools/call` result. A client that takes `structuredContent` may show its model that alone, so the text is in it
    /// too — and a result with a picture has none, or the picture would be lost.
    public func json(for version: MCPVersion) -> JSONValue {
        var members = content
        if version.hasStructuredContent, pictures.isEmpty, case var .object(structured)? = structured {
            structured["text"] = .string(text)
            members["structuredContent"] = .object(structured)
        }
        return .object(members)
    }

    /// Between the app and its proxy: all of it.
    public var wire: JSONValue {
        var members = content
        members["structuredContent"] = structured
        return .object(members)
    }

    private var content: [String: JSONValue] {
        var content: [JSONValue] = [["type": "text", "text": .string(text)]]
        content += pictures.map { ["type": "image", "mimeType": "image/png", "data": .string($0.base64EncodedString())] }
        return ["content": .array(content), "isError": .bool(isError)]
    }

    /// A result on the wire; `nil`: it is none.
    public init?(wire json: JSONValue) {
        guard let content = json["content"]?.arrayValue else { return nil }
        var text: [String] = []
        pictures = []
        for item in content {
            switch item["type"]?.stringValue {
            case "text"?: text.append(item["text"]?.stringValue ?? "")
            case "image"?: if let data = item["data"]?.stringValue.flatMap({ Data(base64Encoded: $0) }) { pictures.append(data) }
            default: break
            }
        }
        self.text = text.joined(separator: "\n")
        structured = json["structuredContent"]
        isError = json["isError"]?.boolValue ?? false
    }
}
