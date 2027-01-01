// Made by native/look.mjs (npm run look) from core/look.ts, core/signs.ts, core/beside.ts, core/queue.ts, core/plus.ts and core/folders.ts of the plugin Quiet Input. Change it there.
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
