import FastdiveKit
import Foundation

/// The tour as a list: what comes in which order, and all that it says and writes.
enum Script {
    enum Scene { case hello, news, draw, wipe, pay, focus, talk, end, more }

    enum Show {
        case tour
        /// The short one, for people who know an older version.
        case news

        var scenes: [Scene] {
            switch self {
            case .tour: [.hello, .draw, .wipe, .pay, .focus, .end]
            case .news: [.news, .pay, .focus, .talk, .more]
            }
        }
    }

    /// It goes up with a version that has something new to show.
    static let edition = 1

    /// How long a scene waits for the person, in seconds, before it helps or goes on.
    static let patience = 9.0
    /// The mascot flies in before it takes the pen.
    static let flight = 0.8
    /// How long the list at the end stays.
    static let stay = 18.0
    /// How long it waits for somebody who types.
    static let calm = 40.0

    // MARK: What it says

    static let offer = "I learned some new things. Say “Fastdive, what’s new?”, and I show you."
    static let later = "When you have a minute, say “show me what you can do”."
    static let busy = "You’re busy, so I stop here. “Show Me Around” in my menu starts this again."

    static let hello = ["You talk, and I do it on your Mac.", "This takes a minute. Say “next” to skip ahead, or press Escape to end it."]
    static let news = "I learned some new things. This takes half a minute. Say “next” to skip ahead, or press Escape to end it."

    static let drawsIcon = "I can draw on your screen. That’s my icon, and everything else is in its menu."
    static let drawsClock = "I can draw on your screen, like around your clock. My icon has no room in your menu bar, but Control-Option-D always reaches me."
    static let draws = "I can draw on your screen, wherever you want. My icon has no room in your menu bar, but Control-Option-D always reaches me."

    static let wipe = "My drawings stay until you wipe them. Now you: say this to me."
    static let wipeHelp = "Just say it aloud, to me: “Fastdive, clear it.”"
    /// Always Listen is off.
    static let wipeKey = "My drawings stay until you wipe them. Now you. Hold Control-Option-D, and say: “Clear it.”"
    static let wipeKeyHelp = "Hold Control-Option-D for as long as you speak, and say: “Clear it.”"
    static let deaf = "I can’t hear you yet."
    /// Focus mode is on, or others can be heard, and the name was missing.
    static let wipeName = "Almost. Right now I need my name first: “Fastdive, clear it.”"
    static let wiped = "Just like that."
    static let wipedNameless = "Just like that. When it’s clear that you mean me, you can leave out my name."
    static let wipedAlone = "No hurry. This time I wipe it myself."
    static let wipedDeaf = "So this time I wipe it myself."

    /// Who asks for the pretend payment.
    static let practice = "Practice"
    static let pay = Dive.Ask(title: "Pay 0 rupees to nobody?", about: "This is only practice. No money moves.", who: practice,
                              aloud: "Now a pretend payment. Shall I pay zero rupees to nobody?", patience: 20)
    static let paid = "Done. Before I send, pay or delete, I ask you like this. Your voice is enough."
    static let paidByClick = "Done. Before I send, pay or delete, I ask you like this."
    static let declined = "Then I don’t. Before I send, pay or delete, I ask you like this."
    static let unanswered = "No answer is a no. I only go on when you say yes."

    static let focus = "When you talk to other people, say this. Then I only react to my name."
    static let focused = "Focus mode is on. “Fastdive, focus mode off” ends it."
    static let focusedBefore = "You’re in focus mode, so I only react to my name. “Fastdive, focus mode off” ends it."
    static let unfocused = "Focus mode is off."
    static let closed = "Always Listen is off, so I only hear you while you hold Control-Option-D. You can change that in my menu."

    static let talk = "You can also talk to other people while I work. I only take what comes after my name."

    static let end = "That’s it. Try one of these, or say what you need."
    static let endFocused = "That’s it. Focus mode is still on, so start with my name."

    /// What it says aloud where that is not what it shows, because the pen writes the rest.
    static let aloud = [
        hello[0]: "Hi, I’m Fastdive. You talk, and I do it on your Mac.",
        wipe: "My drawings stay until you wipe them. Now you. Say: Fastdive, clear it.",
        focus: "When you talk to other people, say: Fastdive, focus mode. Then I only react to my name.",
    ]

    /// What to say next, in handwriting, for new people and for those who know it.
    static let tries = ["“Fastdive, what is this?”", "“Fastdive, open my calendar”", "“Show me how to add a folder”"]
    static let new = ["“Fastdive, undo that”", "“Fastdive, take dictation”", "“Remind me in twenty minutes to call Paul”", "“Fastdive, what did you do?”"]
    static let stops = "To stop me: “Fastdive, stop”, or Escape"

    /// Letters take about as long to read as to say.
    static func reading(_ text: String) -> Double { 1.4 + Double(text.count) * 0.06 }

    // MARK: What it writes and draws

    /// The display that the tour is on, and what is there. All places count from its upper left corner.
    struct Board {
        var size: CGSize
        /// Its icon in the menu bar, if that can be seen, and the clock.
        var icon: CGRect?
        var clock: CGRect?

        /// Large displays get larger letters.
        var scale: Double { min(max(min(size.width / 1512, size.height / 982), 0.72), 1.5) }
    }

    /// The place of an icon on the display, or nothing if it cannot be seen there: it is on another
    /// display, or behind the notch. `right` is the room beside a notch.
    static func seen(_ thing: CGRect?, on display: CGRect, right: CGFloat?) -> CGRect? {
        guard let at = thing?.offsetBy(dx: -display.minX, dy: -display.minY), at.width > 4, at.width < 400 else { return nil }
        return at.minY > -4 && at.maxY < 60 && at.minX >= display.width - (right ?? display.width * 0.8) && at.maxX <= display.width ? at : nil
    }

    /// Where the mascot stands. Its words are under it.
    static func place(_ scene: Scene, on b: Board) -> CGPoint {
        CGPoint(x: b.size.width / 2, y: b.size.height * ([.end, .more].contains(scene) ? 0.68 : 0.58))
    }

    static func drawings(_ scene: Scene, on b: Board, formal: Bool = false) -> [Command] {
        let (w, h, s) = (b.size.width, b.size.height, b.scale)
        switch scene {
        case .hello, .news:
            let y = h * 0.36
            return [write(scene == .hello ? "Hi, I’m Fastdive" : "What’s new", 66, y, b), underline(y + 44 * s, scene == .hello ? 200 : 130, b)].compactMap(\.self)
        case .draw:
            guard let thing = b.icon ?? b.clock else {
                return [write("right here", 44, h * 0.19, b), shape(["kind": "circle", "x": w / 2 - 150 * s, "y": h * 0.19 - 48 * s, "to_x": w / 2 + 150 * s, "to_y": h * 0.19 + 44 * s], b)].compactMap(\.self)
            }
            // The note goes to the side that has more room.
            let side = thing.midX > w / 3 ? -1.0 : 1.0
            let ring = CGRect(x: thing.minX - 7, y: 5, width: thing.width + 14, height: thing.maxY + 1)
            return [
                shape(["kind": "circle", "x": ring.minX, "y": ring.minY, "to_x": ring.maxX, "to_y": ring.maxY], b),
                shape(["kind": "arrow", "x": thing.midX + side * 92 * s, "y": ring.maxY + 118 * s, "to_x": thing.midX + side * 6, "to_y": ring.maxY + 6,
                       "text": b.icon == nil ? "your clock" : "I live up here", "size": 32 * s], b),
            ].compactMap(\.self)
        case .wipe: return [write("“Fastdive, clear it”", 50, h * 0.38, b)]
        case .focus: return [write(formal ? "“Fastdive, focus mode off”" : "“Fastdive, focus mode”", 50, h * 0.38, b)]
        case .end, .more:
            let lines = scene == .end ? tries : new
            return [write("Try next", 46, h * 0.15, b), underline(h * 0.15 + 32 * s, 90, b)].compactMap(\.self)
                + lines.enumerated().map { write($1, 32, h * 0.15 + (82 + 50 * Double($0)) * s, b) }
                + [write(stops, 26, h * 0.15 + (100 + 50 * Double(lines.count)) * s, b, color: "black")]
        case .pay, .talk: return []
        }
    }

    /// One line in the middle of the display.
    private static func write(_ text: String, _ size: Double, _ y: Double, _ b: Board, color: String = "red") -> Command {
        let em = size * b.scale
        let item: [String: Any] = ["do": "draw", "text": text, "side": "in", "x": 0, "y": y - em / 2, "w": b.size.width, "h": em, "size": em, "color": color]
        return try! JSONDecoder().decode(Command.self, from: JSONSerialization.data(withJSONObject: item))
    }

    private static func underline(_ y: Double, _ half: Double, _ b: Board) -> Command? {
        shape(["kind": "underline", "x": b.size.width / 2 - half * b.scale, "y": y, "to_x": b.size.width / 2 + half * b.scale, "to_y": y - 4], b)
    }

    private static func shape(_ item: [String: Any], _ b: Board) -> Command? { Command.drawing(item, on: b.size) }
}
