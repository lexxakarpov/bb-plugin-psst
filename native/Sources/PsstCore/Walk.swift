/// From thread to thread in the order of the list, and from its end back to its beginning.
public enum Walk {
    /// `stops`: those it may lead to. `from`: where it starts, which need not be one of them; nil, or one that is not in the
    /// list, is before the first and behind the last. Nil: there is no other.
    public static func step(_ by: Int, in list: [String], stops: Set<String>, from: String?) -> String? {
        let at = from.flatMap(list.firstIndex), way = by > 0 ? 1 : -1, count = list.count
        guard count > 0 else { return nil }
        let start = at ?? (way > 0 ? -1 : count)
        for steps in 1...count {
            let id = list[((start + way * steps) % count + count) % count]
            if id != from, stops.contains(id) { return id }
        }
        return nil
    }
}
