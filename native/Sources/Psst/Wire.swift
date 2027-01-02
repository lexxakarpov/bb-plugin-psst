import Foundation
import PsstCore

// Mirrors core/threads.ts, core/arrange.ts and core/limits.ts of the plugin Quiet Sidebar, and here lib/state.ts, lib/background.ts, lib/queue.ts, lib/results.ts, lib/chat.ts, lib/steps.ts, lib/parts.ts, lib/route-prompt.ts and lib/asks.ts.

enum ThreadStatus: String, Decodable {
    case needs, failed, running, done, idle
    /// Nil: it still works or waits for an answer, and will be news by itself.
    var unread: Bool? {
        switch self {
        case .done, .failed: true
        case .idle: false
        case .needs, .running: nil
        }
    }
}

struct Snapshot: Decodable {
    struct Settings: Decodable, Equatable {
        /// Somebody reads the words, and whether Enter waits for that.
        var smartReading: Bool, sendAtOnce: Bool
        var shortcuts: String, autoSend: Bool, autoSendSeconds: Double, readAfterSeconds: Double, sidebar: Bool, sideChat: String, showChanges: Bool, showPullRequest: Bool, widen: Bool, workspace: Workspace, permissionMode: String, allAlerts: Bool, groupByProject: Bool, sortOrder: String, buttons: String, projectsFolder: String, darkness: Int, liveEyes: Bool, monochrome: Bool, sounds: Bool
    }
    let revision: Int
    let settings: Settings
    /// The voice service of bb that reads the dictation; nil: there is none.
    let voice: String?
    /// That service counts what it is asked.
    let sparing: Bool
    /// Enter reaches an agent at work at once, as set in bb. False: the message waits for it.
    let steers: Bool
    /// How much of their limits the accounts have spent. Empty: nobody knows.
    let limits: [Limits]
    /// A new version of Psst that bb can install; nil: there is none.
    let update: Update?
    /// bb runs on this Mac, so its folders can be chosen here.
    let here: Bool
    let projects: [Project]
    let models: [Model]
    /// Where the agents can work, the machine of bb first.
    let machines: [Machine]
    /// The speed chosen last for new threads, by provider.
    var tiers: [String: String] = [:]
    /// What the plus offers to write into a message, by provider.
    let extras: [String: [Extra]]
    var threads: [ThreadInfo]
    /// The automations that go on in one of them.
    let automations: [Automation]
    /// Them as the window shows them, and as it will show them the next time it opens.
    var list: ThreadLines, fresh: ThreadLines
    let alerts: [Alert]
}

/// Where a new thread works: in the folder of its project, or in a copy of its own on a new branch.
enum Workspace: String, Decodable, CaseIterable { case folder, worktree }

/// The list of threads, ready to be drawn: Quiet Sidebar has sorted it, for bb and for the island alike.
struct ThreadLines: Decodable {
    typealias Section = ListSection
    typealias Row = ListRow
    var sections: [Section]
    /// Handed back with the next question, it keeps everything where it is.
    let order: [String]
    var ids: [String] { sections.flatMap { $0.rows.map(\.id) } }
}

/// Words for a message that the plus offers.
struct Extra: Decodable, Equatable {
    struct Word: Decodable, Equatable { let trigger: String, name: String }
    let kind: Plus
    /// The sign behind which the list of skills opens, where the caret is. All else begins the message.
    let text: String
    /// What begins it is a command, and not mere words.
    let command: Word?
}

struct Update: Decodable, Equatable {
    let version: String
    /// bb is at it. When it is done, it ends this app and builds the new one.
    let busy: Bool
    /// Why the last attempt came to nothing.
    let problem: String?
}

struct Limits: Decodable, Identifiable, Equatable {
    enum Provider: String, Decodable { case claude, codex }
    /// `used` goes from 0 to 1.
    struct Window: Decodable, Identifiable, Equatable {
        let label: String, used: Double, resetsAt: Double?
        var id: String { label }
    }
    let provider: Provider, windows: [Window]
    var id: String { provider.rawValue }
}

/// Where agents work. `kind`: nil if it has not told yet. `isOn`: it is connected, so a thread can begin there.
struct Machine: Decodable, Identifiable, Equatable {
    let id: String, name: String, kind: String?, isOn: Bool
    var symbol: String { Machines.signs[kind ?? "desktop"] ?? "desktopcomputer" }
    /// “Anna’s MacBook Pro” is the “MacBook Pro”.
    private var bare: String { name.replacing(#/^\S+[’']s\s+(?=\S)/#, with: "") }
    /// Where there is little room, and no other one is called the same. Of one that is away this is what matters.
    func short(among all: [Machine]) -> String { !isOn ? Machines.off : all.contains { $0.id != id && $0.bare == bare } ? name : bare }
    /// And whether a thread would have to wait for it.
    var label: String { isOn ? name : "\(name) · \(Machines.off.lowercased())" }
}

/// An automation that goes on in a thread. `nextRunAt`: nil while it is paused.
struct Automation: Decodable, Identifiable, Equatable { let threadId: String, id: String, projectId: String, name: String, enabled: Bool, nextRunAt: Double? }

struct Project: Decodable, Identifiable, Equatable {
    /// A folder of it. `repo`: Git keeps it, so a thread can work in a copy of its own.
    struct Place: Decodable, Equatable { let hostId: String, repo: Bool }
    let id: String, name: String, personal: Bool, repo: Bool, hostId: String?, providerId: String?, model: String?, effort: String?, mode: Mode?
    /// The speed last used there, and with whom: another provider has its own.
    struct Speed: Decodable, Equatable { let providerId: String, tier: String }
    var speed: Speed?
    /// Its folders on all machines, the one first that bb takes by itself.
    var places: [Place]?
    var label: String { personal ? "No project" : name }
}

struct Model: Decodable, Equatable {
    /// Two providers may offer a model under the same id.
    var key: String { providerId + "/" + id }
    /// "Opus alias" only repeats a real version.
    var isAlias: Bool { name.lowercased().hasSuffix(" alias") }
    let providerId: String, providerName: String, id: String, name: String, isDefault: Bool, efforts: [String], defaultEffort: String?
    /// The machines that have it.
    let hosts: [String]
    /// What its agent may be allowed to do on each of them.
    let modes: [String: [Mode]]
    /// How fast it can be on each of them, beside the usual speed.
    var tiers: [String: [Tier]] = [:]
    /// What a thread goes on with. It keeps its effort if this model has one like that.
    func runs(like old: Chat.Runs, effort: String?) -> Chat.Runs {
        Chat.Runs(providerId: providerId, model: id, effort: [effort, old.effort, defaultEffort].compactMap { $0 }.first(where: efforts.contains))
    }
}

/// What the routing model understood from the words so far.
struct Route: Decodable, Equatable {
    /// `new`: said in a chat, and nothing but that. The field for a new thread is wanted.
    enum Action: String, Decodable { case none, send, cancel, open, new }
    let projectId: String?, projectWords: String?
    /// A project to make first. Words without a name: the name has not been said yet.
    let newProject: String?, newProjectWords: String?
    let providerId: String?, model: String?, modelWords: String?
    let effort: String?, action: Action, actionWords: String?, threadWords: String?
    /// In a chat: the words that ask to go on with the model or the effort above.
    let switchWords: String?
    /// The threads that the words name.
    struct Named: Decodable, Equatable { let name: String, words: String }
    let mentions: [Named]
    /// The answer to the question which thread is meant: its number, 0 for none of them, and the words that gave it.
    let pick: Int?, pickWords: String?
    let screens: Int, screenWords: String?

    /// The words ask something of the island itself.
    var isOrder: Bool { action != .none || switchWords != nil }
    /// Which project and which model the words mean, however they were spelled.
    var projectMeant: String? { newProject ?? newProjectWords ?? projectId }
    var modelMeant: String? { model.map { (providerId ?? "") + "/" + $0 } }
}

struct Answer<Value: Decodable>: Decodable { let value: Value?, by: String?, reason: String? }

struct ThreadInfo: Decodable, Identifiable, Equatable {
    let id: String
    var title: String
    let projectId: String, projectName: String, status: ThreadStatus, updatedAt: Double
    /// The thread it stands below in the list.
    let parentId: String?
    /// A side chat: it knows what was said in the thread above it, and says nothing there.
    let side: Bool
    /// Something goes on in it beside its agent: a watcher, a long command, a helper. Its status says nothing of that.
    var background = false
    var pinned = false
    /// The branch of the copy of the project it works in. Nil: it works in the project itself.
    var worktree: String?
    /// The thread it has come from.
    var origin: Origin?
    /// The files it works in, where another thread can join it. `isCopy`: a copy of the project, and not its folder.
    struct Files: Decodable, Equatable { let id: String, hostId: String, name: String?, isCopy: Bool }
    var files: Files?
    /// The thread above it hears nothing of it.
    var unlinked = false
    /// The helpers of an agent report to it, and matter only when they are stuck.
    var standsAlone: Bool { parentId == nil || side || unlinked || status == .needs }
    var projectLabel: String { projectName == "Personal" ? "No project" : projectName }
}

struct Alert: Decodable, Identifiable, Equatable {
    enum Kind: String, Decodable { case done, failed, needs }
    let id: Int, threadId: String, title: String, kind: Kind, summary: String
}

struct ChatItem: Decodable, Identifiable, Equatable {
    enum Role: String, Decodable { case user, assistant, work, error }
    /// For work: the name of a group of steps. Empty: the steps are shown as they are.
    let id: String, role: Role, text: String, parts: [ChatPart], steps: [Step], note: String, pending: Bool
    /// Nil: the user has written it.
    var from: Sender?
    /// The number bb knows it by, if the user can still change it.
    var edit: Int?
    /// What was picked for it from a list.
    var marks: [Picked]?
    /// It came while the agent was at work, and bb cannot take an agent back to the middle of its turn.
    var midway: Bool?
    var own: Bool { role == .user && from == nil }
}

/// Another thread that has written into this one, or bb itself with news of one.
struct Sender: Decodable, Equatable {
    enum Event: String, Decodable { case message, done, failed, stopped, needs, note }
    let threadId: String?, title: String, event: Event
    var word: String {
        switch event {
        case .message, .note: ""
        case .done: "finished"
        case .failed: "failed"
        case .stopped: "was stopped"
        case .needs: "needs an answer"
        }
    }
}

/// One thing the agent did, worded as in bb. `more` asks for what came out of it.
struct Step: Decodable, Identifiable, Equatable {
    let id: String, icon: String, verb: String, subject: String, note: String, pending: Bool, more: String?
}

struct StepDetail: Decodable, Equatable {
    /// `input`: what a tool was called with.
    let command: String, input: String, output: String, diff: Bool, parts: [ChatPart]
    var items: [ChatItem]
    var printed: Bool { !(command.isEmpty && input.isEmpty && output.isEmpty) }
    var isEmpty: Bool { !printed && parts.isEmpty && items.isEmpty }
}

/// A stretch of a message: Markdown, a picture, an inline-vis page, or a file that was sent with it.
struct ChatPart: Decodable, Equatable {
    enum Kind: String, Decodable { case text, image, page, file }
    let kind: Kind
    let text: String?, source: String?, path: String?, alt: String?, html: String?, height: Double?, seq: Int?
    /// Another one when the picture has changed.
    var mark: String?
    /// What the file is called, and how large it is in bytes.
    var name: String?, size: Int?
    /// Where a click on the picture leads, if not to the picture itself.
    var link: String?
    init(_ text: String) { (kind, self.text, source, path, alt, html, height, seq) = (.text, text, nil, nil, nil, nil, nil, nil) }
    /// A page for a browser, and not a Markdown file.
    var isWeb: Bool { kind == .page && !["md", "markdown"].contains(((path ?? "") as NSString).pathExtension.lowercased()) }
}

/// Can be megabytes long, so it is told from others by a mark made once.
struct PageContent: Decodable, Hashable {
    /// `base`: the address bb has for it. `path`: where it is, and `here`: on this Mac. Nil: it stands in the message itself.
    let markdown: Bool, content: String, base: String?, path: String?, here: Bool
    let mark: Int
    private enum Key: CodingKey { case markdown, content, base, path, here }
    init(markdown: Bool, content: String, base: String?, path: String? = nil, here: Bool = false) {
        self.markdown = markdown; self.content = content; self.base = base; self.path = path; self.here = here
        var hasher = Hasher()
        hasher.combine(markdown); hasher.combine(content); hasher.combine(base)
        mark = hasher.finalize()
    }
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        self.init(markdown: try box.decode(Bool.self, forKey: .markdown), content: try box.decode(String.self, forKey: .content),
                  base: try box.decodeIfPresent(String.self, forKey: .base), path: try box.decodeIfPresent(String.self, forKey: .path),
                  here: try box.decodeIfPresent(Bool.self, forKey: .here) ?? false)
    }
    /// What it calls itself.
    var title: String? {
        guard let found = content.range(of: "(?is)<title[^>]*>.*?</title>", options: .regularExpression) else { return nil }
        let words = content[found].replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? nil : words
    }
    static func == (a: Self, b: Self) -> Bool { a.mark == b.mark }
    func hash(into hasher: inout Hasher) { hasher.combine(mark) }
}

struct Choice: Decodable, Identifiable, Equatable { let id: String, label: String, note: String }

struct Question: Decodable, Identifiable, Equatable {
    let id: String, text: String, choices: [Choice]
    /// `several`: more than one choice can be true. `open`: words of one's own are an answer, too.
    let several: Bool, optional: Bool, open: Bool
}

/// What an agent wants from the user.
struct Ask: Decodable, Identifiable, Equatable {
    /// `elsewhere`: only bb can show it.
    enum Kind: String, Decodable { case permission, plan, questions, secrets, elsewhere }
    /// `about`: what there is to know before deciding. `detail`: the command, the files, or whatever else it comes down to.
    let id: String, kind: Kind, title: String, about: String, detail: String, plan: String
    /// `partial`: there is more to it than is shown here.
    let choices: [Choice], questions: [Question], dismissible: Bool, partial: Bool
    /// A plan that takes more than the window has room for is read beside the chat.
    var long: Bool {
        guard kind == .plan else { return false }
        return plan.utf8.count > 6000 || plan.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + 1 + $1.count / 90 } > 26
    }
}

/// Something that goes on in a thread beside its agent, and often long after the agent has finished its turn.
struct Background: Decodable, Identifiable, Equatable {
    let id: String, kind: Beside, title: String, startedAt: Double, stoppable: Bool
    /// How long it has been going on.
    func age(at now: Date) -> String {
        let seconds = Int(max(0, now.timeIntervalSince1970 - startedAt / 1000)), minutes = seconds / 60, hours = minutes / 60
        return minutes < 1 ? "\(seconds)s" : hours < 1 ? "\(minutes)m" : hours < 24 ? "\(hours)h \(minutes % 60)m" : "\(hours / 24)d \(hours % 24)h"
    }
}

/// A message bb keeps until the agent can take it.
struct Queued: Decodable, Identifiable, Equatable {
    /// Words with a moment in them. `counts`: and how long it is until then.
    struct Timed: Decodable, Equatable {
        let text: String, at: Double?, after: String
        var counts: Bool?
        func words(at now: Date) -> String {
            guard let at else { return text }
            let time = Date(timeIntervalSince1970: at / 1000)
            return [text, Moment.name(time, seen: now), after, counts == true ? Moment.left(until: time, seen: now).map { "· in \($0)" } ?? "" : ""].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
    enum Way: String, Decodable { case now, ready }
    let id: String, title: Timed
    /// The words as they were written. Nil: they cannot be changed.
    let text: String?
    /// What was picked for it from a list.
    var marks: [Picked]?
    let files: [ChatPart]
    /// The thread that has written it. Nil: the user has.
    let from: String?
    /// Why it is still here, if it is not just its turn.
    let waits: Timed?, failed: Bool
    /// `ready`: as soon as the agent is up. Nil: it cannot go now.
    let sends: Way?
    let moves: Bool
    /// It goes together with the next one.
    let joined: Bool
    /// It is on its way.
    let going: Bool
    let updatedAt: Double
}

struct Chat: Decodable, Equatable {
    /// What the next turn runs on.
    struct Runs: Decodable, Equatable { let providerId: String, model: String, effort: String? }
    let id: String
    var title: String
    let projectId: String, projectName: String, status: ThreadStatus, runs: Runs?
    /// What its agent may do by itself, and what it could be allowed to.
    let mode: Mode?, modes: [Mode]
    /// How fast it is, and how fast it could be. `tiers`: nil if nobody knows.
    var tier: String?, tiers: [Tier]?
    /// The machine it works on.
    var hostId: String?
    /// How full the head of its agent is. Nil: its provider has not said.
    var context: ContextUse?
    /// Its agent can go back to an earlier message.
    let editable: Bool
    var items: [ChatItem]
    /// Where the messages before these are. Nil: these are all.
    var before: PageBefore?
    let thinking: Bool, background: [Background], asks: [Ask]
    /// The messages that wait for its agent, in the order they go.
    var queue: [Queued] = []

    /// The same chat read again. bb tells only its last part, and what was read of it further back stays.
    func following(_ old: Chat?) -> Chat {
        guard let old, old.id == id else { return self }
        let known = Dictionary(old.items.enumerated().map { ($1.id, $0) }) { first, _ in first }
        for (at, item) in items.enumerated() {
            guard let then = known[item.id] else { continue }
            guard then > at else { return self }
            var whole = self
            whole.items = Array(old.items[..<then] + items[at...])
            whole.before = old.before
            return whole
        }
        return self
    }
}
/// What has come of a chat in its project.
struct Results: Decodable, Equatable {
    let changes: Changes?, pulls: [PullRequest]
}
/// The files that have changed: those that are not committed, or else what the branch has of its own.
struct Changes: Decodable, Equatable {
    struct File: Decodable, Identifiable, Equatable {
        let path: String, name: String, folder: String, added: Int, removed: Int, status: String
        var id: String { path }
    }
    /// `more`: that there are more than are told.
    let about: String, count: Int, files: [File], more: String?
}
struct PullRequest: Decodable, Identifiable, Equatable {
    /// `says`: how it stands. `failed`: nothing goes on with it before somebody does something.
    let environmentId: String, number: Int, title: String, url: String, says: String, failed: Bool, acts: [PullAct]
    var id: String { url }
}

/// The name bb has for a place in the history.
struct PageBefore: Decodable, Equatable { let anchorSeq: Int, anchorId: String }
struct Page: Decodable { let items: [ChatItem], before: PageBefore? }

struct HelperCommand: Decodable {
    let action: String
    let text: String?
    let send: Bool?
}
