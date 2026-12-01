import Darwin
import Foundation

/// Where the app and the agents' proxies meet: a directory only the user may enter, with the socket and two lock files.
///
/// - `app.lock` is held (shared) by every running copy of the app, so a proxy can tell "not running" from "turned off".
/// - `listener.lock` is held (exclusively) by the copy that listens: a socket file without its holder is stale.
public struct BridgeFiles: Sendable, Hashable {
    public enum Problem: Error, Sendable, Hashable, LocalizedError {
        case pathTooLong(String)
        case directory(String)

        public var errorDescription: String? {
            switch self {
            case let .pathTooLong(path): "The socket's path is too long for macOS (\(path.utf8.count) bytes, at most \(UnixSocket.maxPathBytes)): \(path)"
            case let .directory(reason): reason
            }
        }
    }

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public var socket: URL { directory.appendingPathComponent("agents.sock") }
    public var appLock: URL { directory.appendingPathComponent("app.lock") }
    public var listenerLock: URL { directory.appendingPathComponent("listener.lock") }

    /// `~/Library/Application Support/CcinnOpenRTB/Agents`; with a home whose path leaves no room for a socket's, the user's
    /// own temporary directory, as the app and the proxy both find it.
    public static var standard: BridgeFiles {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return standard(support: support, temporary: userTemporaryDirectory)
    }

    static func standard(support: URL, temporary: URL?) -> BridgeFiles {
        let preferred = BridgeFiles(directory: support.appendingPathComponent("CcinnOpenRTB", isDirectory: true).appendingPathComponent("Agents", isDirectory: true))
        guard preferred.socket.path.utf8.count > UnixSocket.maxPathBytes, let temporary else { return preferred }
        return BridgeFiles(directory: temporary.appendingPathComponent("CcinnOpenRTB-Agents", isDirectory: true))
    }

    /// `confstr(_CS_DARWIN_USER_TEMP_DIR)`: 0700, whatever `TMPDIR` says.
    private static var userTemporaryDirectory: URL? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        guard length > 1, length <= buffer.count else { return nil }
        let path = String(decoding: buffer.prefix(length - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Makes the directory, readable by the user alone.
    public func prepare() throws(Problem) {
        guard socket.path.utf8.count <= UnixSocket.maxPathBytes else { throw .pathTooLong(socket.path) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw .directory("The folder for the agents' socket could not be made: \(error.localizedDescription)")
        }
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw .directory("\(directory.path) is not a folder.") }
        guard info.st_uid == geteuid() else { throw .directory("\(directory.path) belongs to another user.") }
        // It existed already, with other permissions.
        if info.st_mode & 0o777 != 0o700, chmod(directory.path, 0o700) != 0 { throw .directory("\(directory.path) could not be made private.") }
    }

    /// Whether a copy of the app runs: it holds `app.lock`. Never creates anything.
    public var isAppRunning: Bool {
        let descriptor = open(appLock.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) != 0 else { return false }
        return errno == EWOULDBLOCK
    }
}

/// A lock file held until it is released (or the process ends).
public final class FileLock: Sendable {
    private let descriptor: Int32

    /// `nil`: it cannot be opened, or is held otherwise.
    public init?(_ url: URL, isShared: Bool) {
        let descriptor = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, (isShared ? LOCK_SH : LOCK_EX) | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }
}

/// Unix-domain stream sockets (POSIX).
enum UnixSocket {
    struct Failure: Error, Sendable, Hashable {
        var call: String
        var code: Int32
    }

    /// `sun_path` holds a NUL too.
    static let maxPathBytes = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1

    static func listen(at path: String, backlog: Int32 = 64) throws(Failure) -> Int32 {
        let descriptor = try open()
        var problem = withAddress(path) { bind(descriptor, $0, $1) }.map { Failure(call: "bind", code: $0) }
        if problem == nil, chmod(path, 0o600) != 0 { problem = Failure(call: "chmod", code: errno) }
        if problem == nil, Darwin.listen(descriptor, backlog) != 0 { problem = Failure(call: "listen", code: errno) }
        guard let problem else { return descriptor }
        close(descriptor)
        throw problem
    }

    static func connect(to path: String) throws(Failure) -> Int32 {
        let descriptor = try open()
        guard let code = withAddress(path, { Darwin.connect(descriptor, $0, $1) }) else { return descriptor }
        close(descriptor)
        throw Failure(call: "connect", code: code)
    }

    /// The user of the other end.
    static func peerUser(of descriptor: Int32) -> uid_t? {
        var user = uid_t(), group = gid_t()
        return getpeereid(descriptor, &user, &group) == 0 ? user : nil
    }

    /// The process of the other end, as the system knows it.
    static func peerProcess(of descriptor: Int32) -> pid_t? {
        var process = pid_t()
        var length = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &process, &length) == 0 && process > 0 ? process : nil
    }

    /// A peer that is gone is an error, never a signal; nothing is inherited by child processes.
    static func prepare(_ descriptor: Int32) {
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
    }

    private static func open() throws(Failure) -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw Failure(call: "socket", code: errno) }
        prepare(descriptor)
        return descriptor
    }

    /// - Returns: the error `body` ended with; `nil`: none.
    private static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32? {
        let bytes = Array(path.utf8)
        guard bytes.count <= maxPathBytes, !bytes.contains(0) else { return ENAMETOOLONG }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                body(address, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 ? nil : errno
            }
        }
    }
}
