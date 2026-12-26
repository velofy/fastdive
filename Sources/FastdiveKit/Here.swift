import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Where the person's pointer was at each word that points, such as "this" or "here".
public struct Finger: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public let word: String
        /// In the coordinates of events. Without a place, the pointer says nothing about the word.
        public let at: CGPoint?
        let app: pid_t
    }

    private(set) var points: [Point] = []
    /// Where Fastdive's own hand has put the pointer. As long as it lies there, nobody points with it.
    public var left: CGPoint?

    public init() {}

    /// A new request begins.
    public mutating func forget() { points = [] }

    /// Takes in all that was said so far. A word gets the place of the moment in which it comes up first.
    public mutating func hears(_ text: String, at place: CGPoint?, in app: pid_t) {
        let place = place.flatMap { place in left.map { Self.near($0, place, 3) } ?? false ? nil : place }
        points = Self.words(in: text).enumerated().map { i, word in
            if i < points.count, let at = points[i].at { return Point(word: word, at: at, app: points[i].app) }
            return Point(word: word, at: place, app: app)
        }
    }

    /// What counts for a request in this app, each place only once.
    public func places(in app: pid_t) -> [Point] {
        points.reduce(into: []) { all, point in
            guard let at = point.at, point.app == app, all.count < 4, !(all.last?.at.map { Self.near($0, at, 12) } ?? false) else { return }
            all.append(point)
        }
    }

    private static func near(_ a: CGPoint, _ b: CGPoint, _ far: CGFloat) -> Bool { hypot(a.x - b.x, a.y - b.y) < far }

    // MARK: The pointer

    public static var place: CGPoint? { CGEvent(source: nil)?.location }

    /// Where the pointer is, if the person has used it lately. One that only lies there points at nothing.
    public static var now: CGPoint? {
        let still = [CGEventType.mouseMoved, .leftMouseDown, .leftMouseDragged].map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
        return still < 30 ? place : nil
    }

    // MARK: The words

    private static let pointing: Set<String> = [
        "this", "these", "that", "those", "here", "there", "pointer", "cursor", "mouse", "pointing",
        "ye", "yeh", "yah", "isko", "ise", "isse", "iska", "iski", "iske", "isme", "ismein", "ispe", "ispar", "inko", "inhe", "inhen", "inka", "inki", "inke", "yahan", "yaha", "yahaan", "idhar",
        "wo", "woh", "wahan", "waha", "vahan", "udhar",
        "यह", "ये", "इस", "इसे", "इसको", "इसका", "इसकी", "इसके", "इसमें", "इसपर", "इन", "इन्हें", "इनको", "इनका", "इनकी", "इनके", "यहाँ", "यहां", "इधर", "वह", "वो", "उस", "उसे", "उसको", "वहाँ", "वहां", "उधर",
        "das", "dies", "diese", "dieser", "dieses", "diesen", "diesem", "hier", "dort", "ça", "ceci", "cela", "cet", "cette", "ces", "celui", "celle", "ici", "là",
        "esto", "este", "esta", "estos", "estas", "eso", "ese", "esa", "aquí", "ahí", "allí", "isto", "isso", "esse", "essa", "aqui", "questo", "questa", "questi", "queste", "quello", "quella", "qui", "qua",
        "dit", "deze", "daar", "detta", "denna", "dette", "denne", "här", "bu", "bunu", "burada", "buraya", "ini", "itu", "sini", "tutaj", "tego",
    ]
    /// Hindi words that mean something else in English.
    private static let hindi: Set<String> = ["is", "in", "us", "use"]

    /// Words that are about something in front of them, without pointing at it.
    private static let objects: Set<String> = [
        "it", "them", "its", "selected", "selection", "highlighted", "text", "word", "words", "sentence", "paragraph", "lines", "file", "files", "folder", "folders",
        "translate", "rewrite", "rephrase", "shorten", "shorter", "longer", "summarize", "summarise", "summary", "explain", "grammar", "spelling", "typos",
        "anuvad", "chhota", "chota", "lamba", "अनुवाद", "छोटा", "लंबा", "फ़ाइल", "फाइल",
    ]

    /// Whether the words can be about what the person has selected or points at. Overheard ones that are
    /// not take no selection along.
    public static func refers(_ text: String) -> Bool {
        !words(in: text).isEmpty || text.lowercased().split { !$0.isLetter }.contains { objects.contains(String($0)) }
    }

    /// The words that point, in order. In letters that this list does not know, the whole request counts as one.
    static func words(in text: String) -> [String] {
        let all = text.lowercased().split { !$0.isLetter }.map(String.init)
        let isHindi = all.contains(where: hindi.contains) && Talk.isHindi(text)
        let found = all.filter { pointing.contains($0) || isHindi && hindi.contains($0) }
        guard found.isEmpty else { return found }
        return text.unicodeScalars.contains { $0.properties.isAlphabetic && $0.value >= 0x370 && !(0x900..<0x980 ~= $0.value) && !(0x1E00..<0x1F00 ~= $0.value) } ? [""] : []
    }
}

/// A part of an app as accessibility tells of it. A test plays one.
protocol Piece {
    func get(_ name: String) -> Any?
    /// Something that depends on another thing, such as the letters in a range.
    func ask(_ name: String, _ of: Any) -> Any?
    func can(_ name: String) -> Bool
    func part(_ name: String) -> Self?
    func parts(_ name: String) -> [Self]
}

extension Piece {
    func text(_ name: String) -> String { get(name) as? String ?? "" }
}

/// What "this", "these" and "here" can mean on the screen: what is selected, and whose window is under the pointer.
enum Here {
    /// Nobody waits longer than this, in seconds, however busy the app is.
    static let limit = 0.06
    /// Most letters of a selection that go along, and most names of files.
    static let letters = 4000
    static let names = 20
    /// Letters that are read beyond that, so that a secret at the cut is still known as one.
    private static let spare = 200

    /// What the person has selected in the app in front.
    struct Picked: Equatable, Sendable {
        var text = ""
        /// How many letters are selected, if that is more than `text`.
        var long = 0
        /// Typing replaces it.
        var over = false
        /// There may be more in its field.
        var rest = false
        var files: [String] = []
        /// How many files are selected.
        var many = 0

        var fields: [String: Any] {
            (text.isEmpty ? [:] : ["text": text, "long": long, "over": over, "rest": rest]).merging(many > 0 ? ["files": files, "many": many] : [:]) { $1 }
        }
    }

    private struct Real: Piece {
        let element: AXUIElement

        init(_ element: AXUIElement) {
            AXUIElementSetMessagingTimeout(element, Float(Here.limit))
            self.element = element
        }

        func get(_ name: String) -> Any? { AX.get(element, name) }
        func ask(_ name: String, _ of: Any) -> Any? { AX.ask(element, name, of as CFTypeRef) }
        func can(_ name: String) -> Bool { AX.settable(element, name) }
        func part(_ name: String) -> Real? { AX.element(element, name).map(Real.init) }
        func parts(_ name: String) -> [Real] { AX.elements(element, name).map(Real.init) }
    }

    /// Reads it, or gives up in time. `mask` hides what looks like a password or a key.
    static func read(_ app: NSRunningApplication, _ mask: @escaping @Sendable (String) -> String) async -> Picked {
        let pid = app.processIdentifier, name = app.localizedName ?? "", bundle = app.bundleIdentifier ?? ""
        return await soon { read(Real(AXUIElementCreateApplication(pid)), name, bundle, locked: IsSecureEventInputEnabled(), until: Date() + limit * 0.8, mask) } ?? Picked()
    }

    /// The answer of `work`, or nil when it takes too long. The work goes on without anybody then.
    static func soon(_ work: @escaping @Sendable () -> Picked) async -> Picked? {
        await Eyes.within(limit) {
            await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: work()) } }
        }
    }

    static func read(_ app: some Piece, _ name: String, _ bundle: String, locked: Bool, until: Date, _ mask: (String) -> String) -> Picked {
        var out = Picked()
        guard !locked, let focus = app.part(kAXFocusedUIElementAttribute) else { return out }
        var spot = Spot()
        (spot.app, spot.bundle, spot.role) = (name, bundle, focus.text(kAXRoleAttribute))
        spot.name = [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue"].lazy.map { focus.text($0) }.first { !$0.isEmpty } ?? ""
        spot.sub = Cover.sub(spot.role, focus.text(kAXSubroleAttribute), spot.name)
        // Not a letter is read from a password field or an app that is private.
        let shut = Dictate.shut(spot)
        guard shut == nil || shut == .terminal else { return out }
        let field = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(spot.role)
        if bundle == "com.apple.finder", !field {
            (out.files, out.many) = files(from: focus, until)
            return out
        }
        let (text, long) = selection(in: focus)
        guard text.contains(where: { !$0.isWhitespace }), Date() < until else { return out }
        let all = text.unicodeScalars.count
        if long > 0 || all > letters { out.long = max(long, all) }
        out.text = String(String.UnicodeScalarView(mask(String(String.UnicodeScalarView(text.unicodeScalars.prefix(letters + spare)))).unicodeScalars.prefix(letters)))
        // In a terminal it stands in what was printed, and letters on a page can be shortcuts.
        out.over = shut == nil && (focus.can(kAXValueAttribute) || field && focus.can(kAXSelectedTextAttribute))
        out.rest = (focus.get(kAXNumberOfCharactersAttribute) as? Int).map { $0 > max(long, text.utf16.count) } ?? true
        return out
    }

    /// The selected text, and how long it is if this is only its start.
    private static func selection(in focus: some Piece) -> (String, Int) {
        if let range = range(focus.get(kAXSelectedTextRangeAttribute)), range.length > letters + spare {
            var start = CFRange(location: range.location, length: letters + spare)
            if let value = AXValueCreate(.cfRange, &start), let text = focus.ask(kAXStringForRangeParameterizedAttribute, value) as? String, !text.isEmpty { return (plain(text), range.length) }
        }
        let text = focus.text(kAXSelectedTextAttribute)
        if !text.isEmpty { return (plain(text), 0) }
        // A page says it in another way than the Mac's own fields.
        guard let marks = focus.get("AXSelectedTextMarkerRange") else { return ("", 0) }
        return (plain(focus.ask("AXStringForTextMarkerRange", marks) as? String ?? ""), 0)
    }

    private static func plain(_ text: String) -> String { text.replacingOccurrences(of: "\r\n", with: "\n") }

    private static func range(_ value: Any?) -> CFRange? {
        guard let value = value as CFTypeRef?, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }

    // MARK: Files

    /// The names of what is selected in Finder, and how many there are. A list knows its rows, and the
    /// icons and columns know their children.
    private static func files(from focus: some Piece, _ until: Date) -> ([String], Int) {
        var here = Optional(focus)
        for _ in 0..<5 {
            guard let part = here, Date() < until, part.text(kAXRoleAttribute) != kAXWindowRole else { break }
            let all = [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute].lazy.map { part.parts($0) }.first { !$0.isEmpty } ?? []
            if !all.isEmpty {
                var found: [String] = []
                for one in all.prefix(names) where Date() < until { if let name = name(of: one, 0) { found.append(name) } }
                return found.isEmpty ? ([], 0) : (found, all.count)
            }
            here = part.part(kAXParentAttribute)
        }
        return ([], 0)
    }

    private static func name(of part: some Piece, _ depth: Int) -> String? {
        // The address has the end of the name too, which Finder may hide.
        if let url = part.get(kAXURLAttribute) as? URL, let name = (url as NSURL).filePathURL?.lastPathComponent, !name.isEmpty { return name }
        for own in ["AXFilename", kAXTitleAttribute, kAXValueAttribute] where !part.text(own).isEmpty { return part.text(own) }
        guard depth < 3 else { return nil }
        for child in part.parts(kAXChildrenAttribute).prefix(3) { if let name = name(of: child, depth + 1) { return name } }
        return nil
    }

    // MARK: Under the pointer

    /// A window on the screen.
    struct Pane: Sendable {
        let pid: pid_t, name: String, at: CGRect

        /// Only windows and menus. The Dock, the menu bar and drawings lie over the whole screen.
        init?(_ w: [String: Any]) {
            guard let layer = w[kCGWindowLayer as String] as? Int, 0..<20 ~= layer || layer == 101, w[kCGWindowAlpha as String] as? Double ?? 1 > 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let box = w[kCGWindowBounds as String] as? NSDictionary, let at = CGRect(dictionaryRepresentation: box) else { return nil }
            (self.pid, name, self.at) = (pid, w[kCGWindowOwnerName as String] as? String ?? "", at)
        }

        /// All of them, the one in front first.
        static func all() async -> [Pane] {
            (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap(Pane.init)
        }
    }

    /// The points as the engine reads them, beside a list of controls from the display `frame`. A place that
    /// the picture does not show, such as a private app, is left out.
    static func fields(_ points: [Finger.Point], in app: (pid: pid_t, name: String), panes: [Pane], on frame: CGRect, of displays: [CGRect], hide: [String], narrow: Bool,
                       bundle: (pid_t) -> String?) -> [[String: Any]] {
        points.compactMap { point in
            guard let at = point.at else { return nil }
            var out: [String: Any] = ["word": point.word, "x": at.x - frame.minX, "y": at.y - frame.minY]
            if !frame.contains(at) {
                guard let other = displays.firstIndex(where: { $0.contains(at) }) else { return nil }
                out["display"] = other + 1
            }
            if let pane = panes.first(where: { $0.at.contains(at) }), pane.pid != app.pid {
                let id = bundle(pane.pid) ?? ""
                if Cover.belongs(id, pane.name, pane.pid, to: app) { return out }
                guard !narrow, pane.pid != getpid(), !hide.contains(id), !Cover.popsUp(id) else { return nil }
                out["app"] = pane.name
            }
            return out
        }
    }
}
