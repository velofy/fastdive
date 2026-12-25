import AppKit
import FastdiveKit

/// Questions of other apps on the screen, which the person can answer aloud.
@MainActor
final class Prompts: Feature {
    private let dive: Dive

    init(_ dive: Dive) {
        self.dive = dive
    }
}
