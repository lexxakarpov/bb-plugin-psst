import CoreGraphics

/// The menu bar, in which the folded island must not hide anything.
public enum MenuBar {
    /// So much is free on both sides of the notch. `left` is nil if nobody knows.
    public struct Free: Equatable, Sendable {
        public var left: CGFloat?, right: CGFloat
        public init(left: CGFloat? = .infinity, right: CGFloat = .infinity) { (self.left, self.right) = (left, right) }
    }

    /// `icons`: the windows on their level. A tool that hides icons pushes them past the notch or stretches one over the whole
    /// bar, and other things may lie there too, so only what looks like an icon counts. `menus`: those of the app in front,
    /// nil if Psst may not know them. Those that find no room on the left of the notch go on behind it.
    public static func free(around notch: ClosedRange<CGFloat>, on screen: CGRect, bar: CGFloat, icons: [CGRect], menus: [CGRect]?) -> Free {
        let icons = icons.filter { screen.minX..<screen.maxX ~= $0.minX && abs($0.minY - screen.minY) < 4 && $0.height <= bar + 8 && $0.width < screen.width / 3 }
        // It is out of sight, as in a full screen.
        guard !icons.isEmpty else { return Free() }
        var free = Free(left: menus == nil ? nil : .infinity)
        if let first = icons.map(\.minX).filter({ $0 >= notch.upperBound }).min() { free.right = first - notch.upperBound }
        for menu in menus ?? [] where screen.minX..<screen.maxX ~= menu.minX && screen.minY..<screen.minY + bar ~= menu.midY {
            if menu.minX < notch.lowerBound { free.left = min(free.left ?? .infinity, max(0, notch.lowerBound - menu.maxX)) } else { free.right = 0 }
        }
        return free
    }
}
