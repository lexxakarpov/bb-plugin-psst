import CoreGraphics

/// How the open chats share the window: one alone, or rows and columns of them, one within the other.
public indirect enum Tiles: Equatable {
    public enum Axis { case across, down }
    public enum Edge: CaseIterable {
        case left, right, top, bottom
        public var axis: Axis { self == .left || self == .right ? .across : .down }
        /// What lies there comes before its neighbour.
        var leads: Bool { self == .left || self == .top }
    }
    /// Where a chat can be put.
    public enum Spot: Equatable {
        /// In the place of another one. If it is open already, the two change places.
        case over(String)
        /// Next to another one, which makes room.
        case beside(String, Edge)
        /// Along a whole side of the window. All others make room.
        case along(Edge)
    }

    case one(String)
    /// Two or more that share the room equally. What lies directly inside is never split along the same axis.
    case split(Axis, [Tiles])

    public static let most = 4

    /// A thread can have one file open. It has a place of its own, and goes when its thread goes.
    public static func file(of thread: String) -> String { "file " + thread }
    /// Whose file has this place. Nil: a chat has it.
    public static func owner(of id: String) -> String? { id.hasPrefix("file ") ? String(id.dropFirst(5)) : nil }

    public var ids: [String] {
        switch self {
        case .one(let id): [id]
        case .split(_, let parts): parts.flatMap(\.ids)
        }
    }
    public var chats: [String] { ids.filter { Self.owner(of: $0) == nil } }
    public func contains(_ id: String) -> Bool { ids.contains(id) }
    /// How many stand side by side where there are the most.
    public var columns: Int {
        switch self {
        case .one: 1
        case .split(.across, let parts): parts.reduce(0) { $0 + $1.columns }
        case .split(.down, let parts): parts.map(\.columns).max() ?? 1
        }
    }

    /// The place of each chat in a window that is 1 wide and 1 high.
    public var frames: [String: CGRect] {
        var frames: [String: CGRect] = [:]
        place(in: CGRect(x: 0, y: 0, width: 1, height: 1), &frames)
        return frames
    }
    /// What these take up just after they have come in or just before they are gone: nothing but a line, at the side they
    /// come from, or where their neighbours meet. Those that stand together come and go as one.
    public func slits(of some: Set<String>) -> [String: CGRect] {
        var frames: [String: CGRect] = [:]
        place(in: CGRect(x: 0, y: 0, width: 1, height: 1), &frames, without: some)
        return frames.filter { some.contains($0.key) }
    }
    /// `without`: these take no room from the others.
    private func place(in room: CGRect, _ frames: inout [String: CGRect], without some: Set<String> = []) {
        switch self {
        case .one(let id): frames[id] = room
        case .split(let axis, let parts):
            var shares: [CGFloat] = parts.map { some.isSuperset(of: $0.ids) ? 0 : 1 }
            if !shares.contains(1) { shares = shares.map { _ in 1 } }
            let all = shares.reduce(0, +)
            var at: CGFloat = 0
            for (part, share) in zip(parts, shares) {
                let from = at / all, to = (at + share) / all
                at += share
                part.place(in: axis == .across
                    ? CGRect(x: room.minX + room.width * from, y: room.minY, width: room.width * (to - from), height: room.height)
                    : CGRect(x: room.minX, y: room.minY + room.height * from, width: room.width, height: room.height * (to - from)), &frames, without: some)
            }
        }
    }

    // MARK: Changes

    public func replacing(_ id: String, with other: String) -> Tiles {
        switch self {
        case .one(let mine): .one(mine == id ? other : mine)
        case .split(let axis, let parts): .split(axis, parts.map { $0.replacing(id, with: other) })
        }
    }
    /// Takes something out, and the file of a chat with it. Nil: nothing is left.
    public func without(_ id: String) -> Tiles? { removing(id)?.removing(Self.file(of: id)) }
    /// Nil: nothing is left.
    public func removing(_ id: String) -> Tiles? {
        switch self {
        case .one(let mine): mine == id ? nil : self
        case .split(let axis, let parts): Self.joined(axis, parts.compactMap { $0.removing(id) })
        }
    }
    private static func joined(_ axis: Axis, _ parts: [Tiles]) -> Tiles? {
        let flat = parts.flatMap { part in if case .split(axis, let inner) = part { inner } else { [part] } }
        return flat.count > 1 ? .split(axis, flat) : flat.first
    }
    /// Puts a chat in its place, wherever it was before.
    public func placing(_ id: String, at spot: Spot) -> Tiles {
        switch spot {
        case .over(let other):
            guard contains(id) else { return replacing(other, with: id) }
            // No thread is called like this.
            let gap = "\0"
            return replacing(id, with: gap).replacing(other, with: id).replacing(gap, with: other)
        case .beside(let other, let edge):
            guard other != id, let rest = removing(id) else { return self }
            return rest.inserting(id, beside: other, edge)
        case .along(let edge):
            guard let rest = removing(id) else { return self }
            return Self.joined(edge.axis, edge.leads ? [.one(id), rest] : [rest, .one(id)]) ?? self
        }
    }
    private func inserting(_ id: String, beside other: String, _ edge: Edge) -> Tiles {
        switch self {
        case .one(let mine): return mine != other ? self : .split(edge.axis, edge.leads ? [.one(id), self] : [self, .one(id)])
        case .split(let axis, let parts):
            var next = parts.map { $0.inserting(id, beside: other, edge) }
            if axis == edge.axis, let at = parts.firstIndex(of: .one(other)) {
                next = parts
                next.insert(.one(id), at: edge.leads ? at : at + 1)
            }
            return .split(axis, next)
        }
    }

    // MARK: Dragging

    /// Along the sides of the window a chat takes the whole side.
    private static let brim: CGFloat = 22

    /// Where a chat would go that is let go of at this point. Nil: nothing would change.
    public func spot(for id: String, at point: CGPoint, in size: CGSize) -> Spot? {
        guard size.width > 0, size.height > 0, CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let fits = contains(id) || ids.count < Self.most
        if fits, ids.count > 1, let edge = Self.edges(point, size).first(where: { $0.away < Self.brim })?.edge {
            return changes(id, .along(edge))
        }
        let unit = CGPoint(x: point.x / size.width, y: point.y / size.height)
        guard let (other, frame) = frames.first(where: { $0.value.contains(unit) }), other != id else { return nil }
        let inside = CGPoint(x: (unit.x - frame.minX) / frame.width, y: (unit.y - frame.minY) / frame.height)
        guard fits, abs(inside.x - 0.5) > 0.2 || abs(inside.y - 0.5) > 0.2, let edge = Self.edges(inside, CGSize(width: 1, height: 1)).first?.edge else {
            return changes(id, .over(other))
        }
        return changes(id, .beside(other, edge))
    }
    private func changes(_ id: String, _ spot: Spot) -> Spot? { placing(id, at: spot) == self ? nil : spot }
    /// The sides, the nearest first.
    private static func edges(_ point: CGPoint, _ size: CGSize) -> [(edge: Edge, away: CGFloat)] {
        [(.left, point.x), (.right, size.width - point.x), (.top, point.y), (.bottom, size.height - point.y)].sorted { $0.1 < $1.1 }
    }
}
