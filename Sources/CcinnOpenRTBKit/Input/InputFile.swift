import Foundation

/// Reads a text file the user opened or dropped: one regular file on this Mac, of a kind the simulator reads, at most
/// `maximumBytes` — and says why when it does not. It never follows a URL to the network.
public enum InputFile {
    /// Enough for any bid response; more is a log file to cut the line out of.
    public static let maximumBytes = 10 << 20
    /// What the app opens, by file name extension.
    public static let fileExtensions = ["json", "xml", "vast", "html", "htm", "txt", "log"]

    public enum Failure: Error, Equatable, Sendable, LocalizedError {
        case notAFile(name: String)
        case unsupported(name: String)
        case tooLarge(name: String, bytes: Int)
        case notText(name: String)
        case empty(name: String)
        case unreadable(name: String, reason: String)

        public var errorDescription: String? {
            switch self {
            case let .notAFile(name): "“\(name)” is not a file on this Mac."
            case let .unsupported(name): "“\(name)” is not a kind that opens here: JSON, XML (VAST), HTML, or a text or log file."
            case let .tooLarge(name, bytes):
                "“\(name)” is too large (\(Self.megabytes(bytes))): at most \(Self.megabytes(InputFile.maximumBytes)) opens. Cut out the response and paste it."
            case let .notText(name): "“\(name)” is not a text file."
            case let .empty(name): "“\(name)” is empty."
            case let .unreadable(name, reason): "“\(name)” could not be read: \(reason)"
            }
        }

        /// One decimal, whatever the user's locale ("10.0 MB").
        private static func megabytes(_ bytes: Int) -> String {
            String(format: "%.1f MB", locale: Locale(identifier: "en_US_POSIX"), Double(bytes) / Double(1 << 20))
        }
    }

    public static func read(_ url: URL) throws(Failure) -> String {
        let name = url.lastPathComponent
        guard url.isFileURL else { throw .notAFile(name: name) }
        guard fileExtensions.contains(url.pathExtension.lowercased()) else { throw .unsupported(name: name) }
        let file = url.resolvingSymlinksInPath()
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        // Not a directory, and not a device or a pipe, which would never end.
        guard let values, values.isRegularFile == true else { throw .notAFile(name: name) }
        if let size = values.fileSize, size > maximumBytes { throw .tooLarge(name: name, bytes: size) }
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        } catch {
            throw .unreadable(name: name, reason: error.localizedDescription)
        }
        guard data.count <= maximumBytes else { throw .tooLarge(name: name, bytes: data.count) }
        guard !data.isEmpty else { throw .empty(name: name) }
        guard isText(data) else { throw .notText(name: name) }
        return TextDecoding.string(from: data)
    }

    /// Text has no NUL byte, unless it is UTF-16 with a byte order mark.
    private static func isText(_ data: Data) -> Bool {
        let start = [UInt8](data.prefix(2))
        if start == [0xFF, 0xFE] || start == [0xFE, 0xFF] { return true }
        return !data.contains(0)
    }
}
