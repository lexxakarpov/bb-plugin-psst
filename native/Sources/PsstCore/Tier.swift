/// How fast a model answers, and at what price. What bb calls it: "Fast". The usual speed has no entry of its own.
public struct Tier: Decodable, Equatable, Sendable {
    public let id: String, label: String, about: String
    public init(id: String, label: String, about: String) { (self.id, self.label, self.about) = (id, label, about) }

    /// bb's name for the usual speed, and what it is called.
    public static let usual = Said.usualTier, usualName = Said.usualSpeed

    /// What comes of a choice with this model. One that it does not have falls back to the usual speed, as in bb. Nil: nobody
    /// knows what there is, and bb decides.
    public static func fitting(_ wanted: String?, _ tiers: [Tier]?) -> String? {
        tiers.map { all in all.contains { $0.id == wanted } ? wanted! : usual }
    }
    /// What bb has to be told with the next message. Nil: nothing, it is as fast already.
    public static func change(from now: String?, to wanted: String?, _ tiers: [Tier]?) -> String? {
        let next = fitting(wanted ?? now, tiers)
        return next == now ? nil : next
    }
}
