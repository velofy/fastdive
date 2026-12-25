import AppKit
import FastdiveKit
import SwiftUI

/// Keeps the drawings on what they point at: they go along when it moves or scrolls, and fade while
/// it cannot be seen. It works only while something is drawn. See `Follower`.
@MainActor
@Observable
final class Ties {
    /// Where the drawings are now, by their number. One that is not here is where it was drawn.
    private(set) var places: [Int: Follower.Place] = [:]
    /// What Fastdive wrote, by the number of the drawing.
    @ObservationIgnored private(set) var texts: [Int: String] = [:]
    /// What the windows are asked with. Without it, drawings stand still.
    @ObservationIgnored var desktop: Desktop? { didSet { follower = desktop.map(Follower.init) } }
    /// The display with the drawings, in the coordinates of events. It is the one that their window is on.
    @ObservationIgnored var display = CGRect.zero
    @ObservationIgnored var onDisplay: (() -> Void)?
    /// They went somewhere, so what was beside them is not any more.
    @ObservationIgnored var onMove: (() -> Void)?
    /// Drawings whose window is closed.
    @ObservationIgnored var onGone: ((Set<Int>) -> Void)?
    /// All of them are hidden now, or not any more.
    @ObservationIgnored var onSeen: ((Bool) -> Void)?
    /// The window that a drawing lies on.
    @ObservationIgnored private(set) var panes: [Int: Pane] = [:]

    @ObservationIgnored private var follower: Follower?
    @ObservationIgnored private var ids: Set<Int> = []
    /// The corner of the display that each drawing was made for.
    @ObservationIgnored private var corners: [Int: CGPoint] = [:]
    @ObservationIgnored private let queue = DispatchQueue(label: "co.velofy.fastdive.ties", qos: .userInteractive)
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var space: NSObjectProtocol?
    /// When something moved last, and how many calm steps there were.
    @ObservationIgnored private var moved = 0.0
    @ObservationIgnored private var calm = 0
    @ObservationIgnored private(set) var seen = true { didSet { if seen != oldValue { onSeen?(seen) } } }

    // MARK: Where drawings are

    func shows(_ id: Int) -> Bool { places[id]?.shown ?? 1 > 0.5 }

    func shift(of id: Int) -> CGVector {
        guard let place = places[id], let at = corners[id] else { return .zero }
        return CGVector(dx: place.x + at.x - display.minX, dy: place.y + at.y - display.minY)
    }

    func bounds(of drawing: Drawing) -> CGRect { CGRect(origin: drawing.bounds.origin.moved(shift(of: drawing.id)), size: drawing.bounds.size) }

    // MARK: Drawings come and go

    /// Ties new drawings to what lies under them.
    func add(_ c: Command, _ new: [Drawing], on display: CGRect) {
        guard let first = new.first, let last = new.last else { return }
        (places, corners) = (places.filter { ids.contains($0.key) }, corners.filter { ids.contains($0.key) })
        for d in new {
            ids.insert(d.id)
            corners[d.id] = display.origin
        }
        if let text = c.text, !text.isEmpty { texts[last.id] = text }
        guard let follower, let desktop else { return }
        let shapes = new.filter { $0.size == 0 }
        let mark = (shapes.isEmpty ? new : shapes).reduce(CGRect.null) { $0.union($1.bounds) }.offsetBy(dx: display.minX, dy: display.minY)
        let about = c.on.flatMap { $0.count == 4 ? CGRect(x: $0[0] + display.minX, y: $0[1] + display.minY, width: $0[2], height: $0[3]) : nil }
        let (item, seen) = (Follower.Item(ids: first.id...last.id, mark: mark, about: about), desktop.seen)
        queue.async { [weak self] in
            follower.add(item, seen: seen)
            desktop.listen(to: follower.pids) { DispatchQueue.main.async { MainActor.assumeIsolated { self?.wake() } } }
        }
        begin()
    }

    /// Lets go of drawings that are not there any more.
    func keep(_ left: [Drawing]) {
        let now = Set(left.map(\.id))
        guard ids.contains(where: { !now.contains($0) }) else { return }
        // Their places stay, because they still fade there.
        ids = now
        texts = texts.filter { now.contains($0.key) }
        if now.isEmpty {
            end()
            (panes, seen) = ([:], true)
        }
        guard let follower, let desktop else { return }
        queue.async {
            follower.keep(now)
            if now.isEmpty { desktop.listen(to: []) {} }
        }
    }

    // MARK: Time

    private func begin() {
        guard timer == nil else { return wake() }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Scrolling, and dragging a window or a scroll bar.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel, .leftMouseDragged]) { [weak self] _ in self?.wake() }
        space = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake() }
        }
    }

    private func end() {
        timer?.invalidate()
        link?.invalidate()
        monitor.map(NSEvent.removeMonitor)
        space.map(NSWorkspace.shared.notificationCenter.removeObserver)
        (timer, link, monitor, space) = (nil, nil, nil, nil)
    }

    /// Something may move now, so it looks at each frame of the display for a moment.
    private func wake() {
        moved = CACurrentMediaTime()
        guard timer != nil, link == nil else { return }
        link = (NSScreen.main ?? NSScreen.screens.first)?.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func tick() {
        if CACurrentMediaTime() - moved < 0.35 { return step() }
        link?.invalidate()
        link = nil
        // Everything stands still again, so each one can be put right.
        step(calm: true, whole: true)
    }

    private func look() {
        guard link == nil else { return }
        calm += 1
        step(calm: true, whole: calm % 4 == 0)
    }

    private func step(calm: Bool = false, whole: Bool = false) {
        guard let follower, !busy else { return }
        busy = true
        queue.async { [weak self] in
            let step = follower.step(at: CACurrentMediaTime(), calm: calm, whole: whole)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(step) } }
        }
    }

    private func take(_ step: Follower.Step) {
        busy = false
        guard !ids.isEmpty else { return }
        if step.moving { wake() }
        var new = places
        for item in step.items { item.ids.forEach { new[$0] = item.place } }
        move(with: step.items.last { $0.pane != nil })
        if new != places {
            places = new
            onMove?()
        }
        panes = step.items.reduce(into: [:]) { all, item in item.ids.forEach { all[$0] = item.pane } }
        seen = ids.contains(where: shows)
        let gone = Set(step.gone.joined()).intersection(ids)
        if !gone.isEmpty { onGone?(gone) }
    }
}

extension Ties {
    /// A window that goes to another display takes the sheet with it.
    private func move(with item: Follower.Item?) {
        guard let item else { return }
        let middle = CGPoint(x: item.mark.midX + item.place.x, y: item.mark.midY + item.place.y)
        guard !display.contains(middle), let next = NSScreen.screens.map({ Stage.flip($0.frame) }).first(where: { $0.contains(middle) }) else { return }
        display = next
        onDisplay?()
    }
}

/// Puts a drawing where the thing is now that it points at.
struct Tied: ViewModifier {
    let ties: Ties
    let id: Int

    func body(content: Content) -> some View {
        let way = ties.shift(of: id)
        content.offset(x: way.dx, y: way.dy).opacity(ties.places[id]?.shown ?? 1)
            .transition(.asymmetric(insertion: .identity, removal: .opacity))
    }
}

extension CGPoint {
    func moved(_ way: CGVector, _ much: CGFloat = 1) -> CGPoint { CGPoint(x: x + way.dx * much, y: y + way.dy * much) }
}
