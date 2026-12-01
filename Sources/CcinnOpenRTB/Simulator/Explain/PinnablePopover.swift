import AppKit
import SwiftUI

/// A popover under the view it is the background of. Unpinned, a click elsewhere closes it (SwiftUI's always does); pinned,
/// only the user's own Close does, and it can be dragged off into a window.
struct PinnablePopover<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let isPinned: Bool
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> NSView { NSView() }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateNSView(_ anchor: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.isPresented = $isPresented
        coordinator.isPinned = isPinned
        if isPresented {
            coordinator.show(AnyView(content()), from: anchor)
        } else {
            coordinator.close()
        }
    }

    static func dismantleNSView(_ anchor: NSView, coordinator: Coordinator) {
        coordinator.close()
    }

    static func behavior(isPinned: Bool) -> NSPopover.Behavior { isPinned ? .applicationDefined : .transient }

    @MainActor
    final class Coordinator: NSObject, NSPopoverDelegate {
        var isPresented: Binding<Bool>?
        var isPinned = false {
            didSet { popover?.behavior = PinnablePopover.behavior(isPinned: isPinned) }
        }
        private(set) var popover: NSPopover?
        private var hosting: NSHostingController<AnyView>?
        private weak var anchor: NSView?

        func show(_ content: AnyView, from anchor: NSView) {
            if let hosting {
                hosting.rootView = content
                return
            }
            guard anchor.window != nil else { return }
            let controller = NSHostingController(rootView: content)
            controller.sizingOptions = [.preferredContentSize]
            let shown = NSPopover()
            shown.contentViewController = controller
            shown.behavior = PinnablePopover.behavior(isPinned: isPinned)
            shown.delegate = self
            hosting = controller
            popover = shown
            self.anchor = anchor
            shown.show(relativeTo: .zero, of: anchor, preferredEdge: .maxY)
        }

        func close() {
            guard let popover else { return }
            self.popover = nil
            hosting = nil
            popover.close()
        }

        /// A press on what opened it is that control's: closing here first would have it open the popover again.
        func popoverShouldClose(_ popover: NSPopover) -> Bool {
            guard let anchor, let event = NSApp.currentEvent, event.type == .leftMouseDown, event.window === anchor.window else { return true }
            return !anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil))
        }

        func popoverShouldDetach(_ popover: NSPopover) -> Bool { isPinned }

        func popoverDidClose(_ notification: Notification) {
            guard let closed = notification.object as? NSPopover, closed === popover else { return }
            popover = nil
            hosting = nil
            isPresented?.wrappedValue = false
        }
    }
}
