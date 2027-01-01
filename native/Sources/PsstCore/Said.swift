// Made by native/look.mjs (npm run look) from core/mode.ts and core/tiers.ts of the plugin Quiet Input. Change it there.

public enum Said {
    static let modes = [
        "accept-edits": "Accept Edits",
        "auto": "Approve for me",
        "full": "Full Access",
    ]
    /// What a mode comes to with an agent, by both of their names. Of the others only the general is known.
    static let allowed = [
        "codex accept-edits": "Codex works in a sandbox: it can change files in the thread's folders and use the internet. For anything beyond that it asks you.",
        "codex auto": "The same sandbox, but a second AI answers its requests instead of you. After a no, Codex looks for a safer way or asks you.",
        "codex full": "Codex never asks, and can change any file and run any command on the machine.",
        "claude-code accept-edits": "Claude edits files in the thread's folders, and its commands run in a sandbox. It asks you before it goes beyond them or connects to a new site.",
        "claude-code auto": "Claude Code's auto mode: a second AI checks what Claude is about to do and blocks what is risky. After several blocks you are asked.",
        "claude-code full": "Claude never asks, and can change any file and run any command on the machine.",
        "acp-grok accept-edits": "Grok edits files in the thread's folders and runs commands it considers safe. For the rest it asks you.",
        "acp-grok full": "Grok never asks, and can change any file and run any command on the machine.",
        "acp-opencode accept-edits": "OpenCode edits files in the thread's folder. It asks you before commands, web pages and anything outside the folder.",
        "acp-opencode full": "OpenCode never asks, and can change any file and run any command on the machine.",
        "pi full": "Pi has no other mode: it never asks, and can change any file and run any command on the machine.",
    ]
    static let inGeneral = [
        "accept-edits": "Edits files in the thread's folders by itself, and asks you before anything beyond them.",
        "auto": "The same, but its requests are reviewed automatically. Risky ones can still come to you.",
        "full": "No sandbox and no questions: the agent can run anything on the machine.",
    ]
    /// What bb calls the levels of effort, where that is not their own name.
    public static let efforts = [
        "xhigh": "Extra High",
    ]
    static let usualTier = "default", usualSpeed = "Default"
}
