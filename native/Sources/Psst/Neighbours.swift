import AppKit
import ApplicationServices

/// Reads where the menus and the icons in the menu bar are. Anybody may see the icons. The menus are told only to whom the
/// user has allowed Accessibility, and nothing but their places is asked for.
final class Neighbours: Sendable {
    struct Seen: Sendable { var icons: [CGRect] = [], menus: [CGRect] = [] }
    private let queue = DispatchQueue(label: "psst.menubar", qos: .utility)

    /// The app in front may take its time to answer, so nobody waits for it.
    @MainActor func look(then take: @escaping @MainActor (Seen) -> Void) {
        let app = NSWorkspace.shared.menuBarOwningApplication?.processIdentifier
        queue.async {
            let seen = Seen(icons: Self.icons(), menus: app.map(Self.menus) ?? [])
            DispatchQueue.main.async { take(seen) }
        }
    }
    private static func icons() -> [CGRect] {
        guard let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]] else { return [] }
        return all.filter { $0[kCGWindowLayer] as? Int == Int(CGWindowLevelForKey(.statusWindow)) && $0[kCGWindowOwnerPID] as? pid_t != getpid() }
            .compactMap { ($0[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
    }
    private static func menus(of app: pid_t) -> [CGRect] {
        guard AXIsProcessTrusted() else { return [] }
        let element = AXUIElementCreateApplication(app)
        AXUIElementSetMessagingTimeout(element, 0.3)
        var bar: CFTypeRef?, menus: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXMenuBarAttribute as CFString, &bar) == .success, let bar, CFGetTypeID(bar) == AXUIElementGetTypeID(),
              AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &menus) == .success, let menus = menus as? [AXUIElement] else { return [] }
        return menus.compactMap { menu in
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(menu, [kAXPositionAttribute, kAXSizeAttribute] as CFArray, [], &values) == .success, let values = values as? [AnyObject], values.count == 2 else { return nil }
            var frame = CGRect.zero
            guard values.allSatisfy({ CFGetTypeID($0) == AXValueGetTypeID() }), AXValueGetValue(values[0] as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(values[1] as! AXValue, .cgSize, &frame.size) else { return nil }
            return frame
        }
    }
}
