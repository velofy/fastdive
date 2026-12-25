import AppKit
import FastdiveKit

/// Reaches the person by text when they are not at the Mac.
@MainActor
final class Away: Feature {
    private let dive: Dive

    init(_ dive: Dive, _ phone: Phone) {
        self.dive = dive
    }
}
