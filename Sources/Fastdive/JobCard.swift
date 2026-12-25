import FastdiveKit
import Observation
import SwiftUI

/// Hands the person the page of a job, above the place where the mascot rests. It goes away by
/// itself, and while Fastdive works, because it must not lie where a click goes.
@MainActor
final class JobCard {
    private let dive: Dive
    private var panel: Panel?
    private var waiting: Task<Void, Never>?

    init(_ dive: Dive) {
        self.dive = dive
        dive.onNote.append { [weak self] in if case .asked = $0 { self?.panel?.orderOut(nil) } }
    }

    /// Its buttons work at the first click, though the panel is not the key window.
    private final class First<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    func show(_ job: Jobs.Job, open: @escaping () -> Void) {
        let panel = panel ?? Panel(clicks: true)
        self.panel = panel
        panel.orderOut(nil)
        let done = job.state == .done
        panel.contentView = First(rootView: JobCardView(name: job.name, about: done ? Self.about(job) : "Not finished", text: job.text) { [weak self] in
            self?.leave()
            open()
        } close: { [weak self] in self?.leave() })
        waiting?.cancel()
        waiting = Task { [dive] in
            var left = 45.0
            while left > 0, !Task.isCancelled {
                let free = dive.phase != .working && dive.question == nil
                if free, !panel.isVisible { rise(panel) } else if !free, panel.isVisible { panel.orderOut(nil) }
                // It stays while the pointer is on it.
                if free, !panel.frame.insetBy(dx: JobCardView.room, dy: JobCardView.room).contains(NSEvent.mouseLocation) { left -= 0.25 }
                try? await Task.sleep(for: .seconds(0.25))
            }
            if !Task.isCancelled { leave() }
        }
    }

    private static func about(_ job: Jobs.Job) -> String {
        let pages = job.work?.pages.count ?? 0
        return pages == 0 ? "Ready to read" : "Ready, from \(Jobs.count(pages, "web page", "web pages"))"
    }

    private func rise(_ panel: Panel) {
        guard let view = panel.contentView else { return }
        let area = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let size = view.fittingSize
        // The words of the mascot stand below it.
        let frame = NSRect(x: area.maxX - size.width + JobCardView.room - 18, y: area.minY + 104 - JobCardView.room, width: size.width, height: size.height)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(still ? frame : frame.offsetBy(dx: 0, dy: -10), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.3
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            panel.animator().alphaValue = 1
            if !still { panel.animator().setFrame(frame, display: true) }
        }
    }

    private func leave() {
        waiting?.cancel()
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.18
            panel.animator().alphaValue = 0
        } completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } }
    }
}

/// Whether the pointer is on the card.
@MainActor
@Observable
final class Hover { var over = false }

/// The page itself, small, beside its name.
struct JobCardView: View {
    let name: String
    let about: String
    let text: String
    let open: () -> Void
    let close: () -> Void
    /// The room around it is for its shadow.
    static let room: CGFloat = 28
    let hover = Hover()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Button(action: open) {
            HStack(spacing: 16) {
                sheet
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.system(size: 15, weight: .semibold, design: .rounded)).lineLimit(2)
                    Text(about).font(.system(size: 13, design: .rounded)).foregroundStyle(.white.opacity(0.65))
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 20)
            }
            .foregroundStyle(.white)
            .padding(.leading, 18)
            .padding(.trailing, 14)
            .frame(width: 304, height: 92)
            .background(Color(cgColor: Arrow.ink))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.14), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(name)")
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 30, height: 30)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .padding(4)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
        .onHover { hover.over = $0 }
        .padding(Self.room)
    }

    /// The top of what the job wrote, on paper that looks out of the card. It comes up a little
    /// under the pointer.
    private var sheet: some View {
        let words = Paper.plain(String(text.prefix(1500)))
        let title = text.split(separator: "\n").first.map { Paper.plain(String($0)) } ?? name
        let rest = words.hasPrefix(title) ? words.dropFirst(title.count).drop(while: \.isWhitespace) : words[...]
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 6.5, weight: .bold, design: .rounded)).lineLimit(2)
            Text(String(rest.prefix(500)))
                .font(.system(size: 4))
                .lineSpacing(1)
                .opacity(0.72)
        }
        .foregroundStyle(Color(cgColor: Arrow.ink))
        .padding(.horizontal, 7)
        .padding(.top, 8)
        .frame(width: 62, height: 90, alignment: .topLeading)
        .background(Color(white: 0.97), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .clipped()
        .shadow(color: .black.opacity(0.4), radius: 5, y: 2)
        .rotationEffect(.degrees(-5))
        .offset(y: hover.over && !still ? 14 : 20)
        .animation(.spring(duration: 0.3), value: hover.over)
        .accessibilityHidden(true)
    }
}
