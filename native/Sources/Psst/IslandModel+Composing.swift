import AppKit
import PsstCore
import SwiftUI

/// The words and the files of a new task or an answer, until they are sent.
extension IslandModel {
    // MARK: Composing

    /// The user changed the text by hand, so dictation lets go of it.
    func type(_ text: String) {
        forgetDictation()
        if dictating { endListening() }
        said = Voice.now
        if desk == .chat { replyIsSpoken = false }
        edit(text)
    }

    /// What an “@” may mean. The names that start with the words come first, those of projects before those of threads, and
    /// the name of a project stands for its threads, too. A new task needs a project first, a chat has one already.
    var taggable: [Tagged] {
        guard let query = tagSearch?.query else { return [] }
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
        return (0...2).flatMap { wanted in zip(all, ranks).filter { $1 == wanted }.map(\.0) }
    }
    func search(_ next: TagSearch?) {
        if next?.at != plainAt { plainAt = nil }
        let fresh = menu != .thread || next?.query != tagSearch?.query
        tagSearch = next
        let first = plainAt == nil ? taggable.first : nil
        if fresh { tagRow = first?.id }
        if first != nil { menu = .thread } else if menu == .thread { menu = nil }
    }
    /// The keys that belong to the list while it is open. The caret stays in the text.
    func steer(_ key: Selector) -> Bool {
        if shownMenu == .which { return steerChoice(key) }
        guard menu == .thread else { return key == #selector(NSResponder.moveUp(_:)) && takeBack() }
        let rows = taggable, at = rows.firstIndex { $0.id == tagRow } ?? 0
        switch key {
        case #selector(NSResponder.moveDown(_:)): if at + 1 < rows.count { tagRow = rows[at + 1].id }
        case #selector(NSResponder.moveUp(_:)): if at > 0 { tagRow = rows[at - 1].id }
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)): if rows.indices.contains(at) { tag(rows[at]) }
        default: return false
        }
        return true
    }
    func tag(_ item: Tagged) {
        tagSearch?.take(item)
        closeMenu()
    }

    func edit(_ text: String) {
        if desk == .chat {
            reply = text
            if trimmed(.chat).isEmpty { routedReply = ""; replyRoute = nil; screensTaken[.chat] = 0; forget(.chat) }
        } else { write(text) }
        if asking != nil { askWhich() }
        understandSoon()
    }
    private func write(_ text: String) {
        draft = text
        question = nil
        guard trimmed(.composer).isEmpty else { return }
        // An emptied field starts from scratch.
        pickedProject = nil; pickedModel = nil; pickedEffort = nil
        route = nil; routedDraft = ""; routerProblem = nil
        foundIds = []; answeredText = ""; insistsOnTask = false
        forget(.composer)
        screensTaken[.composer] = 0
    }
    /// Empties the composer once it is out of sight: words that vanish while it folds would catch the eye.
    func clearDraftSoon() {
        let sent = draft, files = draftFiles
        Task {
            try? await Task.sleep(for: .milliseconds(layer == .composer ? 0 : 450))
            draftFiles.removeAll(where: files.contains)
            if draft == sent { write("") }
        }
    }
    /// Every thread keeps what was written to it.
    func address(_ id: String) {
        guard addressee != id else { return }
        forgetDictation()
        if menu == .thread { menu = nil }
        plainAt = nil
        if let addressee, !reply.isEmpty || !replyFiles.isEmpty { unsent[addressee] = (linked(reply, on: .chat), replyFiles) }
        clearReply()
        addressee = id
        if let left = unsent.removeValue(forKey: id) { (reply, replyFiles) = left }
    }
    func clearReply() { reply = ""; replyFiles = []; routedReply = ""; replyRoute = nil; replyIsSpoken = false; screensTaken[.chat] = 0; forget(.chat) }

    // MARK: Changing a message

    /// Takes a message of the user's back into the field. Sent again, it takes the place of the old one, and the agent
    /// starts over from there.
    func change(_ item: ChatItem, in id: String) {
        guard !busy else { return }
        // bb cannot take an agent back into the middle of its work, where some messages have reached it.
        guard let seq = item.edit, chat(of: id)?.editable == true else { return say("This message can’t be edited") }
        take(back: .said(seq), item.text, item.parts, in: id)
    }
    /// The same with one that still waits. It does not go while it is being changed, and keeps its place.
    func change(_ message: Queued, in id: String) {
        guard !busy, !handled.contains(message.id), let text = message.text else { return }
        take(back: .queued(message), text, message.files, in: id)
    }
    private func take(back what: Edit.What, _ text: String, _ parts: [ChatPart], in id: String) {
        if id != pinnedId { focus(id) }
        guard id == pinnedId, addressee == id, edits[id]?.sent != true else { return }
        if dictating { endListening() }
        if menu != nil { closeMenu() }
        focusRequest += 1
        let next = Edit(what: what, reply: edits[id]?.reply ?? reply, files: edits[id]?.files ?? replyFiles)
        guard edits[id]?.id != next.id else { return }
        forgetDictation()
        edits[id] = next
        clearReply()
        reply = text
        replyFiles = parts.compactMap(Attachment.init(sent:))
        // Words that ask for a picture of the screen got it when they were sent.
        screensTaken[.chat] = parts.count { $0.kind == .image }
        for file in replyFiles { show(file, of: id) }
    }
    /// A picture that was sent is usually on screen above. Otherwise it is read once more.
    func show(_ file: Attachment, of id: String) {
        guard case .kept(let part) = file.content, part.kind == .image else { return }
        func take(_ picture: NSImage) {
            if addressee == id { if let at = replyFiles.firstIndex(where: { $0.id == file.id }) { replyFiles[at].preview = picture } } else if let at = unsent[id]?.files.firstIndex(where: { $0.id == file.id }) { unsent[id]?.files[at].preview = picture }
        }
        if let ready = media.ready(part, in: id) { take(ready) } else { Task { if let picture = try? await media.image(part, in: id) { take(picture) } } }
    }
    /// ↑ in the empty field: the last message once more, as in a terminal.
    private func takeBack() -> Bool {
        guard desk == .chat, let chat, chat.id == pinnedId, reply.isEmpty, replyFiles.isEmpty, arriving == 0, !dictating, !busy, editing == nil else { return false }
        // What still waits was written last.
        if let last = chat.queue.last(where: { $0.from == nil && $0.text != nil }) { change(last, in: chat.id); return true }
        guard let last = chat.items.last(where: \.own) else { return false }
        change(last, in: chat.id)
        return true
    }
    /// The message stays as it was, and what stood in the field before is there again.
    func leaveEdit() {
        guard let id = pinnedId, let edit = edits[id], !edit.sent else { return }
        if dictating { endListening() }
        forgetDictation()
        endEdit(in: id)
        focusRequest += 1
    }
    /// `more`: what has come into the field meanwhile and was not sent.
    func endEdit(in id: String, more: [Attachment] = []) {
        guard let edit = edits.removeValue(forKey: id) else { return }
        let left = (reply: edit.reply, files: edit.files + more)
        if addressee == id { clearReply(); (reply, replyFiles) = left } else { unsent[id] = left.reply.isEmpty && left.files.isEmpty ? nil : left }
    }
    /// The message is gone: it was changed in bb, or one before it, or it no longer waits. Its new words are not lost.
    func missEdit(in chat: Chat) {
        guard let edit = edits[chat.id], !edit.sent else { return }
        switch edit.what {
        case .said(let seq): if !chat.items.contains(where: { $0.edit == seq }), chat.before.map({ $0.anchorSeq <= seq }) ?? true { loseEdit(in: chat.id) }
        case .queued(let message): if !chat.queue.contains(where: { $0.id == message.id }) { loseEdit(in: chat.id) }
        }
    }
    func loseEdit(in id: String) {
        guard let edit = edits[id] else { return }
        let now = addressee == id ? (reply: reply, files: replyFiles) : unsent[id] ?? ("", [])
        // Nothing was changed yet, so there is nothing to keep.
        if let message = edit.queued, now.reply.trimmingCharacters(in: .whitespacesAndNewlines) == message.text?.trimmingCharacters(in: .whitespacesAndNewlines), now.files.count == message.files.count, now.files.allSatisfy(\.isKept) {
            endEdit(in: id)
            return say("That message is no longer waiting", for: 3)
        }
        edits[id] = nil
        let both = (reply: [edit.reply, now.reply].filter { !$0.isEmpty }.joined(separator: "\n\n"), files: edit.files + now.files)
        if addressee == id { (reply, replyFiles) = both } else { unsent[id] = both }
        say(edit.queued == nil ? "That message is gone" : "That message is no longer waiting. Your changes are in the field", for: 5)
    }

    func trimmed(_ desk: Desk) -> String { (desk == .chat ? reply : draft).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The labels on screen belong to the words on screen. In a chat only spoken words can hold a command.
    var understood: Bool {
        // A full stop that comes when the dictation ends means nothing new.
        desk == .chat ? !replyIsSpoken || Self.same(routedReply, trimmed(.chat)) : Self.same(routedDraft, trimmed(.composer))
    }
    static func same(_ one: String, _ other: String) -> Bool { one == other || one.trimmingCharacters(in: stops) == other.trimmingCharacters(in: stops) }
    static let stops = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)

    /// Keeps one question in flight. Words that arrive meanwhile are asked about as soon as it returns.
    func understandSoon() {
        guard routeTask == nil, !understood else { return }
        routeTask = Task { [weak self] in
            while let self, !self.understood, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(self.dictating ? 200 : 600))
                // In a pause the last words are a moment away, and those are the ones to ask about.
                for _ in 0..<40 where self.voice.quiet > 0.3 && !self.voice.settled { try? await Task.sleep(for: .milliseconds(50)) }
                let desk = self.desk, text = self.trimmed(desk)
                guard !text.isEmpty else { break }
                await self.understand(text, on: desk)
            }
            self?.routeTask = nil
        }
    }

    private func understand(_ text: String, on desk: Desk) async {
        routing = true
        let said = said, asked = asking, shown = choices.map(\.id), here = pinnedId
        let answer = try? await client.route(text, inside: desk == .chat ? chat.flatMap { next(of: $0.id) } : nil, asked: asked.map { ($0.name, shown) })
        routing = false
        let current = !trimmed(desk).isEmpty && (desk == .composer || pinnedId == here)
        if current, let route = answer?.value, let asked, let pick = route.pick, let words = route.pickWords, pick <= shown.count {
            choice = Answered(mention: asked, id: pick == 0 ? nil : shown[pick - 1], words: words, text: text, desk: desk)
            takeChoice()
            // Without the answer the words are read once more.
            if choice == nil { return }
        } else { choice = nil }
        if desk == .chat {
            if current, let route = answer?.value {
                replyRoute = route
                takeScreens(route, for: .chat)
                await take(route, from: text, on: .chat)
                guard pinnedId == here else { return }
                askWhich()
            }
            routedReply = text
            return
        }
        var problem = answer?.value == nil ? answer?.reason ?? "bb did not answer" : nil
        // A failure keeps the last labels: they were right for most of the sentence.
        if current, let route = answer?.value {
            let listed = opening ? listed.prefix(20).map(\.id) : []
            self.route = route
            if pickedProject?.stands(against: route.newProjectWords ?? route.projectWords, meaning: route.projectMeant, said: said) == false { pickedProject = nil }
            if pickedModel?.stands(against: route.modelWords, meaning: route.modelMeant, said: said) == false { pickedModel = nil }
            await take(route, from: text, on: .composer)
            askWhich()
            if opening {
                finding = true
                let found = try? await client.find(text, named: route.threadWords, in: route.projectId, shown: listed)
                finding = false
                if let ids = found?.value { if !trimmed(.composer).isEmpty { foundIds = ids } } else { problem = found?.reason ?? "bb did not answer" }
            } else { foundIds = [] }
            takeScreens(route, for: .composer)
        }
        routedDraft = text
        routerProblem = problem
    }

    /// What the words ask of the island itself, once neither they nor their meaning will change any more.
    var command: Route? {
        guard voice.settled, understood else { return nil }
        return desk == .chat ? replyIsSpoken ? replyRoute : nil : routerProblem == nil ? route : nil
    }

    /// "…send it" and "…cancel" are at the end of what was said so far. In a chat, the words may also be nothing but
    /// a request to go to another thread or to go on with another model.
    var ordered: Bool {
        guard let command, asking == nil else { return false }
        let message = message(without: command), empty = (desk == .composer && delivers ? letter(in: message) : message).isEmpty && files.isEmpty
        if desk == .chat {
            if command.action == .open { return command.threadWords != nil || command.projectId != nil }
            if command.switchWords != nil, empty { return true }
        }
        return command.action == .cancel || command.action == .send && !empty
    }
    /// The words without the final "send it" and without a request to switch the model.
    func message(without command: Route) -> String {
        var left = words
        if command.action == .send, let order = command.actionWords, let range = left.range(of: order, options: .backwards) {
            left = left[..<range.lowerBound].trimmingCharacters(in: Self.seams)
        }
        if desk == .chat, let request = command.switchWords, let range = left.range(of: request) {
            left = left.replacingCharacters(in: range, with: " ").trimmingCharacters(in: Self.seams)
        }
        return left.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// What is left between the message and the words cut from it, in any script.
    static let seams = CharacterSet(charactersIn: ",.:;–—-،、，。।").union(.whitespacesAndNewlines)
    func cancelDictation() {
        if dictating { endListening() }
        forgetDictation()
        edit(dictation.prefix)
        if dictation.prefix.isEmpty || layer == .live { collapse() }
    }

    func pick(project: Project) {
        pickedProject = Pick(value: project.id, over: draft, meant: route?.projectMeant)
        if !opening { question = nil }
    }
    /// From the picker: the project is made at once and chosen.
    func addProject(_ name: String) {
        closeMenu()
        guard !busy else { return }
        busy = true
        // The words may have asked for a project, too; this answers them.
        let left = task
        perform { [self] in
            defer { busy = false }
            let project = try await makeProject(name)
            settle(in: project, task: left)
        }
    }
    /// The new project is chosen and only the task is left of the words.
    func settle(in project: Project, task: String) {
        if draft != task { write(task); routedDraft = task }
        pickedProject = Pick(value: project.id, over: task)
        question = task.isEmpty ? "Project \(project.name) is ready. What should be done in it?" : nil
    }
    /// Makes the folder and the project, and waits until it is in the list here.
    func makeProject(_ name: String) async throws -> Project {
        struct Created: Decodable { let projectId: String }
        makingProject = true
        defer { makingProject = false }
        let id = try JSONDecoder().decode(Created.self, from: try await client.post("project", ["name": name])).projectId
        for _ in 0..<60 {
            if let project = projects.first(where: { $0.id == id }) { return project }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw BBError(message: "Project \(name) is made, but bb does not list it yet. Try again in a second.")
    }
    func pick(model: Model) { pickedModel = Pick(value: model, over: draft, meant: route?.modelMeant) }
    func pick(effort: String) { pickedEffort = effort }

    // MARK: Pictures

    /// The user asked for the screen in words, maybe not for the first time.
    private func takeScreens(_ route: Route, for desk: Desk) {
        guard route.screens > screensTaken[desk, default: 0] else { return }
        screensTaken[desk] = route.screens
        captureScreen()
    }

    /// Shows a picture that is about to be sent, as large as the window can.
    func enlarge(_ attachment: Attachment, from place: CGRect?) {
        let picture: Picture? = if case .kept(let part) = attachment.content { pinnedId.map { .sent(part, thread: $0) } } else { .draft(attachment) }
        if let picture { onView?(Viewing(pictures: [picture], at: 0, place: place)) }
    }
    func captureScreen() {
        permissions.look()
        if permissions[.screen] == .unasked { return ask(for: .screen) }
        screenDenied = permissions[.screen] == .refused
        guard !screenDenied else { return surface() }
        let desk = desk, thread = pinnedId
        capturing += 1
        Task {
            defer { capturing -= 1 }
            do {
                add([try await Screen.capture()], to: desk, of: thread)
                if settings?.sounds == true { Sounds.play(.shot) }
            } catch { fail("Could not capture the screen: \(error.localizedDescription)", in: desk == .chat ? thread : nil) }
        }
    }

    /// ⌘V with files or a picture on the pasteboard.
    func pasteFiles() -> Bool {
        let found = Attachment.found(on: .general)
        attach(found)
        return !found.isEmpty
    }
    /// Files that were let go over the window, or chosen. `thread`: whose chat they are for, if there are several.
    func take(_ found: [Attachment.Source], for thread: String?) {
        menu = nil
        if let thread, thread != pinnedId { focus(thread, keyboard: false) }
        attach(found)
    }
    private func attach(_ found: [Attachment.Source]) {
        guard !found.isEmpty else { return }
        let desk = desk, thread = pinnedId
        guard found.count <= Self.mostFiles else { return fail("\(found.count) files are too many. Attach up to \(Self.mostFiles) at once.", in: desk == .chat ? thread : nil) }
        arriving += 1
        let late = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return false }
            self?.slow += 1
            return true
        }
        Task {
            var failure: String?
            for one in found {
                do { add(try await Attachment.made(from: one), to: desk, of: thread) } catch { failure = failure ?? error.localizedDescription }
            }
            if let failure { fail(failure, in: desk == .chat ? thread : nil) }
            late.cancel()
            if await late.value { slow -= 1 }
            arriving -= 1
        }
    }
    private static let mostFiles = 50
    /// Files are held over the window: where they would go lights up.
    func offer(_ place: Landing?) {
        guard place != landing, carried == nil else { return }
        withAnimation(landing == nil || place == nil ? .easeOut(duration: 0.14) : Motion.small) { landing = place }
    }

    /// By the time a file is ready, another thread may be open. It stays with the one it was meant for.
    func add(_ files: [Attachment], to desk: Desk, of thread: String?) {
        if desk == .composer { draftFiles += files } else if let thread, let addressee, thread != addressee {
            unsent[thread, default: ("", [])].files += files
        } else { replyFiles += files }
    }
    func remove(_ file: Attachment) {
        draftFiles.removeAll { $0.id == file.id }
        replyFiles.removeAll { $0.id == file.id }
    }
    func upload(_ files: [Attachment], to project: String) async throws -> [Any] {
        var kept: [Any] = []
        for file in files { kept.append(try await client.attach(file, to: project)) }
        return kept
    }
}
