import AppKit
import PsstCore
import SwiftUI

/// `live` is the island listening while it is folded away.
enum Layer: Hashable { case collapsed, toast, live, composer, chat }
/// Where typed and spoken words go. It outlives the window, so a dictation can go on while it is closed.
enum Desk { case composer, chat }
/// `runs`: the model of a thread that is there already.
enum MenuKind {
    case project, model, runs, workspace, settings, thread
    static let modelsWidth: CGFloat = 286
}

/// Everything the island shows and does. Views read it; the panel and the voice engine feed it.
@MainActor @Observable
final class IslandModel {
    /// What the island is waiting for, in the order it deserves mention.
    enum Activity { case capturing, reading, makingProject, creating, sending, finding, understanding }

    /// Something chosen by hand, the draft as it was then and what it meant. Words said later win over the choice.
    /// Earlier ones do not, also when the voice service spells them differently the next time.
    private struct Pick<Value> {
        let value: Value, over: String
        let at = Voice.now
        var meant: String?
        /// `said`: when the last of the words was said or typed.
        mutating func stands(against words: String?, meaning: String?, said: TimeInterval) -> Bool {
            guard let words, meaning != meant else { return true }
            guard said <= at || over.contains(words) else { return false }
            meant = meaning
            return true
        }
    }
    /// Where the words of a dictation go, what stood there before, and what it wrote last.
    private struct Dictation {
        let desk: Desk, prefix: String
        var written: String
        var isEmpty: Bool { written.count <= prefix.count }
    }
    /// A message that was sent and is being changed. `reply` and `files` stood in the field before, and come back there.
    struct Edit {
        /// The number bb knows the message by.
        let seq: Int, reply: String, files: [Attachment]
        /// The new one is on its way to bb.
        var sent = false
    }

    // Data from bb
    private(set) var snapshot: Snapshot?
    /// Newer than `snapshot`, but without anything the folded notch shows. It waits until the window is wanted:
    /// the list that is kept ready for that would otherwise be drawn again with every event in bb.
    @ObservationIgnored private var unseen: Snapshot?
    private(set) var connected = false
    private(set) var chat: Chat?
    /// The chats a step away in the list, laid out behind the open one. A step only has to show them.
    private(set) var beside: [Chat] = []

    // What is on screen
    private(set) var layer = Layer.collapsed
    private(set) var desk = Desk.composer
    private(set) var toast: Alert?
    var menu: MenuKind? { didSet { if menu != .settings { choosesKeys = false; if recording != nil { stopRecording() } } } }
    /// The settings show the page with the keys.
    var choosesKeys = false
    /// The keys for everything. While new ones are on their way to bb, the window is ahead of it.
    private(set) var shortcuts = Shortcuts()
    /// As bb has them, and whether it is just being told of others.
    @ObservationIgnored private var keptKeys = ""
    @ObservationIgnored private var tellingKeys = 0
    /// The keys that are being chosen. `heard`: something else has them, and the user has not said yet whether it may lose them.
    struct Recording: Equatable { let action: Shortcuts.Action, old: Chord?; var heard: Chord?, verdict: Shortcuts.Verdict? }
    private(set) var recording: Recording? { didSet { if (recording == nil) != (oldValue == nil) { onLayout?() } } }
    @ObservationIgnored private var systemKeys: Set<Chord> = []
    /// Another app was there first, or macOS itself.
    var refusedKeys: [Chord] = []
    /// The “@” in the text that something is looked for, and the row that Enter takes.
    private(set) var tagSearch: TagSearch?
    var tagRow: String?
    /// The “@” whose list the user has closed.
    @ObservationIgnored private var plainAt: Int?
    /// The thread whose name is being changed, and the name so far.
    var renaming: (id: String, name: String)?
    private(set) var busy = false
    /// What has gone wrong, by the thread it happened in; nil: with the new task.
    private var failures: [String?: String] = [:]
    /// The chats that could not be read the last time. That is forgotten as soon as they can.
    @ObservationIgnored private var broken: Set<String> = []
    /// Where the user is. What has gone wrong elsewhere waits there.
    private var here: String? { desk == .chat ? pinnedId : nil }
    var error: String? { failures[here] }
    /// Bumped whenever the text field should take the keyboard.
    private(set) var focusRequest = 0
    /// False when the island opened by itself: whoever is typing elsewhere keeps typing there.
    private(set) var takesKeyboard = true
    /// The thread on the chat desk. The folded island keeps showing its name, and ⌥⌥ returns to it.
    private(set) var pinnedId: String?
    /// Stand in until bb lists a thread created a moment ago.
    private var newborns: [ThreadInfo] = []

    /// The open chats and how they share the window. Folding the window keeps them.
    private(set) var tiles: Tiles?
    /// The one in front. It is a moment behind `pinnedId` while the next chat is being read.
    private(set) var front: String?
    /// The chats beside the one in front.
    private(set) var tiled: [String: Chat] = [:]
    /// The files that are open, by the thread each was opened from.
    private(set) var sheets: [String: Sheet] = [:]
    /// The thread whose file was opened or clicked last. Esc and ⌘W are for the file then.
    private(set) var reading: String?
    /// Counts what is opened. Only the last link counts.
    @ObservationIgnored private var visits = 0
    /// Layouts that were left for something else, the last one first. Opening one of their threads brings all of it back.
    @ObservationIgnored private var shelf: [Tiles] = []
    /// How the chats get from one way of sharing the window to the next.
    enum Turn {
        /// At once: from one layout to another the chats only take turns.
        case now
        /// Before the user's eyes. `fresh`: these come to their place from its edge, wherever they were.
        case shift(fresh: Set<String>)
        /// Two change places. On the way they would cross each other, and two texts at once are a mess.
        case swap(String, String)
    }
    @ObservationIgnored var onTiles: ((Turn) -> Void)?
    /// The thread a side chat is being made for.
    private(set) var forking: String?
    /// The chats whose older messages are on their way.
    private(set) var digging: Set<String> = []
    /// A thread on its way to a place in the window, and which one it is.
    var carried: Carried?
    var carriedId: String?
    /// The room that is kept for it, once the window has become wider for that.
    private(set) var berth: Berth?
    @ObservationIgnored var berthing: Task<Void, Never>?
    @ObservationIgnored var nextBerth: Berth?
    func take(_ next: Berth?) {
        guard next != berth else { return }
        berth = next
        onTiles?(.shift(fresh: []))
    }
    /// How the open chats share the window now. While room is kept for another one, nobody has that yet.
    var places: [String: CGRect] {
        guard let berth else { return tiles?.frames ?? [:] }
        return berth.tiles.frames.filter { berth.before.contains($0.key) }
    }
    /// There is more than one column, or there is about to be, and the window is to be wide for that.
    var needsWidth: Bool { desk == .chat && settings?.widen == true && ((berth?.tiles ?? tiles)?.columns ?? 0) > 1 }
    /// Where it would go now.
    var landing: Landing?
    /// When the last chat came to the front.
    @ObservationIgnored private(set) var turned: TimeInterval = 0
    /// Threads whose side chats and helpers are folded away in the list.
    private(set) var foldedThreads = Set(UserDefaults.standard.stringArray(forKey: "foldedThreads") ?? []) {
        didSet { UserDefaults.standard.set(foldedThreads.sorted(), forKey: "foldedThreads") }
    }

    /// The sidebar is out. Without one in the settings it never is.
    private(set) var sidebarOut = false
    /// So the user has left it, and so the next window has it.
    @ObservationIgnored private var sidebarKept = UserDefaults.standard.object(forKey: "sidebarOut") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sidebarKept, forKey: "sidebarOut") }
    }

    // Drafts. Collapsing the island keeps them.
    private(set) var draft = ""
    private(set) var reply = ""
    private(set) var draftFiles: [Attachment] = []
    private(set) var replyFiles: [Attachment] = []
    /// What the model made of the draft, and the exact draft it read.
    private(set) var route: Route?
    private(set) var routing = false
    private(set) var finding = false
    private(set) var routerProblem: String?
    private var foundIds: [String] = []
    /// What the island asks back: which thread, what to call a project, what to do in it.
    private(set) var question: String?
    /// Said in passing beside the notch, and gone after a moment. `undo`: the archived threads that can come back.
    private(set) var remark: (text: String, undo: [String])?
    /// Archived from here. Until bb has done it, too, its list still has them.
    private var leaving: Set<String> = []
    /// The user said the words are a task after all.
    private var insistsOnTask = false
    private var pickedProject: Pick<String>?
    private var pickedModel: Pick<Model>?
    private var pickedEffort: String?
    /// What the user has chosen for a thread, until bb tells it, too, and those who tell bb.
    private var switching: [String: Chat.Runs] = [:]
    @ObservationIgnored private var switches: [String: Task<Bool, Never>] = [:]
    private var capturing = 0
    /// Files on their way in, and those of them that take a while.
    private var arriving = 0
    private var slow = 0
    private var makingProject = false
    private(set) var screenDenied = false
    let permissions = Permissions()

    // The first steps
    private(set) var welcoming = UserDefaults.standard.string(forKey: "welcome") != "done"
    /// The keys that open the window have been tried out meanwhile.
    private(set) var triedKeys = false

    // Voice
    private(set) var dictating = false
    private(set) var voiceProblem: Voice.Problem?
    /// 0...1 while the pause after "send it" is running out.
    private(set) var countdown: Double = 0

    @ObservationIgnored var onLayout: (() -> Void)?
    @ObservationIgnored private let client: Client
    @ObservationIgnored private let voice = Voice()
    @ObservationIgnored private var routedDraft = ""
    @ObservationIgnored private var routedReply = ""
    @ObservationIgnored private var replyRoute: Route?
    @ObservationIgnored private var replyIsSpoken = false
    /// The thread `reply` is for, and what was written to others and not sent.
    @ObservationIgnored private var addressee: String?
    @ObservationIgnored private var unsent: [String: (reply: String, files: [Attachment])] = [:]
    /// The messages that are being changed, by their thread.
    private(set) var edits: [String: Edit] = [:]
    @ObservationIgnored private var routeTask: Task<Void, Never>?
    @ObservationIgnored private var dictation = Dictation(desk: .composer, prefix: "", written: "")
    /// When the last of the words on screen was said or typed.
    @ObservationIgnored private var said: TimeInterval = 0
    /// When the last answer went out.
    @ObservationIgnored private var sent: TimeInterval = 0
    /// When the last thread was archived from here.
    @ObservationIgnored private var archived: TimeInterval = 0
    /// The words the last question was about, so that it is asked once.
    @ObservationIgnored private var answeredText = ""
    /// How many of the screenshots asked for in the words were already taken.
    @ObservationIgnored private var screensTaken: [Desk: Int] = [:]
    @ObservationIgnored let media: MediaStore
    @ObservationIgnored private var dictationTimer: Timer?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var followers: [String: Task<Void, Never>] = [:]
    /// The pauses between their readings.
    @ObservationIgnored private var naps: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var lookout: Task<Void, Never>?
    @ObservationIgnored private var glance: Glance?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    /// A layer is about to be needed: it can be laid out before it is shown.
    @ObservationIgnored var onPreview: ((Layer) -> Void)?
    /// The window will probably be wanted, and it is wanted.
    @ObservationIgnored var onHint: (() -> Void)?
    @ObservationIgnored var onAsk: (() -> Void)?
    /// What only the window can do.
    @ObservationIgnored var onPress: ((Shortcuts.Action) -> Void)?
    /// The chat that is laid out unseen, ready to be shown.
    @ObservationIgnored private var ready: Chat?
    /// A thread on its way in.
    @ObservationIgnored private var entering: Task<Void, Never>?
    /// The way to the next thread. Steps are taken one after another.
    @ObservationIgnored private var stepping: Task<Void, Never>?
    @ObservationIgnored private var remarking: Task<Void, Never>?
    /// The list still shows a thread that is gone from bb, for as long as it takes to see it go.
    @ObservationIgnored private var parting: Task<Void, Never>?
    /// The window is open because of a press that is not over yet.
    @ObservationIgnored private var pressed = false { didSet { if pressed != oldValue { onLayout?() } } }
    /// The window changes its shape. What is not urgent waits until it is done.
    @ObservationIgnored var moving = false { didSet { media.moving = moving } }
    @ObservationIgnored private var lastAlert: Int?

    init(client: Client) {
        self.client = client
        media = MediaStore(client: client)
        client.onSnapshot = { [weak self] in self?.receive($0) }
        client.order = { [weak self] in self.flatMap { $0.keepsOrder ? $0.snapshot?.list.order : nil } }
        client.onCommand = { [weak self] in self?.run($0) }
        client.onConnection = { [weak self] in self?.connected = $0 }
        voice.read = { [client] in try await client.transcribe($0) }
        voice.onWords = { [weak self] in self?.heard($0, said: $1) }
        voice.onProblem = { [weak self] problem in
            guard let self else { return }
            self.voiceProblem = problem
            switch problem {
            case nil: break
            // The microphone goes on: the sound is kept until the service is back.
            case .unread: if !self.dictating { self.surface() }
            default: if self.dictating { self.surface(); self.endListening() }
            }
            self.onLayout?()
        }
    }

    // MARK: Derived

    var meter: VoiceMeter { voice.meter }
    var settings: Snapshot.Settings? { snapshot?.settings }
    /// How dark the glass is, in steps up to `darkest`. While it is being chosen, the window is ahead of bb.
    var darkness: Int { dimming ?? settings?.darkness ?? 5 }
    static let darkest = 10
    private var dimming: Int?
    /// Where the next thread works. It stays as it was chosen last, here or in bb.
    var workspace: Workspace { settling ?? settings?.workspace ?? .folder }
    private var settling: Workspace?
    var projects: [Project] { snapshot?.projects ?? [] }
    var models: [Model] { snapshot?.models ?? [] }
    /// The list as it is drawn.
    var sections: [ThreadLines.Section] {
        let all = snapshot?.list.sections ?? []
        guard !leaving.isEmpty else { return all }
        // What stands below a thread goes with it.
        return all.compactMap { section in
            let rows = section.rows.filter { !leaving.contains($0.id) && leaving.isDisjoint(with: $0.under) }
            return rows.isEmpty ? nil : ThreadLines.Section(id: section.id, rows: rows)
        }
    }
    /// All of them, in the order of the list.
    var threads: [ThreadInfo] {
        let all = snapshot?.threads ?? []
        guard !leaving.isEmpty else { return all }
        let here = Set(sections.flatMap { $0.rows.map(\.id) })
        return all.filter { here.contains($0.id) }
    }
    func info(_ id: String) -> ThreadInfo? { threads.first { $0.id == id } ?? newborns.first { $0.id == id } }
    /// What there is to show of an open thread.
    func chat(of id: String) -> Chat? { chat?.id == id ? chat : tiled[id] ?? beside.first { $0.id == id } }
    /// The window is shared.
    var several: Bool { (tiles?.ids.count ?? 0) > 1 }
    var limits: [Limits] { snapshot?.limits ?? [] }
    var wide: Bool { layer == .composer || layer == .chat }
    /// The steps from thread to thread are meant for the window: it has the keyboard, or is about to.
    var takesArrows: Bool { wide ? takesKeyboard : pressed || entering != nil }
    var project: Project? {
        let id = pickedProject?.value ?? taggedProject ?? route?.projectId
        return projects.first { $0.id == id } ?? projects.first(where: \.personal) ?? projects.first
    }
    /// The words ask for a project that does not exist yet. It is made when the task is sent.
    var wantsProject: Bool { pickedProject == nil && !opening && (route?.newProject != nil || route?.newProjectWords != nil) }
    /// The first project tagged in the task is where it belongs, unless the user has chosen another one or asks for a new one.
    private var taggedProject: String? { Tags.projects(in: draft).first { id in projects.contains { $0.id == id } } }
    var projectIsTagged: Bool { pickedProject == nil && !wantsProject && taggedProject != nil }
    var projectTitle: String { wantsProject ? route?.newProject ?? "New project" : project?.label ?? "Project" }
    /// The words ask for an existing thread instead of describing a new task.
    var opening: Bool { route?.action == .open && !insistsOnTask }
    private var candidates: [ThreadInfo] { foundIds.compactMap { id in threads.first { $0.id == id } } }
    /// The list on screen. While a thread is being looked for its rows are numbered, so a number is always an answer.
    var listed: [ThreadInfo] { opening && !candidates.isEmpty ? candidates : threads }
    /// The same as it is drawn: one below the other, whatever belongs to what.
    var found: [ThreadLines.Section] {
        listed.isEmpty ? [] : [.init(id: nil, rows: listed.map { .init(id: $0.id, depth: 0, below: 0, under: []) })]
    }
    var projectIsHeard: Bool { wantsProject || pickedProject == nil && taggedProject == nil && route?.projectId != nil }
    var model: Model? {
        if let pickedModel { return pickedModel.value }
        if let route, let heard = models.first(where: { $0.providerId == route.providerId && $0.id == route.model }) { return heard }
        return models.first { $0.providerId == project?.providerId && $0.id == project?.model }
    }
    /// What works in the open chat: "Opus 5.6", "Extra High".
    func runs(of id: String) -> (model: String, effort: String?)? { next(of: id).map { (known($0)?.name ?? $0.model, $0.effort) } }
    private func next(of id: String) -> Chat.Runs? { switching[id] ?? chat(of: id)?.runs }
    private func known(_ runs: Chat.Runs) -> Model? { models.first { $0.providerId == runs.providerId && $0.id == runs.model } }
    /// What the chat in front goes on with, and what it could go on with instead: its provider stays.
    var ahead: (model: Model?, effort: String?, others: [Model])? {
        guard desk == .chat, let runs = pinnedId.flatMap(next(of:)) else { return nil }
        return (known(runs), runs.effort, models.filter { $0.providerId == runs.providerId && !$0.isAlias })
    }
    var modelIsHeard: Bool { pickedModel == nil && route?.model != nil }
    /// The level the thread will get. Like bb's composer, it starts from the one last used in the project.
    var effort: String? {
        guard let model, !model.efforts.isEmpty else { return nil }
        let wanted = pickedEffort ?? route?.effort ?? project?.effort
        return [wanted, wanted == "ultracode" ? "xhigh" : nil, model.defaultEffort].compactMap { $0 }.first(where: model.efforts.contains)
    }
    var effortIsHeard: Bool { pickedEffort == nil && route?.effort != nil && effort == route?.effort }
    var words: String { desk == .chat ? reply : draft }
    var files: [Attachment] { desk == .chat ? replyFiles : draftFiles }
    /// The field holds a message that was sent before.
    var editing: Edit? { desk == .chat ? pinnedId.flatMap { edits[$0] } : nil }
    /// The agent of the open thread is at work.
    var working: Bool { desk == .chat && chat?.id == pinnedId && chat?.status == .running }
    var canSend: Bool { !busy && (!trimmed(desk).isEmpty || !files.isEmpty || arriving > 0) }
    var attention: Int { Self.count(.needs, in: threads) }
    var runningCount: Int { Self.count(.running, in: threads) }
    private static func count(_ status: ThreadStatus, in threads: [ThreadInfo]) -> Int { threads.count { $0.status == status && $0.standsAlone } }
    var pinned: ThreadInfo? { pinnedId.flatMap(info) }
    var activity: Activity? {
        if capturing > 0 { return .capturing }
        if slow > 0 { return .reading }
        if makingProject { return .makingProject }
        if busy { return !understood || !voice.settled ? .understanding : desk == .chat ? .sending : opening ? .finding : .creating }
        return finding ? .finding : routing ? .understanding : nil
    }

    // MARK: Data

    private func receive(_ next: Snapshot) {
        if snapshot == nil { rehearse(); if welcoming { welcome() } }
        let had = Set(threads.map(\.id)), has = Set(next.threads.map(\.id))
        // News of an open chat is not left for its next reading. While a thread runs, it is read often enough.
        for id in tiles?.ids ?? [] {
            guard let old = (unseen ?? snapshot)?.threads.first(where: { $0.id == id }), let new = next.threads.first(where: { $0.id == id }) else { continue }
            if old.status != new.status || old.background != new.background || new.status != .running && old.updatedAt != new.updatedAt { naps[id]?.cancel() }
        }
        let writing = layer == .chat && (dictating || busy || !trimmed(.chat).isEmpty || !replyFiles.isEmpty)
        for id in tiles?.ids ?? [] where had.contains(id) && !has.contains(id) && !(writing && id == pinnedId) { lose(id) }
        if parting != nil { unseen = next } else if layer == .collapsed, leaving.isEmpty, let snapshot, looksSame(next, as: snapshot) { unseen = next } else {
            // Whoever is looking at the list sees where a thread goes.
            withAnimation(wide && (layer == .composer || aside > 0) && !moving ? Motion.small : nil) { take(next) }
        }
        if !newborns.isEmpty { newborns.removeAll { has.contains($0.id) } }
        // Open, a thread may also be one that is never listed.
        if let pinnedId, pinned == nil, layer == .collapsed || layer == .toast { lose(pinnedId) }
        let newest = next.alerts.map(\.id).max() ?? 0
        if let lastAlert, let alert = next.alerts.last(where: { $0.id > lastAlert }) { show(alert) }
        lastAlert = max(lastAlert ?? 0, newest)
        onLayout?()
    }

    private func looksSame(_ next: Snapshot, as now: Snapshot) -> Bool {
        let pinned = { [pinnedId] (list: [ThreadInfo]) in list.first { $0.id == pinnedId } }
        let old = pinned(now.threads), new = pinned(next.threads)
        return old?.title == new?.title && old?.status == new?.status && old?.background == new?.background && newborns.isEmpty
            && [.needs, .running].allSatisfy { Self.count($0, in: next.threads) == Self.count($0, in: now.threads) }
            && next.settings == now.settings && next.voice == now.voice
    }
    private func catchUp() {
        let late = parting != nil
        parting?.cancel()
        parting = nil
        // In an open window only the order is still to come.
        if let unseen, late || !keepsOrder { take(unseen) }
    }
    private func take(_ next: Snapshot) {
        let had = hasSidebar
        var now = next
        if !keepsOrder { now.list = next.fresh }
        let info = Dictionary(uniqueKeysWithValues: next.threads.map { ($0.id, $0) })
        now.threads = now.list.ids.compactMap { info[$0] }
        (snapshot, unseen) = (now, now.list.sections == next.fresh.sections ? nil : next)
        if dimming == next.settings.darkness { dimming = nil }
        if settling == next.settings.workspace { settling = nil }
        if tellingKeys == 0, next.settings.shortcuts != keptKeys { keptKeys = next.settings.shortcuts; shortcuts = Shortcuts(keptKeys) }
        if !leaving.isEmpty { leaving.formIntersection(next.threads.map(\.id)) }
        // Switched on or off, it comes and goes before the user's eyes.
        if had != hasSidebar { settleSidebar() }
    }
    /// The rows of the sidebar stay where they are until the window opens again. With every event in bb another thread
    /// is the most pressing one, and rows that change places all the time can neither be read nor hit. The dots tell the
    /// news.
    private var keepsOrder: Bool { wide && hasSidebar }
    /// The open thread was archived or deleted. Its chat folds back into the list, and there its row goes, too.
    private func letGo() {
        openComposer(keyboard: takesKeyboard)
        parting = Task {
            // First the chat is out of the way: putting it away costs frames.
            repeat { do { try await Task.sleep(for: .milliseconds(50)) } catch { return } } while moving
            withAnimation(Motion.small) { catchUp() }
        }
    }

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

    private func run(_ command: HelperCommand) {
        switch command.action {
        case "open": openComposer()
        case "close": if dictating { endListening() }; collapse()
        case "toggle": toggle()
        case "listen": openComposer(); startDictation()
        case "say":
            openComposer()
            edit(command.text ?? "")
            if command.send == true { submit() }
        default: break
        }
    }

    /// What goes wrong is told where it was asked for.
    private func perform(_ work: @escaping () async throws -> Void) { perform(in: here, work) }
    private func perform(in place: String?, _ work: @escaping () async throws -> Void) {
        failures[place] = nil
        Task { do { try await work() } catch { fail(error.localizedDescription, in: place) } }
    }
    private func fail(_ text: String, in place: String?) {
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
    private func leaveFailure(for place: String?) {
        guard place != here else { return }
        failures[here] = nil
        if failures[place] != nil, remark?.undo.isEmpty == true { remark = nil }
    }

    // MARK: Showing and hiding

    /// ⌥⌥: folds the window, or brings back what was in it.
    func toggle() {
        onAsk?()
        switch layer {
        case .composer, .chat: collapse()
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

    /// The rows of the list from the top, as they are drawn: without those that are folded away.
    private func rows(active: Bool) -> Set<String> {
        let info = Dictionary(uniqueKeysWithValues: threads.map { ($0.id, $0) })
        return Set(sections.flatMap(\.rows).filter { row in
            guard let thread = info[row.id], drawn(row, thread) else { return false }
            return !active || thread.status != .idle && thread.standsAlone
        }.map(\.id))
    }
    /// Folded away, a thread still shows up when it needs an answer.
    func drawn(_ row: ThreadLines.Row, _ thread: ThreadInfo) -> Bool { foldedThreads.isDisjoint(with: row.under) || thread.status == .needs }
    private func neighbour(_ by: Int, active: Bool, of id: String?) -> String? {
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
    private func say(_ text: String, undo: [String] = [], for seconds: Double = 2) {
        remark = (text, undo)
        remarking?.cancel()
        remarking = Task {
            // bb offers to undo it just as long.
            do { try await Task.sleep(for: .seconds(undo.isEmpty ? seconds : 10)) } catch { return }
            remark = nil
        }
    }

    func openComposer() { openComposer(keyboard: true) }
    private func openComposer(keyboard: Bool) {
        dismissToast()
        stopChat()
        leaveFailure(for: nil)
        screenDenied = false
        if desk == .chat, dictating { endListening() }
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

    func openChat(_ id: String) { openChat(id, keyboard: true) }
    private func openChat(_ id: String, keyboard: Bool) {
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
                let glance = glance(at: id)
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

    private func show(_ next: Chat) {
        let next = next.following(chat(of: next.id))
        if chat?.id != next.id { keep(chat) }
        tiled[next.id] = nil
        if next != chat { chat = next }
        missEdit(in: next)
    }
    /// What leaves the front stays in its own tile, or behind the others: so the way back is ready, too.
    private func keep(_ chat: Chat?) {
        guard let chat else { return }
        if tiles?.contains(chat.id) == true { tiled[chat.id] = chat } else if layer == .chat { beside = [chat] + beside.filter { $0.id != chat.id && $0.id != pinnedId } }
    }

    /// The first window takes the longest: fonts, symbols and shaders are not loaded yet. So it is laid out once
    /// unseen, and the browser for the pages in chats is started, too.
    private func rehearse() {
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
    private func glance(at id: String) -> Glance {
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
        case .composer, .chat: break
        }
    }

    /// Something needs the user's eyes while the window is folded. It opens without taking the keyboard.
    private func surface() {
        guard layer == .live else { return }
        takesKeyboard = false
        go(desk == .chat ? .chat : .composer)
        if desk == .chat { follow() }
    }

    /// Esc: leave the name as it was, close the menu, then leave dictation, then the file, then the message that is being changed as it
    /// was, then the chat, then the island.
    func escape() {
        if renaming != nil { endRenaming() } else if menu != nil { closeMenu() } else if dictating { stopDictation() } else if layer == .chat, let reading { leaveFile(of: reading) } else if layer == .chat, editing?.sent == false { leaveEdit() } else if layer == .chat { openComposer() } else { collapse() }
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

    private func go(_ next: Layer) {
        entering?.cancel()
        preparing?.cancel()
        entering = nil
        ready = nil
        catchUp()
        if next != layer { (menu, plainAt) = (nil, nil); take(nil) }
        layer = next
        keepName()
        onLayout?()
    }

    private func dismissToast() { toastTask?.cancel() }

    private func show(_ alert: Alert) {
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

    // MARK: Composing

    /// The user changed the text by hand, so dictation lets go of it.
    func type(_ text: String) {
        if dictating { endListening() }
        forgetDictation()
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

    private func edit(_ text: String) {
        if desk == .chat {
            reply = text
            if trimmed(.chat).isEmpty { routedReply = ""; replyRoute = nil; screensTaken[.chat] = 0 }
        } else { write(text) }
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
        screensTaken[.composer] = 0
    }
    /// Empties the composer once it is out of sight: words that vanish while it folds would catch the eye.
    private func clearDraftSoon() {
        let sent = draft, files = draftFiles
        Task {
            try? await Task.sleep(for: .milliseconds(layer == .composer ? 0 : 450))
            draftFiles.removeAll(where: files.contains)
            if draft == sent { write("") }
        }
    }
    /// Every thread keeps what was written to it.
    private func address(_ id: String) {
        guard addressee != id else { return }
        forgetDictation()
        if menu == .thread { menu = nil }
        plainAt = nil
        if let addressee, !reply.isEmpty || !replyFiles.isEmpty { unsent[addressee] = (reply, replyFiles) }
        clearReply()
        addressee = id
        if let left = unsent.removeValue(forKey: id) { (reply, replyFiles) = left }
    }
    private func clearReply() { reply = ""; replyFiles = []; routedReply = ""; replyRoute = nil; replyIsSpoken = false; screensTaken[.chat] = 0 }

    // MARK: Changing a message

    /// Takes a message of the user's back into the field. Sent again, it takes the place of the old one, and the agent
    /// starts over from there.
    func change(_ item: ChatItem, in id: String) {
        guard !busy else { return }
        // bb cannot take an agent back into the middle of its work, where some messages have reached it.
        guard let seq = item.edit, chat(of: id)?.editable == true else { return say("This message can’t be edited") }
        if id != pinnedId { focus(id) }
        guard id == pinnedId, addressee == id, edits[id]?.sent != true else { return }
        if dictating { endListening() }
        if menu != nil { closeMenu() }
        focusRequest += 1
        guard edits[id]?.seq != seq else { return }
        forgetDictation()
        edits[id] = Edit(seq: seq, reply: edits[id]?.reply ?? reply, files: edits[id]?.files ?? replyFiles)
        clearReply()
        reply = item.text
        replyFiles = item.parts.compactMap(Attachment.init(sent:))
        // Words that ask for a picture of the screen got it when they were sent.
        screensTaken[.chat] = item.parts.count { $0.kind == .image }
        for file in replyFiles { show(file, of: id) }
    }
    /// A picture that was sent is usually on screen above. Otherwise it is read once more.
    private func show(_ file: Attachment, of id: String) {
        guard case .kept(let part) = file.content, part.kind == .image else { return }
        func take(_ picture: NSImage) {
            if addressee == id { if let at = replyFiles.firstIndex(where: { $0.id == file.id }) { replyFiles[at].preview = picture } } else if let at = unsent[id]?.files.firstIndex(where: { $0.id == file.id }) { unsent[id]?.files[at].preview = picture }
        }
        if let ready = media.ready(part, in: id) { take(ready) } else { Task { if let picture = try? await media.image(part, in: id) { take(picture) } } }
    }
    /// ↑ in the empty field: the last message once more, as in a terminal.
    private func takeBack() -> Bool {
        guard desk == .chat, let chat, chat.id == pinnedId, reply.isEmpty, replyFiles.isEmpty, arriving == 0, !dictating, !busy, editing == nil,
              let last = chat.items.last(where: \.own) else { return false }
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
    private func endEdit(in id: String, more: [Attachment] = []) {
        guard let edit = edits.removeValue(forKey: id) else { return }
        let left = (reply: edit.reply, files: edit.files + more)
        if addressee == id { clearReply(); (reply, replyFiles) = left } else { unsent[id] = left.reply.isEmpty && left.files.isEmpty ? nil : left }
    }
    /// The message is gone: it was changed in bb, or one before it. Its new words are not lost.
    private func missEdit(in chat: Chat) {
        guard let edit = edits[chat.id], !edit.sent, !chat.items.contains(where: { $0.edit == edit.seq }), chat.before.map({ $0.anchorSeq <= edit.seq }) ?? true else { return }
        edits[chat.id] = nil
        func both(_ now: (reply: String, files: [Attachment])) -> (reply: String, files: [Attachment]) {
            ([edit.reply, now.reply].filter { !$0.isEmpty }.joined(separator: "\n\n"), edit.files + now.files)
        }
        if addressee == chat.id { (reply, replyFiles) = both((reply, replyFiles)) } else { unsent[chat.id] = both(unsent[chat.id] ?? ("", [])) }
        say("That message is gone", for: 5)
    }

    private func trimmed(_ desk: Desk) -> String { (desk == .chat ? reply : draft).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The labels on screen belong to the words on screen. In a chat only spoken words can hold a command.
    private var understood: Bool {
        desk == .chat ? !replyIsSpoken || routedReply == trimmed(.chat) : routedDraft == trimmed(.composer)
    }

    /// Keeps one question in flight. Words that arrive meanwhile are asked about as soon as it returns.
    private func understandSoon() {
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
        let said = said
        let answer = try? await client.route(text, inside: desk == .chat ? chat.flatMap { next(of: $0.id) } : nil)
        routing = false
        let current = !trimmed(desk).isEmpty
        if desk == .chat {
            routedReply = text
            if current, let route = answer?.value { replyRoute = route; takeScreens(route, for: .chat) }
            return
        }
        var problem = answer?.value == nil ? answer?.reason ?? "bb did not answer" : nil
        // A failure keeps the last labels: they were right for most of the sentence.
        if current, let route = answer?.value {
            let shown = opening ? listed.prefix(20).map(\.id) : []
            self.route = route
            if pickedProject?.stands(against: route.newProjectWords ?? route.projectWords, meaning: route.projectMeant, said: said) == false { pickedProject = nil }
            if pickedModel?.stands(against: route.modelWords, meaning: route.modelMeant, said: said) == false { pickedModel = nil }
            if opening {
                finding = true
                let found = try? await client.find(text, for: route, shown: shown)
                finding = false
                if let ids = found?.value { if !trimmed(.composer).isEmpty { foundIds = ids } } else { problem = found?.reason ?? "bb did not answer" }
            } else { foundIds = [] }
            takeScreens(route, for: .composer)
        }
        routedDraft = text
        routerProblem = problem
    }

    /// What the words ask of the island itself, once neither they nor their meaning will change any more.
    private var command: Route? {
        guard voice.settled, understood else { return nil }
        return desk == .chat ? replyIsSpoken ? replyRoute : nil : routerProblem == nil ? route : nil
    }

    /// "…send it" and "…cancel" are at the end of what was said so far. In a chat, the words may also be nothing but
    /// a request to go to another thread or to go on with another model.
    private var ordered: Bool {
        guard let command else { return false }
        let empty = message(without: command).isEmpty && files.isEmpty
        if desk == .chat {
            if command.action == .open { return command.threadWords != nil || command.projectId != nil }
            if command.switchWords != nil, empty { return true }
        }
        return command.action == .cancel || command.action == .send && !empty
    }
    /// The words without the final "send it" and without a request to switch the model.
    private func message(without command: Route) -> String {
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
    private static let seams = CharacterSet(charactersIn: ",.:;–—-،、，。।").union(.whitespacesAndNewlines)
    private func cancelDictation() {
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
    private func settle(in project: Project, task: String) {
        if draft != task { write(task); routedDraft = task }
        pickedProject = Pick(value: project.id, over: task)
        question = task.isEmpty ? "Project \(project.name) is ready. What should be done in it?" : nil
    }
    /// Makes the folder and the project, and waits until it is in the list here.
    private func makeProject(_ name: String) async throws -> Project {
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

    // MARK: The first steps

    /// Once by itself, and again after macOS has started Psst anew for the permission it was just given.
    private func welcome() {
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
    func showKeys() {
        choosesKeys = true
        menu = .settings
    }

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
            if was == .chat || was == .composer, layer == .collapsed { toggle() }
            then?()
        }
    }

    // MARK: Pictures

    /// The user asked for the screen in words, maybe not for the first time.
    private func takeScreens(_ route: Route, for desk: Desk) {
        guard route.screens > screensTaken[desk, default: 0] else { return }
        screensTaken[desk] = route.screens
        captureScreen()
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
    /// The window chooses files with what the Mac has for that.
    @ObservationIgnored var onChoose: (() -> Void)?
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
    private func upload(_ files: [Attachment], to project: String) async throws -> [Any] {
        var kept: [Any] = []
        for file in files { kept.append(try await client.attach(file, to: project)) }
        return kept
    }

    // MARK: Sending

    func submit(openInBB: Bool = false) { send(openInBB: openInBB, confirmed: true) }

    /// `confirmed` means a person pressed the button and saw the project. After a mere pause nobody did, so a
    /// task whose project the model never confirmed waits for Enter instead of landing in the wrong place.
    private func send(openInBB: Bool = false, confirmed: Bool) {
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
            let settled = { [self] in understood || desk == .composer && (pickedProject != nil || projectIsTagged) && pickedModel != nil }
            while !settled() || capturing > 0 || arriving > 0, ContinuousClock.now < deadline {
                understandSoon()
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard arriving == 0 else { busy = false; return fail("A file is not ready yet. Send it in a moment.", in: here) }
            guard spoken || !trimmed(desk).isEmpty || !files.isEmpty else { busy = false; return }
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
            if desk == .chat { return sendReply() }
            if opening {
                busy = false
                return answerRequest(listening: spoken)
            }
            if !confirmed, pickedProject == nil, !projectIsTagged, !understood || routerProblem != nil {
                busy = false
                fail("It is not clear which project you mean. Check it and press Enter.", in: here)
            } else if wantsProject, route?.newProject == nil {
                busy = false
                ask("What should the new project be called?", listening: spoken)
            } else { create(openInBB: openInBB, listening: spoken) }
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
    private func answerRequest(listening: Bool) {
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
        finding = true
        let found = try? await client.find(text, for: request, shown: [])
        finding = false
        busy = false
        guard desk == .chat, pinnedId == here else { return }
        guard let ids = found?.value else {
            return fail(found?.reason ?? "bb did not answer", in: here)
        }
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
    private var task: String {
        guard wantsProject, let words = route?.newProjectWords, let range = draft.range(of: words) else { return trimmed(.composer) }
        return draft.replacingCharacters(in: range, with: " ").trimmingCharacters(in: Self.seams)
    }

    private func create(openInBB: Bool, listening: Bool) {
        guard var project else {
            busy = false
            return fail("bb has not answered yet. Try again in a second.", in: here)
        }
        let task = task, name = wantsProject ? route?.newProject : nil
        var body: [String: Any] = ["text": task]
        if let model { body["providerId"] = model.providerId; body["model"] = model.id }
        if let effort { body["reasoningLevel"] = effort }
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
            if openInBB { showInBB(created.threadId) } else if layer == .composer { openChat(created.threadId, keyboard: takesKeyboard) } else if desk == .composer {
                // Folded away: the notch now carries the new thread.
                desk = .chat
                chat = nil
                address(created.threadId)
                pinnedId = created.threadId
                seat(.one(created.threadId), front: created.threadId)
                if layer == .live { go(.collapsed) } else { onLayout?() }
            }
            clearDraftSoon()
        }
    }

    private func sendReply() {
        guard let id = pinnedId, let project = chat?.id == id ? chat?.projectId : pinned?.projectId else { busy = false; return }
        let text = trimmed(.chat), files = replyFiles, edit = edits[id]
        edits[id]?.sent = true
        perform(in: id) { [self] in
            defer { busy = false; edits[id]?.sent = false }
            // It is for the model that was chosen for it, and for no other.
            if let change = switches[id], await !change.value { return }
            var body: [String: Any] = ["threadId": id, "text": text, "attachments": try await upload(files, to: project)]
            if let edit {
                body["seq"] = edit.seq
                // bb stops the agent first, and may wait a minute for that.
                try await client.post("edit", body, patience: 150)
            } else { try await client.post("send", body) }
            if settings?.sounds == true { Sounds.play(.sent) }
            // The new message takes the place of the old one before anyone's eyes.
            if edit != nil { await reloadChat(id) }
            // What was attached meanwhile is for the next one.
            let later = (addressee == id ? replyFiles : unsent[id]?.files ?? []).filter { file in !files.contains { $0.id == file.id } }
            if edit != nil { endEdit(in: id, more: later) } else if addressee == id { clearReply(); replyFiles = later } else { unsent[id] = later.isEmpty ? nil : ("", later) }
            sent = Voice.now
            busy = false
            if layer == .live { go(.collapsed) } else if edit == nil { await reloadChat(id) }
        }
    }

    // MARK: Tiles

    /// How the window is shared once this thread is open.
    private func layout(for id: String) -> Tiles {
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
    private func shelve(_ left: Tiles?) {
        guard let left, left.ids.count > 1 else { return }
        for id in left.ids { unshelve(id) }
        shelf = Array(([left] + shelf).prefix(12))
    }
    private func unshelve(_ id: String) { shelf = shelf.compactMap { $0.without(id) }.filter { $0.ids.count > 1 } }

    private func seat(_ next: Tiles, front id: String) {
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
        if menu == .runs { menu = nil }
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
                let glance = glance(at: id), patience = ContinuousClock.now + .milliseconds(400)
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
    private func lose(_ id: String) {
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
            openFile(text, in: thread, from: from?.path, trail: from.map { $0.trail + [$0.path] } ?? [])
        }
    }
    /// Opens what was sent with a message.
    func open(_ part: ChatPart, in thread: String) { if let path = part.path { openFile(path, in: thread, trail: [], attached: part.name ?? "") } }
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
        openFile(Link.to(last), in: thread, trail: sheets[thread]!.trail.dropLast(), back: true)
    }
    private func openFile(_ link: String, in thread: String, from: String? = nil, trail: [String], back: Bool = false, attached: String? = nil) {
        visits += 1
        let visit = visits
        perform(in: thread) { [self] in
            let file: LinkedFile
            do { file = try await client.file(link, in: thread, from: from, attached: attached) } catch {
                // It is gone, and the next step back leads past it.
                if back { sheets[thread]?.trail = trail }
                throw error
            }
            guard visit == visits else { return }
            if file.outside { return Link.openOutside(file) }
            // Another place in the same file is no step.
            let now = sheets[thread], trail = now?.path == file.path ? now!.trail : trail
            guard let next = Sheet(file, visit: visit, trail: trail, back: back) else { return }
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
    /// Gives it the place for the file of this thread.
    private func spread(_ next: Sheet, in thread: String) throws {
        let id = Tiles.file(of: thread)
        guard layer == .chat, let tiles, tiles.contains(thread) else { return }
        guard tiles.contains(id) || tiles.ids.count < Tiles.most else { throw BBError(message: "There is no room for the file. Close a chat first.") }
        sheets[thread] = next
        if thread == pinnedId { reading = thread }
        guard !tiles.contains(id) else { return }
        shift(to: tiles.placing(id, at: .beside(thread, settings?.sideChat == "beside" ? .right : .bottom)), fresh: [id])
        follow()
    }
    /// Reads an open file again and again: often an agent is just writing it.
    private func watcher(of thread: String) -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled, let self {
                if let sheet = sheets[thread], sheet.page == nil, let file = try? await client.file(Link.to(sheet.path), in: thread, known: sheet.mark), let parts = file.parts, file.path == sheet.path {
                    await Markdown.prepare(parts.compactMap { $0.text.map { .init(text: $0, typed: false) } })
                    while moving, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
                    if !Task.isCancelled, sheets[thread]?.visit == sheet.visit { sheets[thread]?.take(file) }
                }
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
    }

    /// Whether there is room for a side chat beside this one.
    var canFork: Bool { forking == nil && (tiles?.ids.count ?? 0) < Tiles.most }
    /// Opens a side chat: it knows what was said in the thread so far, and says nothing there.
    func sideChat(of id: String) {
        guard canFork, layer == .chat, let thread = info(id) else { return }
        forking = id
        perform(in: id) { [self] in
            defer { forking = nil }
            struct Created: Decodable { let threadId: String }
            let side = try JSONDecoder().decode(Created.self, from: try await client.post("side", ["threadId": id])).threadId
            newborns.append(ThreadInfo(id: side, title: "Side chat", projectId: thread.projectId, projectName: thread.projectName, status: .idle, updatedAt: Date.now.timeIntervalSince1970 * 1000, parentId: id, side: true))
            guard layer == .chat, tiles?.contains(id) == true else { return }
            foldedThreads.remove(id)
            tiled[side] = Chat(id: side, title: "Side chat", projectId: thread.projectId, projectName: thread.projectName, status: .idle, runs: chat(of: id)?.runs, editable: chat(of: id)?.editable == true, items: [], before: nil, thinking: false, background: [], interactions: [])
            place(side, at: .beside(id, settings?.sideChat == "beside" ? .right : .bottom))
        }
    }

    func foldThread(_ id: String) { withAnimation(Motion.small) { if foldedThreads.remove(id) == nil { foldedThreads.insert(id) } } }

    // MARK: Chat

    /// Reads all open chats again and again.
    private func follow(after pause: Duration = .zero) {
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
    private func stopChat() {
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

    private func reloadChat(_ id: String) async {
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

    private func put(_ next: Chat) {
        if next.id == pinnedId { if next != chat { chat = next } } else if next != tiled[next.id] { tiled[next.id] = next }
        missEdit(in: next)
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

    func respond(_ interaction: Interaction, in id: String, _ payload: [String: Any]) {
        perform(in: id) { [self] in
            try await client.post("respond", ["threadId": id, "interactionId": interaction.id, "payload": payload])
            await reloadChat(id)
        }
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
    private func endRenaming() {
        renaming = nil
        if wide { focusRequest += 1 }
    }
    /// Of a thread or a project.
    func name(of id: String) -> String? { info(id)?.title ?? chat(of: id)?.title ?? projects.first { $0.id == id }?.name }
    private func call(_ id: String, _ name: String) {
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
    func showInBB(_ id: String?) {
        perform { [self] in
            BBApp.activate()
            if let id { try await client.post("open", ["threadId": id].merging(reading == id ? ["path": sheets[id]?.path].compactMapValues { $0?.isEmpty == false ? $0 : nil } : [:]) { $1 }) }
            if dictating { endListening() }
            collapse()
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

    // MARK: Shortcuts

    /// Behind the name of what a button does.
    func hint(_ action: Shortcuts.Action) -> String { shortcuts[action].first.map { " (\($0.shown))" } ?? "" }
    /// Keys that worked although another app is in front.
    func press(_ action: Shortcuts.Action) {
        switch action {
        case .open: toggle(); triedKeys = true
        // Without a key to let go of, the same keys end it.
        case .talk: if wide, dictating { toggleDictation() } else { listen() }
        case .nextThread: step(1)
        case .previousThread: step(-1)
        case .next: step(1, active: true)
        case .previous: step(-1, active: true)
        default: onPress?(action)
        }
    }
    /// The first of two keys: the second press of ⌥⌥ was held for them, not for another app.
    func keepOpen() { pressed = false }

    /// `old`: the new keys come in its place.
    func record(_ action: Shortcuts.Action, insteadOf old: Chord?) {
        systemKeys = Keys.system
        recording = Recording(action: action, old: old)
    }
    func stopRecording() { recording = nil }
    func hear(_ heard: KeyRecorder.Heard) {
        guard let now = recording else { return }
        switch heard {
        case .escape: stopRecording()
        case .enter: if now.heard != nil { takeKeys() } else { recording?.verdict = shortcuts.verdict(on: .keys([], "return"), for: now.action) }
        case .delete:
            var next = shortcuts
            if let old = now.old { next.take(old, from: now.action) }
            keep(next)
        case .chord(let chord):
            let verdict = shortcuts.verdict(on: chord, for: now.action, system: systemKeys)
            switch verdict {
            case .free, .onlyWithoutText:
                var next = shortcuts
                next.give(chord, to: now.action, insteadOf: now.old)
                keep(next)
            case .taken: recording = Recording(action: now.action, old: now.old, heard: chord, verdict: verdict)
            case .refused: recording = Recording(action: now.action, old: now.old, verdict: verdict)
            }
        }
    }
    /// The other one may lose them.
    func takeKeys() {
        guard let now = recording, let chord = now.heard else { return }
        var next = shortcuts
        next.give(chord, to: now.action, insteadOf: now.old)
        keep(next)
    }
    func restoreShortcuts() { keep(Shortcuts()) }
    private func keep(_ next: Shortcuts) {
        recording = nil
        guard next != shortcuts else { return }
        let text = next.changes
        (shortcuts, keptKeys) = (next, text)
        onLayout?()
        tellingKeys += 1
        perform { [self] in
            defer { tellingKeys -= 1 }
            do { try await client.post("settings", ["shortcuts": text]) } catch {
                if keptKeys == text { keptKeys = settings?.shortcuts ?? ""; shortcuts = Shortcuts(keptKeys); onLayout?() }
                throw error
            }
        }
    }

    func pick(workspace: Workspace) {
        settling = workspace
        perform { [self] in
            do { try await client.post("settings", ["workspace": workspace.rawValue]) } catch {
                if settling == workspace { settling = nil }
                throw error
            }
        }
    }

    /// `kept`: this is the one it stays at.
    func dim(to step: Int, kept: Bool) {
        let step = min(Self.darkest, max(0, step))
        if darkness != step { dimming = step }
        guard kept, let dimming else { return }
        guard dimming != settings?.darkness else { return self.dimming = nil }
        perform { [self] in
            do { try await client.post("settings", ["darkness": step]) } catch {
                if self.dimming == step { self.dimming = nil }
                throw error
            }
        }
    }

    // MARK: Voice

    /// Some of what was said is not in the words, and the user knows it.
    private var unread: Bool { if case .unread = voiceProblem { true } else { false } }
    func readAgain() { voiceProblem = nil; voice.retry(); onLayout?() }
    private func forgetDictation() {
        voice.forget()
        if unread { voiceProblem = nil }
    }

    /// A new dictation waits until the last words of the one before are sent.
    func toggleDictation() { if dictating { stopDictation() } else if !busy { startDictation() } }

    private func startDictation() {
        permissions.look()
        if permissions[.microphone] == .unasked, snapshot?.voice != nil { return ask(for: .microphone) { [weak self] in self?.startDictation() } }
        voiceProblem = snapshot?.voice == nil ? .noService : permissions[.microphone] == .refused ? .microphoneDenied : nil
        guard voiceProblem == nil else { onLayout?(); return }
        if menu == .thread { closeMenu() }
        let current = words
        dictation = Dictation(desk: desk, prefix: current.isEmpty || current.hasSuffix(" ") || current.hasSuffix("\n") ? current : current + " ", written: current)
        dictating = true
        countdown = 0
        voice.start(snapshot?.sparing == true ? .sparing : .quick)
        dictationTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.dictationTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dictationTimer = timer
    }

    /// Lets go of the microphone; the window stays as it is.
    private func endListening() {
        dictating = false
        if countdown != 0 { countdown = 0 }
        dictationTimer?.invalidate()
        dictationTimer = nil
        voice.stop()
    }

    /// The user is done talking. A folded island shows what is not sent yet, or has nothing left to show.
    func stopDictation() {
        endListening()
        if unread || !trimmed(desk).isEmpty { surface() } else if layer == .live { collapse() }
    }

    private func heard(_ transcript: String, said: TimeInterval) {
        // Words replace only what the dictation itself wrote. An edited or emptied field is left alone.
        guard desk == dictation.desk, words == dictation.written else { return }
        self.said = said
        let next = dictation.prefix + transcript
        guard next != words, !transcript.isEmpty else { return }
        if desk == .chat { replyIsSpoken = true }
        dictation.written = next
        edit(next)
    }

    /// So long nothing may follow an order: "go ahead" may also be the beginning of the next sentence.
    private static let afterOrder: TimeInterval = 1.5
    /// After so long a silence the microphone is closed. Shorter ones happen while thinking.
    private static let asleep: TimeInterval = 60

    private func dictationTick() {
        let silent = voice.quiet
        func count(_ value: Double) { if countdown != value { countdown = value } }
        func passed(_ pause: TimeInterval) -> Double { max(0, min(1, (silent - 0.5) / (pause - 0.5))) }
        // A question that was asked about these very words waits for new ones.
        let answered = desk == .composer && !opening && answeredText == trimmed(.composer)
        guard !busy, !dictation.isEmpty, !answered else {
            count(0)
            // Called by mistake: nobody said anything.
            if silent > 12, !busy { stopDictation(); if files.isEmpty, layer == .composer, !unread, answered || trimmed(.composer).isEmpty { collapse() } }
            return
        }
        if desk == .composer, opening {
            let ready = command != nil && answeredText != trimmed(.composer)
            count(ready && candidates.count == 1 ? passed(Self.afterOrder) : 0)
            if ready, silent > Self.afterOrder { answerRequest(listening: true) } else if silent > Self.asleep { stopDictation() }
            return
        }
        // A pause alone says nothing: people stop to think. Unless they chose otherwise, it takes a word to send.
        guard let pause = ordered ? Self.afterOrder : settings?.autoSend == true ? settings?.autoSendSeconds : nil else {
            count(0)
            if silent > Self.asleep { stopDictation() }
            return
        }
        count(passed(pause))
        if countdown >= 1 { send(confirmed: false) }
    }

    func stop() {
        voice.forget()
        dictationTimer?.invalidate()
        followers.values.forEach { $0.cancel() }
        client.stop()
    }
}

@MainActor
enum BBApp {
    private static let id = "dev.bb.desktop"
    static func activate() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}

@MainActor
enum Sounds {
    enum Cue: String { case sent = "Pop", done = "Glass", attention = "Purr", shot = "Morse" }
    static func play(_ cue: Cue) {
        guard let sound = NSSound(named: cue.rawValue) else { return }
        sound.stop()
        sound.volume = 0.35
        sound.play()
    }
}
