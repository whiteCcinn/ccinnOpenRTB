import AppKit
import CcinnOpenRTBKit
import SwiftUI

/// The live list, on AppKit's table: rows are diffed and inserted (nothing is rebuilt as requests arrive), and the user's
/// own scrolling is told apart from the list's, which SwiftUI's `Table` cannot do on macOS 14.
struct NetworkLogTable: NSViewRepresentable {
    let shown: NetworkLogModel.Shown
    /// Fixed for the view's life (give it an `id`).
    let style: NetworkListStyle
    let model: NetworkLogModel
    let selection: UUID?
    let followsLatest: Bool

    func makeCoordinator() -> NetworkLogTableController { NetworkLogTableController(model: model, style: style) }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.show(shown.snapshot.rows, version: shown.version, selection: selection, followsLatest: followsLatest)
        return context.coordinator.scrollView
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.show(shown.snapshot.rows, version: shown.version, selection: selection, followsLatest: followsLatest)
    }

    static func dismantleNSView(_ view: NSScrollView, coordinator: NetworkLogTableController) {
        coordinator.stop()
    }
}

/// What changes between two lists of rows: one stretch is replaced, what is before and after it stays.
struct NetworkRowChange: Equatable {
    var removed: Range<Int>
    var inserted: Range<Int>

    /// Linear in the number of rows.
    static func between(_ old: [NetworkRow], _ new: [NetworkRow]) -> NetworkRowChange {
        let shared = min(old.count, new.count)
        var prefix = 0
        while prefix < shared, old[prefix].id == new[prefix].id { prefix += 1 }
        var suffix = 0
        while suffix < shared - prefix, old[old.count - 1 - suffix].id == new[new.count - 1 - suffix].id { suffix += 1 }
        return NetworkRowChange(removed: prefix..<(old.count - suffix), inserted: prefix..<(new.count - suffix))
    }

    var isEmpty: Bool { removed.isEmpty && inserted.isEmpty }
    /// Rows only arrive at the end.
    func isAppend(to count: Int) -> Bool { removed.isEmpty && inserted.lowerBound == count }
}

@MainActor
final class NetworkLogTableController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    /// A larger change is a new list (another filter): nothing slides.
    private static let maximumInsertion = 200
    private static let maximumAnimatedInsertion = 12
    /// How far from the end still counts as the end.
    static let endTolerance: CGFloat = 12
    static let columnAutosaveName = "network.list.columns"

    let scrollView = NSScrollView()
    let table = NetworkLogNSTableView()
    private let model: NetworkLogModel
    private let style: NetworkListStyle
    private(set) var rows: [NetworkRow] = []
    private var version: Int?
    private var followsLatest = true
    private var selection: UUID?
    private var isSelecting = false
    /// Made with a request selected (the details beside it changed the style): that request comes into view once there is
    /// room to.
    private var revealsSelectionOnLayout = false
    private var observers: [any NSObjectProtocol] = []

    init(model: NetworkLogModel, style: NetworkListStyle) {
        self.model = model
        self.style = style
        super.init()
        configureTable()
        configureScrollView()
    }

    private func configureTable() {
        table.controller = self
        table.style = .plain
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.allowsTypeSelect = false
        table.allowsColumnReordering = false
        table.floatsGroupRows = false
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.rowHeight = style.rowHeight
        table.usesAutomaticRowHeights = false
        table.backgroundColor = .textBackgroundColor
        table.gridStyleMask = []
        let columns: [NetworkListColumn] = style == .columns ? NetworkListColumn.wide : [.compact]
        for column in columns {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            tableColumn.title = column.title
            tableColumn.headerToolTip = column.help
            tableColumn.minWidth = column.widths.minimum
            tableColumn.maxWidth = column.widths.maximum
            tableColumn.width = column.widths.ideal
            tableColumn.resizingMask = column.isFlexible ? [] : .userResizingMask
            tableColumn.headerCell.alignment = column.isTrailing ? .right : .left
            table.addTableColumn(tableColumn)
        }
        table.columnAutoresizingStyle = .noColumnAutoresizing
        if style == .compact {
            table.headerView = nil
        } else {
            table.headerView = NetworkLogHeaderView()
            table.autosaveName = Self.columnAutosaveName
            table.autosaveTableColumns = true
        }
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        table.setAccessibilityLabel("Requests")
    }

    private func configureScrollView() {
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = style == .columns
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.borderType = .noBorder
        scrollView.contentView.postsFrameChangedNotifications = true
        // Posted for the user's gestures, wheel and scroller only: the list's own scrolling is not the user's.
        on(NSScrollView.didLiveScrollNotification, scrollView) { [weak self] in self?.userScrolled() }
        on(NSScrollView.didEndLiveScrollNotification, scrollView) { [weak self] in self?.userScrolled() }
        on(NSView.frameDidChangeNotification, scrollView.contentView) { [weak self] in
            guard let self else { return }
            self.fitFlexibleColumn()
            if self.revealsSelectionOnLayout, self.scrollView.contentView.bounds.height > self.style.rowHeight {
                self.revealsSelectionOnLayout = false
                self.revealSelection()
            } else if self.followsLatest {
                self.scrollToEnd(animated: false)
            }
        }
        on(NSTableView.columnDidResizeNotification, table) { [weak self] in self?.fitFlexibleColumn() }
    }

    /// The flexible column takes what the others leave, so the last one is always in view.
    private func fitFlexibleColumn() {
        guard let flexible = table.tableColumns.first(where: { NetworkListColumn(rawValue: $0.identifier.rawValue)?.isFlexible == true }) else { return }
        let others = table.tableColumns.reduce(0) { $1 === flexible ? $0 : $0 + $1.width + table.intercellSpacing.width }
        let width = max(flexible.minWidth, scrollView.contentView.bounds.width - others - table.intercellSpacing.width)
        if abs(flexible.width - width) > 0.5 { flexible.width = width }
    }

    private func on(_ name: Notification.Name, _ object: AnyObject, _ handle: @escaping @MainActor () -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { _ in
            // AppKit posts these on the main thread.
            MainActor.assumeIsolated { handle() }
        })
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }

    // MARK: Showing

    func show(_ new: [NetworkRow], version: Int, selection: UUID?, followsLatest: Bool) {
        let resumes = followsLatest && !self.followsLatest
        if self.version == nil, selection != nil { revealsSelectionOnLayout = true }
        self.followsLatest = followsLatest
        var appended = false
        if version != self.version {
            self.version = version
            appended = apply(new)
        }
        let selectionChanged = selection != self.selection
        self.selection = selection
        select(selection, revealing: selectionChanged)
        if followsLatest, resumes || appended, !revealsSelectionOnLayout { scrollToEnd(animated: !new.isEmpty) }
    }

    /// - Returns: whether the end of the list moved.
    private func apply(_ new: [NetworkRow]) -> Bool {
        let old = rows
        let change = NetworkRowChange.between(old, new)
        rows = new
        if !change.isEmpty {
            if old.isEmpty || change.removed.count + change.inserted.count > Self.maximumInsertion {
                isSelecting = true
                table.reloadData()
                isSelecting = false
            } else {
                isSelecting = true
                table.beginUpdates()
                table.removeRows(at: IndexSet(integersIn: change.removed), withAnimation: [])
                table.insertRows(at: IndexSet(integersIn: change.inserted), withAnimation: animation(for: change, old: old))
                table.endUpdates()
                isSelecting = false
            }
        }
        refreshVisibleRows(since: old, change)
        return new.count != old.count || !change.isEmpty
    }

    private func animation(for change: NetworkRowChange, old: [NetworkRow]) -> NSTableView.AnimationOptions {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, table.window != nil, !old.isEmpty,
              change.inserted.count <= Self.maximumAnimatedInsertion else { return [] }
        return change.isAppend(to: old.count) ? .effectFade : [.effectFade, .slideDown]
    }

    /// Rows on screen that stayed and whose content changed.
    private func refreshVisibleRows(since old: [NetworkRow], _ change: NetworkRowChange) {
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else { return }
        for index in visible.location..<min(NSMaxRange(visible), rows.count) where !change.inserted.contains(index) {
            let before = index < change.inserted.lowerBound ? index : index - change.inserted.count + change.removed.count
            if old.indices.contains(before), old[before] == rows[index] { continue }
            if let rowView = table.rowView(atRow: index, makeIfNecessary: false) as? NetworkLogRowView { style(rowView, rows[index]) }
            for column in 0..<table.numberOfColumns {
                guard let cell = table.view(atColumn: column, row: index, makeIfNecessary: false) as? NSTableCellView else { continue }
                configure(cell, rows[index])
            }
        }
    }

    private func select(_ id: UUID?, revealing: Bool) {
        let index = id.flatMap { id in rows.firstIndex { $0.id == .request(id) } }
        guard table.selectedRow != index ?? -1 else { return }
        isSelecting = true
        table.selectRowIndexes(index.map { IndexSet(integer: $0) } ?? [], byExtendingSelection: false)
        isSelecting = false
        if revealing { revealSelection() }
    }

    private func revealSelection() {
        let index = table.selectedRow
        guard index >= 0, !table.rows(in: table.visibleRect).contains(index) else { return }
        table.scrollRowToVisible(index)
        // Not inside SwiftUI's update.
        DispatchQueue.main.async { [weak self] in self?.userScrolled() }
    }

    // MARK: Following

    /// The end of the list is in view.
    var isAtEnd: Bool {
        guard let last = rows.indices.last else { return true }
        return scrollView.contentView.documentVisibleRect.maxY >= table.rect(ofRow: last).maxY - Self.endTolerance
    }

    /// The user scrolled: away from the end stops following, back to it resumes.
    func userScrolled() {
        let atEnd = isAtEnd
        followsLatest = atEnd
        if model.followsLatest != atEnd { model.followsLatest = atEnd }
    }

    private func scrollToEnd(animated: Bool) {
        guard let last = rows.indices.last, table.numberOfRows > last else { return }
        let clip = scrollView.contentView
        let end = table.rect(ofRow: last).maxY
        let target = max(0, end - clip.bounds.height)
        let distance = target - clip.bounds.origin.y
        guard abs(distance) > 0.5 else { return }
        let near = abs(distance) <= style.rowHeight * 4
        if animated, near, table.window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: target))
            }
        } else {
            clip.setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: target))
        }
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: Keys

    /// ← and → fold and unfold the selected media file.
    func fold(_ expanded: Bool) -> Bool {
        guard let row = selectedRow else { return false }
        if row.media != nil {
            guard row.isExpanded != expanded else { return !expanded }
            model.toggleExpansion(of: row)
            return true
        }
        guard row.isPart, !expanded, let file = enclosingFile(of: table.selectedRow) else { return false }
        choose(file.entry.id)
        return true
    }

    private func enclosingFile(of index: Int) -> NetworkRequestRow? {
        guard rows.indices.contains(index) else { return nil }
        return rows[..<index].last { $0.request?.isPart == false }?.request
    }

    private var selectedRow: NetworkRequestRow? {
        rows.indices.contains(table.selectedRow) ? rows[table.selectedRow].request : nil
    }

    /// Selects a request here and in the model, at once.
    private func choose(_ id: UUID?) {
        selection = id
        if model.selection != id { model.selection = id }
        select(id, revealing: true)
    }

    func copySelectedURL() {
        if let row = selectedRow { Pasteboard.copy(row.entry.url) }
    }

    func clearSelection() -> Bool {
        guard model.selection != nil else { return false }
        choose(nil)
        return true
    }

    // MARK: Data source

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    // MARK: Delegate

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows.indices.contains(row) && rows[row].marks != nil }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows.indices.contains(row) && rows[row].request != nil }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        rows.indices.contains(row) && rows[row].marks != nil ? NetworkListStyle.markHeight : style.rowHeight
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: identifier, owner: nil) as? NetworkLogRowView ?? NetworkLogRowView()
        view.identifier = identifier
        if rows.indices.contains(row) { style(view, rows[row]) }
        return view
    }

    private func style(_ view: NetworkLogRowView, _ row: NetworkRow) {
        view.tone = NetworkLogRowView.Tone(row)
        view.isPart = row.request?.isPart ?? false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        let content = rows[row]
        guard let tableColumn else {
            guard let marks = content.marks else { return nil }
            let cell = reuse("marks") { NetworkHostedCell(identifier: $0, content: .marks(marks)) }
            configure(cell, content)
            return cell
        }
        guard let request = content.request, let column = NetworkListColumn(rawValue: tableColumn.identifier.rawValue) else { return nil }
        let cell = makeCell(column, request)
        configure(cell, content)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSelecting else { return }
        let id = selectedRow?.entry.id
        selection = id
        if model.selection != id { model.selection = id }
    }

    // MARK: Cells

    private func reuse<Cell: NSTableCellView>(_ name: String, make: (NSUserInterfaceItemIdentifier) -> Cell) -> Cell {
        let identifier = NSUserInterfaceItemIdentifier(name)
        return table.makeView(withIdentifier: identifier, owner: nil) as? Cell ?? make(identifier)
    }

    private func makeCell(_ column: NetworkListColumn, _ row: NetworkRequestRow) -> NSTableCellView {
        switch column {
        case .sequence:
            reuse(column.rawValue) {
                NetworkLeadCell(identifier: $0, body: NetworkTextCell(identifier: NSUserInterfaceItemIdentifier("sequence.text"), alignment: .right),
                                reservesDisclosure: true)
            }
        case .compact:
            reuse(column.rawValue) {
                NetworkLeadCell(identifier: $0, body: NetworkHostedCell(identifier: NSUserInterfaceItemIdentifier("compact.body"), content: .compact(row)),
                                reservesDisclosure: true)
            }
        case .category: reuse(column.rawValue) { NetworkHostedCell(identifier: $0, content: .category(row.entry.category)) }
        case .url: reuse(column.rawValue) { NetworkHostedCell(identifier: $0, content: .url(row)) }
        case .mode: reuse(column.rawValue) { NetworkHostedCell(identifier: $0, content: .mode(row.entry.delivery)) }
        case .time, .status, .duration: reuse(column.rawValue) { NetworkTextCell(identifier: $0, alignment: .right) }
        case .trigger: reuse(column.rawValue) { NetworkTextCell(identifier: $0) }
        }
    }

    private func configure(_ cell: NSTableCellView, _ content: NetworkRow) {
        if let marks = content.marks {
            (cell as? NetworkHostedCell)?.show(.marks(marks), help: marks.map(\.label).joined(separator: "\n"))
            return
        }
        guard let row = content.request, let column = cell.identifier.flatMap({ NetworkListColumn(rawValue: $0.rawValue) }) else { return }
        cell.alphaValue = row.isContext && column != .compact ? 0.6 : 1
        switch cell {
        case let cell as NetworkLeadCell:
            let id = row.entry.id
            cell.show(row) { [weak self] in self?.toggle(id) }
            (cell.body as? NetworkTextCell)?.show("\(row.entry.sequence)", color: .secondaryLabelColor, help: nil)
            (cell.body as? NetworkHostedCell)?.show(.compact(row), help: NetworkCells.help(row))
        case let cell as NetworkHostedCell:
            switch column {
            case .category: cell.show(.category(row.entry.category), help: NetworkPresentation.help(for: row.entry.category))
            case .mode: cell.show(.mode(row.entry.delivery), help: row.entry.note)
            default: cell.show(.url(row), help: row.entry.url)
            }
        case let cell as NetworkTextCell:
            showText(cell, column, row)
        default:
            break
        }
    }

    private func showText(_ cell: NetworkTextCell, _ column: NetworkListColumn, _ row: NetworkRequestRow) {
        let entry = row.entry
        switch column {
        case .time: cell.show(NetworkPresentation.elapsed(row.elapsed), color: .secondaryLabelColor, help: NetworkPresentation.exactElapsed(row.elapsed))
        case .trigger: cell.show(entry.trigger, color: .labelColor, help: entry.source)
        case .duration:
            cell.show(entry.state == .pending ? "…" : Format.duration(seconds: entry.duration), color: .secondaryLabelColor, help: nil)
        default:
            let status = NetworkCells.statusText(row)
            cell.show(status.text, color: status.color, help: NetworkPresentation.findings(row) ?? entry.note,
                      weight: row.findings.isAboutOutcome ? .semibold : .regular)
        }
    }

    private func toggle(_ id: UUID) {
        guard let row = rows.lazy.compactMap(\.request).first(where: { $0.entry.id == id }) else { return }
        model.toggleExpansion(of: row)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let index = table.clickedRow
        guard rows.indices.contains(index), let row = rows[index].request else { return }
        for action in NetworkCopyAction.actions(for: [row.entry], body: { [model] in model.monitor.requestBody(for: $0) }) {
            let item = NSMenuItem(title: action.title, action: action.text == nil ? nil : #selector(copyItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.text
            menu.addItem(item)
        }
        guard row.media != nil else { return }
        menu.addItem(.separator())
        let item = NSMenuItem(title: row.isExpanded ? "Fold Media Requests" : "Show Media Requests", action: #selector(toggleItem(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = row.entry.id
        menu.addItem(item)
    }

    @objc private func copyItem(_ item: NSMenuItem) {
        if let text = item.representedObject as? String { Pasteboard.copy(text) }
    }

    @objc private func toggleItem(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID { toggle(id) }
    }
}

/// Opaque: rows scrolled under a translucent header are noise above a live list.
final class NetworkLogHeaderView: NSTableHeaderView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        super.draw(dirtyRect)
    }
}

/// The table's keys: ← and → fold, ⌘C copies the URL, Escape deselects.
final class NetworkLogNSTableView: NSTableView {
    weak var controller: NetworkLogTableController?

    private enum Key {
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let escape: UInt16 = 53
    }

    override func keyDown(with event: NSEvent) {
        let handled = switch event.keyCode {
        case Key.left: controller?.fold(false) ?? false
        case Key.right: controller?.fold(true) ?? false
        case Key.escape: controller?.clearSelection() ?? false
        default: false
        }
        guard !handled else { return }
        super.keyDown(with: event)
        // Arrows, Page Up, Home: the selection may have scrolled the list.
        controller?.userScrolled()
    }

    @objc func copy(_ sender: Any?) {
        controller?.copySelectedURL()
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return selectedRow >= 0 }
        return super.validateUserInterfaceItem(item)
    }
}
