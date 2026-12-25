import CoreGraphics
import FastdiveKit
import Foundation

/// Works out where drawings have to go to stay on what they point at. It asks the apps, so it runs
/// beside the main thread, one step at a time.
final class Follower: @unchecked Sendable {
    /// How far something has gone since it was drawn, and how much of it shows.
    struct Place: Equatable, Sendable {
        var x = 0.0, y = 0.0, shown = 1.0
    }

    /// What one stroke of thought put on the screen: a shape with its note, or some words.
    struct Item: Sendable {
        let ids: ClosedRange<Int>
        /// The shape, or the words when there is none.
        let mark: CGRect
        /// The thing that it is about, if there is one.
        let about: CGRect?

        fileprivate(set) var place = Place()
        fileprivate(set) var pane: Pane?
        fileprivate var look = 0, window: Thing?
        /// Windows that lay over it already when it was drawn.
        fileprivate var over: Set<CGWindowID> = []
        /// The control that it stays with, others near it, and what they are in.
        fileprivate var spot: Anchor?
        fileprivate var near: [Anchor] = [], around: [Anchor] = []
        /// How far the control has gone in its window.
        fileprivate var scroll = CGVector.zero
        /// What the control scrolls in, with the window where it was at first.
        fileprivate var rim: CGRect?
        /// It goes the same way as this item, which is asked for both.
        fileprivate var lead: Int?
        fileprivate var lost: Double?, tried = 0.0
        /// The window shows another page now.
        fileprivate var away = false

        init(ids: ClosedRange<Int>, mark: CGRect, about: CGRect?) {
            (self.ids, self.mark, self.about) = (ids, mark, about)
        }

        fileprivate var key: Int { ids.lowerBound }
        fileprivate var page: Thing? { around.last { $0.role == "AXWebArea" }?.thing }
        /// The place that is asked for its control again.
        fileprivate var heart: CGPoint { spot.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } ?? CGPoint(x: mark.midX, y: mark.midY) }
    }

    struct Step: Sendable {
        var items: [Item] = []
        /// Something moves or fades, so the next step should come soon.
        var moving = false
        /// Their window is closed, or their page is gone.
        var gone: [ClosedRange<Int>] = []
    }

    private let desktop: Desktop
    private(set) var items: [Item] = []
    private var panes: [Pane] = []
    private var listed = -1.0, before = 0.0
    /// A page scrolls, so the windows stand still.
    private var scrolls = false
    /// When each window moved last, and how it was then.
    private var moves: [CGWindowID: (frame: CGRect, at: Double, carried: Bool)] = [:]
    /// When each window left the screen.
    private var left: [CGWindowID: Double] = [:]
    private var titles: [CGWindowID: (title: String, checks: Int)] = [:]
    private var known: [Thing: [Anchor]] = [:]
    /// Where the apps say that their windows are, in this step.
    private var told: [Thing: Whereabouts] = [:]
    private var look = 0

    /// A drawing that is hidden this much is hidden.
    private static let covered = 0.35
    private static let fade = 0.16
    /// A page that is gone may come back, such as after a reload.
    private static let patience = 10.0

    init(_ desktop: Desktop) { self.desktop = desktop }

    // MARK: Drawings come and go

    func add(_ new: Item, seen: Seen?) {
        var item = new
        defer { items.append(item) }
        panes = desktop.panes()
        guard let seen else { return }
        if seen.look != look { (look, known) = (seen.look, [:]) }
        (item.look, item.window) = (seen.look, seen.window)
        // The window may have moved since the look, and the drawing belongs where it was then.
        let now: CGRect? = if let window = seen.window, case .at(let frame) = desktop.place(of: window) { frame } else { nil }
        let theirs = panes.filter { $0.pid == seen.pid && $0.layer >= 0 && $0.layer < 20 }
        guard var pane = theirs.first(where: { now?.isNear($0.frame) ?? false }) ?? theirs.first(where: { $0.frame.intersects(item.mark) }) ?? theirs.first else { return }
        if titles[pane.id] == nil { titles[pane.id] = (seen.title, 0) }
        if moves[pane.id] == nil { moves[pane.id] = (pane.frame, -1, false) }
        item.over = Set(front(of: pane).filter { $0.frame.covers(item.mark) >= Self.covered }.map(\.id))
        if now?.isNear(pane.frame) ?? false, let then = seen.spots.first(where: { $0.thing == seen.window })?.frame { pane.frame = then }
        item.pane = pane

        guard let spot = Self.spot(for: item, in: seen.spots) else { return }
        // A note about the same control goes the same way.
        if let same = items.last(where: { $0.look == item.look && $0.spot?.thing == spot.thing }) {
            (item.spot, item.near, item.around, item.rim, item.lead) = (spot, same.near, same.around, same.rim, same.lead ?? same.key)
            return
        }
        item.spot = spot
        item.around = known[spot.thing] ?? desktop.around(spot.thing).map { up in
            var up = up
            up.frame = seen.spots.first { $0.thing == up.thing }?.frame ?? .null
            return up
        }
        known[spot.thing] = item.around
        // If the control goes, one beside it can still tell how far the page went.
        let inside = item.around.first { $0.holds && !$0.frame.isNull }?.frame ?? pane.frame
        item.near = Array(seen.spots.filter { !$0.holds && $0.thing != spot.thing && inside.contains($0.frame) && $0.frame.height < 200 }
            .sorted { $0.frame.distance(to: spot.frame) < $1.frame.distance(to: spot.frame) }.prefix(4))
    }

    /// The control that a drawing is about: the one with that frame, else the smallest one there.
    static func spot(for item: Item, in spots: [Anchor]) -> Anchor? {
        guard let about = item.about else { return nil }
        let middle = CGPoint(x: about.midX, y: about.midY)
        let all = spots.filter { !$0.holds && $0.frame.width > 0 && $0.frame.height > 0 }
        if about.width > 0, about.height > 0, let best = all.max(by: { $0.frame.likeness(to: about) < $1.frame.likeness(to: about) }), best.frame.likeness(to: about) > 0.3 { return best }
        let under = all.filter { $0.frame.contains(middle) }.min { $0.frame.area < $1.frame.area }
        return under ?? all.filter { $0.frame.distance(to: middle) < 14 }.min { $0.frame.distance(to: middle) < $1.frame.distance(to: middle) }
    }

    /// Forgets the drawings that are not there any more.
    func keep(_ ids: Set<Int>) {
        items.removeAll { ids.isDisjoint(with: $0.ids) }
        if items.isEmpty { (moves, left, titles, known) = ([:], [:], [:], [:]) }
    }

    /// The apps that the drawings lie on.
    var pids: Set<pid_t> { Set(items.compactMap(\.pane?.pid)) }

    // MARK: A step

    /// Looks where everything is now. A `calm` step comes a few times in a second while nothing
    /// moves, and looks at more. A `whole` one asks for each control by itself.
    func step(at now: Double, calm: Bool = false, whole: Bool = false) -> Step {
        var step = Step()
        let dt = min(max(now - before, 0), 1.0 / 30)
        before = now
        if calm || !scrolls || now - listed > 0.06 {
            panes = desktop.panes()
            listed = now
        }
        if calm { look(at: now) }
        (told, scrolls) = ([:], false)

        // Words in an empty place need to know first where the rest goes.
        for i in items.indices.filter({ items[$0].spot != nil }) + items.indices.filter({ items[$0].spot == nil }) {
            guard let home = items[i].pane else { continue }
            var (item, old) = (items[i], items[i].place)
            guard let pane = panes.first(where: { $0.id == home.id }) else {
                // On another Space, or minimized. Only a closed window takes its drawings along.
                let since = left[home.id] ?? now
                left[home.id] = since
                if calm, now - since > 0.4, desktop.isClosed(home.id, item.window) { step.gone.append(item.ids) }
                item.place.shown = 0
                step.moving = step.moving || old.shown > 0
                items[i] = item
                continue
            }
            left[home.id] = nil
            if let last = moves[home.id], last.frame != pane.frame {
                moves[home.id] = (pane.frame, now, last.frame.size == pane.frame.size)
                if last.frame.size != pane.frame.size { items.indices.forEach { if items[$0].pane?.id == home.id { items[$0].rim = nil } } }
                item.rim = items[i].rim
            }
            let move = CGVector(dx: pane.frame.minX - home.frame.minX, dy: pane.frame.minY - home.frame.minY)
            // While the window is dragged, its app hears of it later than the screen shows it.
            let carried = moves[home.id].map { $0.carried && now - $0.at < 0.12 } ?? false
            let front = front(of: pane)
            let cover = front.filter { !item.over.contains($0.id) }.map { $0.frame.covers(item.mark.offsetBy(dx: old.x, dy: old.y)) }.max() ?? 0
            if calm { item.over = item.over.filter { id in front.contains { $0.id == id && $0.frame.covers(item.mark.offsetBy(dx: old.x, dy: old.y)) >= Self.covered } } }
            // What nobody can see now is not worth a question to its app.
            if !carried, cover < 1 { follow(&item, pane, move, at: now, whole: whole) }

            var shown = 1 - ramp(cover, from: Self.covered, to: 0.65)
            if item.away || item.lost != nil { shown = 0 }
            if item.scroll != .zero, let rim = item.rim ?? friend(of: item)?.rim {
                let first = rim.covers(item.mark)
                if first > 0 { shown = min(shown, ramp(rim.covers(item.mark.offsetBy(dx: item.scroll.dx, dy: item.scroll.dy)) / first, from: 0.2, to: 0.7)) }
            }
            if let lost = item.lost, calm, now - lost > Self.patience, !item.around.contains(where: { desktop.place(of: $0.thing) != .gone }) { step.gone.append(item.ids) }
            scrolls = scrolls || item.scroll != items[i].scroll
            let change = min(max(shown - old.shown, -dt / Self.fade), dt / Self.fade)
            item.place = Place(x: move.dx + item.scroll.dx, y: move.dy + item.scroll.dy, shown: abs(shown - old.shown) <= abs(change) ? shown : old.shown + change)
            step.moving = step.moving || item.place != old || item.place.shown != shown
            items[i] = item
        }
        step.items = items
        return step
    }

    /// The windows that can lie over this one. Menus, the Dock and small helpers of its own app do not count.
    private func front(of pane: Pane) -> [Pane] {
        panes.prefix { $0.id != pane.id }.filter { $0.layer >= 0 && $0.layer < 20 && ($0.pid != pane.pid || !$0.title.isEmpty) }
    }

    /// Words in an empty place go along with what was drawn around them.
    private func friend(of item: Item) -> Item? {
        guard item.spot == nil else { return nil }
        return items.last { $0.spot != nil && $0.look == item.look && $0.pane?.id == item.pane?.id && ($0.rim ?? $0.pane?.frame)?.covers(item.mark) ?? 0 > 0.5 }
    }

    /// How far the thing has gone in its window.
    private func follow(_ item: inout Item, _ pane: Pane, _ move: CGVector, at now: Double, whole: Bool) {
        guard let spot = item.spot else {
            item.scroll = friend(of: item)?.scroll ?? .zero
            return
        }
        // On one page all go the same way, so one of them is asked for all.
        let first = item.lead.flatMap { key in items.first { $0.key == key && $0.lost == nil } }
        if !whole, let first, item.lost == nil {
            (item.scroll, item.rim) = (first.scroll, item.rim ?? first.rim)
            return
        }
        // The app and the screen do not hear of a new place of the window at the same time. What it
        // says about both of its things fits together.
        var move = move
        if let window = item.window, let home = item.pane?.frame {
            let place = told[window] ?? desktop.place(of: window)
            told[window] = place
            if case .at(let frame) = place { move = CGVector(dx: frame.minX - home.minX, dy: frame.minY - home.minY) }
        }
        switch desktop.place(of: spot.thing) {
        case .silent: return
        case .at(let frame):
            item.lost = nil
            item.scroll = frame.minus(spot.frame, move)
        case .gone:
            recover(&item, spot, move, at: now)
        }
        // The first small step says little about what else moves.
        if item.rim == nil, item.scroll.far >= 2 { edge(&item, pane, move) }
        if let first, first.scroll.isNear(item.scroll) { return }
        item.lead = items.first { $0.key < item.key && $0.lead == nil && $0.spot != nil && $0.lost == nil && $0.look == item.look && $0.pane?.id == pane.id && $0.page == item.page && $0.scroll.far >= 2 && $0.scroll.isNear(item.scroll) }?.key
    }

    /// Finds what the thing scrolls in: that is around it, and stays where it is. Out of that, it
    /// cannot be seen. What goes along with it can tell the way when the thing itself is gone.
    private func edge(_ item: inout Item, _ pane: Pane, _ move: CGVector) {
        var rim = pane.frame.offsetBy(dx: -move.dx, dy: -move.dy)
        for up in item.around where !up.frame.isNull && up.frame.contains(item.heart) {
            guard case .at(let now) = desktop.place(of: up.thing) else { continue }
            let gone = now.minus(up.frame, move)
            if gone.far < 1 {
                rim = rim.intersection(now.offsetBy(dx: -move.dx, dy: -move.dy))
            } else if gone.isNear(item.scroll), !item.near.contains(where: { $0.thing == up.thing }) {
                item.near.append(up)
            }
        }
        item.rim = rim
    }

    /// Pages make their controls new all the time. The new one is at the same place, with the same name.
    private func recover(_ item: inout Item, _ spot: Anchor, _ move: CGVector, at now: Double) {
        guard now - item.tried > 0.2 else { return }
        item.tried = now
        var beside: Anchor?
        for other in item.near where beside == nil {
            if case .at(let frame) = desktop.place(of: other.thing) { (beside, item.scroll) = (other, frame.minus(other.frame, move)) }
        }
        let place = CGPoint(x: item.heart.x + item.scroll.dx + move.dx, y: item.heart.y + item.scroll.dy + move.dy)
        let new = item.pane.flatMap { pane in
            desktop.hits(place, in: pane.pid).first { $0.role == spot.role && $0.name == spot.name && (!spot.name.isEmpty || abs($0.frame.width - spot.frame.width) < 3) }
        }
        if let new {
            item.spot?.thing = new.thing
            item.scroll = new.frame.minus(spot.frame, move)
            item.lost = nil
        } else if let beside {
            item.near.removeAll { $0.thing == beside.thing }
            item.spot = beside
            item.lost = nil
        } else {
            // Nothing of it is there, so there is nothing to point at.
            item.lost = item.lost ?? now
        }
    }

    // MARK: Now and then

    /// A browser shows another page in the same window. Its title tells, and only then it is asked.
    private func look(at now: Double) {
        for (id, all) in Dictionary(grouping: items.indices.filter { items[$0].page != nil }, by: { items[$0].pane?.id ?? 0 }) {
            guard let pane = panes.first(where: { $0.id == id }), let window = items[all[0]].window else { continue }
            let title = desktop.title(of: window)
            var known = titles[id] ?? (title, 0)
            // The page can come a moment after its title.
            if title != known.title { known = (title, 4) }
            if known.checks > 0 || all.contains(where: { items[$0].away }) {
                known.checks = max(known.checks - 1, 0)
                for page in Set(all.compactMap { items[$0].page }) {
                    let mine = all.filter { items[$0].page == page }, item = items[mine[0]], home = item.pane!.frame
                    let rim = item.rim ?? item.around.filter { $0.holds && !$0.frame.isNull }.reduce(home) { $0.intersection($1.frame) }
                    let middle = CGPoint(x: rim.midX + pane.frame.minX - home.minX, y: rim.midY + pane.frame.minY - home.minY)
                    guard let there = desktop.page(at: middle, in: pane.pid) else { continue }
                    mine.forEach { items[$0].away = there != page }
                }
            }
            titles[id] = known
        }
    }
}

private func ramp(_ v: Double, from: Double, to: Double) -> Double { min(max((v - from) / (to - from), 0), 1) }

private extension CGVector {
    var far: Double { hypot(dx, dy) }
    func isNear(_ v: CGVector) -> Bool { abs(dx - v.dx) < 1.5 && abs(dy - v.dy) < 1.5 }
}

extension CGRect {
    /// How far it has gone from where it was in its window.
    func minus(_ was: CGRect, _ move: CGVector) -> CGVector { CGVector(dx: minX - was.minX - move.dx, dy: minY - was.minY - move.dy) }
    var area: Double { isNull ? 0 : width * height }
    /// How much of `other` lies in it, from 0 to 1.
    func covers(_ other: CGRect) -> Double { other.area > 0 ? intersection(other).area / other.area : 0 }
    func likeness(to other: CGRect) -> Double {
        let both = intersection(other).area
        return both > 0 ? both / (area + other.area - both) : 0
    }
    func distance(to p: CGPoint) -> Double { hypot(max(minX - p.x, 0, p.x - maxX), max(minY - p.y, 0, p.y - maxY)) }
    func distance(to r: CGRect) -> Double { hypot(max(minX - r.maxX, 0, r.minX - maxX), max(minY - r.maxY, 0, r.minY - maxY)) }
    func isNear(_ r: CGRect) -> Bool { abs(minX - r.minX) < 3 && abs(minY - r.minY) < 3 && abs(width - r.width) < 3 && abs(height - r.height) < 3 }
}
