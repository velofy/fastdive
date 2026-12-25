import AppKit
import FastdiveKit

/// Keeps drawings as pictures.
@MainActor
final class Keep: Feature {
    private let dive: Dive

    init(_ dive: Dive) {
        self.dive = dive
    }
}
