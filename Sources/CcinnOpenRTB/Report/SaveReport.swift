import AppKit
import CcinnOpenRTBKit
import RTBKit
import SwiftUI
import UniformTypeIdentifiers

extension AdRecorder {
    /// Asks where, and whether the request's identifiers stay in, then writes the report of what is on the device.
    func saveReport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "Ad report.html"
        panel.message = "One page with the device, the timeline, the issues and the requests. Nothing is uploaded."
        let identifiers = NSButton(checkboxWithTitle: "Include the bid request's identifiers (device, user, address, location, consent)", target: nil, action: nil)
        identifiers.state = .off
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 44))
        identifiers.frame = NSRect(x: 16, y: 12, width: 488, height: 20)
        box.addSubview(identifiers)
        panel.accessoryView = box
        panel.begin { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let file = panel.url, let self else { return }
                let includes = identifiers.state == .on
                Task { await self.writeReport(to: file, includesIdentifiers: includes) }
            }
        }
    }

    func writeReport(to file: URL, includesIdentifiers: Bool) async {
        // Without a picture the report is still one.
        let picture = try? await still()
        let explanation = AdExplanationModel()
        await explanation.refresh(session)
        let report = SessionReportSource.report(of: session, explanation: explanation.explanation, picture: picture,
                                                includesIdentifiers: includesIdentifiers)
        do {
            let html = await Task.detached(priority: .userInitiated) { SessionReportHTML.document(report) }.value
            try Data(html.utf8).write(to: file, options: .atomic)
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } catch {
            problem = "The report was not written: \(error.localizedDescription)"
        }
    }
}
