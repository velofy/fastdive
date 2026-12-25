import AppKit

/// A request that runs by itself, or a reminder.
struct Routine: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    /// The request, or the words of a reminder.
    var what: String
    /// It is a reminder: the words are said, and nothing is done.
    var says = false
    /// Its time on the clock, wherever the Mac is.
    var hour = 0, minute = 0
    /// Every week on these days, from 1 for Sunday, as `Calendar` counts them. Without any, it comes once.
    var days: [Int] = []
    /// For only once: the day, such as 2026-12-25, or the very moment, for "in twenty minutes".
    var date: String?
    var at: Date?
    /// Its times until then are dealt with, and so are those of this day. After a flight to the
    /// west the same day has a second nine o'clock.
    var since: Date
    var day: String?
    /// How often in a row it did not work.
    var fails = 0
    /// It rests, and why, if that was not the person's wish.
    var paused: String?
    /// It was asked for by text or in a call.
    var remote = false

    var once: Bool { days.isEmpty }

    /// What stands in the file can be broken.
    var isSound: Bool {
        !name.isEmpty && !what.isEmpty && (0..<24).contains(hour) && (0..<60).contains(minute) && days.allSatisfy((1...7).contains) && (!once || at != nil || date != nil)
    }

    // MARK: Time

    /// The next time that it is due after `since`.
    func due(_ clock: Calendar) -> Date? {
        if let at { return at > since ? at : nil }
        if let date { return clock.noon(date).flatMap { moment($0, clock) }.flatMap { $0 > since ? $0 : nil } }
        // From noon to noon, because a day can be without its midnight.
        let first = clock.noon(since)
        for i in 0...8 {
            guard let noon = clock.date(byAdding: .day, value: i, to: first), days.contains(clock.component(.weekday, from: noon)),
                  clock.stamp(noon) > day ?? "", let moment = moment(noon, clock), moment > since else { continue }
            return moment
        }
        return nil
    }

    /// Its time on a day. When the clock is set back, the first of the two counts. When it is set
    /// forward over the time, the next moment does.
    private func moment(_ noon: Date, _ clock: Calendar) -> Date? {
        clock.date(bySettingHour: hour, minute: minute, second: 0, of: noon, matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
    }

    /// The last time that it was due and nothing happened, if there is one. What is older than that is forgotten.
    func missed(by now: Date, _ clock: Calendar) -> Date? {
        guard !once else { return due(clock).flatMap { $0 <= now ? $0 : nil } }
        var one = self
        one.since = max(since, now - 8 * 86400)
        var last: Date?
        while let due = one.due(clock), due <= now { (last, one.since) = (due, due) }
        return last
    }

    // MARK: Words

    /// When it comes: "every weekday at 9 AM", or "tomorrow at 6 PM".
    func when(_ now: Date, _ clock: Calendar) -> String {
        guard once else { return "\(every) at \(moment(clock.noon(now), clock).map(clock.time) ?? "")" }
        return (at ?? date.flatMap(clock.noon).flatMap { moment($0, clock) }).map { clock.said($0, now) } ?? ""
    }

    private var every: String {
        let days = Set(days)
        if days.count == 7 { return "every day" }
        if days == [2, 3, 4, 5, 6] { return "every weekday" }
        let names = [2, 3, 4, 5, 6, 7, 1].filter(days.contains).map { Calendar.weekdays[$0 - 1] }
        return "every " + names.joined(and: "and")
    }

    /// Words of Claude on one line. Nothing may hide in them, because the person says yes to what they see.
    static func clean(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            if c.properties.isWhitespace || c.properties.generalCategory == .control {
                out.append(" ")
            } else if !c.properties.isDefaultIgnorableCodePoint || ["\u{200c}", "\u{200d}", "\u{fe0f}"].contains(c) {
                out.append(c)
            }
        }
        return String(out).split(separator: " ").joined(separator: " ")
    }

    /// Whether the card with the question shows all of it. See `QuestionView`.
    static func fits(_ text: String) -> Bool {
        let plain = NSFont.systemFont(ofSize: 13)
        let font = plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 13) } ?? plain
        func height(_ text: String) -> CGFloat {
            NSAttributedString(string: text, attributes: [.font: font]).boundingRect(with: CGSize(width: 286, height: 10_000), options: .usesLineFragmentOrigin).height
        }
        return text.count <= 240 && height(text) <= height("A\nA\nA\nA\nA") + 1
    }
}

extension Calendar {
    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    /// The clock on the wall. It follows the Mac to other time zones, and counts years as dates in files do.
    static var wall: Calendar {
        var wall = Calendar(identifier: .gregorian)
        (wall.timeZone, wall.locale) = (.autoupdatingCurrent, .autoupdatingCurrent)
        return wall
    }

    func noon(_ day: Date) -> Date { date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day }

    /// The noon of a day such as 2026-12-25, if there is one.
    func noon(_ stamp: String) -> Date? {
        let parts = stamp.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let noon = date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)), self.stamp(noon) == stamp else { return nil }
        return noon
    }

    func stamp(_ date: Date) -> String {
        let day = dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// The time as the person writes it, and "9 AM" for a full hour.
    func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale ?? .current, calendar: self, timeZone: timeZone))
            .replacingOccurrences(of: "\u{202f}", with: " ")
            .replacing(#/:00(?= [AaPp])/#, with: "")
    }

    /// "today", "yesterday", "on Monday" or "on 4 January".
    func day(_ date: Date, _ now: Date) -> String {
        let away = dateComponents([.day], from: noon(now), to: noon(date)).day ?? 0
        let (month, day) = (component(.month, from: date), component(.day, from: date))
        return switch away {
        case 0: "today"
        case 1: "tomorrow"
        case -1: "yesterday"
        case -6...6: "on \(Self.weekdays[component(.weekday, from: date) - 1])"
        default: "on \(day) \(Self.months[month - 1])"
        }
    }

    func said(_ date: Date, _ now: Date) -> String { "\(day(date, now)) at \(time(date))" }
}

extension [String] {
    /// "a, b and c".
    func joined(and word: String) -> String {
        count < 2 ? first ?? "" : dropLast().joined(separator: ", ") + " \(word) " + self[count - 1]
    }
}

extension String {
    /// The start of a sentence.
    var capital: String { prefix(1).uppercased() + dropFirst() }
}
