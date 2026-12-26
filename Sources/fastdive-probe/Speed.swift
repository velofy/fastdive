import AppKit
import FastdiveKit

/// A request on a played Mac, and whether it went well.
struct Job {
    let name: String, ask: String
    /// Puts the windows there.
    let set: @MainActor (Played) -> Void
    var right: @MainActor (Played, Run) -> Bool = { _, _ in true }
    /// What the person answers when it asks.
    var yes = false
}

/// How a request went, from the last word on. Times are in milliseconds.
struct Run {
    var marks: [(what: String, at: Int)] = []
    /// What it says aloud, piece by piece, and what it asks.
    var aloud: [String] = [], asks: [String] = []
    var text = "", tokens = 0, right = false
    /// Bytes that went to the model, with the pictures, and how many pictures there were.
    var sent = 0, pictures = 0

    func first(_ what: String...) -> Int? { marks.first { m in what.contains { m.what.hasPrefix($0) } }?.at }
    /// The first step that the person sees, or the first word that they hear.
    var start: Int { first("step:", "spoken", "asks") ?? end }
    var end: Int { first("done") ?? 0 }
    var turns: Int { marks.filter { $0.what.hasPrefix("begins") }.count }
    /// All that it said, in small letters, for a look at whether it is true.
    var said: String { (aloud + [text]).joined(separator: " ").lowercased() }

    /// How long it waited for the model to begin, how long the model wrote, and the rest: the Mac.
    var parts: (waits: Int, writes: Int) {
        var (waits, writes, sent, began) = (0, 0, 0, 0)
        for m in marks {
            if m.what == "sent" { sent = m.at }
            if m.what.hasPrefix("begins") { (waits, began) = (waits + m.at - sent, m.at) }
            if m.what == "ends" { writes += m.at - began }
        }
        return (waits, writes)
    }

    var line: String { "\(marks.map { "\($0.what)=\($0.at)" }.joined(separator: " ")) | out \(tokens), \(pictures) pictures, \(sent / 1024) KB | \(text) | says: \(aloud.joined(separator: " / "))" }
}

/// Times whole requests to Claude Code or Codex on a played Mac, one after the other in one session.
@MainActor
final class Speed {
    private let engine = Engine()
    private let mac = Played()
    private let session: Session
    private var jobs: [Job]
    private var job: Job?
    private var run = Run()
    private var began = Date()
    private var pointer = CGPoint(x: 700, y: 700)
    private let told: (Job, Run, Played) -> Void, over: () -> Void
    /// A request that never ends counts as wrong.
    private static let most = 45.0

    init(_ brain: Brain, means: String, jobs: [Job], told: @escaping (Job, Run, Played) -> Void, over: @escaping () -> Void) {
        session = brain.session(with: means) {}
        (self.jobs, self.told, self.over) = (jobs, told, over)
    }

    private func mark(_ what: String) { run.marks.append((what, Int(Date().timeIntervalSince(began) * 1000))) }

    func start() {
        engine.onLine = { [unowned self] in
            // Requests, and the results of steps. The rest is only talk with Claude Code itself.
            if $0.starts(with: Data(#"{"type":"user""#.utf8)) || $0.range(of: Data(#""content":["#.utf8)) != nil {
                mark("sent")
                run.sent += $0.count
                if $0.range(of: Data(#""type":"image""#.utf8)) != nil { run.pictures += 1 }
            }
            session.send($0)
        }
        engine.onCommand = { [unowned self] in run($0) }
        session.onLine = { [unowned self] in
            follow($0)
            engine.line($0)
        }
        session.onClose = { [unowned self] in engine.event("closed", ["why": $0]) }
        engine.event("apps", ["names": ["Notes", "Safari", "Contacts", "Mail"]])
        engine.event("start")
    }

    private func next() {
        guard !jobs.isEmpty else {
            session.stop()
            return over()
        }
        let new = jobs.removeFirst()
        mac.clear()
        new.set(mac)
        (job, run, began) = (new, Run(), Date())
        let began = began
        engine.event("ask", ["text": new.ask, "show": false])
        after(Self.most) { [self] in
            guard job != nil, began == self.began else { return }
            engine.event("stop")
            finish("It took too long.", ok: false)
        }
    }

    private func finish(_ text: String, ok: Bool = true) {
        guard let job else { return }
        mark("done")
        run.text = text
        run.right = ok && job.right(mac, run)
        self.job = nil
        told(job, run, mac)
        after(1) { [self] in next() }
    }

    /// When the stages of an answer begin.
    private func follow(_ line: Data) {
        guard let v = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if v["type"] as? String == "result" {
            let usage = v["usage"] as? [String: Any]
            run.tokens = usage?["output_tokens"] as? Int ?? 0
        }
        guard v["type"] as? String == "stream_event", let e = v["event"] as? [String: Any] else { return }
        switch e["type"] as? String {
        case "message_start":
            let usage = (e["message"] as? [String: Any])?["usage"] as? [String: Any]
            mark("begins(\(usage?["cache_read_input_tokens"] ?? 0)+\(usage?["cache_creation_input_tokens"] ?? 0)+\(usage?["input_tokens"] ?? 0))")
        case "content_block_start": mark((e["content_block"] as? [String: Any])?["type"] as? String ?? "")
        case "message_stop": mark("ends")
        default: break
        }
    }

    private func after(_ seconds: Double, _ then: @escaping @MainActor () -> Void) {
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            then()
        }
    }

    private func run(_ c: Command) {
        let n = c.n ?? 0
        switch c.do {
        case "spawn": session.start(arguments: c.args ?? [], environment: c.env ?? [:])
        case "kill": session.stop()
        // Claude Code still gets ready for a moment after it says that it is.
        case "ready": after(3) { [unowned self] in if job == nil { next() } }
        case "see":
            after(Double(c.settle ?? 0) / 1000) { [unowned self] in
                // The list and the picture are of the moment when it looks, and come a little later.
                let start = Date(), fields = mac.see().merging(["n": n, "took": c.bare == true ? 25 : 60]) { $1 }, picture = c.bare == true ? nil : mac.picture()
                after(max((c.bare == true ? 0.025 : 0.06) - Date().timeIntervalSince(start), 0)) { [unowned self] in engine.event("screen", fields, picture: picture) }
            }
        case "where":
            after(0.006) { [unowned self] in engine.event("here", mac.here(c).merging(["n": n]) { $1 }) }
        case "step":
            mark("step:\(c.label ?? "")")
            after(mac.time(c, from: pointer)) { [unowned self] in
                pointer = c.point ?? pointer
                let why = mac.step(c)
                if let why { mark("fails:\(why)") }
                engine.event("step", ["n": n, "ok": why == nil, "why": why ?? ""])
            }
        case "ask":
            mark("asks")
            run.asks.append(c.title ?? "")
            engine.event("answer", ["n": n, "yes": job?.yes == true])
        case "say" where run.first("said") == nil: mark("said")
        case "draw": mark("draw:\((c.on ?? []).map { Int($0) })")
        case "then": mark("then:\(c.text ?? "")")
        case "speak":
            mark("spoken")
            run.aloud.append(c.text ?? "")
        case "done": finish(c.text ?? "", ok: c.ok == true)
        case "offline", "signin":
            print("\(c.do) \(c.why ?? "")")
            exit(1)
        default: break
        }
    }
}
