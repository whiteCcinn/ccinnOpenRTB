import Darwin
import Foundation

/// The folder one run of a command gets: an empty one to work in, and one beside it for what the command must read from a
/// file. The app makes it, owns it alone (0700), and removes it.
///
/// The folders are numbered and used again rather than named at random: a command that remembers the folders it ran in
/// remembers a handful, not one per question. A folder in use is locked; the lock ends with the app, so what a killed app
/// left behind is recognised (`sweep`) and removed.
public final class CLIWorkspace: @unchecked Sendable {
    static let maxFolders = 16

    /// `<temporary directory>/CcinnOpenRTB-Assistant`.
    public static var defaultRoot: URL {
        FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("CcinnOpenRTB-Assistant", isDirectory: true)
    }

    /// Empty, and where the command starts.
    public let workingDirectory: URL
    private let folder: URL
    private let support: URL
    private let lock = NSLock()
    private var descriptor: Int32

    private init(folder: URL, descriptor: Int32) throws {
        self.folder = folder
        self.descriptor = descriptor
        workingDirectory = folder.appendingPathComponent("empty", isDirectory: true)
        support = folder.appendingPathComponent("support", isDirectory: true)
        try Self.empty(folder)
        for directory in [workingDirectory, support] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
    }

    deinit { remove() }

    /// A folder nobody uses.
    public static func make(in root: URL = defaultRoot) throws -> CLIWorkspace {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard isOwnDirectory(root.path) else { throw CocoaError(.fileWriteNoPermission) }
        for number in 0..<maxFolders {
            let folder = root.appendingPathComponent("run-\(number)", isDirectory: true)
            if mkdir(folder.path, 0o700) != 0, errno != EEXIST { continue }
            guard let descriptor = claim(folder) else { continue }
            return try CLIWorkspace(folder: folder, descriptor: descriptor)
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Writes a file the command reads (its instructions), outside its working directory.
    public func write(_ text: String, named name: String) throws -> URL {
        let file = support.appendingPathComponent(name)
        try Data(text.utf8).write(to: file, options: [.withoutOverwriting])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return file
    }

    /// Removes the folder and everything the command left in it.
    public func remove() {
        lock.withLock {
            guard descriptor >= 0 else { return }
            try? FileManager.default.removeItem(at: folder)
            _ = close(descriptor)
            descriptor = -1
        }
    }

    /// Removes what runs of an app that is gone left behind. Folders in use stay. Returns how many went.
    @discardableResult
    public static func sweep(_ root: URL = defaultRoot) -> Int {
        guard isOwnDirectory(root.path),
              let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return 0 }
        var removed = 0
        for name in names where name.hasPrefix("run-") {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            guard let descriptor = claim(folder) else { continue }
            if (try? FileManager.default.removeItem(at: folder)) != nil { removed += 1 }
            _ = close(descriptor)
        }
        // Only when nothing is left in it.
        _ = rmdir(root.path)
        return removed
    }

    /// Locks `folder`, a directory of the user's own and not a link; `nil`: it is in use, or not that.
    private static func claim(_ folder: URL) -> Int32? {
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        var held = stat(), named = stat()
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0, fstat(descriptor, &held) == 0, held.st_uid == getuid(),
              // The one that was locked is still the one of that name.
              lstat(folder.path, &named) == 0, named.st_ino == held.st_ino, named.st_dev == held.st_dev else {
            _ = close(descriptor)
            return nil
        }
        return descriptor
    }

    private static func isOwnDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid()
    }

    private static func empty(_ folder: URL) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
