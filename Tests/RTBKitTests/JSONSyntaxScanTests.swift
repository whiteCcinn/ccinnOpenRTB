import Foundation
import Testing
@testable import RTBKit

/// One malformed document, where it stops being JSON, and words the explanation must have.
struct MalformedJSON: Sendable, CustomTestStringConvertible {
    let text: String
    let line: Int
    let column: Int
    let words: [String]

    init(_ text: String, _ line: Int, _ column: Int, _ words: String...) {
        self.text = text
        self.line = line
        self.column = column
        self.words = words
    }

    var testDescription: String { text.debugDescription }
}

@Suite("JSON – where and what is wrong")
struct JSONSyntaxScanTests {
    static let malformed: [MalformedJSON] = [
        MalformedJSON(#"{"id":"r","seatbid":["#, 1, 22, "ends before `]`", "array opened at line 1, column 21"),
        MalformedJSON("{\n  \"id\": \"r", 2, 11, "ends inside the string", "line 2, column 9"),
        MalformedJSON(#"{"a":1 "b":2}"#, 1, 8, "expected `,` or `}`", #"found `"`"#),
        MalformedJSON(#"{"adm":"<a href="x">"}"#, 1, 18, "expected `,` or `}`", "found `x`", #"must be written `\"`"#),
        MalformedJSON("{\"a\":\"x\ny\"}", 1, 8, "a line break inside a string", "`\\n`"),
        MalformedJSON("{\"a\":\"x\ty\"}", 1, 8, "a tab inside a string"),
        MalformedJSON(#"{"a":"\x"}"#, 1, 7, #"`\x` is not a JSON escape"#),
        MalformedJSON(#"{"a":"\ud800"}"#, 1, 7, "half of a surrogate pair"),
        MalformedJSON(#"{"a":"\udc00"}"#, 1, 7, "second half of a surrogate pair"),
        MalformedJSON(#"{"a":"\u12G4"}"#, 1, 7, "four hexadecimal digits"),
        MalformedJSON("{'a':1}", 1, 2, "member name in double quotes", "double quotes"),
        MalformedJSON("{a:1}", 1, 2, "member name in double quotes", "found `a`"),
        MalformedJSON("{\u{201C}a\u{201D}:1}", 1, 2, "typographic quote"),
        MalformedJSON("{\"a\"\u{A0}:1}", 1, 5, "`:`", "U+00A0", "invisible"),
        MalformedJSON(#"{"a":None}"#, 1, 6, "`None`", "`null`"),
        MalformedJSON(#"{"a":True}"#, 1, 6, "`True`", "lower case"),
        MalformedJSON(#"{"a":NaN}"#, 1, 6, "`NaN`", "no such number"),
        MalformedJSON(#"{"a":01}"#, 1, 6, "cannot start with a zero"),
        MalformedJSON(#"{"a":+1}"#, 1, 6, "starts with a digit"),
        MalformedJSON(#"{"a":1.}"#, 1, 8, "decimal point needs digits"),
        MalformedJSON(#"{"a":1e}"#, 1, 8, "exponent needs digits"),
        MalformedJSON(#"{"a":-}"#, 1, 6, "minus sign"),
        MalformedJSON(#"{"a":1} // c"#, 1, 9, "text after the JSON", "found", "`/`"),
        MalformedJSON(#"{"a":1 /* c */}"#, 1, 8, "no comments"),
        MalformedJSON("{\"a\":1}\n{\"b\":2}", 2, 1, "another JSON value"),
        MalformedJSON(#"{"a":[1}"#, 1, 8, "found `}`", "`]` closes the array opened at line 1, column 6"),
        MalformedJSON("[1,,2]", 1, 4, "expected a value"),
        MalformedJSON(#"{"a":1,,}"#, 1, 8, "member name"),
        MalformedJSON("[,1]", 1, 2, "a value or `]`"),
        MalformedJSON("{,}", 1, 2, "member name in double quotes or `}`"),
        MalformedJSON(#"{"a"}"#, 1, 5, "`:`"),
        MalformedJSON("{\r\n\"a\":1\r\n\"b\":2}", 3, 1, "expected `,` or `}`"),
        MalformedJSON("{\"é\":x}", 1, 6, "expected a value"),
        MalformedJSON("", 1, 1, "no JSON value"),
        MalformedJSON("{\"a\":1}\u{0}", 1, 8, "NUL"),
    ]

    @Test(arguments: malformed)
    func malformedJSONSaysWhereAndWhat(_ example: MalformedJSON) throws {
        let error = try #require(throws: JSONValue.ParseError.self) { try JSONValue.parse(example.text) }
        let position = try #require(error.position, "\(error.description)")
        #expect(position.line == example.line && position.column == example.column, "\(error.description)")
        for word in example.words where word != "found" { #expect(error.description.contains(word), "\(error.description)") }
        #expect(error.description.hasPrefix("Invalid JSON at line \(example.line), column \(example.column): "))
    }

    /// Nothing the strict reading finds wrong is something Foundation accepts, trailing commas aside; what Foundation
    /// alone rejects (a number out of range) is still located.
    @Test func theScanExplainsFoundationAndNeverOverrulesIt() throws {
        for text in [#"{"a":1,}"#, "[1,2,]", #"{"a":[1,],"b":{"c":2,},}"#] {
            _ = try JSONValue.parse(text)
            #expect(JSONSyntaxScan.run(text).failure == nil)
            #expect(JSONSyntaxScan.run(text).trailingCommaCount > 0)
        }
        #expect(JSONSyntaxScan.run(#"{"a":1e400}"#).failure == nil)
        let error = try #require(throws: JSONValue.ParseError.self) { try JSONValue.parse(#"{"a":1e400}"#) }
        #expect(error.position != nil && !error.description.contains("around line"))
        #expect(!error.description.contains("correct format"))
    }

    @Test func everySampleIsStrictJSON() {
        for sample in SampleLibrary.all {
            for text in [sample.response, sample.request ?? "{}"] {
                let report = JSONSyntaxScan.run(text)
                #expect(report.failure == nil && report.trailingCommaCount == 0, "\(sample.id): \(String(describing: report.failure))")
                #expect(report.end > 0)
            }
        }
    }

    @Test func theFailureNamesTheValueItIsIn() throws {
        let error = try #require(throws: JSONValue.ParseError.self) {
            try JSONValue.parse(#"{"id":"r","seatbid":[{"bid":[{"id":"a"},{"id":"b","price":1.}]}]}"#)
        }
        #expect(error.pointer == "/seatbid/0/bid/1/price")
    }

    @Test func trailingCommasHaveAPlaceAndAContainer() {
        let report = JSONSyntaxScan.run("{\"a\":[1,\n2,],\"b\":{\"c\":1,},}")
        #expect(report.trailingCommas.map(\.offset) == [10, 23, 25])
        #expect(report.trailingCommas.map(\.bracket) == ["]", "}", "}"])
        #expect(report.trailingCommas.map(\.pointer) == ["/a", "/b", ""])
    }

    @Test func aValueInsideATextEndsWhereItEnds() {
        let text = #"resp={"a":"}"} took 3 ms"#
        let report = text.utf8.withContiguousStorageIfAvailable { JSONSyntaxScan.run(UnsafeRawBufferPointer($0), from: 5, allowsTextAfter: true) }
        #expect(report?.failure == nil)
        #expect(report?.end == 14)
    }

    @Test func positionsCountLinesAsAnEditorDoes() {
        let text = "a\nb\r\nc\rdé🧪x"
        #expect(TextPosition(offset: 0, in: text) == TextPosition(offset: 0, line: 1, column: 1))
        #expect(TextPosition(offset: 2, in: text) == TextPosition(offset: 2, line: 2, column: 1))
        #expect(TextPosition(offset: 5, in: text) == TextPosition(offset: 5, line: 3, column: 1))
        #expect(TextPosition(offset: 7, in: text) == TextPosition(offset: 7, line: 4, column: 1))
        #expect(TextPosition(offset: text.utf8.count - 1, in: text).column == 4)
        #expect(TextPosition(offset: 9_999, in: text).offset == text.utf8.count)
        #expect(TextPosition(offset: -1, in: "").line == 1)
    }

    // MARK: Issues

    private func issue(_ code: String, in input: ParsedInput) -> ValidationIssue? { input.issues.first { $0.code == code } }

    @Test func aMalformedResponseIsLocatedInThePastedText() throws {
        // Blank lines before it and an escaped text must not shift the position.
        let broken = #"{"id":"r","seatbid":[{"bid":[{"id":"b" "impid":"1"}]}]}"#
        let input = InputParser.parse("\n\n  " + broken)
        guard case let .invalid(reason) = input.kind else { Issue.record("\(input.kind)"); return }
        #expect(reason.hasPrefix("Invalid JSON at line 3, column 42: "))
        let found = try #require(issue("input.json.invalid", in: input))
        #expect(found.severity == .error && found.message == reason && found.path == "/seatbid/0/bid/0/id")
        #expect(found.position == TextPosition(offset: 43, line: 3, column: 42))

        let escaped = broken.replacingOccurrences(of: "\"", with: "\\\"")
        let inString = InputParser.parse(escaped)
        let position = try #require(issue("input.json.invalid", in: inString)?.position)
        // The unescaped text's fault is before `"impid"`; so is the escaped one's.
        #expect(escaped.utf8.dropFirst(position.offset).starts(with: #"\"impid"#.utf8), "\(position)")
    }

    @Test func aTrailingCommaIsAWarningAndStillRenders() throws {
        let input = InputParser.parse("{\"id\":\"r\",\"seatbid\":[{\"bid\":[\n{\"id\":\"b\",\"impid\":\"1\",\"price\":1,\"adm\":\"<p>x</p>\",}]}]}")
        #expect(input.candidates.count == 1)
        let warning = try #require(issue("input.json.trailingComma", in: input))
        #expect(warning.severity == .warning && warning.path == "/seatbid/0/bid/0")
        #expect(warning.position?.line == 2 && warning.position?.column == 49)
        #expect(warning.message.contains("line 2, column 49") && warning.message.contains("strict parser"))
        #expect(issue("input.json.trailingComma", in: InputParser.parse(OpenRTBFixtures.spec25WinNotice)) == nil)
    }

    @Test func manyTrailingCommasAreCounted() {
        let array = "[" + Array(repeating: "[1,]", count: 100).joined(separator: ",") + "]"
        let input = InputParser.parse(#"{"id":"r","nbr":2,"ext":{"x":"# + array + "}}")
        let warnings = input.issues.filter { $0.code == "input.json.trailingComma" }
        #expect(warnings.count == JSONSyntaxScan.trailingCommaLimit + 1)
        #expect(warnings.last?.message.hasPrefix("\(100 - JSONSyntaxScan.trailingCommaLimit) more") == true)
    }

    @Test func theRequestIsLocatedToo() throws {
        let response = OpenRTBFixtures.response26Video()
        let broken = try #require(issue("request.json.invalid", in: InputParser.parse(response, request: "\n{\"id\":\"r\" \"imp\":[]}")))
        #expect(broken.severity == .warning && broken.position?.line == 2 && broken.position?.column == 11)
        #expect(broken.path == "request:/id" && broken.message.contains("ignored") && broken.message.contains("line 2, column 11"))
        let comma = try #require(issue("request.json.trailingComma", in: InputParser.parse(response, request: #"{"id":"r","imp":[{"id":"1","video":{}},]}"#)))
        #expect(comma.path == "request:/imp" && comma.position?.column == 39)
    }

    @Test func aByteOrderMarkIsNotTheInput() {
        #expect(InputParser.parse("\u{FEFF}" + OpenRTBFixtures.spec25WinNotice).candidates.count == 1)
        #expect(InputParser.parse("\u{FEFF}<div>x</div>\u{FEFF}").kind == .htmlMarkup)
    }

    // MARK: Robustness

    @Test func mutatedTextNeverTrapsAndAgreesWithFoundation() {
        var generator = SeededGenerator(seed: 41)
        let alphabet = Array(#"{}[]":,\u0123456789.-+eE truefalsn/é"#.utf8)
        for sample in SampleLibrary.all.prefix(6) {
            let bytes = Array(sample.response.utf8.prefix(2_000))
            for _ in 0..<150 {
                var mutated = bytes
                for _ in 0..<Int.random(in: 1...4, using: &generator) {
                    let index = Int.random(in: 0..<mutated.count, using: &generator)
                    if Bool.random(using: &generator) { mutated[index] = alphabet.randomElement(using: &generator) ?? 0 } else { mutated.remove(at: index) }
                }
                let text = String(decoding: mutated, as: UTF8.self)
                let report = JSONSyntaxScan.run(text)
                #expect(report.end <= text.utf8.count)
                // Foundation accepts what the strict reading accepts (numbers out of range aside, which these are not).
                let foundationAccepts = (try? JSONValue.parse(text)) != nil
                if report.failure == nil { #expect(foundationAccepts, "\(text.suffix(200))") }
                if let failure = report.failure { #expect(!foundationAccepts && failure.offset <= text.utf8.count, "\(failure)") }
            }
        }
    }

    /// What is repeated, how often, and around it: an argument is printed in the test's log.
    @Test(arguments: [
        ("", "{\"a\":", 2_000_000, ""), ("", "[", 10_000_000, ""), ("", " ", 10_000_000, ""), ("\"", "\\", 10_000_000, ""),
        ("[", "\"\\u00e9\",", 1_000_000, ""), ("{", "\"k\":1,", 1_600_000, "}"),
    ])
    func tenMegabytesStayLinear(start opening: String, part: String, count: Int, end: String) {
        let text = opening + String(repeating: part, count: count) + end
        let start = ContinuousClock.now
        _ = JSONSyntaxScan.run(text)
        #expect(ContinuousClock.now - start < .seconds(60))
    }
}
