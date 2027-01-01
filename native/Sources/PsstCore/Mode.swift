/// What an agent may do by itself, from the least to the most. Names and words are those of bb.
public enum Mode: String, Decodable, Sendable {
    case edits = "accept-edits", auto, full

    public var name: String { Said.modes[rawValue] ?? rawValue }
    /// What it comes to with this agent. bb has the same three for all of them, but each one keeps to them in its own way.
    public func about(for provider: String?) -> String { Said.allowed["\(provider ?? "") \(rawValue)"] ?? Said.inGeneral[rawValue] ?? "" }

    /// Not every agent knows every mode. The choice among those it has is the one bb makes, in its composer and on its server.
    public static func fitting(_ wanted: Mode?, _ modes: [Mode]) -> Mode? {
        [wanted ?? .auto, .auto, .full].first(where: modes.contains) ?? modes.first
    }
}
