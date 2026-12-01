import Foundation

/// Parses the right-hand panel (design D3). Owner: kit-openrtb.
///
/// Detection order:
/// 1. the root element is `<VAST` (after an XML declaration / comments) → VAST markup;
/// 2. a single `http(s)://` URL → VAST tag URL;
/// 3. JSON with `openrtb.response` → OpenRTB 3.0;
/// 4. JSON with `seatbid`, or `id` with `nbr` / `bidid` / `cur` → OpenRTB 2.x;
/// 5. JSON with `native`, `assets` or `link` → Native markup;
/// 6. other `<…>` → HTML markup.
///
/// Parsing is lenient: wrong types become issues, never failures. Native bids' validation issues are included in
/// `ParsedInput.issues`; VAST issues come from `ResolvedVAST.issues` after resolution.
public enum InputParser {
    /// Detects what `text` is and parses it; `request` is the optional bid request JSON (OpenRTB 2.x or 3.0).
    public static func parse(_ text: String, request: String? = nil) -> ParsedInput {
        var summary: BidRequestSummary?
        var requestIssues: [ValidationIssue] = []
        if let request, !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            (summary, requestIssues) = BidRequestReader.read(request)
        }
        var parsed = parseResponse(text, request: summary)
        parsed.request = summary
        parsed.issues.append(contentsOf: requestIssues)
        return parsed
    }

    static func parseResponse(_ pasted: String, request: BidRequestSummary?) -> ParsedInput {
        var pasted = pasted
        pasted.makeContiguousUTF8() // one offset per step: a text bridged from an editor is UTF-16
        // Markup or a response copied out of a JSON string (a log line, an `adm` value) is read as it was before escaping.
        let document = InputDocument(pasted, unescapedWhen: MarkupSniffer.startsLikeInput)
        if document.text.isEmpty { return ParsedInput(kind: .empty) }
        var parsed = parse(document.text, map: SourceMap(pasted: pasted, trail: document.trail), request: request)
        parsed.source = document.trail
        if document.unescapedLevels > 0 {
            let message = "The input is escaped\(timesPhrase(document.unescapedLevels)) as inside a JSON string (`\\\"`); it was read unescaped. "
                + "Format (⇧⌘F) unescapes the text itself."
            parsed.issues.insert(ValidationIssue(.info, code: "input.unescaped", message: message, path: ""), at: 0)
        }
        if parsed.candidates.isEmpty, parsed.noBidReason == nil { offerRecoveries(for: document, in: pasted, to: &parsed) }
        return parsed
    }

    /// "", " twice", " 3 times".
    static func timesPhrase(_ levels: Int) -> String {
        switch levels {
        case ...1: ""
        case 2: " twice"
        default: " \(levels) times"
        }
    }

    /// `document` is not empty and has no surrounding whitespace.
    private static func parse(_ document: String, map: SourceMap, request: BidRequestSummary?) -> ParsedInput {
        if MarkupSniffer.isVASTDocument(document) { return bareVAST(.xml(document), kind: .vastMarkup, xml: document, request: request) }
        if MarkupSniffer.isHTTPURL(document) { return bareVAST(.url(document), kind: .vastURL, xml: nil, request: request) }

        if document.first == "{" || document.first == "[" {
            let value: JSONValue
            do {
                value = try JSONValue.parse(document)
            } catch {
                return invalidJSON(error, map: map)
            }
            var parsed = parseJSON(value, text: document, request: request)
            parsed.issues.append(contentsOf: trailingCommas(in: document, map: map, code: "input.json.trailingComma", root: .root))
            return parsed
        }
        if document.first == "<" { return bareHTML(document, request: request) }
        return invalid("Not an OpenRTB bid response, Native JSON, VAST XML, a VAST URL or HTML markup.")
    }

    private static func invalidJSON(_ error: JSONValue.ParseError, map: SourceMap) -> ParsedInput {
        var log = IssueLog()
        if log.nestedTooDeeply(error, code: "input.json.depth", severity: .error, in: .root, outcome: "The input was not parsed.") {
            return ParsedInput(kind: .invalid(error.description), issues: log.issues)
        }
        let message = malformed(error, map: map)
        return ParsedInput(kind: .invalid(message.text),
                           issues: [ValidationIssue(.error, code: "input.json.invalid", message: message.text, path: error.pointer, position: message.position)])
    }

    /// What is wrong with malformed JSON, where it is in the pasted text.
    static func malformed(_ error: JSONValue.ParseError, map: SourceMap) -> (text: String, position: TextPosition?) {
        guard case let .malformed(detail) = error.reason, let position = error.position.flatMap({ map.position(of: $0.offset) }) else {
            return (error.description, nil)
        }
        return (JSONValue.ParseError.malformed(detail, at: position), position)
    }

    /// The commas before a closing bracket: Foundation reads past them; RFC 8259 §4 and §5 do not allow them.
    static func trailingCommas(in document: String, map: SourceMap, code: String, root: JSONPointer) -> [ValidationIssue] {
        let report = JSONSyntaxScan.run(document)
        guard report.failure == nil, report.trailingCommaCount > 0 else { return [] }
        var issues = report.trailingCommas.map { comma in
            let position = map.position(of: comma.offset)
            return ValidationIssue(.warning, code: code,
                                   message: "A trailing comma before `\(comma.bracket)`" + (position.map { " at \($0)" } ?? "")
                                       + ": JSON does not allow it (RFC 8259) and a strict parser rejects the whole document. It is read without it.",
                                   path: root.appending(pointer: comma.pointer).description, position: position)
        }
        let rest = report.trailingCommaCount - issues.count
        if rest > 0 {
            issues.append(ValidationIssue(.warning, code: code, message: "\(rest) more trailing comma\(rest == 1 ? "" : "s").", path: root.description))
        }
        return issues
    }

    /// An input without a bid: what it holds that could be read instead, for the user to choose, and what is broken in it.
    private static func offerRecoveries(for document: InputDocument, in pasted: String, to parsed: inout ParsedInput) {
        switch parsed.kind {
        case .invalid: break
        case .bidResponse: guard parsed.issues.contains(where: { $0.code == "openrtb.response.seatbid.missing" }) else { return }
        default: return
        }
        let isBroken = parsed.issues.contains { $0.code == "input.json.invalid" || $0.code == "input.json.depth" }
        let found = InputRecoveryScan.run(document, in: pasted, isJSON: !isBroken)
        parsed.recoveries = found.recoveries
        guard let broken = found.brokenJSON, document.text.first != "{", document.text.first != "[" else { return }
        let start = TextPosition(offset: broken.start, in: pasted)
        let end = TextPosition(offset: broken.failure.offset, in: pasted)
        parsed.issues.append(ValidationIssue(.error, code: "input.json.invalid",
                                             message: "The JSON that starts at \(start) is not valid at \(end): \(broken.failure.detail).",
                                             path: broken.failure.pointer, position: end))
    }

    private static func parseJSON(_ value: JSONValue, text: String, request: BidRequestSummary?) -> ParsedInput {
        guard case let .object(members) = value else { return invalid("The JSON is an array, not a bid response (an object with `seatbid`).") }
        var log = IssueLog()
        let root = JSONObjectReader(members, at: .root, domain: "openrtb")
        if case let .object(envelopeMembers)? = root.raw("openrtb") {
            let envelope = JSONObjectReader(envelopeMembers, at: JSONPointer.root.appending("openrtb"), domain: "openrtb")
            if let response = envelope.object("response", log: &log) {
                var decoder = OpenRTB3Decoder(request: request)
                return decoder.decode(envelope: envelope, response: response)
            }
            if envelope.has("request") { return invalid("This is an OpenRTB 3.0 bid request: paste it in the Request field.") }
        }
        if root.has("imp") { return invalid("This is an OpenRTB 2.x bid request: paste it in the Request field.") }
        let hasID = root.has("id")
        if root.has("seatbid") || (hasID && (root.has("nbr") || root.has("bidid") || root.has("cur"))) {
            var decoder = OpenRTB2Decoder(request: request)
            return decoder.decode(root)
        }
        if MarkupSniffer.isNativeObject(value) { return bareNative(text, request: request) }
        return invalid(unrecognized(members))
    }

    /// What an object that is neither a bid response nor Native markup is, as far as its members tell.
    private static func unrecognized(_ members: [String: JSONValue]) -> String {
        if members["impid"] != nil || (members["item"] != nil && members["media"] != nil) {
            return "This is a bid on its own, not a bid response: a response holds it in `seatbid[].bid[]`."
        }
        if case .array? = members["bid"] { return "This is one member of `seatbid`, not a bid response." }
        let shownNames = 6
        let names = members.keys.sorted()
        let list = names.prefix(shownNames).map { "`\($0.prefix(40))`" }.joined(separator: ", ") + (names.count > shownNames ? ", …" : "")
        let what = "The JSON is neither an OpenRTB bid response (an object with `seatbid`) nor Native markup"
        return what + (names.isEmpty ? ": it is an empty object." : ": its members are \(list).")
    }

    private static func invalid(_ reason: String) -> ParsedInput {
        ParsedInput(kind: .invalid(reason), issues: [ValidationIssue(.error, code: "input.unrecognized", message: reason, path: "")])
    }

    // MARK: Bare markup

    /// The request impression a bare markup is shown in: the only one, or the first offering `format`.
    private static func impression(for format: AdFormat, in request: BidRequestSummary?) -> BidRequestSummary.Impression? {
        guard let impressions = request?.impressions else { return nil }
        return impressions.first { $0.formats.contains(format) } ?? (impressions.count == 1 ? impressions.first : nil)
    }

    private static func bareCandidate(format: AdFormat, markup: AdMarkup, request: BidRequestSummary?) -> AdCandidate {
        let impression = impression(for: format, in: request)
        return AdCandidate(id: "0.0", bidID: "", impID: impression?.id, price: 0, currency: request?.currencies.first ?? "USD",
                           size: impression?.size, format: format, markup: markup)
    }

    private static func bareVAST(_ source: VASTSource, kind: InputKind, xml: String?, request: BidRequestSummary?) -> ParsedInput {
        let audioOnly = xml.map(MarkupSniffer.vastLooksAudioOnly) ?? false
        let format: AdFormat = audioOnly ? .audio : .video
        return ParsedInput(kind: kind, candidates: [bareCandidate(format: format, markup: .vast(source), request: request)])
    }

    private static func bareHTML(_ html: String, request: BidRequestSummary?) -> ParsedInput {
        ParsedInput(kind: .htmlMarkup, candidates: [bareCandidate(format: .banner, markup: .html(html), request: request)])
    }

    private static func bareNative(_ json: String, request: BidRequestSummary?) -> ParsedInput {
        let candidate = bareCandidate(format: .native, markup: .native(json), request: request)
        var log = IssueLog()
        let impression = impression(for: .native, in: request)
        ResponseChecks.nativeMarkup(json, impression: impression, at: .root, log: &log)
        return ParsedInput(kind: .nativeMarkup, candidates: [candidate], issues: log.issues)
    }
}
