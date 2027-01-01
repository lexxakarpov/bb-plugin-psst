import AppKit
import ApplicationServices

/// Reads where the menus and the icons in the menu bar are. The menus, and in newer versions of macOS the icons too, are told only
/// to whom the user has allowed Accessibility, and nothing but their places is asked for.
final class Neighbours: @unchecked Sendable {
    /// nil: nobody tells.
    struct Seen: Sendable { var icons: [CGRect]?, menus: [CGRect]? }
    private struct App { let since = Date.now; var last = Date.now, hasIcons = false }
    /// This and `apps` belong together.
    private let queue = DispatchQueue(label: "psst.menubar", qos: .utility)
    private var apps: [pid_t: App] = [:]

    /// The app in front may take its time to answer, so nobody waits for it. `screen` is counted from the top, as all of this.
    @MainActor func look(on screen: CGRect, then take: @escaping @MainActor (Seen) -> Void) {
        let front = NSWorkspace.shared.menuBarOwningApplication?.processIdentifier
        let all = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && $0 != .current }.map(\.processIdentifier)
        queue.async { [self] in
            let trusted = AXIsProcessTrusted()
            let seen = Seen(icons: windows(on: screen) ?? (trusted ? icons(of: all, front: front, on: screen) : nil), menus: trusted ? front.flatMap { Self.places(kAXMenuBarAttribute, of: $0) } : nil)
            DispatchQueue.main.async { take(seen) }
        }
    }

    /// Anybody may see them while every icon is a window of its own. nil: there is a menu bar, but none of these, as macOS 27.3
    /// draws all into the bar. Without a bar, as in a full screen, there are no icons either.
    private func windows(on screen: CGRect) -> [CGRect]? {
        guard let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] else { return [] }
        func places(_ level: CGWindowLevelKey) -> [CGRect] {
            all.filter { $0[kCGWindowLayer] as? Int == Int(CGWindowLevelForKey(level)) && $0[kCGWindowOwnerPID] as? pid_t != getpid() }
                .compactMap { ($0[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        }
        let icons = places(.statusWindow)
        return icons.isEmpty && places(.mainMenuWindow).contains { abs($0.minY - screen.minY) < 4 && $0.intersects(screen) } ? nil : icons
    }
    /// Every app knows only its own. Most have none, so after its first half minute one is asked again only now and then, or when
    /// it is in front: that is where its icon is turned on.
    private func icons(of all: [pid_t], front: pid_t?, on screen: CGRect) -> [CGRect]? {
        apps = apps.filter { all.contains($0.key) }
        var found: [CGRect] = []
        for pid in all {
            var app = apps[pid] ?? App()
            guard app.hasIcons || pid == front || app.since.timeIntervalSinceNow > -30 || app.last.timeIntervalSinceNow < -300 else { continue }
            let own = Self.places(kAXExtrasMenuBarAttribute, of: pid)
            (app.last, app.hasIcons) = (.now, own != nil)
            apps[pid] = app
            found += own ?? []
        }
        found.removeAll { !$0.intersects(screen) }
        // The clock is always there. If not, they are told for another screen.
        return found.isEmpty ? nil : found
    }

    private static func places(_ bar: String, of app: pid_t) -> [CGRect]? {
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.3)
        var found: CFTypeRef?, all: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, bar as CFString, &found) == .success, let found, CFGetTypeID(found) == AXUIElementGetTypeID(),
              AXUIElementCopyAttributeValue(found as! AXUIElement, kAXChildrenAttribute as CFString, &all) == .success, let all = all as? [AXUIElement] else { return nil }
        return all.compactMap { one in
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(one, [kAXPositionAttribute, kAXSizeAttribute] as CFArray, [], &values) == .success, let values = values as? [AnyObject], values.count == 2 else { return nil }
            var frame = CGRect.zero
            guard values.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }), AXValueGetValue(values[0] as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(values[1] as! AXValue, .cgSize, &frame.size) else { return nil }
            return frame
        }
    }
}
