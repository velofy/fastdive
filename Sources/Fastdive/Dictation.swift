import AppKit
import FastdiveKit

/// Writes what the person says where the cursor is.
@MainActor
final class Dictation: Feature {
    private let dive: Dive

    init(_ dive: Dive) {
        self.dive = dive
    }
}
