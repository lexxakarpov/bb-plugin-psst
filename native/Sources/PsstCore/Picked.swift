import Foundation

/// A command, a skill, a file or a folder picked from a list: the word that stands for it in a message, and what bb keeps beside it.
public struct Picked: Codable, Equatable, Sendable {
    public struct Resource: Codable, Equatable, Sendable {
        public let kind: String, label: String
        public var trigger: String?, name: String?, source: String?, origin: String?, argumentHint: String?, entryKind: String?, path: String?
    }
    public let text: String, resource: Resource
    init(text: String, resource: Resource) { (self.text, self.resource) = (text, resource) }
    /// A command that bb knows of itself, such as “/plan”.
    public init(command name: String, behind trigger: String) {
        self.init(text: trigger + name, resource: .init(kind: "command", label: name, trigger: trigger, name: name, source: "command", origin: "user"))
    }

    public var isPath: Bool { resource.kind == "path" }
    /// As short as it gets in a field: of a file only its name.
    public var short: String { isPath ? "@" + resource.label + (resource.entryKind == "directory" ? "/" : "") : text }
    /// As bb wants it.
    public var body: [String: Any] {
        let all: [String: String?] = ["kind": resource.kind, "label": resource.label, "trigger": resource.trigger, "name": resource.name, "source": resource.source,
                                      "origin": resource.origin, "argumentHint": resource.argumentHint, "entryKind": resource.entryKind, "path": resource.path]
        return ["text": text, "resource": all.compactMapValues { $0 }]
    }

    /// Where they stand in a text, each as a word of its own: “/review” is not in “/review-all”, nor “@src/” in “@src/app.ts”.
    public static func found(_ marks: some Collection<Picked>, in text: String) -> [(place: NSRange, mark: Picked)] {
        var all: [(place: NSRange, mark: Picked)] = []
        for mark in marks.sorted(by: { $0.text.utf16.count > $1.text.utf16.count }) where text.contains(mark.text) {
            let word = NSRegularExpression.escapedPattern(for: mark.text)
            guard let pattern = try? NSRegularExpression(pattern: #"(?<![\p{L}\d_./@:-])\#(word)(?![\p{L}\d_]|[./-][\p{L}\d_]|:[\p{L}_])"#) else { continue }
            for match in pattern.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)) where !all.contains(where: { NSIntersectionRange($0.place, match.range).length > 0 }) {
                all.append((match.range, mark))
            }
        }
        return all.sorted { $0.place.location < $1.place.location }
    }
}

/// A skill or a command the agent knows.
public struct Command: Decodable, Equatable, Sendable {
    public let name: String, about: String?, hint: String?, source: String, origin: String, way: String?, signs: [String], goes: Bool
    public func mark(_ sign: String) -> Picked {
        Picked(text: sign + name, resource: .init(kind: "command", label: name, trigger: sign, name: name, source: source, origin: origin, argumentHint: hint))
    }
    /// Skills, then the commands of the project, those of the user, and those of the agent itself, as in bb.
    private var shelf: Int { origin == "builtin" ? 3 : source == "skill" ? 0 : origin == "project" ? 1 : 2 }
    /// How well it fits what was typed. Nil: not at all.
    private func rank(_ query: String) -> Int? {
        let name = name.lowercased(), names = source == "skill" ? [name, name.split(separator: ":").last.map(String.init) ?? name] : [name]
        if name == query { return 0 }
        if names.contains(query) { return 1 }
        if names.contains(where: { $0.hasPrefix(query) }) { return 2 }
        if names.contains(where: { $0.contains(query) }) { return 3 }
        if Hints.follows(query, in: name) { return 4 }
        // A price or a number is not a question.
        guard query.first?.isLetter == true else { return nil }
        return [about, hint].contains { $0?.lowercased().contains(query) == true } ? 5 : nil
    }
    /// Those that are meant by what was typed after the sign, in the order of bb: the best first, and each sort together.
    public static func meant(by query: String, behind sign: String, of all: [Command]) -> [Command] {
        let query = query.lowercased()
        let ranked = all.filter { $0.signs.contains(sign) }.enumerated().compactMap { at, one in one.rank(query).map { (rank: $0, at: at, one: one) } }
            .sorted { ($0.rank, $0.one.shelf, $0.at) < ($1.rank, $1.one.shelf, $1.at) }.map(\.one)
        let shelves = ranked.reduce(into: [Int]()) { if !$0.contains($1.shelf) { $0.append($1.shelf) } }
        return shelves.flatMap { shelf in ranked.filter { $0.shelf == shelf } }
    }
}

/// A file or a folder an “@” may mean.
public struct FoundPath: Decodable, Equatable, Sendable {
    /// From the folder the agent works in, or the whole way if it is in another one.
    public let path: String, name: String, folder: Bool
    /// bb keeps it for the thread, outside of the project.
    public let stored: Bool
    public var mark: Picked {
        Picked(text: "@" + (stored ? "thread-storage:" : "") + path + (folder ? "/" : ""),
             resource: .init(kind: "path", label: name, source: stored ? "thread-storage" : "workspace", entryKind: folder ? "directory" : "file", path: path))
    }
    /// The folder it is in. Empty: right where the agent works.
    public var home: String { stored ? "files of the thread" : path.hasSuffix("/" + name) ? String(path.dropLast(name.count + 1)) : "" }
}

public enum Hints {
    /// A “/” or a “$” that begins a word right before the caret, and what was typed after it.
    public static func asked(before caret: String) -> (sign: String, query: String)? {
        let word = caret.ending { !$0.isWhitespace && $0 != "\u{FFFC}" && !"([{".contains($0) }
        guard let sign = word.first, sign == "/" || sign == "$", word.count <= 200 else { return nil }
        return (String(sign), String(word.dropFirst()))
    }
    /// All letters of the query are in the text, in this order.
    public static func follows(_ query: String, in text: String) -> Bool {
        var rest = text[...]
        for letter in query {
            guard let at = rest.firstIndex(of: letter) else { return false }
            rest = rest[rest.index(after: at)...]
        }
        return true
    }
    /// What an “@” may mean, in one list. Files take a moment to be found, and the best names stay where they were meanwhile.
    /// `loose`: threads that only belong to a project of that name.
    public static func list<Item>(names: [Item], files: [Item], loose: [Item], query: String) -> [Item] {
        query.contains("/") ? files + names + loose : files.isEmpty ? names + loose : names.prefix(4) + files + names.dropFirst(4) + loose
    }
}

private extension String {
    func ending(_ fits: (Character) -> Bool) -> Substring {
        var at = endIndex
        while at > startIndex, case let before = index(before: at), fits(self[before]) { at = before }
        return self[at...]
    }
}
