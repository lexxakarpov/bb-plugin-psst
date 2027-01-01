import AppKit
import PsstCore
import SwiftUI

/// From the words to a thread, a message or an answer.
extension IslandModel {
    /// `other`: ⌘Enter. A new task is opened in bb then, and a message to an agent at work goes the way Enter does not send it.
    func submit(other: Bool = false) {
        if other, desk == .chat, !dictating, editing == nil, trimmed(.chat).isEmpty, files.isEmpty, arriving == 0 { return sendNext() }
        send(other: other, confirmed: true)
    }

    /// `confirmed` means a person pressed the button and saw the project. After a mere pause nobody did, so a
    /// task whose project the model never confirmed waits for Enter instead of landing in the wrong place.
    func send(other: Bool = false, confirmed: Bool) {
        guard canSend else { return }
        closeMenu()
        busy = true
        // Someone who presses the button under a notice that the last words are missing means the words that are there.
        let complete = confirmed && unread
        let spoken = dictating
        if dictating { endListening() }
        Task {
            // The last words may still be with the voice service. Nothing is sent without them.
            let patience = ContinuousClock.now + .seconds(15)
            while !complete, !voice.settled, !unread, ContinuousClock.now < patience { try? await Task.sleep(for: .milliseconds(50)) }
            guard complete || voice.settled else {
                busy = false
                if unread { surface(); onLayout?() } else { fail("Your speech is still being read. Send it in a moment.", in: here) }
                return
            }
            forgetDictation()
            // Then they go to the model, and the last picture may still be with the screen: give them a moment.
            let deadline = ContinuousClock.now + .seconds(4)
            let settled = { [self] in understood || desk == .composer && (pickedProject != nil || projectIsTagged) && pickedModel != nil && !delivers && !missesThread }
            // A thread that is named takes a second question.
            while !settled() || capturing > 0 || arriving > 0, ContinuousClock.now < (finding ? deadline + .seconds(8) : deadline) {
                understandSoon()
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard arriving == 0 else { busy = false; return fail("A file is not ready yet. Send it in a moment.", in: here) }
            guard spoken || !trimmed(desk).isEmpty || !files.isEmpty else { busy = false; return }
            // Nobody knows yet which thread the words are about.
            askWhich()
            if asking != nil {
                busy = false
                if settings?.sounds == true { Sounds.play(.attention) }
                if spoken { startDictation() }
                return surface()
            }
            if spoken || desk == .chat && replyIsSpoken, let command {
                if command.action == .cancel, !confirmed { busy = false; return cancelDictation() }
                if desk == .chat, command.action == .open { return await leave(command, listening: spoken) }
                let message = message(without: command)
                if desk == .chat, command.switchWords != nil {
                    do { try await switchModel(command) } catch {
                        busy = false
                        return fail(error.localizedDescription, in: here)
                    }
                    if message.isEmpty, files.isEmpty {
                        // That was all. The microphone stays, for the message itself.
                        busy = false
                        clearReply()
                        if spoken { startDictation() }
                        return
                    }
                }
                guard !message.isEmpty || !files.isEmpty else { busy = false; return cancelDictation() }
                if desk == .chat { reply = message; routedReply = message } else { draft = message; routedDraft = message }
            }
            if !confirmed, missesThread {
                busy = false
                return fail("It is not clear which thread you mean. Check it and press Enter.", in: here)
            }
            if desk == .chat { return sendReply(other: other) }
            if opening {
                busy = false
                return answerRequest(listening: spoken)
            }
            if delivers {
                guard knowsRecipients else {
                    busy = false
                    // The same words are asked about once more.
                    routedDraft = ""
                    understandSoon()
                    return fail("It is not clear yet which thread this is for. Send it in a moment.", in: here)
                }
                return deliver(openInBB: other, listening: spoken)
            }
            if !confirmed, pickedProject == nil, !projectIsTagged, !understood || routerProblem != nil {
                busy = false
                fail("It is not clear which project you mean. Check it and press Enter.", in: here)
            } else if wantsProject, route?.newProject == nil {
                busy = false
                ask("What should the new project be called?", listening: spoken)
            } else { create(openInBB: other, listening: spoken) }
        }
    }

    /// Asks back and keeps the words. The microphone, if it was on, waits for the answer.
    private func ask(_ text: String, listening: Bool) {
        answeredText = trimmed(.composer)
        question = text
        if settings?.sounds == true { Sounds.play(.attention) }
        if listening { startDictation() } else { focusRequest += 1 }
        onLayout?()
    }

    /// Opens the thread that was asked for, or asks back until one is left.
    func answerRequest(listening: Bool) {
        answeredText = trimmed(.composer)
        let found = candidates
        if found.count == 1 { return enter(found[0], listening: listening) }
        question = if found.isEmpty {
            route?.threadWords == nil ? "Which thread? Say its name, project or number." : "No such thread. Say its project or number."
        } else if let only = Set(found.map(\.projectName)).first, found.allSatisfy({ $0.projectName == only }) {
            "Which thread in \(only)? Say its name or number."
        } else if Set(found.map(\.projectId)).count == found.count {
            "\(found.count) threads have this name. In which project?"
        } else { "\(found.count) threads fit. Say a project or a number." }
        if settings?.sounds == true { Sounds.play(.attention) }
        surface()
        onLayout?()
    }

    /// Said in a chat: "go to thread …". With one such thread the chat gives way to it, otherwise the question is
    /// asked where all of them are on screen.
    private func leave(_ request: Route, listening: Bool) async {
        let text = trimmed(.chat), here = pinnedId, keyboard = layer != .live
        // As a rule it was found while the words were still being said.
        var ids = mentioned[.chat]?.first { $0.opens && $0.name == request.threadWords }?.ids.flatMap { $0.isEmpty ? nil : $0 }, reason: String?
        if ids == nil {
            finding = true
            let found = try? await client.find(text, named: request.threadWords, in: request.projectId)
            finding = false
            (ids, reason) = (found?.value, found?.reason)
        }
        busy = false
        guard desk == .chat, pinnedId == here else { return }
        guard let ids else { return fail(reason ?? "bb did not answer", in: here) }
        if let here, editing != nil { endEdit(in: here) } else { clearReply() }
        let others = ids.filter { $0 != here }
        if !ids.isEmpty, others.isEmpty {
            fail("This thread is already open.", in: here)
            if listening { startDictation() }
            return
        }
        if others.count == 1, let thread = threads.first(where: { $0.id == others[0] }) {
            openChat(thread.id, keyboard: keyboard)
            if listening { startDictation() }
            return
        }
        openComposer(keyboard: keyboard)
        draft = text
        (route, routedDraft, foundIds) = (request, text, others)
        answerRequest(listening: listening)
        if listening, !dictating, layer == .composer { startDictation() }
    }

    /// Lets the thread go on with the model or the effort that was asked for. Its provider stays.
    private func switchModel(_ request: Route) async throws {
        guard let chat, let runs = next(of: chat.id) else { throw BBError(message: "bb has not told yet which model works in this thread.") }
        let now = known(runs)
        let next = request.model == nil ? now : models.first { $0.providerId == request.providerId && $0.id == request.model }
        guard let next else { throw BBError(message: "bb does not have this model right now.") }
        guard next.providerId == runs.providerId else {
            throw BBError(message: "This thread runs on \(now?.providerName ?? runs.providerId) and cannot move to \(next.providerName). Choose another model of the same provider or start a new thread.")
        }
        if let effort = request.effort, !next.efforts.contains(effort) { throw BBError(message: "\(next.name) has no effort level \(Effort.name(effort)).") }
        try await tell(next.runs(like: runs, effort: request.effort), to: chat.id)
        await reloadChat(chat.id)
    }
    private func tell(_ runs: Chat.Runs, to id: String) async throws {
        var body = ["threadId": id, "model": runs.model]
        if let effort = runs.effort { body["reasoningLevel"] = effort }
        _ = try await client.post("switch", body)
    }
    /// From the picker. The window shows it at once, and what is sent waits until bb knows it.
    func goOn(with model: Model? = nil, effort: String? = nil) {
        guard let id = pinnedId, let runs = next(of: id), let model = model ?? known(runs), model.providerId == runs.providerId else { return }
        let wanted = model.runs(like: runs, effort: effort)
        guard wanted != runs else { return }
        switching[id] = wanted
        // Whoever is on the way to bb takes this along.
        if switches[id] == nil { switches[id] = Task { await passOn(id) } }
    }
    /// What the agent may do by itself. A new thread takes it along and so do the ones after it, an open one with its next message.
    func allow(_ mode: Mode) {
        settlingMode = mode
        perform { [self] in
            do { try await client.post("settings", ["permissionMode": mode.rawValue]) } catch {
                if settlingMode == mode { settlingMode = nil }
                throw error
            }
        }
    }
    func goOn(allowing mode: Mode) {
        guard let id = pinnedId else { return }
        allowing[id] = mode == chat(of: id)?.mode ? nil : mode
    }
    /// How fast it goes, kept in the same way: for new threads with this provider, and for an open one until its next message.
    func speed(up tier: String) {
        guard let provider = model?.providerId else { return }
        settlingTiers[provider] = tier
        perform { [self] in
            do { try await client.post("speed", ["providerId": provider, "tier": tier]) } catch {
                if settlingTiers[provider] == tier { settlingTiers[provider] = nil }
                throw error
            }
        }
    }
    func goOn(at tier: String) {
        guard let id = pinnedId else { return }
        speeding[id] = tier == chat(of: id)?.tier ? nil : tier
    }
    private func passOn(_ id: String) async -> Bool {
        defer { switches[id] = nil }
        while let wanted = switching[id] {
            do { try await tell(wanted, to: id) } catch {
                switching[id] = nil
                fail(error.localizedDescription, in: id)
                return false
            }
            guard switching[id] == wanted else { continue }
            await reloadChat(id)
            if switching[id] == wanted { switching[id] = nil }
        }
        return true
    }

    /// Goes into a thread. A request made by voice keeps the microphone, so the next words are the message.
    func enter(_ thread: ThreadInfo) { enter(thread, listening: dictating) }
    private func enter(_ thread: ThreadInfo, listening: Bool) {
        // Opened from the folded island by voice: the hands are busy elsewhere, and so is the keyboard.
        let keyboard = layer != .live
        let asked = opening
        openChat(thread.id, keyboard: keyboard)
        if asked { clearDraftSoon() }
        if listening { startDictation() }
    }
    func treatAsTask() { insistsOnTask = true; question = nil; focusRequest += 1; onLayout?() }

    /// The draft without the words that asked for a new project.
    var task: String {
        guard wantsProject, let words = route?.newProjectWords, let range = draft.range(of: words) else { return trimmed(.composer) }
        return draft.replacingCharacters(in: range, with: " ").trimmingCharacters(in: Self.seams)
    }

    private func create(openInBB: Bool, listening: Bool) {
        guard var project else {
            busy = false
            return fail("bb has not answered yet. Try again in a second.", in: here)
        }
        let task = task, name = wantsProject ? route?.newProject : nil
        let text = linked(task, on: .composer)
        var body: [String: Any] = ["text": text, "marks": Tags.picked(in: text)]
        if let model { body["providerId"] = model.providerId; body["model"] = model.id }
        if let effort { body["reasoningLevel"] = effort }
        if let mode { body["permissionMode"] = mode.rawValue }
        if let tier { body["serviceTier"] = tier }
        body["workspace"] = workspace.rawValue
        let files = draftFiles
        perform { [self] in
            defer { busy = false }
            struct Created: Decodable { let threadId: String }
            if let name {
                project = try await makeProject(name)
                // From here on it is a known project, also when what follows fails.
                settle(in: project, task: task)
                if let question, files.isEmpty {
                    busy = false
                    return ask(question, listening: listening)
                }
            }
            body["projectId"] = project.id
            body["attachments"] = try await upload(files, to: project.id)
            let created = try JSONDecoder().decode(Created.self, from: try await client.post("create", body))
            if settings?.sounds == true { Sounds.play(.sent) }
            newborns.append(ThreadInfo(id: created.threadId, title: "New thread", projectId: project.id, projectName: project.name, status: .running, updatedAt: Date.now.timeIntervalSince1970 * 1000, parentId: nil, side: false))
            busy = false
            moveOn(to: created.threadId, inBB: openInBB)
        }
    }
    /// The task is with a thread now, and that is what comes next.
    private func moveOn(to id: String, inBB: Bool) {
        if inBB { showInBB(id) } else if layer == .composer { openChat(id, keyboard: takesKeyboard) } else if desk == .composer {
            // Folded away: the notch now carries the thread.
            desk = .chat
            chat = nil
            address(id)
            pinnedId = id
            seat(.one(id), front: id)
            if layer == .live { go(.collapsed) } else { onLayout?() }
        }
        clearDraftSoon()
    }

    /// The words are a message for a thread that is there already, or for several.
    private func deliver(openInBB: Bool, listening: Bool) {
        if let stranger {
            busy = false
            surface()
            return ask("No thread is called “\(stranger.name)”. Say its name once more.", listening: listening)
        }
        let threads = recipients.compactMap(thread(for:)), text = linked(letter(in: trimmed(.composer)), on: .composer), files = draftFiles
        guard let first = threads.first else { busy = false; return }
        guard !text.isEmpty || !files.isEmpty else {
            busy = false
            enter(first, listening: listening)
            return clearDraftSoon()
        }
        if reached.text != text { reached = (text, []) }
        perform { [self] in
            defer { busy = false }
            for thread in threads where !reached.ids.contains(thread.id) {
                guard let body = try await message(text, files, to: thread.id, in: thread.projectId) else { return }
                try await client.post("send", body)
                reached.ids.insert(thread.id)
            }
            reached = ("", [])
            if settings?.sounds == true { Sounds.play(.sent) }
            busy = false
            moveOn(to: first.id, inBB: openInBB)
        }
    }

    /// What was chosen for a thread goes along with whatever is sent to it. Nil: bb did not take the model, and the user knows.
    private func message(_ text: String, _ files: [Attachment], to id: String, in project: String) async throws -> [String: Any]? {
        // It is for the model that was chosen for it, and for no other.
        if let change = switches[id], await !change.value { return nil }
        var body: [String: Any] = ["threadId": id, "text": text, "marks": Tags.picked(in: text), "attachments": try await upload(files, to: project)]
        if let mode = allowing[id] { body["permissionMode"] = mode.rawValue }
        // Another model may not be as fast. bb looks only at its provider, and would leave the thread at a speed it does not have.
        if let tier = Tier.change(from: chat(of: id)?.tier, to: speeding[id], tiers(of: id)) { body["serviceTier"] = tier }
        return body
    }
    private func sendReply(other: Bool) {
        guard let id = pinnedId, let project = chat?.id == id ? chat?.projectId : pinned?.projectId else { busy = false; return }
        let text = linked(trimmed(.chat), on: .chat), files = replyFiles, edit = edits[id]
        edits[id]?.sent = true
        perform(in: id) { [self] in
            defer { busy = false; edits[id]?.sent = false }
            if let queued = edit?.queued {
                guard try await rewrite(queued, text, files, in: id, of: project) else { edits[id]?.sent = false; return loseEdit(in: id) }
            } else {
                guard var body = try await message(text, files, to: id, in: project) else { return }
                if let seq = edit?.seq {
                    body["seq"] = seq
                    // bb stops the agent first, and may wait a minute for that.
                    try await client.post("edit", body, patience: 150)
                } else {
                    body["other"] = other
                    try await client.post("send", body)
                }
            }
            if settings?.sounds == true { Sounds.play(.sent) }
            // The new message takes the place of the old one before anyone's eyes.
            if edit != nil { await reloadChat(id) }
            // What was attached meanwhile is for the next one.
            let later = (addressee == id ? replyFiles : unsent[id]?.files ?? []).filter { file in !files.contains { $0.id == file.id } }
            if edit != nil { endEdit(in: id, more: later) } else if addressee == id { clearReply(); replyFiles = later } else { unsent[id] = later.isEmpty ? nil : ("", later) }
            forgetMarks()
            sent = Voice.now
            busy = false
            if layer == .live { go(.collapsed) } else if edit == nil { await reloadChat(id) }
        }
    }
}
