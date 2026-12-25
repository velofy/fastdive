import Foundation
import Observation

/// The one file behind the history, which only this account can read. Each line is a whole request as
/// JSON. One that goes on is written again below, and its last line counts. So when Fastdive dies in the
/// middle of a line, only that line is lost.
@MainActor
@Observable
final class Ledger {
    /// The oldest first.
    private(set) var deeds: [Deed] = []

    @ObservationIgnored let file: URL
    @ObservationIgnored private let days: Double
    /// Bytes that are kept. The file can grow to twice as much before it is written anew.
    @ObservationIgnored private let most: Int
    @ObservationIgnored private var size = 0
    /// The end of the file is not the end of a line.
    @ObservationIgnored private var torn = false
    @ObservationIgnored private let encoder = JSONEncoder()
    private var fresh: URL { file.appendingPathExtension("new") }

    init(_ file: URL, days: Double = 30, most: Int = 1_000_000) {
        (self.file, self.days, self.most) = (file, days, most)
        encoder.dateEncodingStrategy = .secondsSince1970
        // A new file that did not take the place of the old one in time.
        unlink(fresh.path)
        guard let data = try? Data(contentsOf: file), !data.isEmpty else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var places: [UUID: Int] = [:]
        for line in data.split(separator: 10) {
            guard let deed = try? decoder.decode(Deed.self, from: Data(line)) else { continue }
            if let i = places[deed.id] {
                deeds[i] = deed
            } else {
                places[deed.id] = deeds.count
                deeds.append(deed)
            }
        }
        size = data.count
        torn = data.last != 10
        if torn || size > most { rewrite() } else { prune() }
    }

    func put(_ deed: Deed) {
        if let i = deeds.lastIndex(where: { $0.id == deed.id }) { deeds[i] = deed } else { deeds.append(deed) }
        guard let line = try? encoder.encode(deed) else { return }
        write((torn ? Data([10]) : Data()) + line + Data([10]))
        if size > most * 2 { rewrite() } else { prune() }
    }

    /// Forgets one, also in the file.
    func drop(_ id: UUID) {
        let count = deeds.count
        deeds.removeAll { $0.id == id }
        if deeds.count != count { rewrite() }
    }

    func clear() {
        deeds = []
        (size, torn) = (0, false)
        unlink(file.path)
        unlink(fresh.path)
    }

    /// Lets go of what is too old.
    func prune() {
        if let first = deeds.first, old(first) { rewrite() }
    }

    private func old(_ deed: Deed) -> Bool { deed.at.timeIntervalSinceNow < -days * 86400 }

    // MARK: The file

    private func write(_ data: Data) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let isNew = size == 0
        let to = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard to >= 0 else { return }
        defer { close(to) }
        fchmod(to, 0o600)
        let wrote = data.withUnsafeBytes { Darwin.write(to, $0.baseAddress, $0.count) }
        // The disk can be full.
        torn = wrote != data.count
        size += max(wrote, 0)
        if isNew { stays(file) }
    }

    /// Writes what is still kept to a new file, which then takes the place of the old one at once.
    private func rewrite() {
        var left = most
        var lines: [Data] = [], kept: [Deed] = []
        for deed in deeds.reversed() {
            guard !old(deed), let line = try? encoder.encode(deed), line.count < left || lines.isEmpty else { break }
            left -= line.count + 1
            lines.append(line)
            kept.append(deed)
        }
        if kept.count != deeds.count { deeds = kept.reversed() }
        guard !lines.isEmpty else { return clear() }
        let data = lines.reversed().reduce(into: Data()) { $0 += $1 + Data([10]) }
        unlink(fresh.path)
        let to = open(fresh.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard to >= 0 else { return }
        let wrote = data.withUnsafeBytes { Darwin.write(to, $0.baseAddress, $0.count) }
        let safe = wrote == data.count && fsync(to) == 0
        close(to)
        stays(fresh)
        guard safe, rename(fresh.path, file.path) == 0 else { return _ = unlink(fresh.path) }
        (size, torn) = (data.count, false)
    }

    /// A backup would keep it for longer than its days.
    private func stays(_ file: URL) {
        var file = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }
}
