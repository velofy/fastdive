import AppKit
import FastdiveKit

/// Shows new people what Fastdive can do, on their own screen.
@MainActor
final class Tour: Feature {
    private let dive: Dive

    init(_ dive: Dive) {
        self.dive = dive
    }
}
