/// What an agent may do by itself, from the least to the most. Names and words are those of bb.
public enum Mode: String, Decodable, Sendable {
    case edits = "accept-edits", auto, full

    public var name: String {
        switch self {
        case .edits: "Accept Edits"
        case .auto: "Approve for me"
        case .full: "Full Access"
        }
    }
    public var about: String {
        switch self {
        case .edits: "Edits files in the thread's folders by itself, and asks you before anything beyond them"
        case .auto: "The same, but its requests are reviewed automatically. Risky ones can still come to you"
        case .full: "No sandbox and no questions: the agent can run anything on the machine"
        }
    }

    /// Not every agent knows every mode. The choice among those it has is the one bb makes, in its composer and on its server.
    public static func fitting(_ wanted: Mode?, _ modes: [Mode]) -> Mode? {
        [wanted ?? .auto, .auto, .full].first(where: modes.contains) ?? modes.first
    }
}
