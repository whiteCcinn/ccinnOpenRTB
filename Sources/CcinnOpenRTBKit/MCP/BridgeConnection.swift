import Darwin
import Dispatch
import Foundation
import os
import RTBKit

/// One end of a connection between the app and a proxy: newline-delimited JSON, read off the main thread. Bounded: a message
/// longer than `AgentLimits.messageBytes` is refused, and a peer that does not read is disconnected.
public final class BridgeConnection: Sendable {
    public enum Event: Sendable, Hashable {
        case message(JSONValue)
        /// A line that is not JSON, or too long.
        case unreadable(String)
        /// The last event.
        case closed
    }

    private struct State {
        var isClosed = false
        var pendingBytes = 0
        var closesWhenSent = false
        var framer: LineFramer
    }

    /// Of the other end, as the system knows it.
    public let peerProcess: Int32?
    private let channel: DispatchIO
    private let queue: DispatchQueue
    private let state: OSAllocatedUnfairLock<State>
    private let onEvent: @Sendable (Event) -> Void
    private let outputLimit: Int
    private let lastWordsSeconds: Double

    /// Takes over `descriptor`; events come one at a time, from the connection's own queue, once `start` is called.
    public init(descriptor: Int32, messageLimit: Int = AgentLimits.messageBytes, outputLimit: Int = AgentLimits.pendingOutputBytes,
                lastWordsSeconds: Double = BridgeConnection.lastWordsSeconds, onEvent: @escaping @Sendable (Event) -> Void) {
        UnixSocket.prepare(descriptor)
        peerProcess = UnixSocket.peerProcess(of: descriptor)
        let queue = DispatchQueue(label: "io.github.whiteccinn.ccinnopenrtb.agents", qos: .userInitiated)
        self.queue = queue
        self.onEvent = onEvent
        self.outputLimit = outputLimit
        self.lastWordsSeconds = lastWordsSeconds
        state = OSAllocatedUnfairLock(initialState: State(framer: LineFramer(maxLineBytes: messageLimit)))
        channel = DispatchIO(type: .stream, fileDescriptor: descriptor, queue: queue) { _ in Darwin.close(descriptor) }
        channel.setLimit(lowWater: 1)
        channel.setLimit(highWater: 256 << 10)
    }

    public func start() {
        channel.read(offset: 0, length: Int.max, queue: queue) { [self] done, data, error in
            if let data, !data.isEmpty { received(Array(data)) }
            if done || error != 0 { closed() }
        }
    }

    public func send(_ message: JSONValue) {
        var bytes = Array(message.serialized().utf8)
        bytes.append(0x0A)
        let count = bytes.count
        let outcome = state.withLock { state -> Bool? in
            guard !state.isClosed else { return nil }
            guard state.pendingBytes + count <= outputLimit else { return false }
            state.pendingBytes += count
            return true
        }
        guard let outcome else { return }
        guard outcome else {
            // It does not read what it asks for.
            close()
            return
        }
        bytes.withUnsafeBytes { buffer in
            channel.write(offset: 0, data: DispatchData(bytes: buffer), queue: queue) { [weak self] done, _, error in
                guard let self else { return }
                let isOver = state.withLock { state in
                    if done { state.pendingBytes -= count }
                    return state.closesWhenSent && state.pendingBytes == 0
                }
                if error != 0 || isOver { self.close() }
            }
        }
    }

    /// How long a peer has to take what was sent to it before the connection closes anyway.
    public static let lastWordsSeconds = 5.0

    /// Closes it once what was sent is written, or the peer does not take it; `closed` follows.
    public func closeAfterSending() {
        let isOver = state.withLock { state in
            state.closesWhenSent = true
            return state.pendingBytes == 0
        }
        if isOver {
            close()
        } else {
            queue.asyncAfter(deadline: .now() + lastWordsSeconds) { self.close() }
        }
    }

    public func close() {
        channel.close(flags: .stop)
        queue.async { self.closed() }
    }

    private func received(_ bytes: [UInt8]) {
        let events = state.withLock { state in state.isClosed ? [] : state.framer.append(bytes) }
        for event in events {
            switch event {
            case let .line(line):
                do {
                    onEvent(.message(try JSONValue.parse(line)))
                } catch {
                    onEvent(.unreadable(error.description))
                }
            case .oversized:
                onEvent(.unreadable("a message of more than \(AgentLimits.messageBytes >> 20) MB"))
            }
        }
    }

    private func closed() {
        let isFirst = state.withLock { state in
            defer { state.isClosed = true }
            return !state.isClosed
        }
        guard isFirst else { return }
        channel.close(flags: .stop)
        onEvent(.closed)
    }
}

/// Accepts proxies on the socket.
public final class BridgeListener: Sendable {
    public enum Problem: Error, Sendable, Hashable, LocalizedError {
        case files(BridgeFiles.Problem)
        /// Another copy of the app listens.
        case taken
        case socket(String)

        public var errorDescription: String? {
            switch self {
            case let .files(problem): problem.errorDescription
            case .taken: "Another copy of \(AppInfo.productName) already lets agents connect; quit it, or use it."
            case let .socket(reason): "The agents' socket could not be opened: \(reason)"
            }
        }
    }

    private let files: BridgeFiles
    private let lock: FileLock
    private let source: any DispatchSourceRead
    private let queue: DispatchQueue

    /// - Parameters:
    ///   - allowsUser: whether a peer of this user id may connect (tests inject another).
    ///   - onAccept: a connected peer's descriptor, to be taken over.
    ///   - onRefused: a peer of another user was refused.
    public init(files: BridgeFiles, allowsUser: @escaping @Sendable (uid_t) -> Bool = { $0 == geteuid() },
                onRefused: @escaping @Sendable (uid_t?) -> Void = { _ in },
                onAccept: @escaping @Sendable (Int32) -> Void) throws(Problem) {
        do { try files.prepare() } catch { throw .files(error) }
        guard let lock = FileLock(files.listenerLock, isShared: false) else { throw .taken }
        // Holding the lock, whatever is at the path was left by a copy that is gone.
        unlink(files.socket.path)
        let descriptor: Int32
        do {
            descriptor = try UnixSocket.listen(at: files.socket.path)
        } catch {
            throw .socket("\(error.call): \(String(cString: strerror(error.code)))")
        }
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        self.files = files
        self.lock = lock
        let queue = DispatchQueue(label: "io.github.whiteccinn.ccinnopenrtb.agents.accept")
        self.queue = queue
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        self.source = source
        source.setEventHandler {
            // Every waiting peer; `EWOULDBLOCK` ends it.
            while true {
                let peer = accept(descriptor, nil, nil)
                guard peer >= 0 else { return }
                let user = UnixSocket.peerUser(of: peer)
                guard let user, allowsUser(user) else {
                    close(peer)
                    onRefused(user)
                    continue
                }
                // It inherits the listener's.
                _ = fcntl(peer, F_SETFL, 0)
                onAccept(peer)
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    /// Stops listening and removes the socket; connections stay until they are closed.
    public func stop() {
        guard !source.isCancelled else { return }
        unlink(files.socket.path)
        source.cancel()
    }

    deinit { stop() }
}
