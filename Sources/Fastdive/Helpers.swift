import AppKit
import FastdiveKit

/// The person's coding agents, such as Claude Code and Codex: what they do, and what they ask.
@MainActor
final class Helpers: Feature {
    private let dive: Dive

    init(_ dive: Dive) {
        self.dive = dive
    }
}
