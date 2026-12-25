import AppKit
import FastdiveKit

/// Requests that run by themselves at a set time.
@MainActor
final class Routines: Feature {
    private let dive: Dive

    init(_ dive: Dive) {
        self.dive = dive
    }
}
