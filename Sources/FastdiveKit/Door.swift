import CFastdive
import Darwin
import Foundation

/// What a coding agent tells about itself, in the words of the engine. See `core/src/helper.rt`.
public struct Told: Decodable, Sendable {
    /// "ask", "start", "work", "waits", "ran", "done", "failed", "stopped" or "gone".
    public let kind: String
    public let session: String
    /// "Claude Code in checkout"
    public let who: String
    public let text, title, detail, about, aloud, mark: String?
    public let grave, busy: Bool?

    public init?(agent: String, from: String, json: Data) {
        let (agent, from, json, room) = (Array(agent.utf8), Array(from.utf8), [UInt8](json), 1 << 15)
        var out = [UInt8](repeating: 0, count: room)
        let count = fd_helper(agent, agent.count, from, from.count, json, json.count, &out, room)
        guard count > 0, let told = try? JSONDecoder().decode(Told.self, from: Data(out[..<count])) else { return nil }
        self = told
    }
}

/// The hook of an agent that came in through the door. If it asks, it waits until `answer`.
@MainActor
public final class Visit {
    public let told: Told
    public let agent: String
    /// The process of the agent.
    public let pid: pid_t
    public let asks: Bool
    /// The hook went away before there was an answer.
    public var onGone: (() -> Void)?
    private let fd: Int32
    private var source: DispatchSourceRead?

    fileprivate init(_ fd: Int32, told: Told, agent: String, pid: pid_t, asks: Bool) {
        (self.fd, self.told, self.agent, self.pid, self.asks) = (fd, told, agent, pid, asks)
        // A hook that waits says nothing more, so this is its end.
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.source != nil else { return }
                self.answer(nil)
                self.onGone?()
            }
        }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        self.source = source
    }

    /// Only a clear yes or no goes to the agent. With nil it asks the person by itself.
    public func answer(_ yes: Bool?) {
        guard let source else { return }
        if asks, let yes {
            let word = yes ? "allow\n" : "deny\n"
            _ = word.withCString { write(fd, $0, strlen($0)) }
        }
        self.source = nil
        source.cancel()
    }
}

/// The socket on this Mac where the hooks of coding agents come in. It is for programs of the same
/// person only, and nothing that comes in here is ever done: it is only told or asked.
@MainActor
public final class Door {
    public var onVisit: ((Visit) -> Void)?
    private var source: DispatchSourceRead?
    private let path: String
    /// More hooks than this at once are let go, so they cannot fill up the app.
    private nonisolated static let room = DispatchSemaphore(value: 32)

    /// The folder holds the socket, and the link by which the agents find the hook.
    public init(folder: URL) { path = folder.appending(path: "agents.sock").path }

    public var isOpen: Bool { source != nil }

    public func open() -> Bool {
        if isOpen { return true }
        let folder = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let name = Array(path.utf8) + [0]
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        guard chmod(folder, 0o700) == 0, name.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            Darwin.close(fd)
            return false
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: name) }
        unlink(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        // Nobody can come in before `listen`.
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 32) == 0 else {
            Darwin.close(fd)
            return false
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            let new = accept(fd, nil, nil)
            guard new >= 0 else { return }
            guard Self.isOwn(new), Self.room.wait(timeout: .now()) == .success else { return _ = Darwin.close(new) }
            DispatchQueue.global(qos: .userInitiated).async {
                let read = Self.read(new)
                Self.room.signal()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let onVisit = self.onVisit, let (told, agent, pid, asks) = read else { return _ = Darwin.close(new) }
                        let visit = Visit(new, told: told, agent: agent, pid: pid, asks: asks && told.kind == "ask")
                        if !visit.asks { visit.answer(nil) }
                        onVisit(visit)
                    }
                }
            }
        }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        self.source = source
        return true
    }

    public func close() {
        guard let source else { return }
        source.cancel()
        self.source = nil
        unlink(path)
    }

    /// Whether the other side runs as the same person.
    private nonisolated static func isOwn(_ fd: Int32) -> Bool {
        var user = uid_t.max, group = gid_t.max
        return getpeereid(fd, &user, &group) == 0 && user == getuid()
    }

    /// One line, "1 claude ask cli 4242 1234", and then so many bytes of JSON.
    private nonisolated static func read(_ fd: Int32) -> (Told, String, pid_t, Bool)? {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFL, 0)
        var most = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &most, socklen_t(MemoryLayout<timeval>.size))
        var all = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        var need = 0, head: [Substring] = []
        let last = Date() + 5
        while head.isEmpty || all.count < need {
            let count = Darwin.read(fd, &buffer, buffer.count)
            guard count > 0, Date() < last else { return nil }
            all.append(contentsOf: buffer[..<count])
            guard head.isEmpty else { continue }
            guard let end = all.firstIndex(of: 10) else {
                if all.count > 200 { return nil }
                continue
            }
            head = String(decoding: all[..<end], as: UTF8.self).split(separator: " ")
            guard head.count == 6, head[0] == "1", let size = Int(head[5]), (1...8 << 20).contains(size) else { return nil }
            all = Data(all[(end + 1)...])
            need = size
        }
        guard all.count == need, let pid = pid_t(head[4]), pid > 1, let told = Told(agent: String(head[1]), from: String(head[3]), json: all) else { return nil }
        return (told, String(head[1]), pid, head[2] == "ask")
    }
}
