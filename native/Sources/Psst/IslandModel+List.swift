import AppKit
import PsstCore
import SwiftUI

/// The list of threads as it is in sight, and what can be done with a thread from there.
extension IslandModel {
    /// What is on screen of the list, and what is told of the rest: each line stands for the threads that are hidden behind it.
    struct Overview {
        let parts: [ListPreview.View]
        /// Of every thread, also of those that are not in sight.
        let lines: [String: ListPreview.Line]
        let folded: Set<String>
        var tallies: [ListPreview.Line: [ThreadStatus: Int]] = [:]
        var clocks: [ListPreview.Line: Clocks] = [:]
        /// All projects are folded. Nil: there are none.
        var closed: Bool?
    }
    /// The automations of a line. `hidden`: one goes on in a thread behind it.
    struct Clocks: Equatable { var own: [Automation] = [], hidden = false }

    var overview: Overview { overview(of: sections, whole: true) }
    /// `whole`: it is the list itself. What was found for the words is shown as it is.
    func overview(of sections: [ListSection], whole: Bool) -> Overview {
        let info = Dictionary(threads.map { ($0.id, $0) }) { one, _ in one }, ids = sections.compactMap(\.id)
        let folded = whole ? ListPreview.folded(sections, closed: foldedThreads, opened: openedThreads, helpers: Look.helpers) : []
        let closed = ids.isEmpty ? nil : ids.allSatisfy(foldedProjects.contains)
        // Where all that is left is the names, those without a thread are there, too: each of them has its plus.
        let empty = whole && settings?.groupByProject == true && closed != false ? projects.filter { !ids.contains($0.id) }.map { ListSection(id: $0.id, rows: []) } : []
        let parts = (sections + empty).map { section in
            ListPreview.view(section, folded: folded, collapsed: section.id.map(foldedProjects.contains) == true, full: section.id.map(longProjects.contains) == true, most: Look.preview,
                             urgent: { info[$0]?.status == .needs }, stays: { self.isOpen($0) || self.renaming?.id == $0 })
        }
        var all = Overview(parts: parts, lines: ListPreview.lines(of: sections, shown: parts), folded: folded, closed: closed)
        for (id, line) in all.lines where line != .thread(id) {
            if let thread = info[id], thread.status != .idle, thread.standsAlone { all.tallies[line, default: [:]][thread.status, default: 0] += 1 }
        }
        for automation in snapshot?.automations ?? [] {
            guard let line = all.lines[automation.threadId] else { continue }
            // A paused one is told only by its own thread.
            if line == .thread(automation.threadId) { all.clocks[line, default: Clocks()].own.append(automation) } else if automation.enabled { all.clocks[line, default: Clocks()].hidden = true }
        }
        return all
    }
    /// It is in the window.
    func isOpen(_ id: String) -> Bool { desk == .chat && (pinnedId == id || tiles?.contains(id) == true) }

    // MARK: Folding

    func foldThread(_ id: String) {
        let shows = overview.folded.contains(id), known = Set(threads.map(\.id))
        fold(opens: shows) {
            foldedThreads = known.intersection(shows ? foldedThreads.subtracting([id]) : foldedThreads.union([id]))
            openedThreads = known.intersection(shows ? openedThreads.union([id]) : openedThreads.subtracting([id]))
        }
    }
    func foldProject(_ id: String) {
        fold(opens: foldedProjects.contains(id)) {
            foldedProjects = foldedProjects.symmetricDifference([id]).intersection(Set(sections.compactMap(\.id)))
            longProjects.remove(id)
        }
    }
    /// Only the names, or all of it again.
    func foldProjects() {
        let closed = overview.closed == true
        fold(opens: closed) {
            foldedProjects = closed ? [] : Set(sections.compactMap(\.id))
            longProjects = []
        }
    }
    func lengthen(_ id: String) { fold(opens: !longProjects.contains(id)) { longProjects.formSymmetricDifference([id]) } }
    private func fold(opens: Bool, _ change: () -> Void) { withAnimation(opens ? Motion.unfold : Motion.fold, change) }

    // MARK: What can be done with a thread

    /// What stands on a row while the pointer is there.
    var buttons: [Deed] { settlingButtons ?? Deed.buttons(settings?.buttons ?? "side, pin, archive") }
    func keep(buttons next: [Deed]) {
        guard next != buttons else { return }
        withAnimation(Motion.small) { settlingButtons = next }
        perform { [self] in
            do { try await client.post("settings", ["buttons": Deed.text(next)]) } catch {
                settlingButtons = nil
                throw error
            }
        }
    }
    /// It makes sense for this thread right now.
    func offers(_ deed: Deed, _ thread: ThreadInfo) -> Bool {
        switch deed {
        case .beside: layer == .chat && !isOpen(thread.id) && (tiles?.ids.count ?? 0) < Tiles.most
        case .read: thread.status.unread != nil
        // bb does not list side chats, and names none of them.
        case .pin, .title: !thread.side
        default: true
        }
    }
    func perform(_ deed: Deed, on thread: ThreadInfo) {
        let id = thread.id
        switch deed {
        case .beside: if let pinnedId { place(id, at: .beside(pinnedId, .right)) }
        case .side: sideChat(of: id)
        case .bb: showInBB(id)
        case .link: copyLink(to: id)
        case .pin: pin(id, !thread.pinned)
        case .read: if let unread = thread.status.unread { mark(id, unread: !unread) }
        case .rename: rename(id)
        case .title: retitle(id)
        case .subthread: beginSubthread(of: thread)
        case .archive: archive(id)
        }
    }

    /// A click with the other button on a row.
    func showDeeds(of id: String, at point: CGPoint) {
        guard let thread = info(id), !newborns.contains(thread) else { return }
        keepName()
        expect(nil)
        deedsAt = point
        menu = .deeds(id)
    }

    /// The row has it at once, and finds its new place when bb tells of that.
    private func pin(_ id: String, _ pinned: Bool) {
        func set(_ pinned: Bool) { if let at = snapshot?.threads.firstIndex(where: { $0.id == id }) { snapshot?.threads[at].pinned = pinned } }
        set(pinned)
        repinned = (id, pinned)
        perform { [self] in
            do { try await client.post("pin", ["threadId": id, "pinned": pinned]) } catch {
                set(!pinned)
                repinned = nil
                throw error
            }
        }
    }
    private func copyLink(to id: String) {
        struct Link: Decodable { let url: URL }
        perform { [self] in
            let link = try JSONDecoder().decode(Link.self, from: try await client.post("link", ["threadId": id])).url
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link.absoluteString, forType: .string)
            say("Link copied")
        }
    }
    /// bb reads the thread for that, and the name shimmers meanwhile.
    private func retitle(_ id: String) {
        guard retitling.insert(id).inserted else { return }
        perform { [self] in
            defer { retitling.remove(id) }
            struct Named: Decodable { let title: String }
            call(id, try JSONDecoder().decode(Named.self, from: try await client.post("title", ["threadId": id], patience: 90)).title)
        }
    }
    /// How many more threads go with it.
    func cascade(of id: String) async -> Int? {
        struct Below: Decodable { let count: Int }
        return try? JSONDecoder().decode(Below.self, from: await client.post("cascade", ["threadId": id])).count
    }
    /// For good. Like an archived one it goes at once, but nothing brings it back.
    func delete(_ id: String) {
        expect(nil)
        // What stands below it goes along.
        let gone = [id] + sections.flatMap(\.rows).filter { $0.under.contains(id) }.map(\.id)
        for id in gone where tiles?.contains(id) == true { close(id) }
        withAnimation(Motion.small) { _ = leaving.insert(id) }
        perform { [self] in
            do {
                try await client.post("delete", ["threadId": id])
                for id in gone { lose(id) }
                say("Deleted")
            } catch {
                withAnimation(Motion.small) { _ = leaving.remove(id) }
                throw error
            }
        }
    }
    /// bb has a page for each automation, and one for all of them.
    func open(_ automations: [Automation]) {
        let one = automations.count == 1 ? automations.first : nil
        showInBB(nil, automation: one.map { ["id": $0.id, "projectId": $0.projectId] } ?? [:])
    }
}

extension Deed {
    func name(_ thread: ThreadInfo?) -> String {
        switch self {
        case .beside: "Open beside"
        case .side: "Side chat"
        case .bb: "Open in bb"
        case .link: "Copy link"
        case .pin: thread?.pinned == true ? "Unpin" : "Pin"
        case .read: thread?.status.unread == true ? "Mark read" : "Mark unread"
        case .rename: "Rename"
        case .title: "Regenerate title"
        case .subthread: "New subthread"
        case .archive: "Archive"
        }
    }
    func icon(_ thread: ThreadInfo?) -> Icon.Sign {
        switch self {
        case .beside: .beside
        case .side: .sideChat
        case .bb: .outside
        case .link: .copy
        case .pin: thread?.pinned == true ? .unpin : .pin
        case .read: thread?.status.unread == true ? .read : .unread
        case .rename: .rename
        case .title: .again
        case .subthread: .below
        case .archive: .archive
        }
    }
    var about: String {
        switch self {
        case .side: "Side chat. It knows this thread and says nothing in it"
        case .subthread: "A new thread that belongs to this one"
        default: ""
        }
    }
}

extension Automation {
    /// "Night report: next run today at 14:05"
    var words: String {
        guard enabled else { return name + ": paused" }
        return nextRunAt.map { name + ": next run " + Self.day(Date(timeIntervalSince1970: $0 / 1000)) } ?? name + ": scheduled"
    }
    private static func day(_ date: Date) -> String {
        let day = Calendar.current.isDateInToday(date) ? "today" : Calendar.current.isDateInTomorrow(date) ? "tomorrow" : date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(Locale(identifier: "en")))
        return "\(day) at \(date.formatted(date: .omitted, time: .shortened))"
    }
}
extension IslandModel.Clocks {
    var words: String { (own.map(\.words) + (hidden ? ["Scheduled automation on a hidden thread"] : [])).joined(separator: "\n") }
    var paused: Bool { !hidden && !own.contains(where: \.enabled) }
}
