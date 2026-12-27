import AppKit
import ScreenCaptureKit

/// A picture waiting to be sent with a message. Making one takes a good part of a second, so it is done aside, and the
/// window goes on moving.
struct Shot: Identifiable, Equatable, @unchecked Sendable {
    let id = UUID()
    let data: Data, mimeType: String, name: String
    let preview: NSImage
    static func == (a: Shot, b: Shot) -> Bool { a.id == b.id }

    /// Bigger pictures only get scaled down by the model.
    private static let longestSide = 2600

    init?(image: CGImage, name: String) {
        // JPEG has no transparency, and a full screen as PNG would weigh several megabytes.
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) || name.hasPrefix("screen")
        let type = opaque ? "public.jpeg" : "public.png"
        let out = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(out, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.86, kCGImageDestinationImageMaxPixelSize: Self.longestSide] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { return nil }
        data = out as Data
        mimeType = opaque ? "image/jpeg" : "image/png"
        self.name = name + (opaque ? ".jpg" : ".png")
        preview = Self.preview(data) ?? NSImage(cgImage: image, size: .zero)
    }

    /// A picture that can be sent as it is.
    private init?(whole data: Data, name: String) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String?, type == "public.png" || type == "public.jpeg",
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int, max(width, height) <= Self.longestSide,
              data.count < 1_500_000 || type == "public.png" && facts[kCGImagePropertyHasAlpha] as? Bool == true,
              let preview = Self.preview(data) else { return nil }
        (self.data, self.preview) = (data, preview)
        mimeType = type == "public.png" ? "image/png" : "image/jpeg"
        self.name = name + (type == "public.png" ? ".png" : ".jpg")
    }

    private static func preview(_ data: Data) -> NSImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320,
                       kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return NSImage(cgImage: small, size: NSSize(width: small.width / 2, height: small.height / 2))
    }

    /// Pictures on the pasteboard: copied image files, or an image without any text next to it.
    enum Copied: Sendable { case file(URL), image(Data) }
    static func copied(on board: NSPasteboard) -> [Copied] {
        let files = board.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: ["public.image"],
        ]) as? [URL] ?? []
        if !files.isEmpty { return files.map(Copied.file) }
        guard board.string(forType: .string) == nil, let data = board.data(forType: .png) ?? board.data(forType: .tiff) else { return [] }
        return [.image(data)]
    }
    static func made(from copied: Copied) async -> Shot? {
        await Task.detached(priority: .userInitiated) {
            let data: Data, name: String
            switch copied {
            case .image(let image): (data, name) = (image, "image")
            case .file(let file):
                guard let read = try? Data(contentsOf: file) else { return nil }
                (data, name) = (read, file.deletingPathExtension().lastPathComponent)
            }
            if let whole = Shot(whole: data, name: name) { return whole }
            return CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }.flatMap { Shot(image: $0, name: name) }
        }.value
    }
}

/// Takes a picture of the screen the pointer is on, with every window except Psst's own.
@MainActor
enum Screen {
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }
    /// macOS shows its own question the first time.
    static func ask() { CGRequestScreenCaptureAccess() }

    static func capture() async throws -> Shot {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let id = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let scale = screen?.backingScaleFactor ?? 2
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
            throw BBError(message: "No screen found")
        }
        let own = content.applications.filter { $0.processID == getpid() }
        let setup = SCStreamConfiguration()
        setup.width = Int(CGFloat(display.width) * scale)
        setup.height = Int(CGFloat(display.height) * scale)
        setup.showsCursor = false
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: setup)
        let time = Date.now.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))-\(minute: .twoDigits)-\(second: .twoDigits)", timeZone: .current, calendar: .current))
        guard let shot = await Task.detached(priority: .userInitiated, operation: { Shot(image: image, name: "screen-\(time)") }).value else { throw BBError(message: "The screenshot could not be saved") }
        return shot
    }
}
