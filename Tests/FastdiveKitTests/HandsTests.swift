import AppKit
import Carbon.HIToolbox
@testable import FastdiveKit
import Testing

/// What the hand sends out: which events, in which order, with which keys, where and when.
@MainActor
@Suite(.serialized)
struct HandsTests {
    /// A Mac that only keeps the events, and knows what is down after them.
    private final class Mac: @unchecked Sendable {
        let hands = Hands()
        private(set) var events: [CGEvent] = [], times: [Double] = []
        private(set) var button: CGPoint?, keys: [Int] = []
        /// Where a button came up, and with which keys.
        private(set) var dropped: CGPoint?, dropFlags: CGEventFlags = []
        /// The person says stop right after this many events, of one kind or of all.
        var stopAfter = Int.max, stopKind: CGEventType?
        private var pointer = CGPoint(x: 5, y: 5)

        init() {
            hands.isOwn = { _ in false }
            hands.pointer = { [unowned self] in pointer }
            hands.post = { [unowned self] in take($0) }
        }

        private func take(_ e: CGEvent) {
            events.append(e)
            times.append(CACurrentMediaTime())
            let code = Int(e.getIntegerValueField(.keyboardEventKeycode))
            switch e.type {
            case .leftMouseDown, .rightMouseDown: button = e.location
            case .leftMouseUp, .rightMouseUp: (button, dropped, dropFlags) = (nil, e.location, e.held)
            case .flagsChanged: if let i = keys.firstIndex(of: code) { keys.remove(at: i) } else { keys.append(code) }
            default: break
            }
            if [.mouseMoved, .leftMouseDragged].contains(e.type) { pointer = e.location }
            if stopKind == nil || stopKind == e.type, events.count(where: { stopKind == nil || $0.type == stopKind }) == stopAfter { hands.halt() }
        }

        var isFree: Bool { button == nil && keys.isEmpty && (events.last { $0.type == .flagsChanged }?.held ?? []) == [] }
        var kinds: [CGEventType] { events.map(\.type).filter { $0 != .mouseMoved } }
        func only(_ type: CGEventType) -> [CGEvent] { events.filter { $0.type == type } }
        func time(_ type: CGEventType, last: Bool = false) -> Double { times[(last ? events.lastIndex { $0.type == type } : events.firstIndex { $0.type == type })!] }

        func run(_ json: String, at corner: CGPoint = .zero) async throws -> String? {
            let step = try JSONDecoder().decode(Command.self, from: Data(json.utf8))
            return await hands.run(step, on: CGRect(origin: corner, size: CGSize(width: 1000, height: 800)), front: nil, turn: hands.now)
        }
    }

    private nonisolated static let click = #"{"do":"step","verb":"click","x":100,"y":100"#, drag = #"{"do":"step","verb":"drag","x":100,"y":100,"x2":600,"y2":400"#
    private nonisolated static let way = drag + #","way":["# + (1...60).map { "\(100 + $0 * 8),\($0 % 2 == 0 ? 100 : 160)" }.joined(separator: ",") + ",600,400]"

    // MARK: Held keys

    /// macOS stopped the app in the middle of a request, because the hands asked for the keyboard on their
    /// own queue. `Layout.read` can't be called there any more, and asking from there must not hang.
    @Test func theKeyboardIsReadOnTheMainThread() async {
        let here = Layout.code(for: "a")
        #expect(here != nil)
        let there = await withTaskGroup(of: CGKeyCode?.self) { all in
            for _ in 0..<8 { all.addTask { await withCheckedContinuation { done in DispatchQueue(label: "hands").async { done.resume(returning: Layout.code(for: "a")?.key) } } } }
            return await all.reduce(into: []) { $0.append($1) }
        }
        #expect(there == Array(repeating: here?.key, count: 8))
    }

    @Test func aShiftClick() async throws {
        let mac = Mac()
        #expect(try await mac.run(Self.click + #","shift":true,"cmd":true}"#) == nil)
        #expect(mac.kinds == [.flagsChanged, .flagsChanged, .leftMouseDown, .leftMouseUp, .flagsChanged, .flagsChanged])
        // The keys come one after the other, and the last one goes first.
        let keys = mac.only(.flagsChanged)
        #expect(keys.map(\.held) == [.maskShift, [.maskShift, .maskCommand], .maskShift, []])
        #expect(keys.map { Int($0.getIntegerValueField(.keyboardEventKeycode)) } == [kVK_Shift, kVK_Command, kVK_Command, kVK_Shift])
        #expect((mac.only(.leftMouseDown) + mac.only(.leftMouseUp)).allSatisfy { $0.held == [.maskShift, .maskCommand] })
        // On its way there no key is down.
        #expect(mac.only(.mouseMoved).allSatisfy { $0.held == [] } && mac.isFree)
        #expect(mac.events.allSatisfy { $0.getIntegerValueField(.eventSourceUserData) == Hands.tag })
        // The app gets some frames to see the key.
        #expect(mac.time(.leftMouseDown) - mac.time(.flagsChanged) >= 0.034)
    }

    @Test func withoutKeysNothingChanges() async throws {
        let mac = Mac()
        #expect(try await mac.run(Self.click + "}") == nil)
        #expect(mac.kinds == [.leftMouseDown, .leftMouseUp] && mac.events.allSatisfy { $0.held == [] })
    }

    @Test func threeClicksTakeTheLine() async throws {
        let mac = Mac()
        #expect(try await mac.run(Self.click.replacingOccurrences(of: "click", with: "triple_click") + "}") == nil)
        #expect(mac.kinds == [.leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp])
        #expect(mac.events.filter { $0.type != .mouseMoved }.map { $0.getIntegerValueField(.mouseEventClickState) } == [1, 1, 2, 2, 3, 3])
        #expect(mac.time(.leftMouseUp, last: true) - mac.time(.leftMouseDown) < NSEvent.doubleClickInterval)
    }

    // MARK: Drags

    @Test func aDragGoesStraight() async throws {
        let mac = Mac()
        #expect(try await mac.run(Self.drag + #","opt":true}"#, at: CGPoint(x: 1000, y: 0)) == nil)
        let moves = mac.only(.leftMouseDragged)
        // Without events on the way, a canvas sees no drag at all.
        #expect(moves.count > 5 && moves.allSatisfy { $0.held == .maskAlternate })
        #expect(moves.allSatisfy { abs(($0.location.x - 1100) * 0.6 - ($0.location.y - 100)) < 1.5 })
        #expect(mac.only(.leftMouseDown).first?.location == CGPoint(x: 1100, y: 100))
        #expect(mac.dropped == CGPoint(x: 1600, y: 400) && mac.dropFlags == .maskAlternate && mac.isFree)
        // How far it went is in the events too.
        #expect(sum(moves, .mouseEventDeltaX) == 500 && sum(moves, .mouseEventDeltaY) == 300)
        // It rests before it moves and before it lets go.
        #expect(mac.time(.leftMouseDragged) - mac.time(.leftMouseDown) >= 0.055)
        let there = try #require(zip(mac.events, mac.times).first { $0.0.type == .leftMouseDragged && $0.0.location == CGPoint(x: 1600, y: 400) }?.1)
        #expect(mac.time(.leftMouseUp) - there >= 0.055)
    }

    @Test func aDrawingGoesThroughAllPlaces() async throws {
        for pace in Pace.allCases {
            let mac = Mac()
            mac.hands.pace = pace
            #expect(try await mac.run(Self.way + "}") == nil)
            let moves = mac.only(.leftMouseDragged).map(\.location)
            var want = (1...60).map { (i: Int) in CGPoint(x: 100 + i * 8, y: i % 2 == 0 ? 100 : 160) }
            want.append(CGPoint(x: 600, y: 400))
            #expect(Array(moves.prefix(61)) == want)
            #expect(mac.kinds.first == .leftMouseDown && mac.kinds.last == .leftMouseUp && mac.dropped == CGPoint(x: 600, y: 400) && mac.isFree)
            // As slow at every pace: 60 ticks of 8 ms lie between the first and the last place.
            let times = zip(mac.events, mac.times).filter { $0.0.type == .leftMouseDragged }.map(\.1)
            #expect(times[60] - times[0] >= 0.45, "\(pace)")
        }
    }

    // MARK: Scrolling

    @Test func itScrollsBothWays() async throws {
        for (json, down, right) in [(#""amount":10"#, -180, 0), (#""across":10"#, 0, -180), (#""amount":-5,"across":-20"#, 90, 360), (#""amount":9999,"across":-9999"#, -7200, 7200)] {
            let mac = Mac()
            #expect(try await mac.run(#"{"do":"step","verb":"scroll","x":300,"y":200,\#(json)}"#) == nil)
            let turns = mac.only(.scrollWheel)
            #expect(sum(turns, .scrollWheelEventPointDeltaAxis1) == down && sum(turns, .scrollWheelEventPointDeltaAxis2) == right, "\(json)")
            // It goes to what is under the pointer, so that is the place which was named.
            #expect(mac.only(.mouseMoved).last?.location == CGPoint(x: 300, y: 200) && (4...24).contains(turns.count))
        }
    }

    @Test func aScrollWithCommandZooms() async throws {
        let mac = Mac()
        #expect(try await mac.run(#"{"do":"step","verb":"scroll","x":300,"y":200,"amount":-5,"cmd":true}"#) == nil)
        #expect(mac.kinds.first == .flagsChanged && mac.kinds.last == .flagsChanged && mac.only(.scrollWheel).allSatisfy { $0.held == .maskCommand } && mac.isFree)
    }

    // MARK: Pace

    /// The engine proves how long a glide takes at most, and no pace is slower than that.
    @Test func noPaceIsSlowerThanTheProof() {
        for pace in Pace.allCases {
            #expect(pace.part <= 1 && Glide(from: .zero, to: CGPoint(x: 90000, y: 90000)).seconds * pace.part <= 0.18)
        }
        #expect(Pace.allCases.map { $0.by(1) } == [.balanced, .fast, nil] && Pace.allCases.map { $0.by(-1) } == [nil, .calm, .balanced])
    }

    @Test func fastIsFaster() async throws {
        var took: [Pace: Double] = [:]
        for pace in Pace.allCases {
            let mac = Mac()
            mac.hands.pace = pace
            #expect(try await mac.run(Self.drag + "}") == nil)
            took[pace] = mac.times.last! - mac.times[0]
            // Also then an app sees the button for two frames before it moves, and two before it lets go.
            #expect(mac.time(.leftMouseDragged) - mac.time(.leftMouseDown) >= 0.034 && mac.isFree)
        }
        #expect(took[.fast]! < took[.balanced]! - 0.05)
    }

    @Test func onlyCalmRests() async {
        for pace in Pace.allCases {
            let hands = Hands()
            hands.pace = pace
            let start = CACurrentMediaTime()
            await hands.rest(turn: hands.now)
            #expect(pace == .calm ? CACurrentMediaTime() - start >= 0.69 : CACurrentMediaTime() - start < 0.2)
        }
        // A stop ends it, and an old one does not begin.
        let hands = Hands()
        hands.pace = .calm
        let turn = hands.now, start = CACurrentMediaTime()
        Task.detached {
            try? await Task.sleep(for: .milliseconds(50))
            hands.halt()
        }
        await hands.rest(turn: turn)
        await hands.rest(turn: turn)
        #expect(CACurrentMediaTime() - start < 0.5)
    }

    // MARK: A stop in the middle

    /// A key that stays down on somebody's Mac is the worst that this hand could do.
    @Test(arguments: [
        click + #","shift":true,"cmd":true}"#, click.replacingOccurrences(of: "click", with: "triple_click") + #","opt":true}"#, click.replacingOccurrences(of: "click", with: "right_click") + #","ctrl":true}"#,
        drag + "}", drag + #","opt":true,"shift":true}"#, drag + #","shift":true,"way":[300,100,300,300,600,400]}"#, #"{"do":"step","verb":"scroll","x":300,"y":200,"amount":40,"across":9,"cmd":true}"#,
    ]) func nothingStaysDown(_ json: String) async throws {
        let whole = Mac()
        whole.hands.pace = .fast
        #expect(try await whole.run(json) == nil && whole.isFree)
        for n in 1...whole.events.count {
            let mac = Mac()
            mac.hands.pace = .fast
            mac.stopAfter = n
            let answer = try await mac.run(json)
            #expect(mac.isFree, "after event \(n): \(String(describing: mac.button)) \(mac.keys)")
            // A glide has as many events as fit into its time, so the last stops can come too late.
            #expect(answer == (mac.events.count < n ? nil : "it was stopped"), "after event \(n)")
        }
    }

    /// Nobody has weighed the place where it was stopped.
    @Test func aStoppedDragDropsNothingOnTheWay() async throws {
        for json in [Self.drag, Self.way] {
            for (kind, n) in [(.flagsChanged, 1), (.leftMouseDown, 1), (.leftMouseDragged, 1), (.leftMouseDragged, 3), (.leftMouseDragged, 6)] as [(CGEventType, Int)] {
                let mac = Mac()
                (mac.stopKind, mac.stopAfter) = (kind, n)
                #expect(try await mac.run(json + #","opt":true}"#) == "it was stopped")
                // The key came up first, or the app would leave a copy. Before the button is down there is nothing to let go.
                #expect(mac.dropped == (kind == .flagsChanged ? nil : CGPoint(x: 100, y: 100)) && mac.dropFlags == [] && mac.isFree, "\(kind) \(n)")
            }
        }
    }

    /// The app quits in the middle.
    @Test func itLetsGoBeforeItQuits() async throws {
        for wait in [60, 120, 250, 400] {
            let mac = Mac(), json = Self.way + #","shift":true}"#
            async let answer = mac.run(json)
            try await Task.sleep(for: .milliseconds(wait))
            let start = CACurrentMediaTime()
            mac.hands.letGo()
            #expect(mac.isFree && CACurrentMediaTime() - start < 0.4)
            #expect(try await answer == "it was stopped")
            #expect(mac.isFree)
        }
        // With nothing down it does not wait at all.
        let start = CACurrentMediaTime()
        Hands().letGo()
        #expect(CACurrentMediaTime() - start < 0.05)
    }

    @Test func anOldStepNeverBegins() async throws {
        let mac = Mac(), turn = mac.hands.now
        mac.hands.halt()
        let step = try JSONDecoder().decode(Command.self, from: Data((Self.drag + #","opt":true}"#).utf8))
        #expect(await mac.hands.run(step, on: .zero, front: nil, turn: turn) == "it was stopped")
        #expect(mac.events.isEmpty)
    }
}

private func sum(_ events: [CGEvent], _ field: CGEventField) -> Int64 { events.reduce(0) { $0 + $1.getIntegerValueField(field) } }

private extension CGEvent {
    /// Only the keys that change what a click does.
    var held: CGEventFlags { flags.intersection([.maskShift, .maskCommand, .maskAlternate, .maskControl]) }
}
