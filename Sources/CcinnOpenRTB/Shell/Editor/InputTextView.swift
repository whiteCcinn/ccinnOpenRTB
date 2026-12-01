import AppKit
import RTBKit

/// A selection of an editor's text, in the UTF-16 units AppKit counts.
struct EditorSelection: Equatable, Sendable {
    let range: NSRange

    init(_ range: NSRange) {
        self.range = range
    }

    /// `utf8`: a range of `text`'s UTF-8 bytes (clamped; an end inside a character is moved to its start).
    init(utf8: Range<Int>, in text: String) {
        var text = text
        let (location, length) = text.withUTF8 { bytes -> (Int, Int) in
            let lower = min(max(0, utf8.lowerBound), bytes.count)
            let upper = min(max(lower, utf8.upperBound), bytes.count)
            return (Self.utf16Count(bytes[..<lower]), Self.utf16Count(bytes[lower..<upper]))
        }
        self.init(NSRange(location: location, length: length))
    }

    /// One unit per character start, two for those beyond the BMP (four UTF-8 bytes).
    private static func utf16Count(_ bytes: Slice<UnsafeBufferPointer<UInt8>>) -> Int {
        var count = 0
        for byte in bytes {
            if byte & 0xC0 != 0x80 { count += 1 }
            if byte >= 0xF0 { count += 1 }
        }
        return count
    }
}

/// Where an editor puts its caret, once: an editor made later for the same request (its tab shown again) leaves the user's
/// selection alone.
@MainActor
final class EditorJump {
    let side: IssueTarget.Side
    let selection: EditorSelection
    private var isTaken = false

    init(_ selection: EditorSelection, side: IssueTarget.Side) {
        self.selection = selection
        self.side = side
    }

    /// Whether the caller is the one to perform it.
    func take() -> Bool {
        defer { isTaken = true }
        return !isTaken
    }

    /// Selects the range (as much of it as the text has), scrolls to it, points it out and gives the editor the keyboard.
    func show(in textView: NSTextView) {
        let length = (textView.string as NSString).length
        let location = min(selection.range.location, length)
        let range = NSRange(location: location, length: min(selection.range.length, length - location))
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        guard let window = textView.window else { return }
        window.makeFirstResponder(textView)
        if range.length > 0 { textView.showFindIndicator(for: range) }
    }
}

/// The editor's text view where files are taken: dropped or pasted files are handed over instead of their paths being
/// typed in. Everything else is NSTextView's.
final class InputTextView: NSTextView {
    var onFiles: (([URL]) -> Void)?

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        onFiles == nil ? super.acceptableDragTypes : super.acceptableDragTypes + [.fileURL]
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        takesFiles(sender) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        takesFiles(sender) ? .copy : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        takesFiles(sender) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let files = Self.files(on: sender.draggingPasteboard)
        guard let onFiles, !files.isEmpty else { return super.performDragOperation(sender) }
        onFiles(files)
        return true
    }

    override func paste(_ sender: Any?) {
        if !pasteFiles(from: .general) { super.paste(sender) }
    }

    /// Whether `pasteboard` held files (copied in the Finder) and they were taken.
    func pasteFiles(from pasteboard: NSPasteboard) -> Bool {
        let files = Self.files(on: pasteboard)
        guard let onFiles, !files.isEmpty else { return false }
        onFiles(files)
        return true
    }

    private func takesFiles(_ sender: any NSDraggingInfo) -> Bool {
        onFiles != nil && !Self.files(on: sender.draggingPasteboard).isEmpty
    }

    static func files(on pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }
}
