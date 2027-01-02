/// A line of the list of threads. `under`: the threads it stands below, the outermost first. `below`: how many stand right below it.
public struct ListRow: Decodable, Equatable, Sendable {
    public let id: String, depth: Int, below: Int, under: [String]
    public init(id: String, depth: Int, below: Int, under: [String]) { (self.id, self.depth, self.below, self.under) = (id, depth, below, under) }
}
/// A project, or all threads in one when they are not grouped.
public struct ListSection: Decodable, Equatable, Sendable {
    public let id: String?
    public var rows: [ListRow]
    public init(id: String?, rows: [ListRow]) { (self.id, self.rows) = (id, rows) }
}

/// What of the list is in sight. The same rules as in the sidebar of bb (core/preview.ts of the plugin Quiet Sidebar); what is
/// folded is known only to the window.
public enum ListPreview {
    /// A large family starts folded unless the user has opened it: more than `helpers` right below one thread, or a long chain
    /// of them. A list that is not grouped stays as the user has left it.
    public static func folded(_ sections: [ListSection], closed: Set<String>, opened: Set<String>, helpers: Int) -> Set<String> {
        var folded = closed
        for section in sections where section.id != nil {
            for (at, row) in section.rows.enumerated() where row.below > 0 && !opened.contains(row.id) {
                let end = at + helpers + 1, long = row.depth == 0 && section.rows.indices.contains(end) && section.rows[end].under.first == row.id
                if long || row.below > helpers { folded.insert(row.id) }
            }
        }
        return folded
    }

    /// A project with as much of it as is shown. `count`: its threads, without those below them. `more`: how many of these wait
    /// behind the end of the short list.
    public struct View: Equatable {
        public let id: String?, count: Int, more: Int, rows: [ListRow]
    }
    /// Shortens a project by whole families, in the order they have. `urgent`: it waits for an answer. `stays`: it is in sight
    /// whatever is folded, as long as its project is open.
    public static func view(_ section: ListSection, folded: Set<String>, collapsed: Bool, full: Bool, most: Int, urgent: (String) -> Bool, stays: (String) -> Bool) -> View {
        guard section.id != nil else {
            return View(id: nil, count: 0, more: 0, rows: section.rows.filter { folded.isDisjoint(with: $0.under) || urgent($0.id) })
        }
        let roots = section.rows.filter { $0.depth == 0 }
        guard !collapsed else { return View(id: section.id, count: roots.count, more: 0, rows: []) }
        var keep = Set<String>()
        for row in section.rows where urgent(row.id) || stays(row.id) { keep.insert(row.id); keep.formUnion(row.under) }
        let hidden = Set(roots.dropFirst(most).map(\.id)).subtracting(keep)
        return View(id: section.id, count: roots.count, more: hidden.count, rows: section.rows.filter { row in
            keep.contains(row.id) || (full || !hidden.contains(row.under.first ?? row.id)) && folded.isDisjoint(with: row.under)
        })
    }

    /// Where a thread is told of.
    public enum Line: Hashable, Sendable { case thread(String), more(String), project(String) }
    /// For each thread its own line, or for a hidden one that of the closest thread above it that is in sight, the end of the
    /// short list, or the name of the project.
    public static func lines(of all: [ListSection], shown: [View]) -> [String: Line] {
        let seen = Set(shown.flatMap { $0.rows.map(\.id) }), open = Set(shown.filter { !$0.rows.isEmpty }.map(\.id))
        var lines: [String: Line] = [:]
        for section in all {
            let id = section.id ?? "", rest: Line = open.contains(section.id) ? .more(id) : .project(id)
            for row in section.rows { lines[row.id] = seen.contains(row.id) ? .thread(row.id) : row.under.last(where: seen.contains).map(Line.thread) ?? rest }
        }
        return lines
    }
}
