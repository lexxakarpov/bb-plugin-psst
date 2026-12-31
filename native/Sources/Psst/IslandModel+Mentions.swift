import AppKit
import PsstCore
import SwiftUI

/// A thread that the words name, as it was heard, and which one it may be.
struct Mention: Equatable {
    /// `words`: the name with whatever else tells which thread it is.
    let name: String, words: String
    /// The text is a message for this thread.
    let to: Bool
    /// The words ask to go there.
    var opens = false
    /// The threads that fit, the best one first. Nil: nobody has looked yet, or nobody could tell.
    var ids: [String]?
    /// Those that fitted when the user has answered. Since then the words have changed.
    var before: [String]?
    /// What the user has chosen.
    var chosen: String?
    /// None of them was meant, and the words are nothing but words.
    var plain = false

    func isSame(as other: Mention) -> Bool { name == other.name && words == other.words }
    /// Where the name stands in a text.
    func place(in text: String) -> Range<String.Index>? { text.range(of: words).flatMap { text.range(of: name, range: $0) } }
}
/// The user has answered which thread is meant. `id`: nil is none of them. `words` gave the answer, in `text`.
struct Answered { let mention: Mention, id: String?, words: String, text: String, desk: Desk }

/// The threads that are named in the words. One that is certain gets a chip, and about any other the island asks, one after
/// another, while the user goes on talking.
extension IslandModel {
    func threads(for mention: Mention) -> [ThreadInfo] {
        guard !mention.plain, let ids = mention.chosen.map({ [$0] }) ?? mention.ids else { return [] }
        return ids.compactMap { id in threads.first { $0.id == id } }
    }
    /// The one that is meant, once that is certain.
    func thread(for mention: Mention) -> ThreadInfo? {
        let all = threads(for: mention)
        return all.count == 1 ? all[0] : nil
    }
    /// A name that was taken out of the text by hand is no question any more.
    private func isUnclear(_ mention: Mention) -> Bool { !mention.opens && threads(for: mention).count > 1 && mention.place(in: words) != nil }

    /// The threads a new task is a message for. Then there is nothing to choose a project or a model for.
    var recipients: [Mention] { opening || insistsOnTask ? [] : mentioned[.composer, default: []].filter { $0.to && !$0.plain } }
    var delivers: Bool { !recipients.isEmpty }
    /// Of whom nobody knows: no thread is called like that.
    var stranger: Mention? { recipients.first { $0.ids?.isEmpty == true || $0.ids != nil && threads(for: $0).isEmpty } }
    /// These very words are understood, and each of them is one thread or none.
    var knowsRecipients: Bool { understood && routerProblem == nil && recipients.allSatisfy { $0.ids != nil && threads(for: $0).count < 2 } }
    /// Nobody could tell which thread a name means.
    var missesThread: Bool { mentioned[desk, default: []].contains { $0.ids == nil && !$0.plain && !$0.opens } }

    /// In the text a thread that is certain gives way to its chip. Others have the colour until they are.
    func marks(on desk: Desk) -> [PromptField.Highlight] {
        mentioned[desk, default: []].compactMap { mention in
            guard !mention.plain, mention.ids?.isEmpty != true || mention.to, !mention.name.hasPrefix("@") else { return nil }
            return .init(words: mention.name, color: NSColor(Ink.thread), chip: thread(for: mention).map { .init(symbol: "text.bubble.fill", title: $0.title) }, within: mention.words)
        }
    }

    // MARK: Looking them up

    /// Finds the threads that the words name now. What is known of one of them stays.
    func take(_ route: Route, from text: String, on desk: Desk) async {
        var known = mentioned[desk, default: []]
        var next = route.mentions.map { Mention(name: $0.name, words: $0.words, to: $0.to) }
        if desk == .chat, route.action == .open, let name = route.threadWords { next = [Mention(name: name, words: name, to: false, opens: true)] }
        next = next.enumerated().filter { at, one in !next[..<at].contains { $0.isSame(as: one) } }.map { _, one in
            guard let at = known.firstIndex(where: { $0.isSame(as: one) }) ?? known.firstIndex(where: { $0.name == one.name }) ?? known.firstIndex(where: { $0.chosen != nil && ($0.name.contains(one.name) || one.name.contains($0.name)) }) else { return one }
            let old = known.remove(at: at)
            var one = one
            guard old.opens == one.opens else { return one }
            (one.chosen, one.plain) = (old.chosen, old.plain)
            // With another word it may be another thread, so it is looked for once more.
            if old.isSame(as: one) { (one.ids, one.before) = (old.ids, old.before) } else { one.before = old.ids ?? old.before }
            return one
        }
        if mentioned[desk, default: []] != next { mentioned[desk] = next }
        let here = pinnedId
        for one in next where one.ids == nil {
            let ids: [String]?
            if let tagged = Tags.threads(in: one.name).first { ids = [tagged] } else {
                finding = true
                ids = (try? await client.find(one.opens ? text : one.words, named: one.name, in: one.opens ? route.projectId : nil))?.value
                finding = false
            }
            // Meanwhile the words may be gone, or another chat is open.
            guard pinnedId == here || desk == .composer, let at = mentioned[desk]?.firstIndex(where: { $0.isSame(as: one) }) else { continue }
            // Without an answer it is asked again with the next words.
            guard let ids else { continue }
            // Nobody writes to the chat that is open anyway.
            let found = ids.filter { desk == .composer || one.opens || $0 != here }
            // The user has answered for the threads that were found then, and for no others.
            if let before = one.before, Set(before) != Set(found) { mentioned[desk]?[at].chosen = nil; mentioned[desk]?[at].plain = false }
            mentioned[desk]?[at].before = nil
            mentioned[desk]?[at].ids = found
        }
    }

    func forget(_ desk: Desk) {
        if mentioned[desk]?.isEmpty == false { mentioned[desk] = [] }
        if desk == self.desk { choice = nil; askWhich() }
    }

    // MARK: Asking

    /// The question on screen is about this one.
    var isAsking: Bool { asking != nil && wide }
    var choices: [ThreadInfo] { asking.map(threads(for:)) ?? [] }
    /// How many threads are still to be told, this one among them.
    var questions: Int { mentioned[desk, default: []].count(where: isUnclear) }

    /// Puts the next question on screen, as soon as its name is said to the end.
    func askWhich() {
        func isOpen(_ mention: Mention) -> Bool {
            guard dictating, !voice.settled, let place = words.range(of: mention.words) else { return true }
            return !words[place.upperBound...].trimmingCharacters(in: Self.stops).isEmpty
        }
        let next = mentioned[desk, default: []].first { isUnclear($0) && ($0 == asking || isOpen($0)) }
        guard next != asking else { return }
        let fresh = next.map { asking?.isSame(as: $0) != true } ?? false
        asking = next
        if fresh {
            choiceRow = choices.first?.id
            if dictating, settings?.sounds == true { Sounds.play(.attention) }
        }
        onLayout?()
    }
    /// `id`: nil is none of them.
    func choose(_ id: String?) {
        guard let asking else { return }
        settle(asking, id, on: desk)
        focusRequest += 1
    }
    private func settle(_ mention: Mention, _ id: String?, on desk: Desk) {
        guard let at = mentioned[desk]?.firstIndex(where: { $0.isSame(as: mention) }) else { return }
        if let id { mentioned[desk]?[at].chosen = id } else { mentioned[desk]?[at].plain = true }
        choice = nil
        askWhich()
    }
    /// The keys that belong to the question. The caret stays in the text.
    func steerChoice(_ key: Selector) -> Bool {
        let rows = choices, at = rows.firstIndex { $0.id == choiceRow } ?? 0
        switch key {
        case #selector(NSResponder.moveDown(_:)): if at + 1 < rows.count { choiceRow = rows[at + 1].id }
        case #selector(NSResponder.moveUp(_:)): if at > 0 { choiceRow = rows[at - 1].id }
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): if rows.indices.contains(at) { choose(rows[at].id) }
        default: return false
        }
        return true
    }

    /// The answer was said. "The first" may still become "the first screen", so it counts once the user pauses or goes on
    /// with something else.
    func takeChoice() {
        guard let now = choice, now.desk == desk else { return }
        let text = trimmed(desk)
        guard asking?.isSame(as: now.mention) == true, text.hasPrefix(now.text) else { choice = nil; return }
        let last = now.text.trimmingCharacters(in: Self.stops).hasSuffix(now.words.trimmingCharacters(in: Self.stops))
        guard !last || Self.same(text, now.text) && (!dictating || voice.settled) else { return }
        settle(now.mention, now.id, on: now.desk)
        // It was said to the island and is no part of the message.
        if isSpoken(on: now.desk) {
            dictation.cuts.cut(now.words, from: dictation.cuts.left(of: dictation.transcript))
            dictation.written = dictation.prefix + dictation.cuts.left(of: dictation.transcript)
            edit(dictation.written)
        } else { edit(Cuts.without(now.words, in: words)) }
    }

    // MARK: Sending

    /// Where a thread is named, the agent gets a link to it.
    func linked(_ text: String, on desk: Desk) -> String {
        mentioned[desk, default: []].reduce(text) { text, mention in
            guard !mention.name.hasPrefix("@"), let thread = thread(for: mention), let place = mention.place(in: text) else { return text }
            func joins(_ letter: Character?) -> Bool { letter.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false }
            let before = joins(text[..<place.lowerBound].last) ? " " : "", after = joins(text[place.upperBound...].first) ? " " : ""
            return text.replacingCharacters(in: place, with: before + Tagged.thread(thread).source + after)
        }
    }
    /// The message without the words that told where to send it.
    func letter(in text: String) -> String {
        guard let words = route?.toWords, let place = text.range(of: words) else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return text.replacingCharacters(in: place, with: " ").trimmingCharacters(in: Self.seams)
    }
}
