import AppKit
import ScreenCaptureKit

/// Takes a picture of the screen the pointer is on, with every window except Psst's own.
@MainActor
enum Screen {
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }
    /// macOS shows its own question the first time.
    static func ask() { CGRequestScreenCaptureAccess() }

    static func capture() async throws -> Attachment {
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
        guard let shot = await Task.detached(priority: .userInitiated, operation: { Attachment(image: image, name: "screen-\(time)") }).value else { throw BBError(message: "The screenshot could not be saved") }
        return shot
    }
}
