import AppKit
import FastdiveKit

/// Longer work in the background.
@MainActor
final class Jobs: Feature {
    private let dive: Dive

    init(_ dive: Dive) {
        self.dive = dive
    }
}
