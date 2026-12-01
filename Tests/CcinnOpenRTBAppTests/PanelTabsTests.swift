import AppKit
import CcinnOpenRTBKit
import Foundation
import RTBKit
import SwiftUI
import Testing
@testable import CcinnOpenRTB

/// The panel's tabs at the widths a panel has, and the keys of the menus against the text being edited.
@MainActor
@Suite("Panel tabs", .serialized)
struct PanelTabsTests {
    /// `MainView` gives the panel no less than 420 pt; its tab bar has 12 pt on each side.
    private static let narrowest: CGFloat = 420 - 24

    private func width(_ metrics: InputPanelTabMetrics) -> CGFloat {
        NSHostingController(rootView: InputPanelTabRow(tab: .constant(.response), metrics: metrics).fixedSize())
            .sizeThatFits(in: CGSize(width: 10_000, height: 100)).width
    }

    /// All eight, by name, at the minimum width.
    @Test func everyTabIsNamedInTheNarrowestPanel() throws {
        let named = InputPanelTabMetrics.all.filter { !$0.showsSymbols }
        let smallest = try #require(named.last)
        #expect(width(smallest) <= Self.narrowest, "\(width(smallest)) pt")
        // The usual width (560 pt) has the comfortable size.
        #expect(width(named[0]) <= 560 - 24, "\(width(named[0])) pt")
        let widths = InputPanelTabMetrics.all.map(width)
        #expect(widths == widths.sorted(by: >), "each is narrower than the one before: \(widths)")
        #expect((widths.last ?? .infinity) < 240)
    }

    /// A click on a tab shows it, at every size the bar has.
    @Test(arguments: [560.0, 400.0, 240.0])
    func aClickShowsTheTab(barWidth: Double) async {
        final class Shown { var tab = InputPanel.Tab.response }
        let shown = Shown()
        let binding = Binding(get: { shown.tab }, set: { shown.tab = $0 })
        let window = ClickWindow(InputPanelTabBar(tab: binding), size: CGSize(width: barWidth, height: 40))
        defer { window.close() }
        await click(window, x: 16) { shown.tab == .client }
        #expect(shown.tab == .client)
        // The row is at the leading edge: its last tab ends where the row does.
        let row = InputPanelTabMetrics.all.map(width).first { $0 <= barWidth } ?? 0
        await click(window, x: row - 12) { shown.tab == .log }
        #expect(shown.tab == .log)
    }

    /// A press the runner stalled on may be no click (`ClickWindow.certainTap`): sent again until something came of it.
    private func click(_ window: ClickWindow, x: CGFloat, until happened: () -> Bool) async {
        for _ in 0..<40 {
            let took = window.click(x: x, y: 20)
            let isCertain = took < ClickWindow.certainTap
            if await Wait.until(timeout: isCertain ? .seconds(60) : .milliseconds(500), happened) || isCertain { return }
        }
    }

    @Test func theKeysAreTheTabsPlaces() {
        #expect(InputPanel.Tab.allCases.compactMap(\.shortcut).count == InputPanel.Tab.allCases.count)
        for (index, tab) in InputPanel.Tab.allCases.enumerated() {
            #expect(tab.shortcut == KeyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command), "\(tab)")
            #expect(tab.hint == "\(tab.rawValue) (⌘\(index + 1))")
            #expect(NSImage(systemSymbolName: tab.systemImage, accessibilityDescription: nil) != nil, "\(tab.systemImage)")
        }
        #expect(Set(InputPanel.Tab.allCases.map(\.systemImage)).count == InputPanel.Tab.allCases.count)
    }
}

/// A menu takes its key equivalents before the text view being edited sees them.
@MainActor
@Suite("Menu keys and text", .serialized)
struct TextEditingKeysTests {
    /// What the text system makes of a key.
    private final class RecordingTextView: NSTextView {
        private(set) var commands: [Selector] = []
        override func doCommand(by selector: Selector) { commands.append(selector) }
    }

    private func event(_ shortcut: KeyboardShortcut, type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        var flags: NSEvent.ModifierFlags = []
        if shortcut.modifiers.contains(.command) { flags.insert(.command) }
        if shortcut.modifiers.contains(.option) { flags.insert(.option) }
        if shortcut.modifiers.contains(.shift) { flags.insert(.shift) }
        if shortcut.modifiers.contains(.control) { flags.insert(.control) }
        let arrows: [Character: UInt16] = ["\u{F702}": 123, "\u{F703}": 124, "\u{F701}": 125, "\u{F700}": 126]
        let key = shortcut.key.character
        if arrows[key] != nil { flags.formUnion([.function, .numericPad]) }
        return try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                             characters: String(key), charactersIgnoringModifiers: String(key), isARepeat: false, keyCode: arrows[key] ?? 0))
    }

    private func commands(_ shortcut: KeyboardShortcut) throws -> [String] {
        let text = RecordingTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        text.string = "one two three"
        text.interpretKeyEvents([try event(shortcut)])
        return text.commands.map { NSStringFromSelector($0) }.filter { $0 != "noop:" }
    }

    @Test func noShortcutIsAKeyTheTextSystemUses() throws {
        // The control: ⌘→ is "end of the line", which Rotate took.
        #expect(try commands(KeyboardShortcut(.rightArrow, modifiers: .command)) == ["moveToRightEndOfLine:"])
        #expect(try commands(KeyboardShortcut(.rightArrow, modifiers: .option)) == ["moveWordRight:"])
        let shortcuts = InputPanel.Tab.allCases.compactMap(\.shortcut) + [CaretShortcut.rotate]
            + [("r", EventModifiers.command), ("r", [.command, .shift]), ("+", .command), ("-", .command), ("0", .command), ("m", [.command, .shift])]
            .map { KeyboardShortcut(KeyEquivalent($0.0), modifiers: $0.1) }
        for shortcut in shortcuts {
            #expect(try commands(shortcut).isEmpty, "\(shortcut.modifiers) \(shortcut.key.character) is the text's")
        }
    }

    @Test func aKeyPressedWhileTextIsEditedIsTheTexts() throws {
        let key = try event(CaretShortcut.rotate)
        let editor = NSTextView(frame: .zero)
        #expect(TextEditingKeys.claim(key, firstResponder: editor))
        // Chosen with the mouse, or with nothing being edited, the command is the menu's.
        let click = NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
                                       clickCount: 1, pressure: 0)
        #expect(!TextEditingKeys.claim(click, firstResponder: editor) && !TextEditingKeys.claim(nil, firstResponder: editor))
        #expect(!TextEditingKeys.claim(key, firstResponder: NSView()) && !TextEditingKeys.claim(key, firstResponder: nil))
        editor.isEditable = false
        #expect(!TextEditingKeys.claim(key, firstResponder: editor), "a text that is only read takes no key")
    }
}
