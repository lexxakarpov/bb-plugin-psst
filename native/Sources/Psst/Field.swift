// Made by native/look.mjs (npm run look) from core/look.ts, core/signs.ts, core/beside.ts, core/queue.ts, core/results.ts, core/origin.ts, core/plus.ts, core/ways.ts, core/machines.ts and core/folders.ts of the plugin Quiet Input. Change it there.
import SwiftUI

/// White in several strengths, and a tint only for what means something.
enum Ink {
    static let text = Color.white.opacity(0.94)
    static let soft = Color.white.opacity(0.7)
    static let faint = Color.white.opacity(0.48)
    static let fill = Color.white.opacity(0.08)
    static let hover = Color.white.opacity(0.13)
    static let line = Color.white.opacity(0.09)

    static let project = Color(red: 0.4196, green: 0.8000, blue: 1.0000)
    static let model = Color(red: 0.8000, green: 0.6196, blue: 1.0000)
    static let thread = Color(red: 0.4510, green: 0.9020, blue: 0.6784)
    static let risk = Color(red: 0.9922, green: 0.5490, blue: 0.2706)
    static let needs = Color(red: 1.0000, green: 0.7020, blue: 0.2784)
    static let failed = Color(red: 1.0000, green: 0.4196, blue: 0.4196)
    static let running = Color(red: 0.4196, green: 0.7020, blue: 1.0000)
    static let done = Color(red: 0.3608, green: 0.8588, blue: 0.5608)
}

/// The messages that wait: the sign of their button, and all that is said of them.
enum Waits {
    static let sign = "bubble.right"
    static let sendNow = (name: "Send now", sign: "arrow.up", about: "Send it to the agent now"), sendReady = (name: "Steer when ready", sign: "arrow.up", about: "It goes to the agent as soon as that is up")
    static let edit = (name: "Edit", sign: "square.and.pencil", about: "Change it. It waits until you are done"), delete = (name: "Delete", sign: "trash", about: "It is not sent"), leave = (name: "Cancel", about: "Leave the message as it was (Esc)")
    static let waits = "In queue"
    static let failed = "not sent"
    static let joined = "Goes together with the next one"
    static let held = "This message waits until you are done"
    static let placeholder = "Edit the message…"
    static let save = "Save the message (Enter)"
    static let gone = "That message is no longer waiting"
    static let attaching = "Wait until the files are attached"
    static let lost = "That message is no longer waiting. Your changes are in the field"
}

/// What goes on beside the agent of a chat, in the order of the buttons in the field.
enum Beside: String, Decodable, CaseIterable {
    case child, helper, command
    /// What stands above the list of a kind.
    var name: String {
        switch self {
        case .child: "Child threads"
        case .helper: "Agents"
        case .command: "Commands"
        }
    }
    /// Nil: the light that goes round the dot of such a thread.
    var sign: String? {
        switch self {
        case .child: nil
        case .helper: "person"
        case .command: "terminal"
        }
    }
    static let stop = (name: "Stop", about: "Stop only this. The agent goes on"), stopping = "stopping"
}

/// What has come of a chat in its project: the files that have changed, and its pull request. Their buttons come after those of what goes
/// on and of what waits.
enum Outcome: String, CaseIterable {
    case changes, pull
    var name: String {
        switch self {
        case .changes: "Changed files"
        case .pull: "Pull request"
        }
    }
    /// It is there only when it is wanted.
    var setting: (name: String, info: String) {
        switch self {
        case .changes: ("Changed files in the field", "A button with how many there are, where a thread works in a project with Git. It opens the list of them.")
        case .pull: ("Pull request in the field", "A button with its number, where the branch of a thread has one on GitHub. It says how the request stands, and merges it.")
        }
    }
    static let changesSign = "plus.forwardslash.minus", outSign = "arrow.up.right"
    /// macOS has no sign for it. Lines on a square of 16.
    static let pullSign = "M5.8 3.8a1.9 1.9 0 1 1-3.8 0 1.9 1.9 0 0 1 3.8 0zM5.8 12.2a1.9 1.9 0 1 1-3.8 0 1.9 1.9 0 0 1 3.8 0zM14 12.2a1.9 1.9 0 1 1-3.8 0 1.9 1.9 0 0 1 3.8 0zM3.9 5.7v4.6M12.1 10.3V6.4c0-1.6-1-2.6-2.6-2.6H8M9.8 1.8l-2 2 2 2"
    /// Where not all buttons have room, the last one has the rest behind it.
    static let rest = (name: "More", sign: "ellipsis")
}

/// What can be done with a pull request.
enum PullAct: String, Decodable {
    case ready, merge, squash, rebase, draft
    var name: String {
        switch self {
        case .ready: "Mark ready"
        case .merge: "Merge"
        case .squash: "Squash merge"
        case .rebase: "Rebase and merge"
        case .draft: "Convert to draft"
        }
    }
    var going: String {
        switch self {
        case .ready: "Marking ready…"
        case .merge: "Merging…"
        case .squash: "Merging…"
        case .rebase: "Merging…"
        case .draft: "Converting to draft…"
        }
    }
}

/// The thread that a chat has come from.
struct Origin: Decodable, Equatable {
    enum Kind: String, Decodable { case parent, fork }
    let id: String, kind: Kind
    var words: String {
        switch kind {
        case .parent: "Parent thread"
        case .fork: "Forked from"
        }
    }
    /// A parent needs none here: it stands before the name, as the folder of a file does.
    var sign: String? { kind == .fork ? "arrow.triangle.branch" : nil }
}

/// What the plus offers to add to a message, in this order.
enum Plus: String, Decodable, CaseIterable {
    case files, screen, skills, plan, goal, automation, plugin
    static let about = "Add to the message"
    var name: String {
        switch self {
        case .files: "Attach files"
        case .screen: "Take a screenshot"
        case .skills: "Skills"
        case .plan: "Plan"
        case .goal: "Goal"
        case .automation: "Automation"
        case .plugin: "Plugin"
        }
    }
    var symbol: String {
        switch self {
        case .files: "paperclip"
        case .screen: "camera.viewfinder"
        case .skills: "bolt"
        case .plan: "checklist"
        case .goal: "target"
        case .automation: "repeat"
        case .plugin: "powerplug"
        }
    }
}

/// Where a thread works, for whoever has several machines in bb.
enum Machines {
    static let name = "Machine", off = "Offline", none = "No folder", missing = "This project has no folder there yet"
    static let signs = [
        "laptop": "laptopcomputer",
        "desktop": "desktopcomputer",
        "server": "server.rack",
        "cloud": "cloud",
    ]
}

/// The signs at the upper end of the menu of models: Fast mode and the context.
enum Marks {
    static let size: CGFloat = 28
    static let sign: CGFloat = 12
    static let ring: CGFloat = 13
    static let fast = "bolt.fill", usual = "bolt"
}

/// Where a message goes while the agent is at work: behind its turn, or right into it.
enum Way {
    case queue, steer
    var name: String {
        switch self {
        case .queue: "Queue"
        case .steer: "Steer"
        }
    }
    var about: String {
        switch self {
        case .queue: "after this turn"
        case .steer: "while it works"
        }
    }
    var symbol: String {
        switch self {
        case .queue: "text.append"
        case .steer: "arrow.turn.down.right"
        }
    }
}

/// The model that reads the words, and Enter, which waits for it or not.
enum Reading {
    static let smart = (name: "Smart reading", about: "A model finds the project, the model and commands in your words. Off: nobody reads them, you choose by hand, and Enter has nothing to wait for.")
    static let atOnce = (name: "Enter sends at once", about: "It does not wait until a model has read your words, which takes a second or two. The task goes to the project and the model that the field shows at that moment, so wait for them if you name them in the text.")
}

/// What makes a project: a name, or a folder that is there already.
enum Makes {
    static let new = "New project", choose = "Choose a folder…", there = "A folder you already have"
}

/// Send, under a button that stays down.
enum Held {
    static let after: Double = 0.34
    static let grown: CGFloat = 1.16
    static let most: CGFloat = 1.26
    static let stays: CGFloat = 1.1
}
