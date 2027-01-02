/// What can be done with a thread from its row: a line of its menu, and a button on it. The names are those of the setting.
public enum Deed: String, CaseIterable, Sendable {
    case beside, side, bb, link, pin, read, rename, title, subthread, archive

    /// So many buttons stand on a thread, at most.
    public static let most = 3
    public static func buttons(_ text: String) -> [Deed] {
        var seen = Set<Deed>()
        return Array(text.split { $0 == "," || $0.isWhitespace }.compactMap { Deed(rawValue: String($0)) }.filter { seen.insert($0).inserted }.prefix(most))
    }
    public static func text(_ buttons: [Deed]) -> String { buttons.isEmpty ? "none" : buttons.map(\.rawValue).joined(separator: ", ") }
    /// Puts one into a place: it takes the place of what is there, or changes places with it. Nil: it goes.
    public static func place(_ deed: Deed, at place: Int?, in buttons: [Deed]) -> [Deed] {
        guard let place else { return buttons.filter { $0 != deed } }
        var next = buttons
        let from = next.firstIndex(of: deed), to = min(place, from == nil ? next.count : next.count - 1)
        if let from { next.swapAt(from, to) } else if to < next.count { next[to] = deed } else { next.append(deed) }
        return Array(next.prefix(most))
    }
}
