import AppKit
import SwiftUI

/// Shortcuts on keys that move the caret. A menu takes its key equivalents before the text view being edited sees them, so
/// such a shortcut is one the text system does not use, and does nothing while text is being edited.
enum CaretShortcut {
    /// Not ⌘→, which is "end of the line" in every editor.
    static let rotate = KeyboardShortcut(.rightArrow, modifiers: [.command, .option])
}

@MainActor
enum TextEditingKeys {
    /// The menu item was chosen by its key while a text view (a text field's editor too) is being edited.
    static func claim(_ event: NSEvent? = NSApp?.currentEvent, firstResponder: NSResponder? = NSApp?.keyWindow?.firstResponder) -> Bool {
        guard event?.type == .keyDown else { return false }
        return (firstResponder as? NSTextView)?.isEditable == true
    }
}
