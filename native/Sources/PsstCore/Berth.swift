import CoreGraphics

/// The room kept for a thread under the pointer, in a window that has become wider for it.
///
/// When the window widens, everything in it moves under a pointer that stands still. So the place is chosen by where
/// things are in the narrow window, and holds as long as the pointer is in the room it has been given. Otherwise the
/// window would go back and forth.
public struct Berth: Equatable {
    public let id: String, spot: Tiles.Spot
    /// How the window is shared without it, and with it.
    public let before: Tiles, tiles: Tiles

    /// `last`: the room it has already. `narrow`, `wide`: where the chats are in either window. Nil: it needs no other column.
    public init?(for id: String, at point: CGPoint, after last: Berth?, among tiles: Tiles, narrow: CGRect, wide: CGRect) {
        guard tiles.columns == 1 else { return nil }
        let last = last.flatMap { $0.id == id && $0.before == tiles ? $0 : nil }
        if let last, last.frame(in: wide).contains(point) { self = last; return }
        let spot: Tiles.Spot
        if narrow.contains(point) {
            guard let found = tiles.spot(for: id, at: CGPoint(x: point.x - narrow.minX, y: point.y - narrow.minY), in: narrow.size) else { return nil }
            spot = found
        } else if last != nil, wide.contains(point) { spot = .along(point.x < narrow.minX ? .left : .right) } else { return nil }
        let next = tiles.placing(id, at: spot)
        guard next.columns > 1 else { return nil }
        (self.id, self.spot, before, self.tiles) = (id, spot, tiles, next)
    }
    public func frame(in board: CGRect) -> CGRect {
        let share = tiles.frames[id] ?? .zero
        return CGRect(x: board.minX + share.minX * board.width, y: board.minY + share.minY * board.height, width: share.width * board.width, height: share.height * board.height)
    }
}
