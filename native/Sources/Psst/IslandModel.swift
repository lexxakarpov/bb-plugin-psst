import AppKit
import PsstCore
import SwiftUI

/// `live` is the island listening while it is folded away.
enum Layer: Hashable {
    case collapsed, toast, live, composer, chat, settings
    /// The window, and not the strip at the notch or what drops out of it.
    var isWindow: Bool { self == .composer || self == .chat || self == .settings }
}
/// Where typed and spoken words go. It outlives the window, so a dictation can go on while it is closed.
enum Desk { case composer, chat }
/// `runs`: the model of a thread that is there already. `goings`: what goes on beside its agent, of one kind. `waits`: the messages that wait for it. `which`: a thread was named, and several are called like that. `plus`: what can be added to the text of a desk. `deeds`: what can be done with a thread of the list.
enum MenuKind: Hashable {
    case project, model, runs, goings(Beside), waits, outcome(Outcome), rest, workspace, thread, which, plus(Desk), send(Desk), deeds(String)
    static let modelsWidth: CGFloat = 286
    /// It is about the chat in front.
    var ofChat: Bool { isList || [.runs, .plus(.chat), .send(.chat)].contains(self) }
    /// It is a list about that, and its button has a number.
    var isList: Bool {
        switch self {
        case .goings, .waits, .outcome, .rest: true
        default: false
        }
    }
    /// What else Send can do.
    var ofSending: Bool { if case .send = self { true } else { false } }
    var isPlus: Bool { if case .plus = self { true } else { false } }
    /// It is about a thread of the list.
    var ofThread: Bool { if case .deeds = self { true } else { false } }
}

/// Everything the island shows and does. Views read it and call it, and change nothing in it themselves; the panel and the
/// voice engine feed it. What it does is in IslandModel+….swift, by subject.
@MainActor @Observable
final class IslandModel {
    /// What the island is waiting for, in the order it deserves mention.
    enum Activity { case capturing, reading, makingProject, creating, sending, finding, understanding }

    /// Something chosen by hand, the draft as it was then and what it meant. Words said later win over the choice.
    /// Earlier ones do not, also when the voice service spells them differently the next time.
    struct Pick<Value> {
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
    struct Dictation {
        let desk: Desk, prefix: String
        var written: String
        /// The last reading, and what of it was said to the island.
        var transcript = "", cuts = Cuts()
        var isEmpty: Bool { written.count <= prefix.count }
    }
    /// A message that is being changed. `reply` and `files` stood in the field before, and come back there.
    struct Edit {
        /// One that was sent, by the number bb knows it by, or one that still waits.
        enum What: Equatable { case said(Int), queued(Queued) }
        let what: What, reply: String, files: [Attachment]
        /// The new one is on its way to bb.
        var sent = false
        var seq: Int? { if case .said(let seq) = what { seq } else { nil } }
        var queued: Queued? { if case .queued(let message) = what { message } else { nil } }
        var id: String { queued?.id ?? seq.map(String.init) ?? "" }
    }

    // Data from bb
    var snapshot: Snapshot?
    /// Newer than `snapshot`, but without anything the folded notch shows. It waits until the window is wanted:
    /// the list that is kept ready for that would otherwise be drawn again with every event in bb.
    @ObservationIgnored private var unseen: Snapshot?
    private(set) var connected = false
    var chat: Chat?
    /// The chats a step away in the list, laid out behind the open one. A step only has to show them.
    var beside: [Chat] = []

    // What is on screen
    var layer = Layer.collapsed
    var desk = Desk.composer { didSet { if desk != oldValue { choice = nil; askWhich() } } }
    var toast: Alert?
    /// Where the menu of a thread was asked for, and the row the pointer is on.
    var deedsAt = CGPoint.zero
    @ObservationIgnored var pointedThread: String?
    /// The pointer is in the list. Nothing in it changes its place then.
    @ObservationIgnored var listPointed = false
    var menu: MenuKind? {
        didSet {
            if menu != nil, recording != nil { stopRecording() }
            if case .deeds = oldValue, !listMenuOpen { orderList() }
        }
    }
    /// The part of the settings that is shown, or was the last time.
    var tab = SettingsTab.window { didSet { if tab != oldValue, recording != nil { stopRecording() } } }
    /// The update the settings have been opened for. The next time they show what they showed last.
    @ObservationIgnored var seenUpdate: String?
    /// The keys for everything. While new ones are on their way to bb, the window is ahead of it.
    var shortcuts = Shortcuts()
    /// As bb has them, and whether it is just being told of others.
    @ObservationIgnored var keptKeys = ""
    @ObservationIgnored var tellingKeys = 0
    /// The keys that are being chosen. `heard`: something else has them, and the user has not said yet whether it may lose them.
    struct Recording: Equatable { let action: Shortcuts.Action, old: Chord?; var heard: Chord?, verdict: Shortcuts.Verdict? }
    var recording: Recording? { didSet { if (recording == nil) != (oldValue == nil) { onLayout?() } } }
    @ObservationIgnored var systemKeys: Set<Chord> = []
    /// Another app was there first, or macOS itself.
    var refusedKeys: [Chord] = []
    /// The “@”, the “/” or the “$” in the text that something is looked for, and the row that Enter takes.
    var tagSearch: TagSearch?
    /// The threads that are named in the words, by the desk. The question on screen is about `asking`, and Enter takes `choiceRow`.
    var mentioned: [Desk: [Mention]] = [:]
    var asking: Mention?
    var choiceRow: String?
    /// What the user has answered, until it is certain that this was all of it.
    @ObservationIgnored var choice: Answered?
    var tagRow: String?
    /// The user has gone to that row.
    @ObservationIgnored var rowMoved = false
    /// The skills and commands, by the place the message goes to, and the files bb has found for the last words behind an “@”.
    var commands: [String: [Command]] = [:]
    var foundPaths: (key: String, query: String, paths: [FoundPath])?
    @ObservationIgnored var lookingForFiles: Task<Void, Never>?
    /// Where the sign is whose list the user has closed.
    @ObservationIgnored var plainAt: Int?
    /// The row of the plus that Enter picks. Nil: none yet, and Enter sends.
    var plusRow: Plus?
    /// Writes what the plus offers into the field of a desk.
    @ObservationIgnored var adds: [Desk: @MainActor (Extra) -> Void] = [:]
    /// The thread whose name is being changed, and the name so far.
    var renaming: (id: String, name: String)?
    var busy = false { didSet { if !busy, hurried { hurried = false; understandSoon() } } }
    /// On its way without having been read to the end. Nothing that the window shows about these words changes any more, unless they
    /// stay here after all.
    var hurried = false
    /// What has gone wrong, by the thread it happened in; nil: with the new task.
    var failures: [String?: String] = [:]
    /// The chats that could not be read the last time. That is forgotten as soon as they can.
    @ObservationIgnored var broken: Set<String> = []
    /// Where the user is. What has gone wrong elsewhere waits there.
    var here: String? { desk == .chat ? pinnedId : nil }
    var error: String? { failures[here] }
    /// Bumped whenever the text field should take the keyboard.
    var focusRequest = 0
    /// False when the island opened by itself: whoever is typing elsewhere keeps typing there.
    var takesKeyboard = true
    /// The thread on the chat desk. The folded island keeps showing its name, and ⌥⌥ returns to it.
    var pinnedId: String?
    /// Stand in until bb lists a thread created a moment ago.
    var newborns: [ThreadInfo] = []

    /// The open chats and how they share the window. Folding the window keeps them.
    var tiles: Tiles?
    /// The one in front. It is a moment behind `pinnedId` while the next chat is being read.
    var front: String?
    /// The chats beside the one in front.
    var tiled: [String: Chat] = [:]
    /// The files that are open, by the thread each was opened from.
    var sheets: [String: Sheet] = [:]
    /// The plans that have been opened.
    @ObservationIgnored var unrolled: Set<String> = []
    /// The thread whose file was opened or clicked last. Esc and ⌘W are for the file then.
    var reading: String?
    /// Counts what is opened. Only the last link counts.
    @ObservationIgnored var visits = 0
    /// Layouts that were left for something else, the last one first. Opening one of their threads brings all of it back.
    @ObservationIgnored var shelf: [Tiles] = []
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
    var forking: String?
    /// The chats whose older messages are on their way.
    var digging: Set<String> = []
    /// What has come of the chats in their projects.
    var results: [String: Results] = [:]
    /// When that was looked for, and whether the agent was at work then.
    @ObservationIgnored var resultsLooked: [String: (at: TimeInterval, running: Bool)] = [:]
    /// For how many buttons with a number there is room in the field of a chat.
    var listRoom = 6
    /// A thread on its way to a place in the window, and which one it is.
    var carried: Carried?
    var carriedId: String?
    /// The room that is kept for it, once the window has become wider for that.
    var berth: Berth?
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
    @ObservationIgnored var turned: TimeInterval = 0
    /// Threads whose side chats and helpers the user has folded away in the list, or unfolded although there are many of them.
    var foldedThreads = IslandModel.kept("foldedThreads") { didSet { Self.keep(foldedThreads, "foldedThreads") } }
    var openedThreads = IslandModel.kept("openedThreads") { didSet { Self.keep(openedThreads, "openedThreads") } }
    var foldedProjects = IslandModel.kept("foldedProjects") { didSet { Self.keep(foldedProjects, "foldedProjects") } }
    /// Those that show all of their threads, until the window folds.
    var longProjects: Set<String> = []
    private static func kept(_ key: String) -> Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
    private static func keep(_ ids: Set<String>, _ key: String) { UserDefaults.standard.set(ids.sorted(), forKey: key) }
    /// The threads that are getting another name from bb.
    var retitling: Set<String> = []
    /// What the user has just chosen for the rows, until bb tells it, too.
    var settlingButtons: [Deed]?
    /// Pinned or let go here just now: when bb tells of it, the thread goes to its place, also under the pointer.
    @ObservationIgnored var repinned: (id: String, pinned: Bool)?

    /// The sidebar is out. Without one in the settings it never is.
    var sidebarOut = false
    /// So the user has left it, and so the next window has it.
    @ObservationIgnored var sidebarKept = UserDefaults.standard.object(forKey: "sidebarOut") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sidebarKept, forKey: "sidebarOut") }
    }

    // Drafts. Collapsing the island keeps them.
    var draft = ""
    var reply = ""
    var draftFiles: [Attachment] = []
    var replyFiles: [Attachment] = []
    /// What the model made of the draft, and the exact draft it read.
    var route: Route?
    var routing = false
    var finding = false
    var routerProblem: String?
    var foundIds: [String] = []
    /// What the island asks back: which thread, what to call a project, what to do in it.
    var question: String?
    /// Said in passing beside the notch, and gone after a moment. `undo`: the archived threads that can come back.
    var remark: (text: String, undo: [String])?
    /// Archived from here. Until bb has done it, too, its list still has them.
    var leaving: Set<String> = []
    /// The user said the words are a task after all.
    var insistsOnTask = false
    var pickedProject: Pick<String>?
    var pickedModel: Pick<Model>?
    var pickedEffort: String?
    /// The thread that the next one is going to stand below.
    var parent: Parent?
    var reportsKept = UserDefaults.standard.object(forKey: "subthreadReports") as? Bool ?? true
    /// Another thread whose files the next one works in, and the last one that was offered.
    var joined: Joined?
    var joinable: Joined?
    /// The machine that was chosen for each project.
    var machinePicks = UserDefaults.standard.dictionary(forKey: "machines") as? [String: String] ?? [:] { didSet { UserDefaults.standard.set(machinePicks, forKey: "machines") } }
    /// What the user has chosen for a thread, until bb tells it, too, and those who tell bb.
    var switching: [String: Chat.Runs] = [:]
    @ObservationIgnored var switches: [String: Task<Bool, Never>] = [:]
    /// What the agent of a thread may do from now on. bb hears of it with the next message.
    var allowing: [String: Mode] = [:]
    /// How fast it goes on, told in the same way.
    var speeding: [String: String] = [:]
    var capturing = 0
    /// Files on their way in, and those of them that take a while.
    var arriving = 0
    var slow = 0
    var makingProject = false
    var screenDenied = false
    let permissions = Permissions()

    // The first steps
    var welcoming = UserDefaults.standard.string(forKey: "welcome") != "done"
    /// The keys that open the window have been tried out meanwhile.
    var triedKeys = false

    // Voice
    var dictating = false
    var voiceProblem: Voice.Problem?
    /// 0...1 while the pause after "send it" is running out.
    var countdown: Double = 0

    @ObservationIgnored var onLayout: (() -> Void)?
    @ObservationIgnored let client: Client
    @ObservationIgnored let voice = Voice()
    @ObservationIgnored var routedDraft = ""
    @ObservationIgnored var routedReply = ""
    @ObservationIgnored var replyRoute: Route?
    @ObservationIgnored var replyIsSpoken = false
    /// The thread `reply` is for, and what was written to others and not sent.
    @ObservationIgnored var addressee: String?
    @ObservationIgnored var unsent: [String: (reply: String, files: [Attachment])] = [:]
    /// The messages that are being changed, by their thread.
    var edits: [String: Edit] = [:] { didSet { hold() } }
    /// What keeps those of them that wait from going meanwhile, by the message.
    @ObservationIgnored var holds: [String: Task<Void, Never>] = [:]
    /// The waiting messages something is being done with right now, and the order of a queue bb is just being told.
    var handled: Set<String> = []
    @ObservationIgnored var ordering: [String: [String]] = [:]
    @ObservationIgnored var routeTask: Task<Void, Never>?
    @ObservationIgnored var dictation = Dictation(desk: .composer, prefix: "", written: "")
    /// When the last of the words on screen was said or typed.
    @ObservationIgnored var said: TimeInterval = 0
    /// When the last answer went out.
    @ObservationIgnored var sent: TimeInterval = 0
    /// When the last thread was archived from here.
    @ObservationIgnored var archived: TimeInterval = 0
    /// The words the last question was about, so that it is asked once.
    @ObservationIgnored var answeredText = ""
    /// How many of the screenshots asked for in the words were already taken.
    @ObservationIgnored var screensTaken: [Desk: Int] = [:]
    @ObservationIgnored let media: MediaStore
    @ObservationIgnored var dictationTimer: Timer?
    @ObservationIgnored var toastTask: Task<Void, Never>?
    @ObservationIgnored var followers: [String: Task<Void, Never>] = [:]
    /// The pauses between their readings.
    @ObservationIgnored var naps: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var lookout: Task<Void, Never>?
    @ObservationIgnored var glance: Glance?
    @ObservationIgnored var preparing: Task<Void, Never>?
    /// A layer is about to be needed: it can be laid out before it is shown.
    @ObservationIgnored var onPreview: ((Layer) -> Void)?
    /// The window will probably be wanted, and it is wanted.
    @ObservationIgnored var onHint: (() -> Void)?
    @ObservationIgnored var onAsk: (() -> Void)?
    /// What only the window can do.
    @ObservationIgnored var onPress: ((Shortcuts.Action) -> Void)?
    /// The chat that is laid out unseen, ready to be shown.
    @ObservationIgnored var ready: Chat?
    /// A thread on its way in.
    @ObservationIgnored var entering: Task<Void, Never>?
    /// The way to the next thread. Steps are taken one after another.
    @ObservationIgnored var stepping: Task<Void, Never>?
    @ObservationIgnored var remarking: Task<Void, Never>?
    /// The list still shows a thread that is gone from bb, for as long as it takes to see it go.
    @ObservationIgnored private var parting: Task<Void, Never>?
    /// The window is open because of a press that is not over yet.
    @ObservationIgnored var pressed = false { didSet { if pressed != oldValue { onLayout?() } } }
    /// The window changes its shape. What is not urgent waits until it is done.
    @ObservationIgnored var moving = false { didSet { media.moving = moving } }
    @ObservationIgnored private var lastAlert: Int?

    /// The window closes, and another app comes to the front.
    @ObservationIgnored var onLeave: (() -> Void)?
    /// The window chooses files with what the Mac has for that.
    @ObservationIgnored var onChoose: (() -> Void)?
    @ObservationIgnored var onChooseFolder: (() -> Void)?
    @ObservationIgnored var onAddFolder: (() -> Void)?
    /// Shows a picture over all of the window, or with nil no longer.
    @ObservationIgnored var onView: ((Viewing?) -> Void)?
    @ObservationIgnored var viewing = false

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
    /// Signs in one tone stand in the place of the coloured dots, and nothing else is told by a colour alone.
    var monochrome: Bool { settings?.monochrome == true }
    func ink(_ status: ThreadStatus) -> Color { monochrome && status != .idle ? Ink.text : Ink.status(status) }
    /// How dark the glass is, in steps up to `darkest`. While it is being chosen, the window is ahead of bb.
    var darkness: Int { dimming ?? settings?.darkness ?? 5 }
    static let darkest = 10
    var dimming: Int?
    /// Where the next thread works. It stays as it was chosen last, here or in bb.
    var workspace: Workspace { settling ?? settings?.workspace ?? .folder }
    var settling: Workspace?
    /// What the agent of the next thread may do by itself, as in bb's composer: what was chosen last, or else what bb last
    /// used in the project.
    var mode: Mode? {
        let chosen = settlingMode ?? settings.flatMap { Mode(rawValue: $0.permissionMode) }
        return Mode.fitting(chosen ?? (wantsProject ? nil : project?.mode), modes)
    }
    var modes: [Mode] { model.flatMap { model in home.flatMap { model.modes[$0] } } ?? [] }
    var settlingMode: Mode?
    /// How fast the next thread is: as chosen last for this provider, or else as the last thread of the project was, if it had
    /// the same one. Nil: nobody knows what there is.
    var tier: String? {
        guard let model else { return nil }
        let last = wantsProject ? nil : project?.speed, its = last?.providerId == model.providerId ? last?.tier : nil
        return Tier.fitting(settlingTiers[model.providerId] ?? snapshot?.tiers[model.providerId] ?? its, tiers)
    }
    var tiers: [Tier]? { model.flatMap { model in home.flatMap { model.tiers[$0] } } }
    var settlingTiers: [String: String] = [:]
    /// The word for it. Nil: the usual speed, of which nothing is said.
    var speed: String? { tiers?.first { $0.id == tier }?.label }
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
    /// The threads below this one that are at work or wait for an answer. Side chats are not among them.
    func atWork(below id: String) -> [ThreadInfo] { threads.filter { $0.parentId == id && !$0.side && [.running, .needs].contains($0.status) } }
    /// What goes on beside the agent of the chat in front: the threads below it, and its own work in the background.
    var goings: [Going] { chat.map { atWork(below: $0.id).map { Going($0) } + $0.background.map { Going($0) } } ?? [] }
    /// What there is to show of an open thread.
    func chat(of id: String) -> Chat? { chat?.id == id ? chat : tiled[id] ?? beside.first { $0.id == id } }
    /// The window is shared.
    var several: Bool { (tiles?.ids.count ?? 0) > 1 }
    var limits: [Limits] { snapshot?.limits ?? [] }
    /// Enter reaches an agent at work at once. Otherwise its message waits for it, and ⌘Enter does the other thing.
    var steers: Bool { snapshot?.steers ?? true }
    var update: Update? { snapshot?.update }
    var wide: Bool { layer.isWindow }
    /// The steps from thread to thread are meant for the window: it has the keyboard, or is about to.
    var takesArrows: Bool { wide ? takesKeyboard : pressed || entering != nil }
    /// A thread below another one belongs to the project of that one, whatever its words are about.
    var project: Project? {
        let id = pickedProject?.value ?? taggedProject ?? parent?.projectId ?? route?.projectId
        return projects.first { $0.id == id } ?? projects.first(where: \.personal) ?? projects.first
    }
    /// The words ask for a project that does not exist yet. It is made when the task is sent.
    var wantsProject: Bool { pickedProject == nil && parent == nil && !opening && (route?.newProject != nil || route?.newProjectWords != nil) }
    /// The first project tagged in the task is where it belongs, unless the user has chosen another one or asks for a new one.
    private var taggedProject: String? { Tags.projects(in: draft).first { id in projects.contains { $0.id == id } } }
    var projectIsTagged: Bool { pickedProject == nil && !wantsProject && taggedProject != nil }
    var projectTitle: String { wantsProject ? route?.newProject ?? "New project" : project?.label ?? "Project" }
    /// The menu on screen. A question waits behind any other.
    var shownMenu: MenuKind? { menu ?? (isAsking ? .which : nil) }
    /// The words ask for an existing thread instead of describing a new task. For a subthread they never do.
    var opening: Bool { route?.action == .open && !insistsOnTask && parent == nil }
    var candidates: [ThreadInfo] { foundIds.compactMap { id in threads.first { $0.id == id } } }
    /// The list on screen. While a thread is being looked for its rows are numbered, so a number is always an answer.
    var listed: [ThreadInfo] { opening && !candidates.isEmpty ? candidates : threads }
    /// The same as it is drawn: one below the other, whatever belongs to what.
    var found: [ThreadLines.Section] {
        listed.isEmpty ? [] : [.init(id: nil, rows: listed.map { .init(id: $0.id, depth: 0, below: 0, under: []) })]
    }
    var projectIsHeard: Bool { wantsProject || pickedProject == nil && taggedProject == nil && parent == nil && route?.projectId != nil }
    var model: Model? {
        let there = modelsThere
        if let pickedModel, there.contains(where: { $0.key == pickedModel.value.key }) { return pickedModel.value }
        // One that was said is never changed for another: if it is not on that machine, bb says so.
        if let route, let heard = models.first(where: { $0.providerId == route.providerId && $0.id == route.model }) { return heard }
        if let last = there.first(where: { $0.providerId == project?.providerId && $0.id == project?.model }) { return last }
        // The one used last is not on the machine that was chosen.
        return severalMachines ? there.first(where: \.isDefault) ?? there.first : nil
    }
    /// What works in the open chat: "Opus 5.6", "Extra High".
    func runs(of id: String) -> (model: String, effort: String?, speed: String?)? {
        next(of: id).map { runs in (known(runs)?.name ?? runs.model, runs.effort, tiers(of: id)?.first { $0.id == tier(of: id) }?.label) }
    }
    func next(of id: String) -> Chat.Runs? { switching[id] ?? chat(of: id)?.runs }
    func known(_ runs: Chat.Runs) -> Model? { models.first { $0.providerId == runs.providerId && $0.id == runs.model } }
    /// How fast an open thread can go on. Nil: nobody knows.
    func tiers(of id: String) -> [Tier]? {
        guard let chat = chat(of: id), let runs = next(of: id) else { return nil }
        // Of a model that bb offers nowhere any more only the chat itself tells.
        return chat.hostId.flatMap { known(runs)?.tiers[$0] } ?? (runs.model == chat.runs?.model ? chat.tiers : nil)
    }
    func tier(of id: String) -> String? { Tier.fitting(speeding[id] ?? chat(of: id)?.tier, tiers(of: id)) }
    /// What the chat in front goes on with, and what it could go on with instead: its provider stays.
    var ahead: (model: Model?, effort: String?, others: [Model], mode: Mode?, modes: [Mode])? {
        guard desk == .chat, let id = pinnedId, let runs = next(of: id) else { return nil }
        let chat = chat(of: id), modes = chat?.modes ?? []
        return (known(runs), runs.effort, models(on: chat?.hostId).filter { $0.providerId == runs.providerId && !$0.isAlias }, (allowing[id] ?? chat?.mode).flatMap { Mode.fitting($0, modes) }, modes)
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
    /// What else Send can do with the message, for whoever holds it.
    enum OtherWay { case to(Way), openInBB }
    var otherWay: OtherWay? {
        guard canSend, !dictating else { return nil }
        if desk == .chat { return working && editing == nil ? .to(steers ? .queue : .steer) : nil }
        return opening ? nil : .openInBB
    }
    var attention: Int { Self.count(.needs, in: threads) }
    var runningCount: Int { Self.count(.running, in: threads) }
    private static func count(_ status: ThreadStatus, in threads: [ThreadInfo]) -> Int { threads.count { $0.status == status && $0.standsAlone } }
    var pinned: ThreadInfo? { pinnedId.flatMap(info) }
    var activity: Activity? {
        if capturing > 0 { return .capturing }
        if slow > 0 { return .reading }
        if makingProject { return .makingProject }
        if busy { return !understood && !hurried || !voice.settled ? .understanding : desk == .chat ? .sending : opening ? .finding : .creating }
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
            withAnimation(wide && (layer != .chat || aside > 0) && !moving ? Motion.small : nil) { take(next) }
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
    func catchUp() {
        let late = parting != nil
        parting?.cancel()
        parting = nil
        // In an open window only the order is still to come.
        if let unseen, late || !keepsOrder { take(unseen) }
    }
    func take(_ next: Snapshot) {
        let had = hasSidebar, shown = Outcome.allCases.map(shows), read = reads
        var now = next
        let moves = repinned.map { one in next.threads.contains { $0.id == one.id && $0.pinned == one.pinned } } ?? false
        if moves { repinned = nil }
        if !keepsOrder || moves && next.settings.sortOrder != "stable" { now.list = next.fresh }
        let info = Dictionary(uniqueKeysWithValues: next.threads.map { ($0.id, $0) })
        now.threads = now.list.ids.compactMap { info[$0] }
        (snapshot, unseen) = (now, now.list.sections == next.fresh.sections ? nil : next)
        if dimming == next.settings.darkness { dimming = nil }
        if settling == next.settings.workspace { settling = nil }
        if settlingMode?.rawValue == next.settings.permissionMode { settlingMode = nil }
        if !settlingTiers.isEmpty { settlingTiers = settlingTiers.filter { next.tiers[$0.key] != $0.value } }
        if tellingKeys == 0, next.settings.shortcuts != keptKeys { keptKeys = next.settings.shortcuts; shortcuts = Shortcuts(keptKeys) }
        if !leaving.isEmpty { leaving.formIntersection(next.threads.map(\.id)) }
        if let settlingButtons, Deed.text(settlingButtons) == Deed.text(Deed.buttons(next.settings.buttons)) { self.settlingButtons = nil }
        if case .deeds(let id) = menu, info[id] == nil { menu = nil }
        if read != reads { if reads { understandSoon() } else { forgetReading() } }
        // Switched on or off, it comes and goes before the user's eyes.
        if had != hasSidebar { settleSidebar() }
        if shown != Outcome.allCases.map(shows), let pinnedId { readResults(of: pinnedId, fresh: false) }
    }
    /// In the stable order the rows of the sidebar stay where they are until the window opens again: with every event in bb
    /// another thread is the most pressing one, and the dots tell the news. In the other one they stay as long as the pointer is
    /// among them, so that nobody hits a row that has just come there.
    private var keepsOrder: Bool { wide && hasSidebar && (settings?.sortOrder == "stable" || listPointed || listMenuOpen) }
    private var listMenuOpen: Bool { menu?.ofThread == true }
    /// The pointer has come to the list, or has left it.
    func pointAtList(_ on: Bool) {
        guard listPointed != on else { return }
        listPointed = on
        if !on { orderList() }
    }
    /// Nobody is at the list any more, so it may follow what has happened meanwhile.
    private func orderList() { if wide, !keepsOrder { withAnimation(Motion.small) { catchUp() } } }
    /// The open thread was archived or deleted. Its chat folds back into the list, and there its row goes, too.
    func letGo() {
        openComposer(keyboard: takesKeyboard)
        parting = Task {
            // First the chat is out of the way: putting it away costs frames.
            repeat { do { try await Task.sleep(for: .milliseconds(50)) } catch { return } } while moving
            withAnimation(Motion.small) { catchUp() }
        }
    }
}

@MainActor
enum BBApp {
    private static let id = "dev.bb.desktop"
    /// Brings it to the front. Returns in how many seconds it listens at the latest: it may have to start first. Nil: it is not
    /// on this Mac. bb also runs without it, in a browser.
    static func activate() -> Int? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let patience = NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty ? 15 : 2
        // In front of all others: that is what the user has asked for.
        let how = NSWorkspace.OpenConfiguration()
        how.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: how)
        return patience
    }
    static func browse(_ url: URL) { NSWorkspace.shared.open(url) }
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
