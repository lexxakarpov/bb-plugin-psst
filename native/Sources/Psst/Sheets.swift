import AppKit
import PsstCore
import UniformTypeIdentifiers

/// What bb tells about a file something links to. Mirrors lib/files.ts.
struct LinkedFile: Decodable {
    struct Place: Decodable { let line: Int?, heading: String?, text: String? }
    let path: String, name: String, place: String, mark: String, parts: [ChatPart]?, outside: Bool, here: Bool, at: Place?
    /// It was sent with a message, and bb keeps it for that.
    let attached: Bool
    /// `parts` say what is new in it, and not what is in it.
    let changed: Bool
}

/// A file that is open beside the thread it was opened from. It is read like a chat with one message.
struct Sheet: Equatable {
    /// Where a link into it leads. `back`: to where it was left.
    enum Goal: Equatable { case top, back, line(Int), heading(String), text(String) }
    let path: String, name: String, place: String, goal: Goal
    /// It is on this Mac. `attached`: where bb keeps what was sent with messages.
    let here: Bool, attached: Bool
    /// Another number each time something is opened.
    let visit: Int
    /// It is the plan of an agent that waits for a yes. Its path is the number of that question.
    let plan: Bool
    /// The files that led to it.
    var trail: [String]
    private(set) var mark: String, chat: Chat
    /// What is new in it was asked for, and that is what is shown. A file that is new itself is shown whole.
    private(set) var asksChanges = false, changed = false
    /// A page out of a message. It has all of the tile and scrolls in itself.
    var page: ChatPart? { chat.items[0].parts.count == 1 ? chat.items[0].parts.first { $0.isWeb } : nil }

    /// Nil: there is nothing to show of it.
    init?(_ file: LinkedFile, visit: Int, trail: [String], back: Bool, asksChanges: Bool) {
        guard let parts = file.parts else { return nil }
        (path, name, place, here, attached, mark) = (file.path, file.name, file.place, file.here, file.attached, file.mark)
        (self.visit, self.trail, plan) = (visit, trail, false)
        (self.asksChanges, changed) = (asksChanges, file.changed)
        goal = if back { .back } else if let line = file.at?.line { .line(line) } else if let heading = file.at?.heading { .heading(heading) } else if let text = file.at?.text { .text(text) } else { .top }
        chat = Self.chat(file.path, parts, visit)
    }
    init(_ part: ChatPart, _ page: PageContent, visit: Int) {
        var part = part
        let file = (part.path ?? "") as NSString
        // Opened again after it has changed, it is shown anew.
        part.mark = String(page.mark)
        name = part.html == nil ? file.lastPathComponent : page.title ?? "Page"
        (path, place, here, attached, mark) = (page.path ?? "", file.deletingLastPathComponent, page.here, false, "")
        (self.visit, trail, goal, plan) = (visit, [], .top, false)
        chat = Self.chat(page.path ?? "page \(page.mark)", [part], visit)
    }
    init(_ ask: Ask, visit: Int, back: Bool) {
        (path, name, place, here, attached, mark, plan) = (ask.id, "Plan", "", false, false, "", true)
        (self.visit, trail, goal) = (visit, [], back ? .back : .top)
        chat = Self.chat(ask.id, [ChatPart(ask.plan)], visit)
    }
    /// It has changed while it is open.
    mutating func take(_ file: LinkedFile) {
        guard let parts = file.parts else { return }
        (mark, chat, changed) = (file.mark, Self.chat(path, parts, visit), file.changed)
    }
    private static func chat(_ path: String, _ parts: [ChatPart], _ visit: Int) -> Chat {
        // Pictures may have been drawn anew since the last time.
        let parts = parts.map { part in
            var part = part
            if part.kind == .image, part.mark == nil { part.mark = "visit \(visit)" }
            return part
        }
        let item = ChatItem(id: path, role: .assistant, text: "", parts: parts, steps: [], note: "", pending: false)
        return Chat(id: path, title: "", projectId: "", projectName: "", status: .idle, runs: nil, mode: nil, modes: [], editable: false, items: [item], before: nil, thinking: false, background: [], asks: [])
    }
    var isPicture: Bool { chat.items[0].parts.first?.kind == .image && chat.items[0].parts.count == 1 }
}

/// Where a link leads.
enum Link {
    case thread(String), file(String), outside
    init(_ url: URL) {
        let text = url.absoluteString, scheme = url.scheme?.lowercased()
        switch scheme {
        case Markdown.threadScheme: self = .thread(String(text.dropFirst(Markdown.threadScheme.count + 1)))
        case nil, "file": self = .file(text)
        case "http", "https", "mailto": self = .outside
        // In “README.md:12” the name looks like a scheme, but no app knows it.
        default: self = NSWorkspace.shared.urlForApplication(toOpen: url) == nil ? .file(text) : .outside
        }
    }
    /// A path as a link that means nothing else.
    static func to(_ path: String) -> String { path.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "/-._~"))) ?? path }

    /// What was sent with a message should stay as it was, so other apps get a copy of it, and with its own name.
    static func copy(_ path: String, named name: String) -> URL {
        let file = URL(filePath: path), folder = FileManager.default.temporaryDirectory.appending(path: "Psst/opened/\(file.lastPathComponent)", directoryHint: .isDirectory)
        let copy = folder.appending(path: name)
        if FileManager.default.fileExists(atPath: copy.path(percentEncoded: false)) { return copy }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? FileManager.default.copyItem(at: file, to: copy)) == nil ? file : copy
    }
    /// The same for what is on another machine: its bytes come from there, and anew each time.
    static func keep(_ bytes: Data, of path: String, named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Psst/opened/\(String(UInt(bitPattern: path.hashValue), radix: 36))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: (name as NSString).lastPathComponent)
        try bytes.write(to: copy)
        return copy
    }
    /// The browser links open in. Another app may be there for HTML files, often an editor.
    @MainActor static var browser: URL? { NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) }
    @MainActor static var browserName: String { browser?.deletingPathExtension().lastPathComponent ?? "the browser" }
    @MainActor static func browse(_ file: URL, in browser: URL) {
        let workspace = NSWorkspace.shared
        workspace.open([file], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
    }
    /// Opens what the island does not show: pages in the browser, documents in their app. Everything else could also be
    /// a program, so it is only shown in its folder.
    @MainActor static func openOutside(_ file: URL) {
        let workspace = NSWorkspace.shared
        let kind = (try? file.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        func isAny(of kinds: [UTType]) -> Bool { kinds.contains { kind?.conforms(to: $0) == true } }
        if isAny(of: [.html, .init("public.xhtml")].compactMap(\.self)), let browser { browse(file, in: browser) } else if isAny(of: [.pdf, .image, .audiovisualContent, .compositeContent, .presentation, .spreadsheet]) { workspace.open(file) } else { workspace.activateFileViewerSelecting([file]) }
    }
}
