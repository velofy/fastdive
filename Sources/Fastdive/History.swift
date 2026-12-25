import AppKit
import FastdiveKit

/// What Fastdive did, for the person to read later.
@MainActor
final class History: Feature {
    private let dive: Dive

    init(_ dive: Dive) {
        self.dive = dive
    }
}
