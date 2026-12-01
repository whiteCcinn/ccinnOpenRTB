import SwiftUI

/// File ▸ Open… for the focused main window's Response editor.
struct InputCommands: Commands {
    @FocusedValue(\.adSession) private var session
    @FocusedValue(\.inputWorkspace) private var workspace

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open…") {
                if let session, let workspace { workspace.openFile(into: session) }
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(session == nil || workspace == nil)
        }
    }
}

extension FocusedValues {
    /// The editors of the focused main window (menu commands).
    @Entry var inputWorkspace: InputWorkspace?
}
