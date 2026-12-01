import AppKit
import CcinnOpenRTBKit
import Foundation
import Observation
import RTBKit
import UniformTypeIdentifiers

/// One main window's editors as a place to work in: the caret goes where an issue is, files are opened into them, and
/// the panel shows the tab that has them. What the texts mean stays in `AdSession`.
@MainActor
@Observable
final class InputWorkspace {
    enum IssueScopeChoice: String, CaseIterable, Identifiable {
        case thisBid = "This Bid"
        case all = "All"

        var id: String { rawValue }
    }

    /// An editor was filled from elsewhere (a file): the panel shows its tab.
    struct Reveal: Equatable {
        let id: Int
        let side: IssueTarget.Side
    }

    /// What the last file, or the last issue that is in neither editor, has to say, while the response is the text it was
    /// said about.
    struct Message: Equatable {
        var text: String
        var isProblem: Bool
        fileprivate var response: String
    }

    /// Where the caret goes; the panel shows that editor's tab.
    private(set) var jump: EditorJump?
    private(set) var reveal: Reveal?
    private var lastMessage: Message?
    var issueScope: IssueScopeChoice = .all
    @ObservationIgnored private var sequence = 0
    @ObservationIgnored private var work: Task<Void, Never>?

    /// The jump, for the editor it is in.
    func jump(for side: IssueTarget.Side) -> EditorJump? {
        jump?.side == side ? jump : nil
    }

    // MARK: Issues

    /// Puts the caret where `issue` is, or says that it is in neither editor.
    func show(_ issue: ValidationIssue, in session: AdSession) {
        locate(in: session) { parsed, response, request, rendered in
            IssueLocator.target(of: issue, in: parsed, response: response, request: request, rendered: rendered)
        }
    }

    /// Puts the caret at something found in the response text.
    func show(_ position: TextPosition, in session: AdSession) {
        locate(in: session) { _, _, _, _ in IssueTarget(side: .response, range: position.offset..<position.offset, isExact: true) }
    }

    private func locate(in session: AdSession,
                        _ find: @escaping @Sendable (ParsedInput, _ response: String, _ request: String, AdCandidate?) -> IssueTarget?) {
        let parsed = session.parsed
        let response = session.responseText
        let request = session.requestText
        let rendered = session.slotCandidate
        work?.cancel()
        work = Task { [weak self, weak session] in
            let found = await Task.detached(priority: .userInitiated) { () -> (IssueTarget, EditorSelection)? in
                guard let target = find(parsed, response, request, rendered) else { return nil }
                return (target, EditorSelection(utf8: target.range, in: target.side == .request ? request : response))
            }.value
            guard let self, let session, !Task.isCancelled else { return }
            guard let (target, selection) = found else {
                say("This issue is in a document the editors do not hold.", isProblem: false, in: session)
                return
            }
            // An edit meanwhile moved it.
            guard target.side == .request ? session.requestText == request : session.responseText == response else { return }
            jump = EditorJump(selection, side: target.side)
            reveal(target.side)
        }
    }

    // MARK: Files

    /// File ▸ Open…, the Open… buttons: a file into the Response editor.
    func openFile(into session: AdSession) {
        let panel = NSOpenPanel()
        panel.title = "Open a Bid Response"
        panel.message = "A bid response, Native JSON, VAST, HTML — or a log line holding one. Nothing is rendered until you say so."
        panel.allowedContentTypes = Self.contentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open([url], into: .response, of: session)
    }

    static let contentTypes: [UTType] = InputFile.fileExtensions.compactMap { UTType(filenameExtension: $0) }

    /// Reads the first of `urls` (off the main actor) into an editor, replacing its text — undoable there. A file that
    /// cannot be read changes nothing and says why.
    func open(_ urls: [URL], into side: IssueTarget.Side, of session: AdSession) {
        guard let url = urls.first else { return }
        let replaced = side == .request ? session.requestText : session.responseText
        work?.cancel()
        work = Task { [weak self, weak session] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, InputFile.Failure> in
                do throws(InputFile.Failure) {
                    return .success(try InputFile.read(url))
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, let session, !Task.isCancelled else { return }
            switch result {
            case let .failure(failure):
                say(failure.localizedDescription, isProblem: true, in: session)
            case let .success(text):
                // Typed over while the file was read: what the user wrote stays.
                guard (side == .request ? session.requestText : session.responseText) == replaced else { return }
                if side == .request { session.requestText = text } else { session.responseText = text }
                let others = urls.count > 1 ? " One file opens at a time; the others were left." : ""
                say("Opened “\(url.lastPathComponent)” (\(InspectorTree.byteCount(text)))." + others, isProblem: urls.count > 1, in: session)
            }
            reveal(side)
        }
    }

    private func reveal(_ side: IssueTarget.Side) {
        sequence &+= 1
        reveal = Reveal(id: sequence, side: side)
    }

    // MARK: Message

    func message(in session: AdSession) -> Message? {
        lastMessage.flatMap { $0.response == session.responseText ? $0 : nil }
    }

    func dismissMessage() {
        lastMessage = nil
    }

    private func say(_ text: String, isProblem: Bool, in session: AdSession) {
        lastMessage = Message(text: text, isProblem: isProblem, response: session.responseText)
    }
}
