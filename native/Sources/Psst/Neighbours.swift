import AppKit
import ApplicationServices
import PsstCore
import ScreenCaptureKit

/// Reads how much room the menus and the icons in the menu bar leave beside the notch.
///
/// Up to macOS 26 every icon is a window of its own, whose place anybody may see, and Accessibility tells about the menus. Since
/// macOS 27 all of it is drawn into one window, and Psst looks at a picture of that alone, if it may see the screen. Accessibility
/// would do, too, but macOS now calls it full control of the Mac, and shows a sign in the menu bar while somebody uses it.
@MainActor final class Neighbours {
    private let queue = DispatchQueue(label: "psst.menubar", qos: .utility)
    private var bar: (id: CGWindowID, filter: SCContentFilter)?

    /// `screen` is counted from the top. nil: no answer this time, as from a display that sleeps.
    func free(around notch: ClosedRange<CGFloat>, on screen: CGRect, bar height: CGFloat) async -> MenuBar.Free? {
        let drawn = if #available(macOS 27, *) { true } else { false }
        let front = drawn ? nil : NSWorkspace.shared.menuBarOwningApplication?.processIdentifier
        // The app in front may take its time to answer, so nobody waits for it.
        let (icons, menus, window) = await withCheckedContinuation { done in
            queue.async {
                let (icons, window) = Self.windows(on: screen)
                done.resume(returning: (icons, front.flatMap(Self.menus), window))
            }
        }
        let windows = MenuBar.free(around: notch, on: screen, bar: height, icons: icons, menus: menus)
        // In a full screen there is no menu bar.
        guard drawn, let window else { return windows }
        guard CGPreflightScreenCaptureAccess() else { return MenuBar.Free(left: nil, right: nil) }
        guard let picture = try? await look(at: window, width: screen.width) else { return nil }
        return MenuBar.free(around: notch.lowerBound - screen.minX...notch.upperBound - screen.minX, in: picture)
    }

    /// Nothing but the menu bar is in the picture, not even the desktop behind it. It is gone as soon as it has been looked at.
    private func look(at window: CGWindowID, width: CGFloat) async throws -> [Bool] {
        if bar?.id != window {
            let all = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true).windows
            guard let found = all.first(where: { $0.windowID == window }) else { throw CocoaError(.fileNoSuchFile) }
            bar = (window, SCContentFilter(desktopIndependentWindow: found))
        }
        guard let bar else { return [] }
        let setup = SCStreamConfiguration()
        // One point is exact enough.
        (setup.width, setup.height, setup.showsCursor) = (Int(width), Int(bar.filter.contentRect.height), false)
        do {
            let image = try await SCScreenshotManager.captureImage(contentFilter: bar.filter, configuration: setup)
            return await Task.detached(priority: .utility) { Self.columns(image) }.value
        } catch {
            self.bar = nil
            throw error
        }
    }
    private nonisolated static func columns(_ image: CGImage) -> [Bool] {
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes {
            CGContext(data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return MenuBar.columns(pixels, width: width)
    }

    /// The icons, and the menu bar itself.
    private nonisolated static func windows(on screen: CGRect) -> ([CGRect], CGWindowID?) {
        guard let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] else { return ([], nil) }
        func places(_ level: CGWindowLevelKey) -> [(id: CGWindowID, frame: CGRect)] {
            all.filter { $0[kCGWindowLayer] as? Int == Int(CGWindowLevelForKey(level)) && $0[kCGWindowOwnerPID] as? pid_t != getpid() }.compactMap {
                guard let id = $0[kCGWindowNumber] as? CGWindowID, let frame = ($0[kCGWindowBounds] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return nil }
                return (id, frame)
            }
        }
        return (places(.statusWindow).map(\.frame), places(.mainMenuWindow).first { $0.frame.origin == screen.origin && $0.frame.width == screen.width }?.id)
    }
    /// They are told only to whom the user has allowed Accessibility, and nothing but their places is asked for.
    private nonisolated static func menus(of app: pid_t) -> [CGRect]? {
        guard AXIsProcessTrusted() else { return nil }
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.3)
        var bar: CFTypeRef?, menus: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXMenuBarAttribute as CFString, &bar) == .success, let bar, CFGetTypeID(bar) == AXUIElementGetTypeID(),
              AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &menus) == .success, let menus = menus as? [AXUIElement] else { return nil }
        return menus.compactMap { menu in
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(menu, [kAXPositionAttribute, kAXSizeAttribute] as CFArray, [], &values) == .success, let values = values as? [AnyObject], values.count == 2 else { return nil }
            var frame = CGRect.zero
            guard values.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }), AXValueGetValue(values[0] as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(values[1] as! AXValue, .cgSize, &frame.size) else { return nil }
            return frame
        }
    }
}
