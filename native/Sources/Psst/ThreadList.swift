import PsstCore
import SwiftUI

/// The threads, as the user has ordered them: below the field for a new task, or in the sidebar. A click on the name of a project
/// folds it, and of a long one only the beginning is there.
struct ThreadList: View {
    @Environment(IslandModel.self) private var model
    /// What the words may mean takes the place of the list. An answer to “which one?” is a number.
    var found = false
    /// How tall the sidebar is. Nil: the list is below the field, and only as tall as it has to be.
    var height: CGFloat?
    /// What something else needs of the room below the field.
    var less: CGFloat = 0
    /// Half a row at the bottom shows that the list goes on.
    private static let visible = 5.5 * Look.row, fade: CGFloat = 26
    @Kept private var pointed = false
    @Kept private var glide = Glide()

    private enum Line: Identifiable {
        case all(closed: Bool), project(id: String, name: String, count: Int, folded: Bool), more(id: String, count: Int), air(String)
        case thread(ThreadInfo, number: Int?, depth: Int, below: Int, folded: Bool)
        var id: String {
            switch self {
            case .all: "all"
            case .project(let id, _, _, _): "project " + id
            case .thread(let thread, _, _, _, _): thread.id
            case .more(let id, _): "more " + id
            case .air(let id): "air " + id
            }
        }
        var height: CGFloat {
            switch self {
            case .all: 20
            case .project: 26
            case .thread: Look.row
            case .more: 28
            // It belongs to what can be folded, so the name that is clicked stays where it is.
            case .air: 5
            }
        }
    }
    private func lines(_ all: IslandModel.Overview) -> [Line] {
        let info = Dictionary(model.threads.map { ($0.id, $0) }) { one, _ in one }, names = Dictionary(model.projects.map { ($0.id, $0.label) }) { one, _ in one }
        let numbered = found && model.listed.count > 1
        let top = height != nil ? all.closed.map { [Line.all(closed: $0)] } ?? [] : []
        return top + all.parts.flatMap { part -> [Line] in
            let rows = part.rows.enumerated().compactMap { at, row in
                info[row.id].map { Line.thread($0, number: numbered ? at + 1 : nil, depth: min(row.depth, Look.deepest), below: row.below, folded: all.folded.contains(row.id)) }
            }
            guard let id = part.id else { return rows }
            let name = names[id] ?? part.rows.first.flatMap { info[$0.id]?.projectLabel } ?? "Project"
            return [.project(id: id, name: name, count: part.count, folded: model.foldedProjects.contains(id))] + rows + (part.more > 0 ? [.more(id: id, count: part.more)] : []) + (rows.isEmpty ? [] : [.air(id)])
        }
    }
    /// How far the name of each project goes with a change of the list. What is folded into it or comes out of it goes the same way.
    private final class Glide {
        private var ids: [String] = [], tops: [String: CGFloat] = [:]
        /// `waits`: what comes does so after the lines below have made room.
        private(set) var ways: [String: CGFloat] = [:], waits: [String: Double] = [:]
        /// Every line with the project it belongs to.
        func follow(_ lines: [Line]) -> [(line: Line, project: String?)] {
            var project: String?, top: CGFloat = 0, next: [String: CGFloat] = [:], homes: [String: String] = [:]
            let all = lines.map { line in
                if case .project(let id, _, _, _) = line { project = id; next[id] = top } else if let project { homes[line.id] = project }
                top += line.height
                return (line: line, project: project)
            }
            let now = lines.map(\.id)
            guard now != ids else { return all }
            let known = Set(ids)
            ways = next.reduce(into: [:]) { ways, one in ways[one.key] = tops[one.key].map { one.value - $0 } }
            // Where several open, the names have to go apart first. In a single one the lines come one after another.
            let fresh = now.filter { !known.contains($0) }, several = Set(fresh.compactMap { homes[$0] }).count > 1
            waits = Dictionary(uniqueKeysWithValues: fresh.enumerated().map { ($1, several ? 0.11 : Double(min($0, 8)) * 0.014) })
            (ids, tops) = (now, next)
            return all
        }
    }
    /// A line comes out of the name of its project, and goes back into it.
    private struct Drift: Transition {
        let glide: Glide, line: String, project: String?
        func body(content: Content, phase: TransitionPhase) -> some View {
            let way = project.flatMap { glide.ways[$0] } ?? 0
            content.offset(y: phase == .willAppear ? -way - 10 : phase == .didDisappear ? way - 10 : 0)
                .animation(phase == .didDisappear ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2).delay(glide.waits[line] ?? 0)) { $0.opacity(phase.isIdentity ? 1 : 0) }
        }
    }
    /// The line that tells of a thread.
    private static func id(of line: ListPreview.Line) -> String {
        switch line { case .thread(let id): id; case .more(let id): "more " + id; case .project(let id): "project " + id }
    }

    var body: some View {
        let all = found ? model.overview(of: model.found, whole: false) : model.overview, lines = lines(all), grouped = all.parts.first?.id != nil
        let beside = height != nil, tall = lines.reduce(0) { $0 + $1.height }, shown = height ?? min(tall, Self.visible - less)
        ScrollViewReader { list in
            // From the top, where all the names are. Those further up would be missing until the others have arrived.
            let foldAll = { list.scrollTo("all", anchor: .top); Task { model.foldProjects() }; return }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(glide.follow(lines), id: \.line.id) { line, project in
                        Group {
                            switch line {
                            case .all(let closed): FoldAll(closed: closed, shown: pointed, fold: foldAll)
                            case .project(let id, let name, let count, let folded):
                                Header(project: id, name: name, count: count, folded: folded, holds: folded && model.pinnedId.map { all.lines[$0] == .project(id) } == true && model.desk == .chat,
                                       tally: all.tallies[.project(id)], clocks: all.clocks[.project(id)], foldAll: foldAll)
                            case .more(let id, let count): More(project: id, count: count, full: model.longProjects.contains(id), tally: all.tallies[.more(id)], clocks: all.clocks[.more(id)])
                            case .air: Color.clear
                            case .thread(let thread, let number, let depth, let below, let folded):
                                Row(thread: thread, number: number, depth: depth, below: below, folded: folded, tally: folded ? all.tallies[.thread(thread.id)] : nil, clocks: all.clocks[.thread(thread.id)], showsProject: !grouped && depth == 0, beside: beside)
                            }
                        }
                        .frame(height: line.height)
                        // When a line moves, all of it moves, also what has just come into it: the number and the colours of what is folded.
                        .geometryGroup()
                        .transition(Drift(glide: glide, line: line.id, project: project))
                    }
                }
                .padding(.horizontal, 8)
            }
            // Another order starts from its top.
            .id(grouped)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.never)
            .contentMargins(.bottom, beside ? 20 : 0, for: .scrollContent)
            // Stepping through the threads may lead to one further down, or to one that has yet to come. What is folded and unfolded by hand moves nothing.
            .onChange(of: beside ? model.pinnedId.flatMap { all.lines[$0] == nil ? nil : $0 } : nil) { if let id = $1, let line = all.lines[id] { withAnimation(Motion.small) { list.scrollTo(Self.id(of: line)) } } }
        }
        .frame(height: shown)
        .mask(LinearGradient(stops: [.init(color: .black.opacity(beside ? 0 : 1), location: 0), .init(color: .black, location: 6 / shown),
                                     .init(color: .black, location: 1 - Self.fade / shown), .init(color: .black.opacity(tall > shown ? beside ? 0 : 0.25 : 1), location: beside ? 1 - 8 / shown : 1)],
                             startPoint: .top, endPoint: .bottom))
        .padding(.top, beside ? 0 : grouped ? 3 : 7)
        .animation(Motion.small, value: grouped)
        .contentShape(Rectangle())
        .onHover { pointed = $0; model.pointAtList($0) }
        .onDisappear { model.pointAtList(false) }
    }

    /// Above the names of the projects, in line with them. It comes with the pointer, and at rest there is only air.
    private struct FoldAll: View {
        let closed: Bool, shown: Bool
        let fold: () -> Void
        @Kept private var hovering = false
        var body: some View {
            Button(action: fold) {
                Text(closed ? "Expand all" : "Collapse all").font(.system(size: Look.note)).foregroundStyle(hovering ? Ink.text : Ink.faint)
                    .padding(.horizontal, 9).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }.help("Option-click the name of a project does the same")
            .opacity(shown ? 1 : 0).animation(.easeOut(duration: 0.2), value: shown)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The name of a project. Its weight and the air above it set it apart. A click folds it, and the plus begins a new thread there.
    private struct Header: View {
        @Environment(IslandModel.self) private var model
        let project: String, name: String, count: Int, folded: Bool
        /// The thread in front is folded away in it.
        let holds: Bool
        let tally: [ThreadStatus: Int]?, clocks: IslandModel.Clocks?
        let foldAll: () -> Void
        @Kept private var hovering = false
        var body: some View {
            HStack(spacing: 0) {
                Button { NSEvent.modifierFlags.contains(.option) ? foldAll() : model.foldProject(project) } label: {
                    HStack(spacing: 6) {
                        Text(name).font(.system(size: Look.title, weight: .semibold)).foregroundStyle(count > 0 ? Ink.text : Ink.faint).lineLimit(1)
                        if count > 0 {
                            HStack(spacing: 3) {
                                Chevron(open: !folded).opacity(folded || hovering ? 1 : 0)
                                if folded { Text("\(count)").font(.system(size: Look.note)).monospacedDigit().foregroundStyle(Ink.faint).fixedSize() }
                            }
                        }
                        if folded {
                            Group {
                                if let tally { Dots(tally: tally) }
                                if let clocks { Icon(.clock).foregroundStyle(Ink.faint).help(clocks.words) }
                            }
                            .transition(.opacity)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(count == 0)
                .accessibilityLabel("\(name), \(count)").accessibilityValue(folded ? "collapsed" : "expanded")
                // Right above the last button of a row.
                Sign(icon: .plus, help: "New thread") { model.openComposer(in: project) }.opacity(hovering ? 1 : 0).padding(.trailing, 4)
            }
            .background(holds ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
    }

    /// The end of a long project.
    private struct More: View {
        @Environment(IslandModel.self) private var model
        let project: String, count: Int, full: Bool
        let tally: [ThreadStatus: Int]?, clocks: IslandModel.Clocks?
        @Kept private var hovering = false
        var body: some View {
            Button { model.lengthen(project) } label: {
                HStack(spacing: 6) {
                    Text(full ? "Show less" : "\(count) more").font(.system(size: 12)).monospacedDigit().foregroundStyle(hovering ? Ink.text : Ink.faint)
                    if let tally { Dots(tally: tally) }
                    if let clocks { Icon(.clock).foregroundStyle(Ink.faint).help(clocks.words) }
                    Spacer(minLength: 0)
                }
                // In line with the names above it.
                .padding(.leading, 9 + Look.dot + 8).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
        }
    }

    /// It points down while something is open.
    private struct Chevron: View {
        let open: Bool
        var body: some View { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Ink.faint).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 9) }
    }

    /// What goes on in what is folded away: each of its colours once, the most pressing first.
    private struct Dots: View {
        @Environment(IslandModel.self) private var model
        let tally: [ThreadStatus: Int]
        private static let sign: CGFloat = 12
        private static let words: [(ThreadStatus, String, String)] = [(.needs, "waits for an answer", "wait for an answer"), (.failed, "has failed", "have failed"), (.running, "works", "work"), (.done, "unread", "unread")]
        var body: some View {
            let all = Self.words.filter { tally[$0.0] != nil }, told = all.map { status, one, many in "\(tally[status]!) \(tally[status] == 1 ? one : many)" }.joined(separator: ", ")
            HStack(spacing: 3) {
                ForEach(all, id: \.0) { status, _, _ in
                    ZStack {
                        if model.monochrome { StatusSign(status: status, size: Self.sign, turns: false).frame(width: Self.sign, height: Self.sign) } else { Circle().fill(Ink.status(status)).frame(width: 6, height: 6) }
                    }
                }
            }
            .fixedSize().help(told).accessibilityElement().accessibilityLabel(told)
        }
    }

    private struct Row: View {
        @Environment(IslandModel.self) private var model
        @Environment(Geometry.self) private var geometry
        let thread: ThreadInfo
        let number: Int?
        /// How many threads it stands below, and how many stand right below it.
        let depth: Int, below: Int, folded: Bool
        let tally: [ThreadStatus: Int]?, clocks: IslandModel.Clocks?
        let showsProject: Bool
        let beside: Bool
        @Kept private var hovering = false
        /// The pointer went straight to a sign. It stays where it is, and the buttons come when the pointer goes on.
        @Kept private var reached = false
        @Kept private var came: TimeInterval = 0
        /// It is in the window, and the one in front there.
        private var open: Bool { beside && model.isOpen(thread.id) }
        private var front: Bool { model.pinnedId == thread.id }
        /// Its menu is open, or the pointer is on it. While a menu is open, the pointer is there for that one.
        private var lit: Bool { model.menu?.ofThread == true ? model.menu == .deeds(thread.id) : hovering }
        /// The name of the open thread is changed above its chat.
        private var renaming: Bool { !open && model.renaming?.id == thread.id }
        /// Its buttons are out, in place of what stands at its end.
        private var pointed: Bool { lit && !renaming && !reached }
        /// The pin of a thread removes itself, so there is no button for that. Under the pointer it goes to where the button would be:
        /// pinning and unpinning is a click in one place.
        private var deeds: [Deed] { model.buttons.filter { model.offers($0, thread) } }
        var body: some View {
            let deeds = deeds
            Group {
                if renaming { line(deeds) } else { line(deeds).press(tap: enter, hold: rename, other: { model.showDeeds(of: thread.id, at: $0) }, carry: beside ? { model.carry(thread.id, $0, on: geometry.boards()) } : nil).help(beside ? "Hold to rename, drag it beside another chat, right-click for more" : "Hold to rename, right-click for more") }
            }
            .opacity(model.carriedId == thread.id ? 0.4 : 1)
            .background(open ? front ? Ink.hover : Ink.fill : lit ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .trailing) {
                if pointed { buttons(deeds).transition(.opacity.animation(.easeOut(duration: 0.12))) }
            }
            // When the row moves, all of it moves, also what has just changed.
            .geometryGroup()
            .onHover { point($0) }
            .onDisappear { if model.pointedThread == thread.id { model.pointedThread = nil } }
            .accessibilityElement(children: renaming ? .contain : .combine).accessibilityAddTraits(.isButton)
            .accessibilityValue([thread.pinned ? "Pinned" : "", thread.background ? HoldDot.behind : "", clocks?.words ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAction(.default, enter).accessibilityAction(named: "Rename", rename)
            .accessibilityAction(named: thread.status.unread == true ? "Mark read" : "Mark unread", turn).accessibilityAction(named: "Archive") { model.perform(.archive, on: thread) }
            .accessibilityAction(named: thread.pinned ? "Unpin" : "Pin") { model.perform(.pin, on: thread) }
        }
        private var hasSigns: Bool { thread.pinned || clocks != nil }
        private func point(_ on: Bool) {
            hovering = on
            if on { came = Voice.now } else { reached = false }
            if on { model.pointedThread = thread.id } else if model.pointedThread == thread.id { model.pointedThread = nil }
            model.expect(on ? thread.id : nil)
        }
        private func enter() {
            // As with a link: beside what is open.
            if NSEvent.modifierFlags.contains(.command), model.offers(.beside, thread) { model.perform(.beside, on: thread) } else { model.enter(thread) }
        }
        private func rename() { model.rename(thread.id) }
        private func turn() { if let unread = thread.status.unread { model.mark(thread.id, unread: !unread) } }
        private func line(_ deeds: [Deed]) -> some View {
            HStack(spacing: beside ? 8 : 10) {
                if let number { Text("\(number)").font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(Ink.thread).frame(minWidth: 15, alignment: .trailing) }
                HoldDot(status: thread.status, background: thread.background, next: thread.status.unread.map { $0 ? .idle : .done }, help: thread.status.unread == true ? "Hold to mark read" : "Hold to mark unread", tap: enter, turn: turn)
                if renaming { NameField() } else { Text(thread.title).font(.system(size: Look.title)).foregroundStyle(thread.side ? Ink.soft : Ink.text).lineLimit(1).shimmer(model.retitling.contains(thread.id)).layoutPriority(1) }
                // A name that is cut short gets this room too, until the pointer comes.
                if below > 0, folded || lit {
                    Button { model.foldThread(thread.id) } label: {
                        HStack(spacing: 3) {
                            Chevron(open: !folded)
                            if folded {
                                Text("\(below)").font(.system(size: Look.note)).monospacedDigit().foregroundStyle(Ink.faint)
                                if let tally { Dots(tally: tally) }
                            }
                        }
                        .frame(minWidth: 16, minHeight: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.leading, -3).layoutPriority(2).transition(.opacity)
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
                signs(deeds)
                // One gap after the name is enough.
                .padding(.leading, beside ? -8 : 0).layoutPriority(2)
            }
            .padding(.leading, CGFloat(depth) * Look.indent).padding(.horizontal, beside ? 9 : 11).frame(height: 32)
            .animation(hasSigns ? .easeOut(duration: 0.18) : nil, value: pointed)
        }
        private func buttons(_ deeds: [Deed]) -> some View {
            HStack(spacing: 0) {
                ForEach(deeds, id: \.self) { deed in
                    if deed == .pin, thread.pinned {
                        // Here stands the pin itself.
                        Color.clear.frame(width: Sign.step, height: Sign.step).allowsHitTesting(false)
                    } else if deed == .side, model.forking == thread.id {
                        Spinner(size: 11).frame(width: Sign.step, height: Sign.step)
                    } else {
                        Sign(icon: deed.icon(thread), help: deed.about.isEmpty ? deed.name(thread) : deed.about) { model.perform(deed, on: thread) }
                    }
                }
            }
            // The last one ends where the age does.
            .padding(.trailing, beside ? 4 : 6)
        }
        /// The clock, the pin and the age. The buttons need the room of the age, and the signs move aside for them.
        @ViewBuilder private func signs(_ deeds: [Deed]) -> some View {
            let slot = thread.pinned ? deeds.firstIndex(of: .pin) : nil
            let others = deeds.count - (slot == nil ? 0 : 1), room: CGFloat = max(0, CGFloat(others) * Sign.step - 5)
            // With no other button there is nothing to end before, and the pin goes right to the end.
            let aside: CGFloat = if pointed, let slot { others == 0 ? 5 : CGFloat(slot) * Sign.step } else { 0 }
            HStack(spacing: 0) {
                if !renaming {
                    if let clocks { Sign(icon: clocks.paused ? .pause : .clock, help: (clocks.own.isEmpty ? "" : "Open automation. ") + clocks.words, reach: reach, action: clocks.own.isEmpty ? nil : { model.open(clocks.own) }) }
                    // Under the pointer it is crossed out.
                    if thread.pinned { Sign(icon: lit ? .unpin : .pin, help: "Unpin", reach: reach) { model.perform(.pin, on: thread) }.offset(x: aside) }
                }
                Text(age).fixedSize().font(.system(size: Look.note)).foregroundStyle(Ink.faint).monospacedDigit().opacity(pointed ? 0 : 1)
                    // A long name ends before the buttons. At rest the signs stand in a column, however long ago it was.
                    .frame(minWidth: pointed ? room : hasSigns ? 25 : 0, maxWidth: pointed ? room : nil, alignment: .trailing)
            }
            // The pin is gone, and the button to have it back comes where it was.
            .onChange(of: thread.pinned) { reached = false }
        }
        /// Whoever goes straight for a sign finds it where it was.
        private func reach(_ on: Bool) { if !on { reached = false } else if !hovering || Voice.now - came < 0.06 { reached = true } }
        private var age: String {
            let minutes = Int(max(0, Date.now.timeIntervalSince1970 - thread.updatedAt / 1000) / 60)
            return minutes < 1 ? "now" : minutes < 60 ? "\(minutes)m" : minutes < 1440 ? "\(minutes / 60)h" : "\(minutes / 1440)d"
        }
    }

    /// What stands at the end of a row: a clock or a pin beside the age, and the buttons. All of one size and one step apart, and no
    /// louder than the age until the pointer is on it, as in Quiet Sidebar.
    private struct Sign: View {
        let icon: Icon.Sign, help: String
        var reach: (Bool) -> Void = { _ in }
        let action: (() -> Void)?
        @Kept private var hovering = false
        /// From one to the next, at rest and under the pointer.
        static let step: CGFloat = 22
        var body: some View {
            Button { action?() } label: {
                ZStack { Icon(icon).id(icon).transition(.opacity) }.animation(.easeOut(duration: 0.12), value: icon)
                    .foregroundStyle(hovering && action != nil ? Ink.text : Ink.faint)
                    .frame(width: Self.step, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0; reach($0) }.help(help).accessibilityLabel(help)
        }
    }
}

/// How a thread stands: a coloured dot, or a sign in one tone.
struct StatusDot: View {
    @Environment(IslandModel.self) private var model
    let status: ThreadStatus
    /// Something goes on in the thread beside its agent.
    var background = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.asleep) private var asleep
    var body: some View {
        let mono = model.monochrome, pulses = status == .running && !still && !asleep
        // One ring is enough: a sign that works has a dot in it then.
        let orbits = background && !(mono && status == .running), orbit = mono ? Signs.orbit : Look.orbit
        ZStack {
            if mono { StatusSign(status: status, background: background, turns: !asleep).frame(width: Signs.box, height: Signs.box).transition(.opacity) } else {
                Circle().fill(Ink.status(status)).opacity(pulses ? 0 : 1)
                    .overlay { if pulses { Pulse(color: Ink.status(status)) } }
                    .frame(width: Look.dot, height: Look.dot).transition(.opacity)
            }
            if orbits { Orbit(size: orbit, turns: !still && !asleep).frame(width: orbit, height: orbit).id(mono).transition(.scale(scale: 0.6).combined(with: .opacity)) }
        }
        .frame(width: Look.dot, height: Look.dot)
        .animation(Motion.small, value: orbits).animation(Motion.small, value: mono)
    }
}
