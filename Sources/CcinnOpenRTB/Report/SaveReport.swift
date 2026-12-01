import AppKit
import CcinnOpenRTBKit
import RTBKit
import SwiftUI
import UniformTypeIdentifiers

extension AdRecorder {
    /// What a report is made of, as it was when it was asked for.
    struct ReportDraft: Sendable {
        var report: SessionReport
        var withheld: WithheldIdentifiers
    }

    /// Reads what is on the device, then asks where the report goes and whether the request's identifiers stay in: a render
    /// meanwhile is not in it.
    func saveReport() {
        Task {
            let draft = await reportDraft()
            askWhere(draft)
        }
    }

    private func askWhere(_ draft: ReportDraft) {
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
                Task { await self.write(draft, to: file, includesIdentifiers: includes) }
            }
        }
    }

    /// The picture, the explanation and the timeline of one render: read again when another one began in between; without
    /// the picture when they keep coming.
    func reportDraft() async -> ReportDraft {
        let explanation = AdExplanationModel()
        var picture: Data?
        for _ in 0..<5 {
            let generation = session.generation
            // Without a picture the report is still one.
            picture = try? await still()
            await explanation.refresh(session)
            if generation == session.generation { break }
            picture = nil
        }
        return ReportDraft(report: SessionReportSource.draft(of: session, explanation: explanation.explanation, picture: picture),
                           withheld: SessionReportSource.withheld(of: session))
    }

    func write(_ draft: ReportDraft, to file: URL, includesIdentifiers: Bool) async {
        do {
            let html = await Task.detached(priority: .userInitiated) {
                SessionReportHTML.document(includesIdentifiers ? draft.report : draft.withheld.replaced(in: draft.report))
            }.value
            try Data(html.utf8).write(to: file, options: .atomic)
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } catch {
            problem = "The report was not written: \(error.localizedDescription)"
        }
    }
}
