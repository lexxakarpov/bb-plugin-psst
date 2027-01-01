import CoreGraphics

/// The menu bar, in which the folded island must not hide anything.
public enum MenuBar {
    /// So much is free on both sides of the notch, nil if nobody knows.
    public struct Free: Equatable, Sendable {
        public var left: CGFloat?, right: CGFloat?
        public init(left: CGFloat? = .infinity, right: CGFloat? = .infinity) { (self.left, self.right) = (left, right) }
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

    /// The same from a picture of the menu bar: where something stands in it, point by point. What is in front of the notch counts
    /// as a menu, which goes on for a bit after its last letter, and lights up that far when it is open.
    public static func free(around notch: ClosedRange<CGFloat>, in columns: [Bool]) -> Free {
        let from = max(0, Int(notch.lowerBound)), to = max(from, Int(notch.upperBound.rounded(.up))), rest: CGFloat = 12
        let last = columns.prefix(from).lastIndex(of: true), first = columns.dropFirst(to).firstIndex(of: true)
        return Free(left: last.map { max(0, notch.lowerBound - CGFloat($0 + 1) - rest) } ?? .infinity, right: first.map { CGFloat($0) - notch.upperBound } ?? .infinity)
    }
    /// `pixels`: four bytes each, from the top. Nothing in the menu bar reaches up to its edge, so whatever differs from there is
    /// something, also where the bar has a background of its own.
    public static func columns(_ pixels: [UInt8], width: Int) -> [Bool] {
        let line = width * 4, enough = 48
        guard width > 0, pixels.count >= 3 * line else { return [] }
        return (0..<width).map { x in
            stride(from: 2 * line + x * 4, to: pixels.count - 3, by: line).contains { at in (0..<4).contains { abs(Int(pixels[at + $0]) - Int(pixels[line + x * 4 + $0])) > enough } }
        }
    }
}
