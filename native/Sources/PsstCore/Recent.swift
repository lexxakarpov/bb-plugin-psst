/// Keeps what was used lately, up to a limit, and forgets the rest.
///
/// This is not `NSCache`, on purpose. Once macOS is very short of memory, that keeps nothing at all, not even for a moment,
/// until there is enough again. Whatever is prepared there is gone before anybody gets to use it. Here it can be found at
/// least until half the limit has come after it.
public struct Recent<Key: Hashable, Value> {
    private typealias Kept = [Key: (value: Value, cost: Int)]
    private var fresh: Kept = [:], older: Kept = [:], spent = 0
    private let half: Int
    public init(limit: Int) { half = limit / 2 }

    public mutating func keep(_ value: Value, for key: Key, cost: Int) {
        spent += cost - (fresh.updateValue((value, cost), forKey: key)?.cost ?? 0)
        guard spent > half else { return }
        (older, fresh, spent) = (fresh, [:], 0)
    }
    public mutating func find(_ key: Key) -> Value? {
        if let found = fresh[key] { return found.value }
        guard let found = older[key] else { return nil }
        keep(found.value, for: key, cost: found.cost)
        return found.value
    }
    public func has(_ key: Key) -> Bool { fresh[key] != nil || older[key] != nil }
}
