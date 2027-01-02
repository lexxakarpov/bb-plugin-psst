import AppKit
import PsstCore
import SwiftUI

/// What an “@”, a “/” and a “$” offer while a message is being written.
extension IslandModel {
    /// The rows of the list. Behind an “@”, the names that start with the words come first, those of projects before those of
    /// threads, and the name of a project stands for its threads, too. A new task needs a project first, a chat has one already.
    var taggable: [Tagged] {
        guard let tagSearch else { return [] }
        let query = tagSearch.query
        guard tagSearch.sign == "@" else { return Command.meant(by: query, behind: tagSearch.sign, of: addressed.flatMap { commands[$0.key] } ?? []).map { .command($0, tagSearch.sign) } }
        let places = projects.filter { !$0.personal }.map(Tagged.project)
        let others = threads.filter { desk != .chat || $0.id != pinnedId }.map(Tagged.thread)
        guard !query.isEmpty else { return desk == .chat ? others + places : places + others }
        func rank(_ item: Tagged) -> Int? {
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            if let found = item.name.range(of: query, options: options) { return found.lowerBound == item.name.startIndex ? 0 : 1 }
            guard case .thread(let thread) = item else { return nil }
            return thread.projectName.range(of: query, options: options) == nil ? nil : 2
        }
        let all = places + others, ranks = all.map(rank)
        func ranked(_ wanted: Int) -> [Tagged] { zip(all, ranks).filter { $1 == wanted }.map(\.0) }
        return Hints.list(names: ranked(0) + ranked(1), files: files(for: query).map(Tagged.path), loose: ranked(2), query: query)
    }
    func search(_ next: TagSearch?) {
        if next?.at != plainAt { plainAt = nil }
        if let next, next.sign != "@", tagSearch?.at != next.at || tagSearch?.sign != next.sign { learnCommands() }
        let fresh = menu != .thread || next?.query != tagSearch?.query
        tagSearch = next
        if fresh { rowMoved = false }
        lookForFiles()
        offer()
    }
    /// The list opens as soon as there is something in it. Whoever has moved to a row stays there when more rows come.
    private func offer() {
        let rows = plainAt == nil ? taggable : []
        if !rowMoved || !rows.contains(where: { $0.id == tagRow }) { tagRow = rows.first?.id }
        if !rows.isEmpty { menu = .thread } else if menu == .thread { menu = nil }
    }
    /// The keys that belong to the list while it is open. The caret stays in the text.
    func steer(_ key: Selector) -> Bool {
        if shownMenu == .which { return steerChoice(key) }
        if menu?.isPlus == true { return steerPlus(key) }
        guard menu == .thread else { return key == #selector(NSResponder.moveUp(_:)) && takeBack() }
        let rows = taggable, at = rows.firstIndex { $0.id == tagRow } ?? 0
        switch key {
        case #selector(NSResponder.moveDown(_:)): if at + 1 < rows.count { point(at: rows[at + 1].id) }
        case #selector(NSResponder.moveUp(_:)): if at > 0 { point(at: rows[at - 1].id) }
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): if rows.indices.contains(at) { tag(rows[at]) }
        default: return false
        }
        return true
    }
    func point(at row: String) { (tagRow, rowMoved) = (row, true) }
    func tag(_ item: Tagged) {
        if let mark = item.mark { Tags.keep([mark]) }
        tagSearch?.take(item)
        closeMenu()
        // It says all there is to say.
        if case .command(let command, _) = item, command.goes, desk == .chat, editing == nil, trimmed(.chat) == item.source, files.isEmpty, arriving == 0 { submit() }
    }
    /// What was picked for a message that is gone means nothing in the next one.
    func forgetMarks() {
        let texts = [draft, reply] + unsent.values.map(\.reply) + edits.values.map(\.reply)
        Tags.marks = Tags.marks.filter { word, _ in texts.contains { $0.contains(word) } }
    }

    // MARK: The plus

    /// Files and the screen first, and then what the agent knows that the message goes to.
    var plusRows: [Plus] { Plus.allCases.filter { one in one == .files || one == .screen || extras.contains { $0.kind == one } } }
    private var extras: [Extra] { (desk == .chat ? pinnedId.flatMap(next)?.providerId : model?.providerId).flatMap { snapshot?.extras[$0] } ?? [] }
    /// The keys go through the field, so it has them from now on.
    func togglePlus() {
        plusRow = nil
        toggleMenu(.plus(desk))
        if menu != nil { focus() }
    }
    private func steerPlus(_ key: Selector) -> Bool {
        let rows = plusRows, at = plusRow.flatMap(rows.firstIndex)
        switch key {
        case #selector(NSResponder.moveDown(_:)): plusRow = rows[min((at ?? -1) + 1, rows.count - 1)]
        case #selector(NSResponder.moveUp(_:)): plusRow = rows[max((at ?? rows.count) - 1, 0)]
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            guard let at else { return false }
            add(rows[at])
        default: return false
        }
        return true
    }
    func add(_ one: Plus) {
        let extra = extras.first { $0.kind == one }
        closeMenu()
        switch one {
        case .files: onChoose?()
        case .screen: captureScreen()
        default: if let extra { adds[desk]?(extra) }
        }
    }

    // MARK: Asking bb

    /// Where the message goes to. The commands are those of its agent there, and the files those it can reach.
    private var addressed: (key: String, body: [String: Any])? {
        if desk == .chat { return pinnedId.map { ($0, ["threadId": $0]) } }
        // A project that is not made yet has neither.
        guard let model, let project = wantsProject ? projects.first(where: \.personal) : project else { return nil }
        var body = ["projectId": project.id, "providerId": model.providerId, "model": model.id]
        if severalMachines || sharing != nil, let home { body["hostId"] = home }
        if let sharing { body["environmentId"] = sharing.id }
        return ([project.id, model.providerId, body["hostId"] ?? "", body["environmentId"] ?? ""].joined(separator: " "), body)
    }
    /// Those that are known are offered at once, and bb is asked again with every new sign: there may be others by now.
    private func learnCommands() {
        guard let (key, body) = addressed else { return }
        Task {
            guard let found = try? await client.commands(body) else { return }
            commands[key] = found
            if tagSearch.map({ $0.sign != "@" }) == true, addressed?.key == key { offer() }
        }
    }

    /// Until the ones for these words are here, those of the last words that still fit.
    private func files(for query: String) -> [FoundPath] {
        guard let foundPaths, foundPaths.key == addressed?.key else { return [] }
        let wanted = query.lowercased()
        return foundPaths.query == query ? foundPaths.paths : foundPaths.paths.filter { Hints.follows(wanted, in: $0.path.lowercased()) }
    }
    private func lookForFiles() {
        guard let tagSearch, tagSearch.sign == "@", !tagSearch.query.isEmpty, !tagSearch.query.contains(where: \.isWhitespace), plainAt == nil, let (key, body) = addressed else {
            lookingForFiles?.cancel()
            lookingForFiles = nil
            // The next “@” begins without the files of this one.
            if tagSearch?.query.isEmpty != false { foundPaths = nil }
            return
        }
        let query = tagSearch.query
        guard foundPaths?.query != query || foundPaths?.key != key else { return }
        lookingForFiles?.cancel()
        lookingForFiles = Task {
            // Whoever types on is not asking yet.
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let found = try? await client.paths(query, body)
            guard !Task.isCancelled, let found, self.tagSearch?.query == query, addressed?.key == key else { return }
            foundPaths = (key, query, found)
            offer()
        }
    }
}
