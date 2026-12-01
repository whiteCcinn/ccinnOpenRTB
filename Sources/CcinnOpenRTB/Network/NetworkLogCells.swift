import AppKit
import CcinnOpenRTBKit
import RTBKit
import SwiftUI

/// How the list lays a request out: a line of columns, or two lines where there is no room for columns.
enum NetworkListStyle: Sendable {
    case columns, compact

    /// Columns need this much.
    static let columnsWidth: CGFloat = 700

    static func fitting(_ width: CGFloat) -> NetworkListStyle { width >= columnsWidth ? .columns : .compact }

    var rowHeight: CGFloat { self == .columns ? 24 : 42 }
    static let markHeight: CGFloat = 24
}

/// The columns of the list.
enum NetworkListColumn: String, CaseIterable {
    case sequence, time, category, trigger, url, mode, status, duration
    /// The only column of the compact style.
    case compact

    static let wide: [NetworkListColumn] = [.sequence, .time, .category, .trigger, .url, .mode, .status, .duration]

    var title: String {
        switch self {
        case .sequence: "#"
        case .time: "Time"
        case .category: "Category"
        case .trigger: "Trigger"
        case .url: "URL"
        case .mode: "Mode"
        case .status: "Status"
        case .duration: "Duration"
        case .compact: "Request"
        }
    }

    var help: String? {
        self == .time ? "Time since Render (since the first request, before any); the exact milliseconds are in each row's tooltip" : nil
    }

    var isTrailing: Bool {
        switch self {
        case .sequence, .time, .status, .duration: true
        case .category, .trigger, .url, .mode, .compact: false
        }
    }

    /// Takes the width the others leave.
    var isFlexible: Bool { self == .url || self == .compact }

    var widths: (minimum: CGFloat, ideal: CGFloat, maximum: CGFloat) {
        switch self {
        case .sequence: (48, 58, 90)
        case .time: (58, 70, 110)
        case .category: (84, 102, 150)
        case .trigger: (70, 150, 320)
        case .url: (100, 240, 4_000)
        case .mode: (72, 88, 130)
        case .status: (48, 62, 100)
        case .duration: (52, 68, 110)
        case .compact: (100, 320, 4_000)
        }
    }
}

// MARK: - SwiftUI content

/// What a SwiftUI cell draws.
enum NetworkCellContent: Equatable {
    case category(TrackerCategory)
    case url(NetworkRequestRow)
    case mode(NetworkDelivery)
    case compact(NetworkRequestRow)
    case marks([NetworkMark])
}

struct NetworkCellView: View {
    let content: NetworkCellContent

    var body: some View {
        Group {
            switch content {
            case let .category(category): CategoryBadge(category: category)
            case let .url(row): NetworkURLCell(row: row)
            case let .mode(delivery): DeliveryBadge(delivery: delivery)
            case let .compact(row): NetworkCompactCell(row: row)
            case let .marks(marks): NetworkMarksView(marks: marks)
            }
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Host and path, after what is remarkable about the request.
private struct NetworkURLCell: View {
    let row: NetworkRequestRow

    var body: some View {
        HStack(spacing: 5) {
            if let media = row.media { MediaCount(group: media) }
            NetworkCells.url(row.entry)
        }
    }
}

/// "14 requests · 8.2 MB" of a media file.
private struct MediaCount: View {
    let group: NetworkMediaGroup

    var body: some View {
        Text(NetworkPresentation.media(group))
            .font(.caption2.monospacedDigit())
            .foregroundStyle(group.problems > 0 ? Theme.problem : .secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Color.primary.opacity(0.06), in: Capsule())
            .fixedSize()
    }
}

private struct NetworkCompactCell: View {
    let row: NetworkRequestRow

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                CategoryBadge(category: row.entry.category)
                Text(row.entry.trigger).font(.callout).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: Theme.icon(for: row.entry.delivery))
                    .imageScale(.small)
                    .foregroundStyle(Theme.color(for: row.entry.delivery))
                    .help(row.entry.delivery.label)
                NetworkCells.status(row)
                    .font(.callout)
                    .fixedSize()
            }
            HStack(spacing: 5) {
                if let media = row.media { MediaCount(group: media) }
                NetworkCells.url(row.entry)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(NetworkPresentation.elapsed(row.elapsed))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .opacity(row.isContext ? 0.6 : 1)
        .padding(.trailing, 6)
    }
}

/// A play or a mode change: a thin line with its name and time.
struct NetworkMarksView: View {
    let marks: [NetworkMark]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(marks) { mark in
                HStack(spacing: 4) {
                    Image(systemName: NetworkPresentation.systemImage(of: mark.kind)).imageScale(.small)
                    Text(mark.label).lineLimit(1)
                }
                .foregroundStyle(color(of: mark))
            }
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1).frame(minWidth: 8)
            if let last = marks.last {
                Text(last.date, format: .dateTime.hour().minute().second()).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 8)
    }

    /// Real mode is never quiet.
    private func color(of mark: NetworkMark) -> Color {
        mark.kind == .mode && mark.label == "Real mode" ? Theme.problem : .secondary
    }
}

// MARK: - AppKit cells

/// Draws only: clicks go to the row below it.
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A line of text.
final class NetworkTextCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier, alignment: NSTextAlignment = .left) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.alignment = alignment
        label.lineBreakMode = .byTruncatingTail
        label.cell?.usesSingleLineMode = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func show(_ text: String, color: NSColor, help: String?, weight: NSFont.Weight = .regular) {
        if label.stringValue != text { label.stringValue = text }
        label.textColor = color
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: weight)
        toolTip = help
    }
}

/// A SwiftUI cell.
final class NetworkHostedCell: NSTableCellView {
    private let hosting: PassthroughHostingView<NetworkCellView>
    private var content: NetworkCellContent

    init(identifier: NSUserInterfaceItemIdentifier, content: NetworkCellContent) {
        self.content = content
        hosting = PassthroughHostingView(rootView: NetworkCellView(content: content))
        super.init(frame: .zero)
        self.identifier = identifier
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        hosting.frame = bounds.insetBy(dx: 4, dy: 0)
    }

    func show(_ content: NetworkCellContent, help: String?) {
        toolTip = help
        guard content != self.content else { return }
        self.content = content
        hosting.rootView = NetworkCellView(content: content)
    }
}

/// The first cell of a row: the disclosure of a media file, then `body`.
final class NetworkLeadCell: NSTableCellView {
    static let disclosureWidth: CGFloat = 18
    static let partIndent: CGFloat = 12

    let body: NSTableCellView
    private let disclosure = NSButton()
    private var indent: CGFloat = 0
    private var showsDisclosure = false
    private let reservesDisclosure: Bool
    var onToggle: (() -> Void)?

    /// - Parameter reservesDisclosure: every row leaves room for it, so the bodies line up.
    init(identifier: NSUserInterfaceItemIdentifier, body: NSTableCellView, reservesDisclosure: Bool) {
        self.body = body
        self.reservesDisclosure = reservesDisclosure
        super.init(frame: .zero)
        self.identifier = identifier
        disclosure.isBordered = false
        disclosure.imagePosition = .imageOnly
        disclosure.contentTintColor = .secondaryLabelColor
        disclosure.target = self
        disclosure.action = #selector(toggle)
        addSubview(body)
        addSubview(disclosure)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    @objc private func toggle() { onToggle?() }

    func show(_ row: NetworkRequestRow, onToggle: @escaping () -> Void) {
        self.onToggle = onToggle
        showsDisclosure = row.media.map { $0.matching > 0 } ?? false
        indent = row.isPart ? Self.partIndent : 0
        disclosure.isHidden = !showsDisclosure
        let name = row.isExpanded ? "chevron.down" : "chevron.right"
        let configuration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        disclosure.image = NSImage(systemSymbolName: name, accessibilityDescription: row.isExpanded ? "Fold" : "Unfold")?
            .withSymbolConfiguration(configuration)
        disclosure.toolTip = row.isExpanded ? "Fold the requests of this media file (←)" : "Show the requests of this media file (→)"
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let lead = (reservesDisclosure || showsDisclosure ? Self.disclosureWidth : 0) + indent
        disclosure.frame = NSRect(x: 1, y: 0, width: Self.disclosureWidth, height: bounds.height)
        body.frame = NSRect(x: lead, y: 0, width: max(0, bounds.width - lead), height: bounds.height)
    }
}

/// A row: what is wrong shows as a tint and a bar at its leading edge; the selection keeps the cells' own colours.
final class NetworkLogRowView: NSTableRowView {
    static let selectionOpacity: CGFloat = 0.14
    static let toneOpacity: CGFloat = 0.07

    enum Tone: Equatable {
        case none, warning, problem, mark

        init(_ row: NetworkRow) {
            guard let request = row.request else {
                self = .mark
                return
            }
            let problems = request.media.map { !request.isExpanded && $0.problems > 0 } ?? false
            if request.findings.contains(.failed) || request.findings.contains(.notSent) || problems {
                self = .problem
            } else {
                self = request.findings.isEmpty ? .none : .warning
            }
        }
    }

    var tone: Tone = .none { didSet { if tone != oldValue { needsDisplay = true } } }
    var isPart = false { didSet { if isPart != oldValue { needsDisplay = true } } }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override func drawBackground(in dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        if isPart || tone == .mark {
            NSColor.labelColor.withAlphaComponent(tone == .mark ? 0.035 : 0.025).setFill()
            bounds.fill(using: .sourceOver)
        }
        if let color = toneColor {
            color.withAlphaComponent(Self.toneOpacity).setFill()
            bounds.fill(using: .sourceOver)
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.appAccent.withAlphaComponent(Self.selectionOpacity).setFill()
        bounds.fill(using: .sourceOver)
    }

    override func drawSeparator(in dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill(using: .sourceOver)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawSeparator(in: dirtyRect)
        guard let color = toneColor else { return }
        color.setFill()
        NSRect(x: 0, y: 2, width: 3, height: bounds.height - 4).fill(using: .sourceOver)
    }

    private var toneColor: NSColor? {
        switch tone {
        case .problem: NSColor(Theme.problem)
        case .warning: NSColor(Theme.warning)
        case .none, .mark: nil
        }
    }
}
