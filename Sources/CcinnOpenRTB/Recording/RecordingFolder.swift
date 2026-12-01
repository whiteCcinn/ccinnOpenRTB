import Foundation

/// The folder unsaved recordings are kept in: one per running app, removed when it quits; what an app that did not quit
/// cleanly left behind is removed at the next launch.
struct RecordingFolder: Sendable {
    /// Recording stops at less; it does not start below twice this.
    static let reservedSpace: Int64 = 250 * 1024 * 1024

    static let app = RecordingFolder(root: FileManager.default.temporaryDirectory.appendingPathComponent("CcinnOpenRTB-Recordings", isDirectory: true),
                                     process: ProcessInfo.processInfo.processIdentifier)

    let root: URL
    /// This app's own folder in `root`.
    let folder: URL

    init(root: URL, process: Int32) {
        self.root = root
        folder = root.appendingPathComponent(String(process), isDirectory: true)
    }

    /// A new file's place; the folder is made when needed, readable by the user only.
    func file(named name: String, extension type: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return Self.free(folder.appendingPathComponent(Self.fileName(name)).appendingPathExtension(type))
    }

    /// `file`, or the same with a number, that neither a file nor a movie in the making has.
    static func free(_ file: URL) -> URL {
        func isTaken(_ url: URL) -> Bool {
            [url, workspace(of: url)].contains { FileManager.default.fileExists(atPath: $0.path) }
        }
        func numbered(_ number: String) -> URL {
            file.deletingLastPathComponent()
                .appendingPathComponent("\(file.deletingPathExtension().lastPathComponent) \(number)").appendingPathExtension(file.pathExtension)
        }
        guard isTaken(file) else { return file }
        return (2..<1_000).lazy.map { numbered(String($0)) }.first { !isTaken($0) } ?? numbered(UUID().uuidString)
    }

    /// Where a movie is while it is written.
    static func workspace(of file: URL) -> URL {
        file.deletingPathExtension().appendingPathExtension("partial")
    }

    /// Removes what apps that no longer run left, and what an earlier process with this one's number left.
    func cleanAtLaunch(isRunning: (Int32) -> Bool = Self.isRunning) {
        let contents = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for url in contents {
            guard let process = Int32(url.lastPathComponent), url != folder, isRunning(process) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
        }
    }

    func cleanAtQuit() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// `nil` when the volume does not say.
    func freeSpace() -> Int64? {
        let values = try? root.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// Any process of that number: a file of a running app is never removed, at worst one more launch later.
    static func isRunning(_ process: Int32) -> Bool {
        process > 0 && (kill(process, 0) == 0 || errno == EPERM)
    }

    /// Letters, digits, spaces and a few signs: a name from a bid never becomes a path.
    static func fileName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " .-_()+"))
        let kept = String(String.UnicodeScalarView(name.unicodeScalars.map { allowed.contains($0) ? $0 : "-" }))
        let trimmed = kept.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        return trimmed.isEmpty ? "Recording" : String(trimmed.prefix(80))
    }
}
