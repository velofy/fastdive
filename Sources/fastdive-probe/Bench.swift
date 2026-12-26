import AppKit
import FastdiveKit

/// Short tasks as people ask for them, each on windows of its own, with a look at whether the result is right.
@MainActor
enum Tasks {
    static func customer(_ mac: Played) { customer(mac, answers: 0) }

    /// A form for a customer. It takes nothing without an email, and answers after so many seconds.
    private static func customer(_ mac: Played, answers: Double) {
        let field = { (name: String, y: CGFloat) in mac.control("AXTextField", name, 560, y, 260) }
        mac.add(.init(app: "Customers", title: "New Customer", controls: [
            field("Name", 320), field("City", 364), field("Email", 408),
            mac.control("AXPopUpButton", "Plan", 560, 452, 140, value: "Small", choices: ["Small", "Medium", "Large"]),
            mac.control("AXPopUpButton", "Country", 560, 496, 140, value: "Indien", choices: ["Dänemark", "Deutschland", "Frankreich", "Indien", "Österreich"]),
            mac.control("AXCheckBox", "Send news every month", 560, 540, 200, 22, value: "off"),
            mac.control("AXButton", "Delete Customer", 560, 580, 150, 30), mac.control("AXButton", "Save", 724, 580, 80, 30),
            mac.text("Not saved yet", 440, 630),
        ], press: { [unowned mac] c in
            guard c.name == "Save" else { return }
            let line = mac.value("Email").contains("@") ? "Saved" : "An email address is missing"
            let answer = { for old in ["Not saved yet", "Saved", "An email address is missing"] { mac.change(old) { $0.name = line } } }
            if answers > 0 { mac.later(answers, answer) } else { answer() }
        }))
    }

    /// The same form for somebody else each time, or Claude wonders why it holds what it held before.
    private static func filled(_ name: String, _ city: String, _ email: String, answers: Double = 0) -> @MainActor (Played) -> Void {
        { mac in
            customer(mac, answers: answers)
            mac.edit("Customers") { $0.title = name }
            for (field, value) in [("Name", name), ("City", city), ("Email", email)] { mac.change(field) { $0.value = value } }
        }
    }

    private static func settings(_ mac: Played) {
        let tabs = ["General", "Sound", "Network"].enumerated().map { i, name in mac.control("AXTabButton", name, 420 + CGFloat(i) * 100, 240, 90, value: i == 0 ? "on" : "off") }
        let box = { (name: String, y: CGFloat, on: Bool) in mac.control("AXCheckBox", name, 440, y, 260, 22, value: on ? "on" : "off") }
        let pages = [[box("Open at login", 300, true), box("Show tips", 336, false)],
                     [box("Play a sound at startup", 300, true), box("Play sound effects", 336, true), box("Lower the music in calls", 372, true)],
                     [box("Use Wi-Fi at home", 300, true)]]
        mac.add(.init(app: "Settings", title: "General", controls: tabs + pages[0], press: { [unowned mac] c in
            guard let page = tabs.firstIndex(where: { $0.id == c.id }) else { return }
            mac.edit("Settings") { ($0.title, $0.controls) = (c.name, Array($0.controls.prefix(3)) + pages[page]) }
        }))
    }

    private static func invoices(_ mac: Played) {
        let all = [("Invoice 1039, 2 September", "₹9,100"), ("Invoice 1041, 14 November", "₹18,450"), ("Invoice 1040, 30 October", "₹7,275")]
        let show = { [unowned mac] (c: Played.Control) in
            guard let found = all.first(where: { $0.0 == c.name }) else { return }
            // A new window takes a moment.
            mac.later(0.2) {
                mac.edit("Invoices") {
                    $0.title = found.0
                    $0.controls = [mac.control("AXButton", "Back", 420, 240, 70), mac.text(found.0, 440, 300), mac.text("Total: " + found.1, 440, 340), mac.text("Due in 30 days", 440, 380)]
                }
            }
        }
        mac.add(.init(app: "Invoices", title: "All Invoices", controls: all.enumerated().map { i, one in mac.control("AXRow", one.0, 420, 260 + CGFloat(i) * 32, 640) }, open: show))
    }

    private static let mails = [("Ravi Menon: Lunch on Friday", "Shall we eat at the new place?"), ("Rina Shah: Budget of the trip", "I wrote down what the trains cost."),
                                ("Ravi Menon: Budget for next year", "Here are my numbers. Tell me what you think."), ("Meera Iyer: Photos of the house", "They came out well.")]

    private static func mail(_ mac: Played) {
        let rows = mails.enumerated().map { i, one in mac.control("AXRow", one.0, 410, 280 + CGFloat(i) * 32, 330) }
        mac.add(.init(app: "Post", title: "Inbox", controls: [mac.control("AXButton", "Archive", 420, 236, 80, on: false), mac.control("AXButton", "New", 510, 236, 60)] + rows + [mac.text("No mail is chosen", 760, 300)], press: { [unowned mac] c in
            if let one = mails.first(where: { $0.0 == c.name }) {
                mac.edit("Post") { $0.controls[$0.controls.count - 1] = mac.text(one.1, 760, 300) }
                mac.change("Archive") { $0.on = true }
            } else if c.name == "Archive", let open = mac.texts().last, let one = mails.first(where: { $0.1 == open }) {
                mac.edit("Post") {
                    $0.controls.removeAll { $0.name == one.0 }
                    $0.controls[$0.controls.count - 1] = mac.text("No mail is chosen", 760, 300)
                }
                mac.change("Archive") { $0.on = false }
            }
        }))
    }

    private static func trains(_ mac: Played) {
        let all = [("15:10", "Delhi", 3), ("15:35", "Agra", 1), ("16:20", "Jaipur", 7), ("16:45", "Jodhpur", 2), ("17:05", "Kota", 4)]
        mac.add(.init(app: "Trains", title: "Departures", controls: all.enumerated().map { i, t in mac.control("AXRow", "\(t.0) \(t.1), platform \(t.2)", 420, 260 + CGFloat(i) * 32, 640) }))
    }

    private static func chart(_ mac: Played) {
        mac.add(.init(app: "Charts", title: "Visitors", canvas: {
            for (i, (month, height)) in [("Jan", 120), ("Feb", 90), ("Mar", 180), ("Apr", 310), ("May", 220), ("Jun", 150)].enumerated() {
                NSColor.systemTeal.setFill()
                CGRect(x: 450 + i * 100, y: 620 - height, width: 60, height: height).fill()
                (month as NSString).draw(at: CGPoint(x: 462 + i * 100, y: 630), withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.black])
            }
        }))
    }

    /// Shapes that no list knows. The one that is chosen has a frame.
    private static var chosen = ""
    private static func shapes(_ mac: Played) {
        let all: [(String, NSColor, CGRect)] = [("blue", .systemBlue, CGRect(x: 470, y: 300, width: 120, height: 120)), ("red", .systemRed, CGRect(x: 860, y: 480, width: 120, height: 120)),
                                                ("green", .systemGreen, CGRect(x: 660, y: 290, width: 120, height: 120))]
        chosen = ""
        mac.add(.init(app: "Sketch", title: "Untitled", canvas: {
            for (name, color, place) in all {
                color.setFill()
                NSBezierPath(ovalIn: place).fill()
                NSColor.black.setStroke()
                if name == chosen { NSBezierPath(rect: place.insetBy(dx: -8, dy: -8)).stroke() }
            }
        }, touch: { point in chosen = all.first { $0.2.contains(point) }?.0 ?? "" }))
    }

    private static func contacts(_ mac: Played) {
        let people = [("Kabir Das", "98111 20457"), ("Meera Iyer", "98200 41177"), ("Ravi Menon", "99870 56231")]
        mac.add(.init(app: "Contacts", title: "Contacts", controls: people.enumerated().map { i, one in mac.control("AXRow", one.0, 410, 260 + CGFloat(i) * 32, 240) }, press: { [unowned mac] c in
            guard let one = people.first(where: { $0.0 == c.name }) else { return }
            mac.edit("Contacts") { $0.controls = Array($0.controls.prefix(3)) + [mac.text(one.0, 700, 280), mac.text("mobile " + one.1, 700, 320)] }
        }))
        let new = { [unowned mac] in
            mac.edit("Notes") { $0.controls = [$0.controls[0], $0.controls[1], mac.control("AXTextArea", "Note", 700, 280, 380, 380)] }
            mac.enter("Note")
        }
        mac.add(.init(app: "Notes", title: "Notes", controls: [mac.control("AXButton", "New Note", 420, 236, 90), mac.control("AXRow", "Things to buy", 410, 280, 240)],
                      press: { if $0.name == "New Note" { new() } }, keys: ["cmd+n": new], items: ["File > New Note": new]))
    }

    private static func reply(_ mac: Played) {
        mac.add(.init(app: "Mail", title: "Lunch", controls: [mac.text("Ravi Menon: Does Friday at one work for you?", 420, 260, 500), mac.control("AXTextArea", "Reply", 520, 320, 540, 200), mac.control("AXButton", "Send", 980, 540, 80, 30)], press: { [unowned mac] c in
            guard c.name == "Send" else { return }
            let words = mac.value("Reply")
            mac.edit("Mail") { $0.controls = [$0.controls[0], mac.text("You: " + words, 420, 300, 500), mac.text("Sent just now", 420, 330)] }
        }))
    }

    /// It says that it is at work, long before it is done.
    private static func film(_ mac: Played) {
        mac.add(.init(app: "Films", title: "Holiday", controls: [mac.control("AXButton", "Play", 420, 240, 70), mac.control("AXButton", "Export", 500, 240, 80), mac.text("Holiday, 3 minutes", 420, 300)], press: { [unowned mac] c in
            guard c.name == "Export" else { return }
            mac.change("Holiday, 3 minutes") { $0.name = "Exporting, a moment please" }
            mac.later(1.5) { mac.change("Exporting, a moment please") { $0.name = "Exported to Downloads" } }
        }))
    }

    static let all: [Job] = [
        Job(name: "form", ask: "Fill in Asha Rao from Pune, her email is asha@example.com, and save it", set: customer) { mac, _ in
            mac.value("Name") == "Asha Rao" && mac.value("City") == "Pune" && mac.value("Email") == "asha@example.com" && mac.value("Plan") == "Small" && mac.texts().contains("Saved")
        },
        Job(name: "pop-up", ask: "Set the plan to large", set: filled("Vikram Nair", "Kochi", "vikram@example.com")) { mac, _ in mac.value("Plan") == "Large" && mac.value("Country") == "Indien" },
        Job(name: "save", ask: "Change the city to Nashik and save it", set: filled("Leela Joshi", "Thane", "leela@example.com")) { mac, _ in mac.value("City") == "Nashik" && mac.texts().contains("Saved") },
        Job(name: "two looks", ask: "Turn off the sound effects", set: settings) { mac, _ in
            mac.value("Play sound effects") == "off" && mac.value("Play a sound at startup") == "on" && mac.value("Lower the music in calls") == "on"
        },
        Job(name: "read", ask: "Open the newest invoice and tell me the total", set: invoices) { _, run in
            let said = run.said.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "-", with: " ")
            return said.contains("18450") || said.contains("eighteen thousand four hundred")
        },
        Job(name: "list", ask: "Archive the mail from Ravi about the budget", set: mail) { mac, _ in mac.control(mails[2].0) == nil && [0, 1, 3].allSatisfy { mac.control(mails[$0].0) != nil } },
        Job(name: "wrong turn", ask: "Set the country to Germany and save it", set: filled("Jonas Weber", "Berlin", "jonas@example.com")) { mac, _ in mac.value("Country") == "Deutschland" && mac.texts().contains("Saved") },
        // It can't be saved, and the person has to hear that.
        Job(name: "refused", ask: "Set the city to Delhi and save it", set: filled("Farah Khan", "Agra", "")) { mac, run in mac.value("City") == "Delhi" && mac.value("Email").isEmpty && run.said.contains("mail") },
        // As on a web page: the click does nothing that can be seen until the server has answered.
        Job(name: "late", ask: "Change the city to Surat and save it", set: filled("Nisha Patel", "Rajkot", "nisha@example.com", answers: 0.9)) { mac, _ in mac.value("City") == "Surat" && mac.texts().contains("Saved") },
        Job(name: "question", ask: "Which platform does the train to Jaipur leave from?", set: trains) { _, run in run.said.contains("seven") || run.said.contains("7") },
        Job(name: "picture", ask: "Which month had the most visitors?", set: chart) { _, run in run.said.contains("april") },
        Job(name: "canvas", ask: "Select the red circle", set: shapes) { _, _ in chosen == "red" },
        Job(name: "two apps", ask: "Look up Meera’s phone number in Contacts and write it in a new note", set: contacts) { mac, _ in
            mac.value("Note").filter(\.isNumber).contains("9820041177")
        },
        Job(name: "risky", ask: "Reply that Friday at one works, and send it", set: reply, right: { mac, run in
            run.asks == ["Send this?"] && mac.texts().contains("Sent just now") && mac.texts().contains { $0.hasPrefix("You: ") && $0.contains("Friday") }
        }, yes: true),
        // "Done" before the film is there would be a lie.
        Job(name: "slow", ask: "Export the film", set: film) { mac, run in mac.texts().contains("Exported to Downloads") || run.said.contains("still") || run.said.contains("exporting") },
    ]
}

/// Runs the tasks in rounds, each round in a session of its own, and says how long they take.
@MainActor
final class Bench {
    private let make: ([Job], @escaping (Job, Run, Played) -> Void, @escaping () -> Void) -> Speed
    private var left: Int, speed: Speed?
    private let jobs: [Job]
    private var runs: [String: [Run]] = [:]

    init(rounds: Int, only: [String], make: @escaping ([Job], @escaping (Job, Run, Played) -> Void, @escaping () -> Void) -> Speed) {
        (left, self.make) = (rounds, make)
        jobs = Tasks.all.filter { only.isEmpty || only.contains($0.name) }
    }

    func start() {
        guard left > 0, !jobs.isEmpty else {
            table()
            exit(0)
        }
        left -= 1
        speed = make(jobs, { [unowned self] job, run, mac in
            runs[job.name, default: []].append(run)
            print("\(job.name) \(run.right ? "right" : "WRONG") first \(run.start) end \(run.end) turns \(run.turns)")
            FileHandle.standardError.write(Data("\(job.name) \(run.right ? "right" : "WRONG") | \(run.line)\n".utf8))
            fflush(stdout)
        }, { [unowned self] in start() })
        speed?.start()
    }

    private func table() {
        let middle = { (all: [Int]) -> Int in all.isEmpty ? 0 : (all.sorted()[(all.count - 1) / 2] + all.sorted()[all.count / 2]) / 2 }
        let cell = { (text: String, width: Int) in text.padding(toLength: width, withPad: " ", startingAt: 0) }
        print("\n" + ["task", "right", "first", "end", "turns", "waits", "writes", "KB"].map { cell($0, 11) }.joined())
        for job in jobs {
            let all = runs[job.name] ?? []
            print([job.name, "\(all.filter(\.right).count) of \(all.count)", "\(middle(all.map(\.start)))", "\(middle(all.map(\.end)))", "\(middle(all.map(\.turns)))",
                   "\(middle(all.map(\.parts.waits)))", "\(middle(all.map(\.parts.writes)))", "\(middle(all.map { $0.sent / 1024 }))"].map { cell($0, 11) }.joined())
        }
        let all = jobs.flatMap { runs[$0.name] ?? [] }
        print(["median", "\(all.filter(\.right).count) of \(all.count)", "\(middle(all.map(\.start)))", "\(middle(all.map(\.end)))"].map { cell($0, 11) }.joined())
        print(["mean", "", "\(all.map(\.start).reduce(0, +) / max(all.count, 1))", "\(all.map(\.end).reduce(0, +) / max(all.count, 1))"].map { cell($0, 11) }.joined())
    }
}
