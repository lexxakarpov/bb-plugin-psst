import AppKit
import PsstCore
import SwiftUI

/// Which layer is on screen, and how it comes and goes.
extension IslandModel {
    // MARK: The sidebar

    var hasSidebar: Bool { settings?.sidebar == true }
    /// There is one, or there was one until a moment ago and it has not left yet.
    var makesRoom: Bool { hasSidebar || sidebarOut }
    /// What the sidebar takes from the window.
    var aside: CGFloat { sidebarOut ? Sidebar.width : 0 }

    func toggleSidebar() {
        sidebarKept = !sidebarOut
        menu = nil
        settleSidebar()
    }
    /// Out or not, as the user has left it. While a thread is looked for its rows have the numbers to choose from.
    func settleSidebar() {
        let out = hasSidebar && (sidebarKept || opening && desk == .composer)
        guard out != sidebarOut else { return }
        sidebarOut = out
    }

    func run(_ command: HelperCommand) {
        switch command.action {
        case "open": openComposer()
        case "close": if dictating { endListening() }; collapse()
        case "toggle": toggle()
        case "listen": openComposer(); startDictation()
        case "say":
            openComposer()
            // Any program can run a command, but not every program may see the screen. So no words of a command take a
            // picture of it, nor what is added to them, until the field is empty again.
            screensTaken[desk] = .max
            edit(command.text ?? "")
            // Nobody has seen what the window makes of these words, so they are read first, always.
            if command.send == true { send(confirmed: true) }
        default: break
        }
    }

    /// What goes wrong is told where it was asked for.
    func perform(_ work: @escaping () async throws -> Void) { perform(in: here, work) }
    func perform(in place: String?, _ work: @escaping () async throws -> Void) {
        failures[place] = nil
        Task { do { try await work() } catch { fail(error.localizedDescription, in: place) } }
    }
    func fail(_ text: String, in place: String?) {
        failures[place] = text
        if let place { broken.remove(place) }
        guard place == here else {
            // Somewhere else by now: only where it is, and the rest once the user is there.
            return say("Problem in " + (place.map { "“\(name(of: $0) ?? "a thread")”" } ?? "the new task"), for: 5)
        }
        surface()
        onLayout?()
    }
    /// The user goes to another place, and has read what went wrong here. What went wrong there is read now.
    func leaveFailure(for place: String?) {
        guard place != here else { return }
        failures[here] = nil
        if failures[place] != nil, remark?.undo.isEmpty == true { remark = nil }
    }

    // MARK: Showing and hiding

    /// ⌥⌥: folds the window, or brings back what was in it.
    func toggle() {
        onAsk?()
        switch layer {
        case .composer, .chat, .settings: collapse()
        case .live: unfold()
        case .collapsed, .toast: if let pinnedId { openChat(pinnedId) } else { openComposer() }
        }
    }

    /// The second press of ⌥⌥ opens the window at once, although only later it turns out to be a tap or a hold.
    func press() {
        pressed = !wide
        if pressed { toggle() }
    }
    /// It was a tap, which folds a window that had been open.
    func release() {
        if !pressed { toggle() }
        pressed = false
        triedKeys = true
    }
    /// It was meant for another app, unless it was for an arrow, which is a moment behind.
    func unpress() {
        guard pressed else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            if pressed { collapse() }
            pressed = false
        }
    }
    /// ⌥⌥ with the second press held: the window is open and listens, whatever it was doing.
    func listen() {
        pressed = false
        if !wide, entering == nil { toggle() }
        if !dictating { toggleDictation() }
    }

    /// The user has clicked into a window that had opened by itself.
    func tookKeyboard() {
        guard !takesKeyboard else { return }
        takesKeyboard = true
        onLayout?()
    }

    /// Where a step may lead: to the rows in sight, or to the active threads, and those are found in what is folded, too.
    private func rows(active: Bool) -> Set<String> {
        active ? Set(threads.filter { $0.status != .idle && $0.standsAlone }.map(\.id)) : Set(overview.parts.flatMap { $0.rows.map(\.id) })
    }
    func neighbour(_ by: Int, active: Bool, of id: String?) -> String? {
        Walk.step(by, in: sections.flatMap { $0.rows.map(\.id) }, stops: rows(active: active), from: id)
    }
    /// On to the next thread in the order of the list. `active`: to the next one that works, waits for an answer or has ended
    /// unread.
    func step(_ by: Int, active: Bool = false) {
        pressed = false
        menu = nil
        // Words still on their way belong to the thread they were said in.
        if dictating { endListening() }
        let before = stepping
        stepping = Task {
            await before?.value
            let patience = ContinuousClock.now + .milliseconds(1500)
            // An answer sent just now goes first.
            while busy || !voice.settled && !unread && ContinuousClock.now < patience { try? await Task.sleep(for: .milliseconds(20)) }
            guard wide || entering != nil else { return }
            if let id = neighbour(by, active: active, of: desk == .chat ? pinnedId : nil) { openChat(id) } else { say(active ? "No other active threads" : "No other threads") }
        }
    }
    func say(_ text: String, undo: [String] = [], for seconds: Double = 2) {
        remark = (text, undo)
        remarking?.cancel()
        remarking = Task {
            // bb offers to undo it just as long.
            do { try await Task.sleep(for: .seconds(undo.isEmpty ? seconds : 10)) } catch { return }
            remark = nil
        }
    }

    func openComposer() { openComposer(keyboard: true) }
    /// For a thread of its own, whatever the last one was going to be.
    func beginNew() {
        standAlone()
        openComposer()
    }
    func openComposer(keyboard: Bool) {
        dismissToast()
        stopChat()
        leaveFailure(for: nil)
        screenDenied = false
        if desk == .chat, dictating { endListening() }
        // What was begun below another thread is taken up again only if there is something of it.
        if desk == .chat, trimmed(.composer).isEmpty, draftFiles.isEmpty { standAlone() }
        desk = .composer
        shelve(tiles)
        tiles = nil
        pinnedId = nil
        reading = nil
        takesKeyboard = keyboard
        go(.composer)
        if keyboard { focusRequest += 1 }
        Task { try? await client.post("warm", [:]) }
    }

    /// From the name of a project in the list. What is already in the field goes there, too.
    func openComposer(in project: String) {
        beginNew()
        if let project = projects.first(where: { $0.id == project }) { pick(project: project) }
    }

    func openChat(_ id: String) { openChat(id, keyboard: true) }
    func openChat(_ id: String, keyboard: Bool) {
        if layer == .chat, id != pinnedId, tiles?.contains(id) == true { return focus(id, keyboard: keyboard) }
        dismissToast()
        reading = nil
        if dictating { endListening() }
        address(id)
        leaveFailure(for: id)
        desk = .chat
        pinnedId = id
        takesKeyboard = keyboard
        entering?.cancel()
        // From chat to chat, the layout changes together with what is in it.
        if layer != .chat { seat(layout(for: id), front: id) }
        entering = Task {
            let laidOut = layer == .chat ? beside.first { $0.id == id } : nil
            if let laidOut { seat(layout(for: id), front: id); show(laidOut) } else {
                let glance = look(at: id)
                // Usually it has been read while the pointer was coming. A slow answer does not hold the window up,
                // but from chat to chat the last one stays until there is something to put in its place.
                let patience = ContinuousClock.now + .milliseconds(chat?.id == id ? 90 : 180), last = patience + .seconds(2)
                while !glance.over, ContinuousClock.now < (layer == .chat && glance.chat == nil ? last : patience) { try? await Task.sleep(for: .milliseconds(6)) }
                guard !Task.isCancelled else { return }
                seat(layout(for: id), front: id)
                if let fresh = glance.chat { show(fresh) } else if chat?.id != id { keep(chat); chat = tiled.removeValue(forKey: id) }
                self.glance = nil
            }
            // Opened by voice or from a notice, nobody could see it coming. It is laid out before anything moves, not
            // while it does.
            if layer != .chat, chat?.id != id || ready != chat {
                onPreview?(.chat)
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled else { return }
            }
            go(.chat)
            if keyboard { focusRequest += 1 }
            // It is hardly out of date, and nothing should come in between while it appears.
            follow(after: laidOut == nil ? .zero : .milliseconds(350))
            entering = nil
        }
    }

    func show(_ next: Chat) {
        let next = next.following(chat(of: next.id))
        if chat?.id != next.id { keep(chat) }
        tiled[next.id] = nil
        if next != chat { chat = next }
        missEdit(in: next)
    }
    /// What leaves the front stays in its own tile, or behind the others: so the way back is ready, too.
    func keep(_ chat: Chat?) {
        guard let chat else { return }
        if tiles?.contains(chat.id) == true { tiled[chat.id] = chat } else if layer == .chat { beside = [chat] + beside.filter { $0.id != chat.id && $0.id != pinnedId } }
    }

    /// The first window takes the longest: fonts, symbols and shaders are not loaded yet. So it is laid out once
    /// unseen, and the browser for the pages in chats is started, too.
    func rehearse() {
        preparing = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            if !wide { onPreview?(.composer) }
        }
        Task {
            try? await Task.sleep(for: .seconds(3))
            while wide { try? await Task.sleep(for: .seconds(1)) }
            await media.wake()
            // The light needs its program compiled before it is lit for the first time.
            await Task.detached(priority: .utility) { _ = Wave.shared }.value
        }
    }
    /// Half of ⌥⌥, or the pointer on the notch: the window will probably open.
    func approach(after pause: Duration = .zero) {
        guard !wide, layer != .live else { return }
        onHint?()
        catchUp()
        if let pinnedId { return expect(pinnedId, after: pause) }
        preparing?.cancel()
        preparing = Task {
            do { try await Task.sleep(for: pause) } catch { return }
            if !wide { onPreview?(.composer) }
        }
    }
    /// The pointer is on a thread, so its chat will probably be needed. Nil: it has moved on.
    func expect(_ id: String?, after pause: Duration = .milliseconds(70)) {
        preparing?.cancel()
        guard let id else { glance?.cancel(); return }
        let ahead = glance?.serves(id) == true ? glance! : Glance(id, after: pause, client: client, media: media)
        glance = ahead
        preparing = Task {
            while !ahead.over || moving { do { try await Task.sleep(for: .milliseconds(10)) } catch { return } }
            guard !Task.isCancelled, let fresh = ahead.chat else { return }
            if layer == .chat {
                // From the sidebar to another chat: it is laid out behind the open one, like those a step away.
                guard id != chat?.id, tiles?.contains(id) != true else { return }
                beside = Array(([fresh] + beside.filter { $0.id != id }).prefix(6))
                return
            }
            show(fresh)
            ready = chat
            onPreview?(.chat)
        }
    }
    func look(at id: String) -> Glance {
        if let glance, glance.serves(id) { return glance }
        let fresh = Glance(id, after: .zero, client: client, media: media)
        glance = fresh
        return fresh
    }

    /// Folds the window. Whatever is being said or sent goes on, and the notch shows it.
    func collapse() {
        dismissToast()
        stopChat()
        if !dictating, !busy { failures[here] = nil }
        go(dictating || busy ? .live : .collapsed)
    }

    /// From the notch back to the window, with everything as it was.
    func unfold() {
        guard layer == .live else { return toggle() }
        takesKeyboard = true
        go(desk == .chat ? .chat : .composer)
        focusRequest += 1
        if desk == .chat { follow() }
    }

    /// Files are held over the notch. The keyboard stays where it is until they are let go.
    func openForFiles() {
        switch layer {
        case .toast: if let toast { openChat(toast.threadId, keyboard: false) }
        case .collapsed: if let pinnedId { openChat(pinnedId, keyboard: false) } else { openComposer(keyboard: false) }
        case .live: surface()
        case .composer, .chat, .settings: break
        }
    }

    /// Something needs the user's eyes while the window is folded. It opens without taking the keyboard.
    func surface() {
        guard layer == .live else { return }
        takesKeyboard = false
        go(desk == .chat ? .chat : .composer)
        if desk == .chat { follow() }
    }

    /// Esc: leave the name as it was, close the menu, then leave dictation, then the settings, then the file, then the message that is
    /// being changed as it was, then the chat, then the island.
    func escape() {
        if viewing { onView?(nil) } else if renaming != nil { endRenaming() } else if menu != nil { closeMenu() } else if isAsking { choose(nil) } else if dictating { stopDictation() } else if layer == .settings { closeSettings() } else if layer == .chat, let reading { leaveFile(of: reading) } else if layer == .chat, editing?.sent == false { leaveEdit() } else if layer == .chat { openComposer() } else { collapse() }
    }

    /// The empty part of the column was clicked.
    func focus() { focusRequest += 1 }

    func toggleMenu(_ kind: MenuKind) { if menu == kind { closeMenu() } else { menu = kind } }
    /// Of the new thread or of the open one.
    func toggleModels() { if layer != .chat { if !opening { toggleMenu(.model) } } else if ahead != nil { toggleMenu(.runs) } }
    func closeMenu() {
        guard menu != nil else { return }
        if menu == .thread { plainAt = tagSearch?.at }
        menu = nil
        focusRequest += 1
    }

    func go(_ next: Layer) {
        entering?.cancel()
        preparing?.cancel()
        entering = nil
        ready = nil
        catchUp()
        if next != layer { (menu, plainAt) = (nil, nil); take(nil); if recording != nil { stopRecording() } }
        if next == .collapsed { listPointed = false; if !longProjects.isEmpty { longProjects = [] } }
        layer = next
        keepName()
        onLayout?()
    }

    func dismissToast() { toastTask?.cancel() }

    func show(_ alert: Alert) {
        // The open chat already shows the news, and a dictation is not to be talked over.
        guard layer == .collapsed || layer == .toast else { return }
        toast = alert
        go(.toast)
        if settings?.sounds == true { Sounds.play(alert.kind == .done ? .done : .attention) }
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(alert.kind == .done ? 6 : 12)) } catch { return }
            guard let self, self.layer == .toast else { return }
            self.go(.collapsed)
        }
    }

    // MARK: The first steps

    /// Once by itself, and again after macOS has started Psst anew for the permission it was just given.
    func welcome() {
        let key = "welcome", shown = UserDefaults.standard.string(forKey: key) != nil
        guard !shown || permissions.askedForScreen else { return }
        UserDefaults.standard.set("shown", forKey: key)
        Task {
            // First the window is laid out unseen.
            try? await Task.sleep(for: .seconds(1.8))
            if layer == .collapsed { openComposer(keyboard: false) }
        }
    }
    func start() {
        UserDefaults.standard.set("done", forKey: "welcome")
        welcoming = false
        takesKeyboard = true
        focusRequest += 1
        onLayout?()
    }
    /// From the settings, whenever the user likes.
    func showFirstSteps() {
        menu = nil
        welcoming = true
        openComposer()
    }
    func showKeys() { openSettings(at: .keys) }

    // MARK: The settings

    /// A page in the place of the field or the chat, which wait behind it as they are.
    func openSettings(at next: SettingsTab? = nil) {
        if let next { tab = next } else if let update, seenUpdate != update.version { (tab, seenUpdate) = (.psst, update.version) }
        guard layer != .settings else { return }
        // The words would go to a field that nobody sees.
        if dictating { endListening() }
        stopChat()
        takesKeyboard = true
        go(.settings)
    }
    func closeSettings() {
        guard layer == .settings else { return }
        // Another thread has come to this place meanwhile, or its chat was still on its way.
        if desk == .chat, let pinnedId, chat?.id != pinnedId { return openChat(pinnedId) }
        // Or it is gone.
        if desk == .chat, pinnedId == nil { return openComposer() }
        go(desk == .chat ? .chat : .composer)
        focusRequest += 1
        if desk == .chat { follow() }
    }
    func toggleSettings() { if layer == .settings { closeSettings() } else { openSettings() } }

    /// No microphone, or nobody who reads what it hears.
    var speechless: Bool { permissions[.microphone] == .refused || snapshot != nil && snapshot?.voice == nil }
    /// macOS asks in the middle of the screen, right where the window is. So it is out of the way until there is an answer.
    func ask(for one: Permissions.One, then: (() -> Void)? = nil) {
        guard permissions[one] == .unasked else { return Permissions.openSettings(one) }
        let was = layer
        collapse()
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            await permissions.ask(one)
            // For the screen the user is in System Settings now.
            guard one == .microphone else { return }
            // With the question gone, the app from before comes to the front again. That is nobody leaving the window.
            try? await Task.sleep(for: .milliseconds(400))
            if was.isWindow, layer == .collapsed { toggle() }
            then?()
        }
    }
}
