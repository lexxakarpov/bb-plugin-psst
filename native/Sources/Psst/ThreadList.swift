import SwiftUI

/// The threads, the most pressing first: below the field for a new task, or in the sidebar.
struct ThreadList: View {
    @Environment(IslandModel.self) private var model
    let sections: [ThreadLines.Section]
    /// An answer to “which one?” is a number.
    let numbered: Bool
    /// How tall the sidebar is. Nil: the list is below the field, and only as tall as it has to be.
    var height: CGFloat?
    /// What something else needs of the room below the field.
    var less: CGFloat = 0
    private static let row = Look.row, header = Look.header
    /// Half a row at the bottom shows that the list goes on.
    private static let visible = 5.5 * row, fade: CGFloat = 26

    private enum Line: Identifiable {
        case project(id: String, name: String, count: Int), thread(ThreadInfo, number: Int?, depth: Int, below: Int)
        var id: String {
            switch self {
            case .project(let id, _, _): "project " + id
            case .thread(let thread, _, _, _): thread.id
            }
        }
        var height: CGFloat { if case .project = self { ThreadList.header } else { ThreadList.row } }
    }
    private var grouped: Bool { sections.first?.id != nil }
    private var lines: [Line] {
        let info = Dictionary(uniqueKeysWithValues: model.threads.map { ($0.id, $0) })
        return sections.flatMap { section -> [Line] in
            let rows = section.rows.enumerated().compactMap { at, row -> Line? in
                guard let thread = info[row.id], model.drawn(row, thread) else { return nil }
                return .thread(thread, number: numbered ? at + 1 : nil, depth: min(row.depth, Look.deepest), below: row.below)
            }
            guard let id = section.id else { return rows }
            let name = section.rows.first.flatMap { info[$0.id]?.projectLabel } ?? "", roots = section.rows.count { $0.depth == 0 }
            return [.project(id: id, name: name, count: roots)] + rows
        }
    }

    var body: some View {
        let lines = lines, beside = height != nil, all = lines.reduce(0) { $0 + $1.height }, shown = height ?? min(all, Self.visible - less)
        ScrollViewReader { list in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(lines) { line in
                        switch line {
                        case .project(let id, let name, let count): Header(project: id, name: name, count: count).frame(height: Self.header)
                        case .thread(let thread, let number, let depth, let below):
                            Row(thread: thread, number: number, depth: depth, below: below, showsProject: !grouped && depth == 0, beside: beside).frame(height: Self.row)
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            // Another order starts from its top.
            .id(grouped)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            .contentMargins(.bottom, beside ? 20 : 0, for: .scrollContent)
            // Stepping through the threads may lead to one further down, or to one that has yet to come.
            .onChange(of: beside ? lines.first { $0.id == model.pinnedId }?.id : nil) { if let id = $1 { withAnimation(Motion.small) { list.scrollTo(id) } } }
        }
        .frame(height: shown)
        .mask(LinearGradient(stops: [.init(color: .black.opacity(beside ? 0 : 1), location: 0), .init(color: .black, location: 6 / shown),
                                     .init(color: .black, location: 1 - Self.fade / shown), .init(color: .black.opacity(all > shown ? beside ? 0 : 0.25 : 1), location: beside ? 1 - 8 / shown : 1)],
                             startPoint: .top, endPoint: .bottom))
        .padding(.top, beside ? 0 : grouped ? 3 : 7)
        .animation(Motion.small, value: grouped)
    }

    /// The name of a project. A click on it begins a new thread there, as in Quiet Sidebar.
    private struct Header: View {
        @Environment(IslandModel.self) private var model
        let project: String, name: String
        let count: Int
        @State private var hovering = false
        var body: some View {
            Button { model.openComposer(in: project) } label: {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: Look.small, weight: .semibold)).foregroundStyle(hovering ? Ink.text : Ink.soft).lineLimit(1)
                    Text("\(count)").font(.system(size: Look.small)).monospacedDigit().foregroundStyle(Ink.faint).fixedSize()
                    Spacer(minLength: 0)
                    // Right above the last button of a row.
                    Image(systemName: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.text).frame(width: 13).opacity(hovering ? 1 : 0)
                }
                .padding(.horizontal, 11).padding(.top, 6).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("New thread").onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
            .accessibilityLabel("\(name), \(count)").accessibilityHint("New thread")
        }
    }

    private struct Row: View {
        @Environment(IslandModel.self) private var model
        @Environment(Geometry.self) private var geometry
        let thread: ThreadInfo
        let number: Int?
        /// How many threads it stands below, and how many stand below it.
        let depth: Int, below: Int
        let showsProject: Bool
        let beside: Bool
        @State private var hovering = false
        /// It is in the window, and the one in front there.
        private var open: Bool { beside && model.desk == .chat && (front || model.tiles?.contains(thread.id) == true) }
        private var front: Bool { model.pinnedId == thread.id }
        private var folded: Bool { model.foldedThreads.contains(thread.id) }
        /// The name of the open thread is changed above its chat.
        private var renaming: Bool { !open && model.renaming?.id == thread.id }
        /// Its buttons are out, in place of what stands at its end.
        private var pointed: Bool { hovering && !renaming }
        var body: some View {
            Group {
                if renaming { line } else { line.press(tap: enter, hold: rename, carry: beside ? { model.carry(thread.id, $0, on: geometry.boards()) } : nil).help(beside ? "Hold to rename. Drag it beside another chat" : "Hold to rename") }
            }
            .opacity(model.carriedId == thread.id ? 0.4 : 1)
            .background(open ? front ? Ink.hover : Ink.fill : hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .trailing) {
                if pointed {
                    HStack(spacing: 0) {
                        if model.forking == thread.id { Spinner(size: 11).frame(width: Self.button, height: Self.button) } else {
                            IconButton(symbol: "plus.bubble", help: "Side chat. It knows this thread and says nothing in it", width: Self.button) { model.sideChat(of: thread.id) }
                        }
                        IconButton(symbol: "archivebox", help: "Archive", width: Self.button, action: archive)
                        IconButton(symbol: "arrow.up.forward.app", help: "Open in bb", width: Self.button) { model.showInBB(thread.id) }
                    }
                    .padding(.trailing, 5)
                }
            }
            // When the row moves, all of it moves, also what has just changed.
            .geometryGroup()
            .onHover { hovering = $0; model.expect($0 ? thread.id : nil) }
            .accessibilityElement(children: renaming ? .contain : .combine).accessibilityAddTraits(.isButton)
            .accessibilityValue(thread.background ? HoldDot.behind : "")
            .accessibilityAction(.default, enter).accessibilityAction(named: "Rename", rename)
            .accessibilityAction(named: thread.status.unread == true ? "Mark read" : "Mark unread", turn).accessibilityAction(named: "Archive", archive)
        }
        private static let button: CGFloat = 25
        private func enter() { model.enter(thread) }
        private func rename() { model.rename(thread.id) }
        private func archive() { model.archive(thread.id) }
        private func fold() { model.foldThread(thread.id) }
        private func turn() { if let unread = thread.status.unread { model.mark(thread.id, unread: !unread) } }
        private var line: some View {
            HStack(spacing: beside ? 8 : 10) {
                if let number { Text("\(number)").font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(Ink.thread).frame(minWidth: 15, alignment: .trailing) }
                HoldDot(status: thread.status, background: thread.background, next: thread.status.unread.map { $0 ? .idle : .done }, help: thread.status.unread == true ? "Hold to mark read" : "Hold to mark unread", tap: enter, turn: turn)
                if renaming { NameField() } else { Text(thread.title).font(.system(size: Look.title)).foregroundStyle(thread.side ? Ink.soft : Ink.text).lineLimit(1).layoutPriority(1) }
                if below > 0 {
                    Button(action: fold) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(folded ? 0 : 90))
                            if folded { Text("\(below)").font(.system(size: Look.small)).monospacedDigit() }
                        }
                        .foregroundStyle(Ink.faint).frame(minWidth: 16, minHeight: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.leading, -3).layoutPriority(2)
                    .help(folded ? "Show what belongs to it" : "Fold").accessibilityLabel(folded ? "Unfold" : "Fold")
                }
                Spacer(minLength: beside ? 0 : 8)
                if showsProject, thread.projectName != "Personal" {
                    // Beside a long name there is no room for it in the sidebar, and a part of it says nothing.
                    ViewThatFits(in: .horizontal) {
                        Text(thread.projectName).font(.system(size: Look.note)).foregroundStyle(Ink.faint).lineLimit(1)
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .opacity(pointed ? 0 : 1)
                }
                Text(age).fixedSize().font(.system(size: Look.note)).foregroundStyle(Ink.faint).monospacedDigit().opacity(pointed ? 0 : 1)
                    // A long name ends before the buttons.
                    .frame(minWidth: pointed ? 3 * Self.button - 8 : nil)
            }
            .padding(.leading, CGFloat(depth) * Look.indent).padding(.horizontal, beside ? 9 : 11).frame(height: 32)
        }
        private var age: String {
            let minutes = Int(max(0, Date.now.timeIntervalSince1970 - thread.updatedAt / 1000) / 60)
            return minutes < 1 ? "now" : minutes < 60 ? "\(minutes)m" : minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d"
        }
    }
}

struct StatusDot: View {
    let status: ThreadStatus
    /// Something goes on in the thread beside its agent.
    var background = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.asleep) private var asleep
    var body: some View {
        let pulses = status == .running && !still && !asleep
        Circle().fill(Ink.status(status)).opacity(pulses ? 0 : 1)
            .overlay { if pulses { Pulse(color: Ink.status(status)) } }
            .frame(width: Look.dot, height: Look.dot)
            .overlay { if background { Orbit(turns: !still && !asleep).frame(width: Orbit.size, height: Orbit.size).transition(.scale(scale: 0.6).combined(with: .opacity)) } }
            .animation(Motion.small, value: background)
    }
}
