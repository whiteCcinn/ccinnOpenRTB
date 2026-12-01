import Foundation

/// A report as one HTML file (pure): no script, nothing loaded from anywhere (its content policy says so), every value
/// escaped, URLs as text. It follows the reader's light or dark appearance and prints.
enum SessionReportHTML {
    static func document(_ report: SessionReport) -> String {
        """
        <!DOCTYPE html>
        <html lang="en"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(text(report.title)) · CcinnOpenRTB</title>
        <style>\(style)</style></head><body><main>
        \(header(report))
        \(section("Setup", facts(report.facts)))
        \(section("What happens", list(report.steps)))
        \(section("How you can tell", evidence(report.evidence)))
        \(section("Timeline", timeline(report.timeline)))
        \(report.expected.map { section($0.title, timeline($0.rows), count: $0.rows.count) }.joined(separator: "\n"))
        \(section("Issues", issues(report.issues), count: report.issues.count))
        \(section("Requests", requests(report), count: report.requests.count + report.omittedRequests))
        \(footer(report))
        </main></body></html>
        """
    }

    private static func header(_ report: SessionReport) -> String {
        let picture = report.picture.map { "<img class=\"device\" alt=\"The device\" src=\"data:image/png;base64,\($0.base64EncodedString())\">" } ?? ""
        return """
        <header><div><p class="eyebrow">Ad render report</p><h1>\(text(report.title))</h1><p class="lead">\(text(report.summary))</p>
        <p class="headline">\(text(report.headline))</p></div>\(picture)</header>
        """
    }

    private static func footer(_ report: SessionReport) -> String {
        let identifiers = report.includesIdentifiers
            ? "The identifiers of the bid request (device, user, address, location, consent) are in this report."
            : "The identifiers of the bid request (device, user, address, location, consent) were replaced."
        let date = report.createdAt.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: false))
        return "<footer>Made with CcinnOpenRTB \(text(report.appVersion)) on \(text(date)). \(identifiers)</footer>"
    }

    private static func section(_ title: String, _ body: String, count: Int? = nil) -> String {
        guard !body.isEmpty else { return "" }
        let badge = count.map { "<span class=\"count\">\($0)</span>" } ?? ""
        return "<section><h2>\(text(title))\(badge)</h2>\(body)</section>"
    }

    private static func facts(_ facts: [SessionReport.Fact]) -> String {
        guard !facts.isEmpty else { return "" }
        return "<dl>" + facts.map { "<dt>\(text($0.name))</dt><dd>\(text($0.value))</dd>" }.joined() + "</dl>"
    }

    private static func list(_ items: [String]) -> String {
        items.isEmpty ? "" : "<ol>" + items.map { "<li>\(text($0))</li>" }.joined() + "</ol>"
    }

    private static func evidence(_ evidence: [SessionReport.Fact]) -> String {
        guard !evidence.isEmpty else { return "" }
        return "<ul class=\"evidence\">" + evidence.map { "<li><code>\(text($0.name))</code><span>\(text($0.value))</span></li>" }.joined() + "</ul>"
    }

    private static func timeline(_ rows: [SessionReport.Row]) -> String {
        guard !rows.isEmpty else { return "" }
        return "<table class=\"rows\"><tbody>" + rows.map(row).joined(separator: "\n") + "</tbody></table>"
    }

    private static func row(_ row: SessionReport.Row) -> String {
        if row.isSeparator { return "<tr class=\"separator\"><td class=\"time\">\(text(row.time))</td><td>\(text(row.title))</td></tr>" }
        let requests = row.requests.isEmpty ? ""
            : "<details><summary>\(row.requests.count == 1 ? "1 request" : "\(row.requests.count) requests")</summary>"
                + row.requests.map { "<code class=\"url\">\(text($0))</code>" }.joined() + "</details>"
        let detail = row.detail.isEmpty ? "" : "<div class=\"detail\">\(text(row.detail))</div>"
        return "<tr\(row.isProblem ? " class=\"problem\"" : "")><td class=\"time\">\(text(row.time))</td><td><b>\(text(row.title))</b>\(detail)\(requests)</td></tr>"
    }

    private static func issues(_ issues: [SessionReport.Issue]) -> String {
        guard !issues.isEmpty else { return "" }
        return "<ul class=\"issues\">" + issues.map {
            "<li class=\"\(text($0.severity))\"><b>\(text($0.severity))</b> \(text($0.message))<br><code>\(text($0.code))</code> <code>\(text($0.path))</code></li>"
        }.joined() + "</ul>"
    }

    private static func requests(_ report: SessionReport) -> String {
        guard !report.requests.isEmpty else { return "" }
        let rows = report.requests.map {
            "<tr><td>\($0.number)</td><td>\(text($0.time))</td><td>\(text($0.category))</td><td>\(text($0.trigger))</td>"
                + "<td><code class=\"url\">\(text($0.url))</code></td><td>\(text($0.outcome))</td></tr>"
        }.joined(separator: "\n")
        let more = report.omittedRequests > 0 ? "<p class=\"detail\">\(report.omittedRequests) more requests are not listed.</p>" : ""
        return "<div class=\"scroll\"><table class=\"requests\"><thead><tr><th>#</th><th>Time</th><th>Category</th><th>Trigger</th><th>URL</th><th>Outcome</th></tr></thead>"
            + "<tbody>\(rows)</tbody></table></div>\(more)"
    }

    /// Text safe in an element or a double-quoted attribute; control characters (but line breaks) are not kept.
    static func text(_ value: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(value.utf8.count)
        for scalar in value.unicodeScalars {
            switch scalar {
            case "&": escaped += "&amp;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "\"": escaped += "&quot;"
            case "'": escaped += "&#39;"
            case "\n": escaped += "\n"
            default:
                // Bidirectional overrides would show a URL as another.
                if scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) || (0x202A...0x202E).contains(scalar.value)
                    || (0x2066...0x2069).contains(scalar.value) { escaped += " " } else { escaped.unicodeScalars.append(scalar) }
            }
        }
        return escaped
    }

    private static let style = """
    :root{color-scheme:light dark;--bg:#fff;--fg:#1d1d1f;--dim:#6e6e73;--line:#e3e3e8;--card:#f5f5f7;--accent:#0a7ea4;--bad:#c4262e;--warn:#a15c00}
    @media (prefers-color-scheme:dark){:root{--bg:#1c1c1e;--fg:#f2f2f7;--dim:#a1a1a6;--line:#38383a;--card:#2c2c2e;--accent:#4cc3e8;--bad:#ff6961;--warn:#ffb454}}
    *{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
    main{max-width:980px;margin:0 auto;padding:40px 24px 64px}header{display:flex;gap:32px;align-items:flex-start;justify-content:space-between}
    .device{width:240px;max-width:40%;height:auto;border-radius:12px}.eyebrow{margin:0;color:var(--dim);font-size:13px;letter-spacing:.04em;text-transform:uppercase}
    h1{font-size:34px;line-height:1.15;margin:6px 0 10px}.lead{font-size:17px;color:var(--dim);margin:0 0 14px}
    .headline{display:inline-block;background:var(--card);border-radius:999px;padding:6px 14px;margin:0;font-weight:600}
    section{margin-top:36px}h2{font-size:20px;margin:0 0 12px}.count{margin-left:8px;color:var(--dim);font-weight:400;font-size:15px}
    dl{display:grid;grid-template-columns:max-content 1fr;gap:6px 18px;margin:0}dt{color:var(--dim)}dd{margin:0;overflow-wrap:anywhere}
    code{font:12.5px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace;overflow-wrap:anywhere;white-space:pre-wrap}.url{display:block;margin-top:4px}
    ul,ol{margin:0;padding-left:22px}.evidence,.issues{list-style:none;padding:0}.evidence li,.issues li{padding:8px 0;border-top:1px solid var(--line)}
    .evidence code{background:var(--card);border-radius:6px;padding:2px 8px;margin-right:10px;display:inline-block}
    table{border-collapse:collapse;width:100%}td,th{text-align:left;vertical-align:top;padding:8px 12px 8px 0;border-top:1px solid var(--line)}
    th{color:var(--dim);font-weight:500;font-size:13px}.time{white-space:nowrap;color:var(--dim);font-variant-numeric:tabular-nums;width:1%;padding-right:20px}
    .detail{color:var(--dim)}.separator td{color:var(--dim);font-size:13px}.problem b,.error b{color:var(--bad)}.warning b{color:var(--warn)}
    details{margin-top:4px}summary{color:var(--accent);cursor:pointer}.scroll{overflow-x:auto}.requests{font-size:13px;min-width:760px}
    footer{margin-top:48px;padding-top:16px;border-top:1px solid var(--line);color:var(--dim);font-size:13px}
    @media (max-width:640px){header{flex-direction:column}.device{max-width:100%}}@media print{details{display:none}main{padding:0}}
    """
}
