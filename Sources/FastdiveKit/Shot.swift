import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// The part of a display that goes into a kept picture.
public struct Cut: Equatable, Sendable {
    /// In points, from the corner of the display.
    public let part: CGRect
    /// In pixels, as many as the display has there.
    public let width, height: Int

    /// Around the window that the drawings are on. What sticks out a little still fits, and when they
    /// reach further it is the whole display. All places are those of events.
    public init(window: CGRect?, marks: [CGRect], on display: CGRect, scale: CGFloat) {
        let ink = marks.reduce(CGRect.null) { $0.union($1) }.intersection(display)
        var part = display
        if let window = window?.intersection(display), !window.isNull, window.width > 40, window.height > 40, ink.isNull || window.insetBy(dx: -24, dy: -24).contains(ink) {
            part = window.union(ink)
        }
        // On whole pixels it stays sharp.
        let (x, y) = (((part.minX - display.minX) * scale).rounded(.down), ((part.minY - display.minY) * scale).rounded(.down))
        width = Int(min(((part.maxX - display.minX) * scale).rounded(.up), (display.width * scale).rounded()) - x)
        height = Int(min(((part.maxY - display.minY) * scale).rounded(.up), (display.height * scale).rounded()) - y)
        self.part = CGRect(x: x / scale, y: y / scale, width: CGFloat(width) / scale, height: CGFloat(height) / scale)
    }
}

/// A picture that somebody asked to keep.
public struct Shot: @unchecked Sendable {
    public let image: CGImage
    /// Pixels for each point.
    public let scale: CGFloat

    public init(image: CGImage, scale: CGFloat) { (self.image, self.scale) = (image, scale) }

    /// The screen as it is, with the drawings on it. Nothing else of Fastdive is in it, and no window
    /// of the apps in `hide`.
    public static func take(window: CGRect?, marks: [CGRect], on display: CGRect, paper: CGWindowID, hide: [String]) async -> Shot? {
        guard Rights.eyes, let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let screen = content.displays.first(where: { CGDisplayBounds($0.displayID) == display }),
              let sheet = content.windows.first(where: { $0.windowID == paper }) else { return nil }
        let own = getpid()
        // A notification can show a code, so none is in it.
        let out = content.applications.filter { $0.processID == own || hide.contains($0.bundleIdentifier) || Cover.popsUp($0.bundleIdentifier) }
        let filter = SCContentFilter(display: screen, excludingApplications: out, exceptingWindows: [sheet])
        let scale = CGFloat(filter.pointPixelScale)
        let cut = Cut(window: window, marks: marks, on: display, scale: scale)
        let config = SCStreamConfiguration()
        config.sourceRect = cut.part
        (config.width, config.height) = (cut.width, cut.height)
        config.captureResolution = .best
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.displayP3
        // Password fields are black here too, where they were before the picture and where they are after it.
        let before = await Cover.secrets(beside: nil, of: 0, on: display, hide: hide, only: false)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) else { return nil }
        let places = await Array(before.values) + Array(Cover.secrets(beside: nil, of: 0, on: display, hide: hide, only: false).values)
        guard !places.isEmpty else { return Shot(image: image, scale: scale) }
        return Cover.paint(image, of: cut.part.offsetBy(dx: display.minX, dy: display.minY), over: places).map { Shot(image: $0, scale: scale) }
    }

    /// The file. `words` go where Spotlight looks for a description.
    public func png(words: String = "") -> Data? {
        let data = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        var fields: [CFString: Any] = [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale]
        if !words.isEmpty {
            fields[kCGImagePropertyPNGDictionary] = [kCGImagePropertyPNGDescription: words]
            fields[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFImageDescription: words]
            fields[kCGImagePropertyIPTCDictionary] = [kCGImagePropertyIPTCCaptionAbstract: words]
        }
        CGImageDestinationAddImage(to, image, fields as CFDictionary)
        return CGImageDestinationFinalize(to) ? data as Data : nil
    }
}

/// Names for the files.
public enum FileName {
    /// Words that any disk takes: on one line, without the signs of a path, and not too long.
    public static func safe(_ text: String) -> String {
        // These hold letters of India and some emoji together.
        let joins: [Unicode.Scalar] = ["\u{200c}", "\u{200d}"]
        let bad = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "/\\:?*\"<>|"))
        var name = String(text.unicodeScalars.map { bad.contains($0) && !joins.contains($0) ? " " : Character($0) })
        name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while name.count > 60 || name.utf8.count > 160 { name.removeLast() }
        return name.trimmingCharacters(in: CharacterSet(charactersIn: " .-–—,"))
    }

    /// A place for a picture of `title` that no other file has.
    public static func free(for title: String, at date: Date, in folder: URL, zone: TimeZone = .current) -> URL {
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.timeZone = zone
        time.dateFormat = "yyyy-MM-dd HH.mm"
        let name = [time.string(from: date), safe(title)].filter { !$0.isEmpty }.joined(separator: " ")
        var (file, n) = (folder.appending(path: name + ".png"), 1)
        while FileManager.default.fileExists(atPath: file.path) {
            n += 1
            file = folder.appending(path: "\(name) \(n).png")
        }
        return file
    }
}
