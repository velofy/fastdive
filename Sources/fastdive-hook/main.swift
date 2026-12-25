// Coding agents run this as their hook. It brings what the agent says to Fastdive and, for a
// permission, waits for the person's answer. Whatever goes wrong, it says nothing and ends well,
// and then the agent asks by itself. Only a clear answer from Fastdive is ever passed on.
//
// fastdive-hook claude|codex ask|tell
import Darwin

private func leave() -> Never { exit(0) }

private let arguments = CommandLine.arguments
guard arguments.count == 3, ["claude", "codex"].contains(arguments[1]), ["ask", "tell"].contains(arguments[2]) else { leave() }
private let agent = arguments[1], asks = arguments[2] == "ask"

// The end of all waiting. An agent that shows its own question only after this one gets a short
// wait, so that nobody at the terminal is held up for long.
signal(SIGPIPE, SIG_IGN)
for end in [SIGALRM, SIGTERM, SIGINT, SIGHUP] { signal(end) { _ in _exit(0) } }
alarm(!asks ? 3 : agent == "claude" ? 895 : 50)

/// The words that a process was started with.
private func words(of pid: pid_t) -> [String] {
    var name = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
    var all = [UInt8](repeating: 0, count: size)
    guard sysctl(&name, 3, &all, &size, nil, 0) == 0, size > 4 else { return [] }
    let count = all.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
    // The path of the program and some empty bytes stand before them.
    let rest = all[4..<size].drop { $0 != 0 }.drop { $0 == 0 }
    return rest.split(separator: 0, maxSplits: max(count, 0), omittingEmptySubsequences: false).prefix(max(count, 0)).map { String(decoding: $0, as: UTF8.self) }
}

/// How the agent was started. In a script nobody would be asked, and Fastdive has to know that.
private func start() -> String {
    if agent == "claude" { return getenv("CLAUDE_CODE_ENTRYPOINT").map { String(cString: $0) } ?? "" }
    let own = words(of: getppid()).dropFirst()
    return own.isEmpty || own.contains { ["exec", "e", "review", "mcp-server"].contains($0) } ? "exec" : "cli"
}

private let parent = getppid()
private let from = start()
guard !from.isEmpty, from.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { leave() }

// What the agent says. All of it is read, or the agent could not write on.
private var said: [UInt8] = []
private var buffer = [UInt8](repeating: 0, count: 65536)
while true {
    let count = read(0, &buffer, buffer.count)
    if count < 0, errno == EINTR { continue }
    guard count > 0 else { break }
    if said.count <= 8 << 20 { said.append(contentsOf: buffer[..<count]) }
}
guard !said.isEmpty, said.count <= 8 << 20 else { leave() }

/// Fastdive listens in the folder that this was started from. Its name there is only a link.
private func place() -> String? {
    guard let slash = arguments[0].lastIndex(of: "/") else { return nil }
    return arguments[0][...slash] + "agents.sock"
}

private func reach(_ path: String) -> Int32? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let name = Array(path.utf8) + [0]
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0, name.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: name) }
    let done = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    var user = uid_t.max, group = gid_t.max
    guard done == 0, getpeereid(fd, &user, &group) == 0, user == getuid() else { return nil }
    return fd
}

guard let path = place(), let fd = reach(path) else { leave() }
private let message = Array("1 \(agent) \(asks ? "ask" : "tell") \(from) \(parent) \(said.count)\n".utf8) + said
private var sent = 0
while sent < message.count {
    let count = message.withUnsafeBytes { write(fd, $0.baseAddress! + sent, message.count - sent) }
    if count < 0, errno == EINTR { continue }
    guard count > 0 else { leave() }
    sent += count
}
guard asks else { leave() }

private var answer: [UInt8] = []
while !answer.contains(UInt8(ascii: "\n")), answer.count < 16 {
    var wait = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    let ready = poll(&wait, 1, 1000)
    // The agent is gone, so nobody needs the answer.
    guard getppid() == parent else { leave() }
    guard ready > 0 else { continue }
    let count = read(fd, &buffer, 16)
    guard count > 0 else { leave() }
    answer.append(contentsOf: buffer[..<count])
}
private let decision: String
switch String(decoding: answer, as: UTF8.self) {
case "allow\n": decision = #"{"behavior":"allow"}"#
case "deny\n": decision = #"{"behavior":"deny","message":"The person said no."}"#
default: leave()
}
private let line = Array(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":\#(decision)}}"#.utf8) + [10]
_ = line.withUnsafeBytes { write(1, $0.baseAddress!, $0.count) }
leave()
