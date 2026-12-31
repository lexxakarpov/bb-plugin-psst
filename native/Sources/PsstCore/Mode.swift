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
    /// What it comes to with this agent. bb has the same three for all of them, but each one keeps to them in its own way:
    /// what is said here is how bb starts it, and what its maker says about that. Of the others only the general is known.
    public func about(for provider: String?) -> String {
        switch (provider, self) {
        case ("codex", .edits): "Codex works in a sandbox: it can change files in the thread's folders and use the internet. For anything beyond that it asks you."
        case ("codex", .auto): "The same sandbox, but a second AI answers its requests instead of you. After a no, Codex looks for a safer way or asks you."
        case ("claude-code", .edits): "Claude edits files in the thread's folders, and its commands run in a sandbox. It asks you before it goes beyond them or connects to a new site."
        case ("claude-code", .auto): "Claude Code's auto mode: a second AI checks what Claude is about to do and blocks what is risky. After several blocks you are asked."
        case ("acp-grok", .edits): "Grok edits files in the thread's folders and runs commands it considers safe. For the rest it asks you."
        case ("acp-opencode", .edits): "OpenCode edits files in the thread's folder. It asks you before commands, web pages and anything outside the folder."
        case ("pi", .full): "Pi has no other mode: it never asks, and can change any file and run any command on the machine."
        case ("codex", .full), ("claude-code", .full), ("acp-grok", .full), ("acp-opencode", .full):
            "\(Self.names[provider ?? ""] ?? "The agent") never asks, and can change any file and run any command on the machine."
        case (_, .edits): "Edits files in the thread's folders by itself, and asks you before anything beyond them."
        case (_, .auto): "The same, but its requests are reviewed automatically. Risky ones can still come to you."
        case (_, .full): "No sandbox and no questions: the agent can run anything on the machine."
        }
    }
    private static let names = ["codex": "Codex", "claude-code": "Claude", "acp-grok": "Grok", "acp-opencode": "OpenCode"]

    /// Not every agent knows every mode. The choice among those it has is the one bb makes, in its composer and on its server.
    public static func fitting(_ wanted: Mode?, _ modes: [Mode]) -> Mode? {
        [wanted ?? .auto, .auto, .full].first(where: modes.contains) ?? modes.first
    }
}
