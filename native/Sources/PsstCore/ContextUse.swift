import Foundation

/// How full the head of an agent is: what it still has of its thread, and how much it can hold.
public struct ContextUse: Decodable, Equatable, Sendable {
    public let used: Double, size: Double
    public init(used: Double, size: Double) { (self.used, self.size) = (used, size) }

    public var share: Double { size > 0 ? min(max(used / size, 0), 1) : 0 }
    public var percent: Int { Int((share * 100).rounded()) }
    /// "86k of 200k", as short as in bb.
    public var words: String { "\(Self.short(used)) of \(Self.short(size))" }
    /// Near its end bb makes it smaller, and the agent forgets the details. From here on the sign takes a colour, as in bb.
    public enum Level: Sendable { case usual, high, full }
    public var level: Level { percent >= 90 ? .full : percent >= 75 ? .high : .usual }

    static func short(_ tokens: Double) -> String {
        let whole = max(0, tokens.rounded())
        if whole < 1000 { return String(Int(whole)) }
        if whole < 999_500 { return "\(Int((whole / 1000).rounded()))k" }
        let tenths = (whole / 100_000).rounded()
        return tenths.truncatingRemainder(dividingBy: 10) == 0 ? "\(Int(tenths / 10))m" : "\(tenths / 10)m"
    }
}
