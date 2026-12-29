/// Keys pressed together, one of them after a letter that is held down as well, or one modifier pressed twice in a row.
public enum Chord: Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1), option = Modifiers(rawValue: 2), shift = Modifiers(rawValue: 4), command = Modifiers(rawValue: 8)
        /// In the order in which a Mac shows them.
        static let all: [(one: Modifiers, name: String, sign: String)] = [(.control, "control", "⌃"), (.option, "option", "⌥"), (.shift, "shift", "⇧"), (.command, "command", "⌘")]
        var parts: [(one: Modifiers, name: String, sign: String)] { Self.all.filter { contains($0.one) } }
        public var signs: String { parts.map(\.sign).joined() }
    }
    case keys(Modifiers, String)
    /// The modifiers and the first key are held down for the second one.
    case with(Modifiers, String, String)
    case twice(Modifiers)

    /// The keys by their names, as they lie on an American keyboard.
    public static let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
        "equals": 24, "-": 27, "]": 30, "[": 33, "'": 39, ";": 41, "\\": 42, "comma": 43, "/": 44, ".": 47, "`": 50,
        "return": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64, "f18": 79, "f19": 80,
    ]
    public static let names: [UInt16: String] = {
        var names = Dictionary(uniqueKeysWithValues: codes.map { ($1, $0) })
        // The one beside the digits.
        names[76] = "return"
        return names
    }()
    private static let signs = [
        "equals": "=", "comma": ",", "return": "↩", "tab": "⇥", "space": "Space", "delete": "⌫", "escape": "Esc", "home": "↖", "end": "↘",
        "pageup": "⇞", "pagedown": "⇟", "forwarddelete": "⌦", "left": "←", "right": "→", "down": "↓", "up": "↑",
    ]

    /// "command+e", "option+right", "option+a+down", or "option option" for two taps.
    public init?(_ text: String) {
        func modifier(_ name: Substring) -> Modifiers? { Modifiers.all.first { $0.name == name }?.one }
        let words = text.lowercased().split(whereSeparator: \.isWhitespace)
        if words.count == 2, words[0] == words[1], let one = modifier(words[0]) { self = .twice(one); return }
        guard words.count == 1 else { return nil }
        let parts = words[0].split(separator: "+"), held = parts.prefix { modifier($0) != nil }, keys = parts.dropFirst(held.count).map(String.init)
        guard keys.allSatisfy({ Self.codes[$0] != nil }) else { return nil }
        let modifiers = Modifiers(held.compactMap(modifier))
        switch keys.count {
        case 1: self = .keys(modifiers, keys[0])
        case 2 where keys[0] != keys[1]: self = .with(modifiers, keys[0], keys[1])
        default: return nil
        }
    }
    /// As it stands in the settings.
    public var text: String {
        switch self {
        case .keys(let held, let key): (held.parts.map(\.name) + [key]).joined(separator: "+")
        case .with(let held, let first, let key): (held.parts.map(\.name) + [first, key]).joined(separator: "+")
        case .twice(let one): one.parts.map { $0.name + " " + $0.name }.joined()
        }
    }
    /// As it stands on the keys.
    public var shown: String {
        switch self {
        case .keys(let held, let key): held.signs + Self.sign(key)
        case .with(let held, let first, let key): held.signs + Self.sign(first) + Self.sign(key)
        case .twice(let one): one.signs + one.signs
        }
    }

    private static func sign(_ key: String) -> String { signs[key] ?? key.uppercased() }
    /// What is held down for the second key.
    public var beginning: Chord? { if case .with(let held, let first, _) = self { .keys(held, first) } else { nil } }
    /// What it looks like without that.
    public var ending: Chord? { if case .with(let held, _, let key) = self { .keys(held, key) } else { nil } }
    /// While one of them is in use, the other cannot be told from it.
    func clashes(with other: Chord) -> Bool { self == other || beginning == other || other.beginning == self }

    public static let arrows: Set = ["left", "right", "up", "down"]
    public var isFunction: Bool { if case .keys(_, let key) = self { key.count > 1 && key.hasPrefix("f") && Int(key.dropFirst()) != nil } else { false } }
    private var isArrow: Bool { if case .keys(_, let key) = self { Self.arrows.contains(key) } else { false } }
    /// It moves the caret in a text, by a word or to an end.
    public var movesCaret: Bool { if case .keys(let held, _) = self { isArrow && !held.contains(.control) } else { false } }
    private var typesCharacter: Bool {
        guard case .keys(let held, let key) = self, held.isDisjoint(with: [.command, .control]) else { return false }
        return key.count == 1 || ["equals", "comma", "space"].contains(key)
    }

    /// Why it cannot be used. `anywhere`: all other apps would have to go without it.
    func refusal(anywhere: Bool, system: Set<Chord>) -> String? {
        if let beginning {
            // The first key is taken from the text only for as long as it takes to see what follows.
            if anywhere { return "\(shown) works only in the window" }
            if let use = Self.editing[beginning] { return "\(beginning.shown) always \(use)" }
            if case .with(let held, _, _) = self, held.isSubset(of: .shift) { return "\(shown) is for the text. Add ⌘, ⌥ or ⌃" }
            return nil
        }
        guard case .keys(let held, let key) = self else { return anywhere ? nil : "Two taps can only open the window" }
        if let use = Self.editing[self] { return "\(shown) always \(use)" }
        // In the window whatever arrives can be used: what macOS or another app takes never gets here.
        if anywhere, system.contains(self) { return "macOS uses \(shown) itself" }
        if isFunction { return nil }
        if held.isEmpty || held == .shift, !typesCharacter { return "\(shown) is for the text. Add ⌘, ⌥ or ⌃" }
        // An Option-Space is no loss.
        if anywhere, key == "space", !held.isDisjoint(with: [.command, .control, .option]) { return nil }
        // With ⌥ it types one as well, but a rare one, and here that is for the user to say.
        if typesCharacter, anywhere || !held.contains(.option) { return "\(shown) types a character. Add ⌘ or ⌃" }
        if anywhere, held.parts.count < 2 { return "Other apps need \(shown). Add ⌘, ⌥, ⌃ or ⇧" }
        return nil
    }
    /// What every text field on a Mac does with them.
    private static let editing: [Chord: String] = [
        .keys(.command, "a"): "selects the text", .keys(.command, "c"): "copies", .keys(.command, "x"): "cuts", .keys(.command, "v"): "pastes",
        .keys(.command, "z"): "undoes", .keys([.command, .shift], "z"): "redoes",
    ]
}
