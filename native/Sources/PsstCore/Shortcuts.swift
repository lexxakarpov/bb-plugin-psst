/// The keys for everything the window does. No two things ever have the same ones.
public struct Shortcuts: Equatable, Sendable {
    public enum Action: String, CaseIterable, Sendable {
        case open, talk
        case new, sendAndOpen, dictate, model, stop
        case next, previous, sideChat, rename, unread, openInBB, close
        case wide, sidebar, settings, chat1, chat2, chat3, chat4

        public enum Group: String, CaseIterable, Sendable { case anywhere = "From any app", writing = "Writing", threads = "Threads", window = "Window" }
        public var group: Group {
            switch self {
            case .open, .talk: .anywhere
            case .new, .sendAndOpen, .dictate, .model, .stop: .writing
            case .next, .previous, .sideChat, .rename, .unread, .openInBB, .close: .threads
            case .wide, .sidebar, .settings, .chat1, .chat2, .chat3, .chat4: .window
            }
        }
        public var title: String {
            switch self {
            case .open: "Open or fold Psst"
            case .talk: "Open and dictate"
            case .new: "New thread"
            case .sendAndOpen: "Create and open in bb"
            case .dictate: "Dictate"
            case .model: "Choose the model"
            case .stop: "Stop the agent"
            case .next: "Next active thread"
            case .previous: "Previous active thread"
            case .sideChat: "Side chat"
            case .rename: "Rename"
            case .unread: "Mark unread"
            case .openInBB: "Open in bb"
            case .close: "Close the chat or file"
            case .wide: "Wide window"
            case .sidebar: "Sidebar"
            case .settings: "Settings"
            case .chat1: "First chat"
            case .chat2: "Second chat"
            case .chat3: "Third chat"
            case .chat4: "Fourth chat"
            }
        }
        /// It works while another app is in front.
        public var anywhere: Bool { group == .anywhere }
        /// A step from thread to thread is always one, whatever stands in the field.
        var beatsCaret: Bool { self == .next || self == .previous }
        /// It is meant to be repeated by holding the keys down.
        public var repeats: Bool { beatsCaret }

        public var usual: [Chord] {
            switch self {
            // The second tap is held for this one, so the two of them get along.
            case .open, .talk: [.twice(.option)]
            case .new: [.keys(.command, "n")]
            case .sendAndOpen: [.keys(.command, "return")]
            case .dictate: [.keys(.command, "d")]
            case .model: [.keys(.command, "m")]
            case .stop: [.keys(.command, ".")]
            case .next: [.keys(.option, "down")]
            case .previous: [.keys(.option, "up")]
            case .sideChat: [.keys(.command, "s")]
            case .rename: [.keys(.command, "r")]
            case .unread: [.keys(.command, "u")]
            case .openInBB: [.keys(.command, "o")]
            case .close: [.keys(.command, "w")]
            case .wide: [.keys(.option, "right"), .keys(.command, "e")]
            case .sidebar: [.keys(.option, "left"), .keys(.command, "\\")]
            case .settings: [.keys(.command, "comma")]
            case .chat1: [.keys(.command, "1")]
            case .chat2: [.keys(.command, "2")]
            case .chat3: [.keys(.command, "3")]
            case .chat4: [.keys(.command, "4")]
            }
        }
    }
    /// How many one thing may have.
    public static let most = 2

    private var chords: [Action: [Chord]] = [:]
    private var owners: [Chord: Action] = [:]
    /// The modifiers whose taps mean something.
    public private(set) var taps: [Chord.Modifiers] = []

    /// `changes`: what differs from the usual keys, a line for each thing: "wide = option+right, command+e". Nothing behind
    /// the sign: it has none. What cannot be read is left out, and of two that want the same keys the first line gets them.
    public init(_ changes: String = "") {
        for line in changes.split(whereSeparator: \.isNewline) {
            let halves = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingSpaces }
            guard halves.count == 2, let action = Action.allCases.first(where: { $0.rawValue.lowercased() == halves[0].lowercased() }), chords[action] == nil else { continue }
            let wanted = halves[1].split(separator: ",").compactMap { Chord($0.trimmingSpaces) }
            chords[action] = Array(wanted.filter { $0.refusal(anywhere: action.anywhere, system: []) == nil && owner(of: $0, besides: action) == nil }.prefix(Self.most))
            settle()
        }
        // What the user has chosen goes before what is usual.
        for action in Action.allCases where chords[action] == nil {
            chords[action] = action.usual.filter { owner(of: $0, besides: action) == nil }
            settle()
        }
    }
    private mutating func settle() {
        owners = [:]
        for action in Action.allCases { for chord in chords[action] ?? [] where owners[chord] == nil { owners[chord] = action } }
        taps = [.control, .option, .shift, .command].filter { one in Action.allCases.contains { $0.anywhere && chords[$0]?.contains(.twice(one)) == true } }
    }
    /// What differs from the usual keys.
    public var changes: String {
        Action.allCases.filter { self[$0] != $0.usual }.map { "\($0.rawValue) = \(self[$0].map(\.text).joined(separator: ", "))" }.joined(separator: "\n")
    }

    public subscript(_ action: Action) -> [Chord] { chords[action] ?? [] }
    /// What these keys do in the window.
    public func action(for chord: Chord) -> Action? { owners[chord].flatMap { $0.anywhere ? nil : $0 } }
    /// Two taps, and two taps of which the second is held, are not the same.
    private func owner(of chord: Chord, besides action: Action) -> Action? {
        if case .twice = chord { return nil }
        return owners[chord].flatMap { $0 == action ? nil : $0 }
    }

    /// What comes of it if these keys are chosen for something.
    public enum Verdict: Equatable, Sendable {
        case free
        /// They move the caret, so in a text they do that.
        case onlyWithoutText
        /// Something else has them, and would lose them.
        case taken(Action)
        case refused(String)
    }
    /// `system`: what macOS never hands on to an app.
    public func verdict(on chord: Chord, for action: Action, system: Set<Chord> = []) -> Verdict {
        if let reason = chord.refusal(anywhere: action.anywhere, system: system) { return .refused(reason) }
        if let other = owner(of: chord, besides: action) { return .taken(other) }
        return chord.movesCaret && !action.beatsCaret && !action.anywhere ? .onlyWithoutText : .free
    }
    /// Whoever had these keys goes without them. `old`: they come in the place of these.
    public mutating func give(_ chord: Chord, to action: Action, insteadOf old: Chord? = nil) {
        if let other = owner(of: chord, besides: action) { chords[other]?.removeAll { $0 == chord } }
        var mine = self[action]
        let at = old.flatMap(mine.firstIndex) ?? mine.count
        if at < mine.count { mine[at] = chord } else { mine.append(chord) }
        chords[action] = Array(mine.enumerated().filter { $1 != chord || $0 == at }.map(\.element).suffix(Self.most))
        settle()
    }
    public mutating func take(_ chord: Chord, from action: Action) {
        chords[action]?.removeAll { $0 == chord }
        settle()
    }
}

private extension StringProtocol {
    var trimmingSpaces: String {
        let start = drop { $0.isWhitespace }
        return String(start.reversed().drop { $0.isWhitespace }.reversed())
    }
}
