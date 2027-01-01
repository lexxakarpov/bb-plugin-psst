// Made by native/look.mjs (npm run look) from core/look.ts, core/signs.ts, core/queue.ts and core/folders.ts of the plugin Quiet Input. Change it there.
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

/// The lines above the field.
enum Lines {
    static let high: CGFloat = 22
    static let letters: CGFloat = 12.5
    static let place: CGFloat = 14
    static let gap: CGFloat = 8
    static let apart: CGFloat = 10
    static let above: CGFloat = 8
    static let below: CGFloat = 7
}

/// The messages that wait are lines like these. `reason`: one more, smaller, for why one could not go. So many are in sight at once.
enum Waits {
    static let reason: CGFloat = 16
    static let most: CGFloat = 5.5
    static let least: CGFloat = 2.5

    static let sendNow = (name: "Send now", short: "Send", about: "Send it to the agent now"), sendReady = (name: "Steer when ready", short: "Steer", about: "It goes to the agent as soon as that is up")
    static let edit = (name: "Edit", short: "Edit", about: "Change it. It waits until you are done"), delete = (name: "Delete", short: "Delete", about: "It is not sent"), leave = (name: "Cancel", short: "Cancel", about: "Leave the message as it was (Esc)")
    static let joined = "Goes together with the next one"
    static let held = "This message waits until you are done"
    static let placeholder = "Edit the message…"
    static let save = "Save the message (Enter)"
    static let gone = "That message is no longer waiting"
    static let attaching = "Wait until the files are attached"
    static let lost = "That message is no longer waiting. Your changes are in the field"
}

/// What a line stands for. Its sign has no colour: the shape tells them apart.
enum LineSign: String, Decodable {
    case child, command, helper, message
    private var look: (symbol: String, size: CGFloat, weight: Font.Weight) {
        switch self {
        case .child: ("arrow.turn.down.right", 10, .semibold)
        case .command: ("terminal", 11, .regular)
        case .helper: ("person.2", 11, .regular)
        case .message: ("text.append", 11, .medium)
        }
    }
    var image: some View { Image(systemName: look.symbol).font(.system(size: look.size, weight: look.weight)).frame(width: Lines.place) }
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
