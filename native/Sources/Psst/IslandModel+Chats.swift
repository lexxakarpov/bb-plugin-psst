import AppKit
import PsstCore
import SwiftUI

/// The open chats and files, and how they share the window.
extension IslandModel {
    // MARK: Tiles

    /// How the window is shared once this thread is open.
    func layout(for id: String) -> Tiles {
        if let tiles, tiles.contains(id) { return tiles }
        if let at = shelf.firstIndex(where: { $0.contains(id) }) {
            let last = shelf.remove(at: at)
            shelve(tiles)
            return last
        }
        // In a window with several chats it takes the place of the one in front, whose file goes with it.
        if layer == .chat, let tiles, tiles.chats.count > 1, let front { return (tiles.removing(Tiles.file(of: front)) ?? tiles).replacing(front, with: id) }
        shelve(tiles)
        return .one(id)
    }
    func shelve(_ left: Tiles?) {
        guard let left, left.ids.count > 1 else { return }
        for id in left.ids { unshelve(id) }
        shelf = Array(([left] + shelf).prefix(12))
    }
    private func unshelve(_ id: String) { shelf = shelf.compactMap { $0.without(id) }.filter { $0.ids.count > 1 } }

    func seat(_ next: Tiles, front id: String) {
        (tiles, front) = (next, id)
        turn(.now)
    }
    private func shift(to next: Tiles, fresh: Set<String> = []) {
        tiles = next
        turn(layer == .chat ? .shift(fresh: fresh) : .now)
    }
    private func turn(_ how: Turn) {
        berth = nil
        guard let tiles else { return }
        for id in tiled.keys where !tiles.contains(id) { tiled[id] = nil }
        for id in tiles.ids { unshelve(id) }
        for thread in sheets.keys where !([tiles] + shelf).contains(where: { $0.contains(Tiles.file(of: thread)) }) {
            sheets[thread] = nil
            if reading == thread { reading = nil }
        }
        onTiles?(how)
    }

    /// The field below now belongs to this chat. What is asked about a file is asked in its thread.
    func focus(_ id: String, keyboard: Bool = true) {
        let thread = Tiles.owner(of: id)
        if let thread { focus(thread, keyboard: keyboard) }
        reading = thread
        guard thread == nil, id != pinnedId, let tiles, tiles.contains(id) else { return }
        entering?.cancel()
        entering = nil
        if dictating { endListening() }
        // It is about the other one.
        if menu?.ofChat == true { menu = nil }
        address(id)
        leaveFailure(for: id)
        let next = chat(of: id)
        keep(chat)
        tiled[id] = nil
        chat = next
        (pinnedId, front, turned) = (id, id, Voice.now)
        if keyboard {
            takesKeyboard = true
            focusRequest += 1
        }
    }
    /// ⌘1 to ⌘4, in the order they are read in.
    func focus(at index: Int) -> Bool {
        guard layer == .chat, let ids = tiles?.chats, ids.count > 1, ids.indices.contains(index) else { return false }
        focus(ids[index])
        return true
    }

    /// Puts a thread in its place, one that is open or any other. Or a file that is open.
    func place(_ id: String, at spot: Tiles.Spot) {
        guard layer == .chat, let now = tiles else { return openChat(id) }
        if case .over(let other) = spot, !now.contains(id), Tiles.owner(of: other) == nil {
            unshelve(id)
            focus(other)
            return openChat(id)
        }
        Task {
            if !now.contains(id), chat(of: id) == nil {
                // Usually it has been read while the pointer was on it.
                let glance = look(at: id), patience = ContinuousClock.now + .milliseconds(400)
                while !glance.over, ContinuousClock.now < patience { try? await Task.sleep(for: .milliseconds(6)) }
                if let fresh = glance.chat { tiled[id] = fresh }
            } else if !now.contains(id) { tiled[id] = chat(of: id) }
            guard layer == .chat, let tiles, case let next = tiles.placing(id, at: spot), next.ids.count <= Tiles.most else { return take(nil) }
            // One that was open already has gone there by itself.
            let there = berth?.tiles == next && tiles.contains(id)
            beside.removeAll { $0.id == id }
            if case .over(let other) = spot { self.tiles = next; turn(tiles.contains(id) ? .swap(id, other) : .now) } else { shift(to: next, fresh: there ? [] : [id]) }
            focus(id)
            follow(after: .milliseconds(700))
        }
    }

    /// Closes a chat or a file. The others take its room; without any chat the window goes back to the list.
    func close(_ id: String) {
        guard let tiles, tiles.contains(id) else { return }
        guard let rest = tiles.without(id), layer == .chat else { return lose(id) }
        guard Tiles.owner(of: id) == nil else {
            shift(to: rest)
            // A page that was clicked had the keyboard.
            focus()
            return follow()
        }
        failures[id] = nil
        let unused = info(id)?.side == true && chat(of: id)?.items.isEmpty == true
        if id == pinnedId, let at = tiles.chats.firstIndex(of: id) { focus(tiles.chats[at == 0 ? 1 : at - 1]) }
        shift(to: rest)
        follow()
        // A side chat nobody has said a word in leaves nothing behind.
        if unused, unsent[id] == nil { Task { try? await client.post("drop", ["threadId": id]) } }
    }
    /// The thread is gone, or its chat was the only one.
    func lose(_ id: String) {
        unshelve(id)
        failures[id] = nil
        guard let tiles, tiles.contains(id) else { return }
        if let rest = tiles.without(id) {
            if layer == .chat { return close(id) }
            if id == pinnedId { focus(rest.chats[0], keyboard: false) }
            tiled[id] = nil
            shift(to: rest)
        } else if layer == .chat {
            // Its file does not wait for it to come back.
            self.tiles = .one(id)
            letGo()
        } else {
            pinnedId = nil
            self.tiles = nil
        }
    }

    // MARK: Files

    /// Goes where a link leads. `file`: it is written in the file of the thread, and not in a message.
    func follow(_ link: URL, in thread: String, file: Bool = false) {
        switch Link(link) {
        case .thread(let id): openChat(id)
        case .outside: NSWorkspace.shared.open(link)
        case .file(let text):
            let from = file ? sheets[thread] : nil
            // A place in the message itself.
            if from == nil, text.hasPrefix("#") { return }
            openFile(text, in: thread, from: from.flatMap { $0.plan ? nil : $0.path }, trail: from.map { $0.trail + [$0.path] } ?? [])
        }
    }
    /// Opens what was sent with a message.
    func open(_ part: ChatPart, in thread: String) { if let path = part.path { openFile(path, in: thread, trail: [], attached: part.name ?? "") } }
    /// Opens what is new in a file of the project.
    func open(change path: String, in thread: String) { openFile(Link.to(path), in: thread, trail: [], changed: true) }
    /// Opens a page of a message, to scroll in it.
    func open(page part: ChatPart, in thread: String) {
        visits += 1
        let visit = visits
        perform(in: thread) { [self] in
            let page = try await media.page(part, in: thread)
            guard visit == visits else { return }
            try spread(Sheet(part, page, visit: visit), in: thread)
        }
    }
    func browse(_ page: ChatPart, in thread: String) { perform(in: thread) { [self] in try await media.browse(page, in: thread) } }
    /// Back to the file it was opened from. The first one is closed.
    func leaveFile(of thread: String) {
        guard let last = sheets[thread]?.trail.last else { return close(Tiles.file(of: thread)) }
        if let plan = chat(of: thread)?.asks.first(where: { $0.id == last }) { return open(plan, in: thread, back: true) }
        openFile(Link.to(last), in: thread, trail: sheets[thread]!.trail.dropLast(), back: true)
    }
    private func openFile(_ link: String, in thread: String, from: String? = nil, trail: [String], back: Bool = false, attached: String? = nil, changed: Bool = false) {
        visits += 1
        let visit = visits
        perform(in: thread) { [self] in
            let file: LinkedFile
            do { file = try await client.file(link, in: thread, from: from, attached: attached, changed: changed) } catch {
                // It is gone, and the next step back leads past it.
                if back { sheets[thread]?.trail = trail }
                throw error
            }
            guard visit == visits else { return }
            if file.outside {
                let place = if file.here { file.attached ? Link.copy(file.path, named: file.name) : URL(filePath: file.path) } else {
                    try Link.keep(try await client.bytes(file.path, in: thread), of: file.path, named: file.name)
                }
                return Link.openOutside(place)
            }
            // Another place in the same file is no step.
            let now = sheets[thread], trail = now?.path == file.path ? now!.trail : trail
            guard let next = Sheet(file, visit: visit, trail: trail, back: back, asksChanges: changed) else { return }
            await Markdown.prepare(file.parts!.compactMap { $0.text.map { .init(text: $0, typed: false) } })
            // Pictures that are quickly there are there at once.
            let patience = ContinuousClock.now + .milliseconds(300)
            var over = false
            Task { await media.prepare(next.chat.items[...], in: thread); over = true }
            while !over, ContinuousClock.now < patience { try? await Task.sleep(for: .milliseconds(6)) }
            guard visit == visits else { return }
            try spread(next, in: thread)
        }
    }
    /// Opens a plan to read it beside its chat.
    func open(_ plan: Ask, in thread: String, back: Bool = false) {
        visits += 1
        let visit = visits
        perform(in: thread) { [self] in
            await Markdown.prepare([.init(text: plan.plan, typed: false)])
            guard visit == visits else { return }
            try spread(Sheet(plan, visit: visit, back: back), in: thread)
        }
    }
    /// A long plan opens by itself, once, and goes when it has been decided on.
    private func unroll(_ chat: Chat) {
        let id = Tiles.file(of: chat.id), sheet = tiles?.contains(id) == true ? sheets[chat.id] : nil
        if let plan = chat.asks.last(where: \.long) {
            // What else is being read there stays.
            guard unrolled.insert(plan.id).inserted, sheet?.plan != false, sheet != nil || (tiles?.ids.count ?? 0) < Tiles.most else { return }
            open(plan, in: chat.id)
        } else if sheet?.plan == true { close(id) }
    }
    /// Gives it the place for the file of this thread.
    private func spread(_ next: Sheet, in thread: String) throws {
        let id = Tiles.file(of: thread)
        guard layer == .chat, let tiles, tiles.contains(thread) else { return }
        guard tiles.contains(id) || tiles.ids.count < Tiles.most else { throw BBError(message: "There is no room for the file. Close a chat first.") }
        sheets[thread] = next
        if thread == pinnedId { reading = thread }
        guard !tiles.contains(id) else { return }
        // A plan has much to read, and the window gets wider for it.
        let right = settings?.sideChat == "beside" || next.plan && settings?.widen == true && tiles.columns == 1
        shift(to: tiles.placing(id, at: .beside(thread, right ? .right : .bottom)), fresh: [id])
        follow()
    }
    /// Reads an open file again and again: often an agent is just writing it.
    private func watcher(of thread: String) -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled, let self {
                if let sheet = sheets[thread], sheet.page == nil, !sheet.plan, let file = try? await client.file(Link.to(sheet.path), in: thread, known: sheet.mark, changed: sheet.asksChanges), let parts = file.parts, file.path == sheet.path {
                    await Markdown.prepare(parts.compactMap { $0.text.map { .init(text: $0, typed: false) } })
                    while moving, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
                    if !Task.isCancelled, sheets[thread]?.visit == sheet.visit { sheets[thread]?.take(file) }
                }
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
    }

    /// Opens a side chat: it knows what was said in the thread so far, and says nothing there. From the list, the thread is
    /// opened first.
    func sideChat(of id: String) {
        let open = { [self] in layer == .chat && tiles?.contains(id) == true }
        guard forking == nil, let thread = info(id) else { return }
        guard !open() || tiles!.ids.count < Tiles.most else { return fail("There is no room for a side chat. Close a chat first.", in: id) }
        if !open() { openChat(id) }
        forking = id
        perform(in: id) { [self] in
            defer { forking = nil }
            struct Created: Decodable { let threadId: String }
            let side = try JSONDecoder().decode(Created.self, from: try await client.post("side", ["threadId": id])).threadId
            newborns.append(ThreadInfo(id: side, title: "Side chat", projectId: thread.projectId, projectName: thread.projectName, status: .idle, updatedAt: Date.now.timeIntervalSince1970 * 1000, parentId: id, side: true))
            let patience = ContinuousClock.now + .seconds(3)
            while !open(), pinnedId == id, ContinuousClock.now < patience { try? await Task.sleep(for: .milliseconds(20)) }
            guard open() else { return }
            withAnimation(Motion.small) { _ = foldedThreads.remove(id) }
            tiled[side] = Chat(id: side, title: "Side chat", projectId: thread.projectId, projectName: thread.projectName, status: .idle, runs: chat(of: id)?.runs, mode: chat(of: id)?.mode, modes: chat(of: id)?.modes ?? [], tier: chat(of: id)?.tier, tiers: chat(of: id)?.tiers, hostId: chat(of: id)?.hostId, editable: chat(of: id)?.editable == true, items: [], before: nil, thinking: false, background: [], asks: [])
            place(side, at: .beside(id, settings?.sideChat == "beside" ? .right : .bottom))
        }
    }

    // MARK: Chat

    /// Reads all open chats again and again.
    func follow(after pause: Duration = .zero) {
        let open = tiles?.ids ?? []
        for (id, task) in followers where !open.contains(id) { task.cancel(); followers[id] = nil }
        for id in open where followers[id] == nil { followers[id] = Tiles.owner(of: id).map(watcher(of:)) ?? follower(of: id, after: pause) }
        if let pinnedId { lookAround(from: pinnedId) }
    }
    private func follower(of id: String, after pause: Duration) -> Task<Void, Never> {
        let came = ContinuousClock.now
        return Task { [weak self] in
            var unread = true
            if pause > .zero { try? await Task.sleep(for: pause) }
            while !Task.isCancelled, let self {
                await reloadChat(id)
                guard !Task.isCancelled else { return }
                let status = chat(of: id)?.status, running = status == .running
                if id == pinnedId { lookForResults(of: id, running: running) }
                // The one that is written to is the one that is waited for.
                var pause = Duration.milliseconds(running ? id == pinnedId ? 500 : 900 : 2000)
                if running { unread = true }
                // Seeing the finished answer here counts as reading it, but passing by does not.
                if unread, status == .done {
                    let left = .seconds(settings?.readAfterSeconds ?? 5) - (ContinuousClock.now - came)
                    if left > .zero { pause = min(pause, left) } else {
                        unread = false
                        _ = try? await client.post("read", ["threadId": id])
                    }
                }
                let nap = Task { [pause] in _ = try? await Task.sleep(for: pause) }
                naps[id] = nap
                await nap.value
            }
        }
    }
    func stopChat() {
        followers.values.forEach { $0.cancel() }
        followers = [:]
        lookout?.cancel()
        // Laid out for nothing now, but taking them away costs frames.
        lookout = Task {
            repeat { do { try await Task.sleep(for: .milliseconds(300)) } catch { return } } while moving
            beside = []
        }
    }

    /// Reads the chats a step away and has them laid out while nobody is waiting for them, and again when they change.
    private func lookAround(from id: String) {
        lookout?.cancel()
        // Beside other chats a step is rare, and there is enough to lay out.
        guard tiles?.chats.count == 1 else { return }
        lookout = Task {
            var pause = Duration.milliseconds(600)
            while true {
                do { try await quiet(for: pause) } catch { return }
                let seen = around(id), ids = seen.map(\.id)
                // Those last visited stay, too: from the sidebar people go back and forth.
                let past = beside.filter { !ids.contains($0.id) }.dropFirst(3).map(\.id)
                if !past.isEmpty { beside.removeAll { past.contains($0.id) } }
                for near in ids {
                    guard let fresh = try? await client.chat(near) else { continue }
                    await media.prepare(fresh.items.suffix(10), in: near)
                    // One at a time, with a breath between them: each takes a few frames.
                    do { try await quiet(for: .milliseconds(120)) } catch { return }
                    let at = beside.firstIndex { $0.id == near }
                    if let at { if beside[at] != fresh { beside[at] = fresh } } else { beside.append(fresh) }
                }
                repeat { do { try await Task.sleep(for: .seconds(5)) } catch { return } } while around(id) == seen
                pause = .zero
            }
        }
    }
    /// Waits until the window stands still and nobody scrolls in it.
    private func quiet(for pause: Duration) async throws {
        try await Task.sleep(for: pause)
        while moving || CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .scrollWheel) < 0.4 { try await Task.sleep(for: .milliseconds(60)) }
    }
    /// The threads a step away in the list, and those a step away among the active ones.
    private func around(_ id: String) -> [ThreadInfo] {
        let ids = [1, -1].compactMap { neighbour($0, active: false, of: id) } + [1, -1].compactMap { neighbour($0, active: true, of: id) }
        return ids.enumerated().filter { !ids.prefix($0).contains($1) }.compactMap { info($1) }
    }

    func reloadChat(_ id: String) async {
        do {
            let next = try await client.chat(id)
            while moving, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
            guard !Task.isCancelled, layer == .chat, tiles?.contains(id) == true else { return }
            if broken.remove(id) != nil { failures[id] = nil }
            put(next.following(chat(of: id)))
        } catch is CancellationError {
        } catch let failure as BBError {
            guard failures[id] == nil else { return }
            failures[id] = failure.message
            broken.insert(id)
        } catch {}
    }

    func put(_ next: Chat) {
        var next = next
        if let order = ordering[next.id] { next.queue = Self.sorted(next.queue, by: order) }
        if next.id == pinnedId { if next != chat { chat = next } } else if next != tiled[next.id] { tiled[next.id] = next }
        if allowing[next.id] == next.mode { allowing[next.id] = nil }
        if speeding[next.id] == next.tier { speeding[next.id] = nil }
        missEdit(in: next)
        hold()
        unroll(next)
    }
    /// The messages before those that are there. A chat asks for them long before anyone has read that far back.
    func dig(_ id: String) {
        guard !digging.contains(id), let before = chat(of: id)?.before else { return }
        digging.insert(id)
        Task {
            let page = try? await client.history(id, before: before)
            while moving { try? await Task.sleep(for: .milliseconds(30)) }
            if let page, var chat = chat(of: id), chat.before?.anchorSeq == before.anchorSeq {
                let known = Set(chat.items.map(\.id))
                chat.items.insert(contentsOf: page.items.filter { !known.contains($0.id) }, at: 0)
                chat.before = page.before
                put(chat)
            } else if page == nil { try? await Task.sleep(for: .seconds(3)) }
            digging.remove(id)
        }
    }

    /// Whether bb has taken the answer.
    func answer(_ ask: Ask, in id: String, _ answer: [String: Any]) async -> Bool {
        failures[id] = nil
        do { try await client.post("answer", ["threadId": id, "askId": ask.id, "answer": answer]) } catch {
            fail(error.localizedDescription, in: id)
            return false
        }
        await reloadChat(id)
        return true
    }

    /// Turns the name of a thread into a field.
    func rename(_ id: String) {
        guard renaming?.id != id, let name = name(of: id) else { return }
        keepName()
        menu = nil
        renaming = (id, name)
    }
    /// Enter, a click elsewhere and a folding window all keep the new name. Only Esc does not.
    func keepName() {
        guard let (id, typed) = renaming else { return }
        endRenaming()
        let name = String(typed.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160))
        guard !name.isEmpty, let old = self.name(of: id), name != old else { return }
        // On screen at once, without waiting for bb.
        call(id, name)
        perform { [self] in
            do { try await client.post("rename", ["threadId": id, "title": name]) } catch {
                call(id, old)
                throw error
            }
            await reloadChat(id)
        }
    }
    func endRenaming() {
        renaming = nil
        if wide { focusRequest += 1 }
    }
    /// Of a thread or a project.
    func name(of id: String) -> String? { info(id)?.title ?? chat(of: id)?.title ?? projects.first { $0.id == id }?.name }
    func call(_ id: String, _ name: String) {
        if chat?.id == id { chat?.title = name } else { tiled[id]?.title = name }
        if let at = snapshot?.threads.firstIndex(where: { $0.id == id }) { snapshot?.threads[at].title = name }
    }

    func mark(_ id: String, unread: Bool) {
        perform { [self] in try await client.post(unread ? "unread" : "read", ["threadId": id]) }
    }
    /// An open thread is for later. It is closed, because what is open counts as read.
    func setAside(_ id: String? = nil) {
        guard desk == .chat, let id = id ?? pinnedId, chat(of: id)?.status.unread != nil else { return }
        close(id)
        mark(id, unread: true)
    }

    /// The row goes at once, without waiting for bb.
    func archive(_ id: String) {
        // The next row has just come up under the pointer: this may be the second half of a double click.
        guard Voice.now - archived > 0.4 else { return }
        archived = Voice.now
        expect(nil)
        if tiles?.contains(id) == true { close(id) }
        withAnimation(Motion.small) { _ = leaving.insert(id) }
        perform { [self] in
            struct Archived: Decodable { let threadIds: [String] }
            do {
                let ids = try JSONDecoder().decode(Archived.self, from: try await client.post("archive", ["threadId": id])).threadIds
                // Its side chats go with it.
                for id in ids { lose(id) }
                if !ids.isEmpty { say(ids.count == 1 ? "Archived" : "Archived \(ids.count) threads", undo: ids) }
            } catch {
                withAnimation(Motion.small) { _ = leaving.remove(id) }
                throw error
            }
        }
    }
    func unarchive() {
        guard let ids = remark?.undo, !ids.isEmpty else { return }
        remark = nil
        perform { [self] in
            try await client.post("unarchive", ["threadIds": ids])
            leaving.subtract(ids)
        }
    }

    func stopAgent() {
        // The button was there to send a moment ago: this may be the second half of a double click.
        guard working, let id = chat?.id, Voice.now - sent > 0.7 else { return }
        perform(in: id) { [self] in try await client.post("stop", ["threadId": id]); await reloadChat(id) }
    }

    /// Ends one thing that goes on in the background of a thread. Its agent and everything else go on.
    func halt(_ task: Background, in id: String) {
        perform(in: id) { [self] in try await client.post("halt", ["threadId": id, "itemId": task.id]); await reloadChat(id) }
    }

    /// Brings the thread up in bb and leaves the island.
    /// `automation`: its page, or with nothing in it the one with all of them.
    func showInBB(_ id: String?, automation: [String: String]? = nil) {
        struct Shown: Decodable { let delivered: Int, url: URL? }
        var what: [String: Any] = [:]
        if let id {
            what["threadId"] = id
            if reading == id, let path = sheets[id]?.path, !path.isEmpty { what["path"] = path }
        }
        if let automation { what["automation"] = automation.isEmpty ? NSNull() : automation as Any }
        perform { [self] in
            let patience = BBApp.activate()
            func open() async throws -> Shown { try JSONDecoder().decode(Shown.self, from: try await client.post("open", what)) }
            var shown = try await open()
            guard patience != nil || shown.url != nil else { return fail("bb is not on this Mac, and has no address for a browser", in: here) }
            if dictating { endListening() }
            onLeave?()
            collapse()
            guard id != nil || automation != nil || patience == nil else { return }
            // An app that has only just been started takes some seconds until it listens. Without one, or if it belongs to
            // another bb, the browser shows the thread.
            for _ in 0..<(patience ?? 0) where shown.delivered == 0 {
                try await Task.sleep(for: .seconds(1))
                shown = try await open()
            }
            if patience == nil || shown.delivered == 0, let url = shown.url { BBApp.browse(url) }
        }
    }

    func step(_ more: String, in thread: String) async throws -> StepDetail {
        var detail = try await client.step(more, in: thread)
        // A folded turn also contains messages which stand next to it.
        let shown = Set(chat(of: thread)?.items.map(\.id) ?? [])
        detail.items.removeAll { shown.contains($0.id) }
        return detail
    }

    func set(_ setting: String, _ value: Any) {
        perform { [self] in try await client.post("settings", [setting: value]) }
    }
    func installUpdate() {
        perform { [self] in try await client.post("update", [:]) }
    }
    /// Psst ends, and comes back only when it is turned on in bb.
    func turnOff() {
        collapse()
        perform { [self] in
            // The window folds first.
            try? await Task.sleep(for: .milliseconds(450))
            try await client.post("off", [:])
        }
    }
}
