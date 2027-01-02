import PsstCore
import SwiftUI

// The island's own pickers. They hang from the button that opened them and may reach past the island's edge.

private struct MenuAnchor: ViewModifier {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    let kind: MenuKind
    func body(content: Content) -> some View {
        content.background { Spot { geometry.anchors[kind] = $0 } }
    }
}
/// Where something is in the window, whenever somebody asks. Whatever moves it need not say so.
struct Spot: NSViewRepresentable {
    let tell: (@escaping @MainActor () -> CGRect?) -> Void
    final class Mark: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
    func makeNSView(context: Context) -> Mark {
        let mark = Mark()
        tell { [weak mark] in
            guard let mark, let window = mark.window, !mark.isHiddenOrHasHiddenAncestor else { return nil }
            let place = mark.convert(mark.bounds, to: nil)
            return CGRect(x: place.minX, y: window.frame.height - place.maxY, width: place.width, height: place.height)
        }
        return mark
    }
    func updateNSView(_ mark: Mark, context: Context) {}
}
/// A field where an “@”, a “/” or a “$” opens a list. It hangs from the sign and follows it when the field grows.
private struct TagField: ViewModifier {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { _ in if model.menu == .thread || model.isAsking { geometry.nudges += 1 } }
    }
}
extension View {
    func opensMenu(_ kind: MenuKind) -> some View { modifier(MenuAnchor(kind: kind)) }
    func listsThreads() -> some View { modifier(TagField()) }
}

struct MenuLayer: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry

    var body: some View {
        let _ = geometry.nudges
        Placed {
            if let kind = model.shownMenu, let anchor = anchor(of: kind) {
                let width: CGFloat = switch kind {
                case .project: 232
                case .model, .runs: MenuKind.modelsWidth
                case .goings: 300
                case .waits: 400
                case .outcome, .rest: 360
                case .workspace: 292
                case .thread: model.tagSearch?.sign == "@" ? 340 : 400
                case .which: 320
                case .settings: 334
                case .send: 212
                case .plus: 190
                case .deeds: ThreadMenu.width
                }
                let tallest: CGFloat = kind == .model ? 420 : kind == .runs ? 424 : kind.ofSending ? 48 : kind.isPlus ? 226 : 370, foot = geometry.maxHeight + 50, below = foot - anchor.maxY
                // At the foot of a tall window there is no room for it below the button.
                let up = below < tallest && below < anchor.minY && !kind.ofThread, ends = kind == .settings || kind.ofChat || kind.ofSending || kind.isPlus
                Group {
                    switch kind {
                    case .project: ProjectMenu()
                    case .model: ModelMenu()
                    case .runs: RunsMenu()
                    case .goings, .waits, .outcome, .rest: ListMenu(kind: kind)
                    case .workspace: WorkspaceMenu()
                    case .settings: SettingsMenu()
                    case .thread: TagMenu()
                    case .which: WhichMenu()
                    case .send: SendMenu()
                    case .plus: PlusMenu()
                    case .deeds(let id): ThreadMenu(id: id)
                    }
                }
                .padding(6)
                .frame(width: width)
                .background { Card(shape: RoundedRectangle(cornerRadius: 18, style: .continuous)) }
                // SwiftUI hands a click that nothing here takes, as on a word or a ring, on to the chat below.
                .contentShape(Rectangle()).onTapGesture {}
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { geometry.card = $0 }
                .onDisappear { geometry.card = .zero }
                .transition(.scale(scale: 0.93, anchor: kind.ofThread ? UnitPoint(x: 0, y: lifted(kind, anchor, foot) / max(1, tall(kind))) : UnitPoint(x: ends ? 1 : 0, y: up ? 1 : 0)).combined(with: .opacity))
                .frame(height: up ? max(0, anchor.minY - 7) : nil, alignment: .bottom)
                .hung(at: CGPoint(x: kind == .settings || kind.ofSending ? anchor.maxX - width : ends ? max(geometry.island.minX + 20, min(anchor.maxX, geometry.island.maxX - 20) - width) : min(anchor.minX, geometry.island.maxX - width - 20), y: kind.ofThread ? anchor.minY - lifted(kind, anchor, foot) : up ? 0 : anchor.maxY + 7))
                .id(kind)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(Motion.small, value: model.shownMenu)
        .animation(Motion.small, value: model.asking)
    }
    /// The menu of a thread opens at the pointer, and higher where there is not enough room below it.
    private func lifted(_ kind: MenuKind, _ anchor: CGRect, _ foot: CGFloat) -> CGFloat { max(0, anchor.minY + tall(kind) - foot) }
    private func tall(_ kind: MenuKind) -> CGFloat { if case .deeds(let id) = kind { ThreadMenu.height(of: id, in: model) } else { 0 } }
    private func anchor(of kind: MenuKind) -> CGRect? {
        switch kind {
        case .deeds: CGRect(origin: model.deedsAt, size: .zero)
        case .thread: model.tagSearch?.place()
        case .which: model.asking.flatMap { $0.place(in: model.words) }.flatMap { geometry.letters[model.desk]?(NSRange($0, in: model.words).location) }
        default: geometry.anchors[kind]?()
        }
    }
}

/// Puts each card where it says it belongs. It is really there then, and grows out of its own corner. One that is merely drawn
/// at another place would grow out of the corner of the window, and so fly in from afar.
private struct Placed: Layout {
    struct Place: LayoutValueKey { static let defaultValue = CGPoint.zero }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for card in subviews { card.place(at: CGPoint(x: bounds.minX + card[Place.self].x, y: bounds.minY + card[Place.self].y), anchor: .topLeading, proposal: proposal) }
    }
}
private extension View { func hung(at place: CGPoint) -> some View { layoutValue(key: Placed.Place.self, value: place) } }

/// A filter field over a list of options. Arrows move, Enter picks, Esc closes.
private struct OptionList<Option, Label: View>: View {
    @Environment(IslandModel.self) private var model
    let prompt: String
    @Binding var query: String
    /// What stands at the end of the field.
    var marks: MenuMarks?
    let options: [Option]
    let key: KeyPath<Option, String>
    let chosen: String?
    let pick: (Option) -> Void
    /// Enter on a name that is not in the list.
    var missing: () -> Void = {}
    @ViewBuilder let label: (Option) -> Label
    @Kept private var cursor: String?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 4) {
            MarksLine(marks: marks, high: 30) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.faint)
                    TextField(prompt, text: $query).textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Ink.text)
                        .focused($typing)
                        .onKeyPress(.downArrow) { move(1) }
                        .onKeyPress(.upArrow) { move(-1) }
                        .onKeyPress(.escape) { model.closeMenu(); return .handled }
                        .onSubmit { if let option = options.first(where: { $0[keyPath: key] == cursor }) ?? options.first { pick(option) } else { missing() } }
                }
                .padding(.horizontal, 10).frame(height: 30)
            }
            OptionRows(options: options, key: key, chosen: chosen, cursor: $cursor, pick: pick, label: label)
            if options.isEmpty { Text("Nothing found").font(.system(size: 12)).foregroundStyle(Ink.faint).padding(.vertical, 8) }
        }
        .onAppear { typing = true }
        .onChange(of: query) { cursor = query.isEmpty ? nil : options.first?[keyPath: key] }
    }

    private func move(_ step: Int) -> KeyPress.Result {
        let now = options.firstIndex { $0[keyPath: key] == cursor ?? chosen }
        let next = now.map { $0 + step } ?? 0
        if options.indices.contains(next) { cursor = options[next][keyPath: key] }
        return .handled
    }
}

/// The options themselves. The one under the cursor is the one Enter picks.
struct OptionRows<Option, Label: View>: View {
    let options: [Option]
    let key: KeyPath<Option, String>
    let chosen: String?
    @Binding var cursor: String?
    let pick: (Option) -> Void
    @ViewBuilder let label: (Option) -> Label
    /// Where the pointer lay when the rows came or moved under it. It means nothing until it is moved.
    @Kept private var resting = NSEvent.mouseLocation
    private static var row: CGFloat { 29 }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) { ForEach(options, id: key) { row($0) } }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(CGFloat(options.count), 7.5) * Self.row)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .black.opacity(options.count > 7 ? 0.15 : 1), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .onAppear { scroll.scrollTo(chosen, anchor: .center) }
            .onChange(of: cursor) { scroll.scrollTo(cursor); resting = NSEvent.mouseLocation }
            .onChange(of: options.map { $0[keyPath: key] }) { resting = NSEvent.mouseLocation }
        }
    }

    private func row(_ option: Option) -> some View {
        Button { pick(option) } label: {
            HStack(spacing: 8) {
                label(option)
                Spacer(minLength: 6)
                if option[keyPath: key] == chosen { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.text) }
            }
            .padding(.horizontal, 10).frame(height: Self.row)
            .background(cursor == option[keyPath: key] ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { if NSEvent.mouseLocation != resting { cursor = option[keyPath: key] } } else if cursor == option[keyPath: key] { cursor = nil } }
        .id(option[keyPath: key])
    }
}

/// What an “@”, a “/” or a “$” may mean. The names are typed in the message itself, so there is no field.
private struct TagMenu: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        OptionRows(options: model.taggable, key: \.id, chosen: nil,
                   // Enter always takes one, also when the pointer has left the list.
                   cursor: Binding { model.tagRow } set: { if let id = $0 { model.point(at: id) } }, pick: model.tag) { item in
            switch item {
            case .thread(let thread):
                StatusDot(status: thread.status, background: thread.background).frame(width: 15)
                Text(thread.title).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1).layoutPriority(1)
                if thread.projectName != "Personal" { Text(thread.projectName).font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1) }
            case .project(let project):
                Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(Ink.faint).frame(width: 15)
                Text(project.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1).layoutPriority(1)
                Text("project").font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1)
            case .path(let path):
                Image(systemName: path.folder ? "folder" : "doc").font(.system(size: 11)).foregroundStyle(Ink.faint).frame(width: 15)
                Text(path.name + (path.folder ? "/" : "")).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                // The end of the way tells more than its beginning.
                Text(path.home).font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1).truncationMode(.head).help(path.path)
            case .command(let command, let sign):
                let about = [command.hint, command.about].compactMap { $0 }.joined(separator: "  ")
                Image(systemName: Self.symbol(of: command)).font(.system(size: 11)).foregroundStyle(Ink.faint).frame(width: 15)
                Text(sign + command.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1).layoutPriority(1)
                Text(about).font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1).help(about)
            }
        }
    }
    /// The same signs as in bb.
    private static func symbol(of command: Command) -> String {
        switch command.way { case "plan": Plus.plan.symbol; case "goal": Plus.goal.symbol; default: command.source == "skill" ? Plus.skills.symbol : "terminal" }
    }
}

/// What can be added to the message, as behind the plus of bb. The caret stays in the text.
private struct PlusMenu: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        OptionRows(options: model.plusRows, key: \.rawValue, chosen: nil, cursor: Binding { model.plusRow?.rawValue } set: { model.plusRow = $0.flatMap(Plus.init) }, pick: model.add) { one in
            Image(systemName: one.symbol).font(.system(size: 11)).foregroundStyle(Ink.faint).frame(width: 15)
            Text(one.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
        }
    }
}

private struct ProjectMenu: View {
    @Environment(IslandModel.self) private var model
    @Kept private var query = ""
    @Kept private var making: Making?
    private enum Making { case new, folder }
    private var known: Bool { model.projects.contains { $0.label.localizedCaseInsensitiveCompare(query) == .orderedSame } }

    var body: some View {
        switch making {
        case .new: NewProject(name: query.isEmpty ? model.route?.newProject ?? "" : query, choose: choose)
        case .folder: FolderPath()
        case nil:
            VStack(spacing: 4) {
                OptionList(prompt: "Project", query: $query,
                           options: model.projects.filter { query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) },
                           key: \.id, chosen: model.wantsProject ? nil : model.project?.id, pick: { model.pick(project: $0); model.closeMenu() }, missing: name) { project in
                    Image(systemName: project.personal ? "tray" : "folder").font(.system(size: 11)).foregroundStyle(Ink.faint).frame(width: 15)
                    Text(project.label).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                }
                Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8)
                Onward(symbol: "plus", weight: .semibold, name: query.isEmpty || known ? Makes.new : "Create “\(query)”", action: name)
            }
        }
    }
    private func name() {
        if known { query = "" }
        withAnimation(Motion.small) { making = .new }
    }
    /// With the window of macOS, if the folders of this Mac are those of bb.
    private func choose() {
        guard model.snapshot?.here == true else { return withAnimation(Motion.small) { making = .folder } }
        model.closeMenu()
        model.onAddFolder?()
    }
}

/// What Send does for whoever holds it, in the words bb has for that.
private struct SendMenu: View {
    @Environment(IslandModel.self) private var model
    @Kept private var hovering = false
    var body: some View {
        // While the menu goes, it still says what it said.
        if let way = model.otherWay {
            let (symbol, name, about) = switch way { case .to(let way): (way.symbol, way.name, way.about); case .openInBB: ("arrow.up.forward.app", "Send", "and open it in bb") }
            Button { model.closeMenu(); model.submit(other: true) } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.soft).frame(width: 17)
                    Text(name).foregroundStyle(Ink.text)
                    Text(about).foregroundStyle(Ink.faint)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12.5)).lineLimit(1).padding(.horizontal, 10).frame(height: 30)
                .background(hovering ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }.help(name + " " + about + model.hint(.sendAndOpen))
        }
    }
}

/// Where the next thread works: on which machine, if there are several, and in whose files.
private struct WorkspaceMenu: View {
    @Environment(IslandModel.self) private var model
    /// The page with the copies that other threads work in.
    @Kept private var joining = false
    @Kept private var query = ""
    var body: some View {
        if joining { Copies(query: $query).transition(.opacity) } else {
            let machines = model.severalMachines ? model.machines : [], ways = model.ways, others = model.copies.filter { one in !ways.contains(.with(one)) }
            VStack(spacing: 0) {
                if !machines.isEmpty {
                    MenuTitle(Machines.name, first: true)
                    ForEach(machines) { one in
                        let ready = model.isReady(one)
                        Line(symbol: one.symbol, name: one.name, note: !one.isOn ? Machines.off : ready ? "" : Machines.none, chosen: one.id == model.home) { model.pick(machine: one) }
                            .disabled(!one.isOn || !ready).help(ready ? "" : Machines.missing)
                    }
                    if !ways.isEmpty { Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 5) }
                }
                ForEach(ways, id: \.id) { way in Line(symbol: way.symbol(model.machine), name: way.name, about: way.about, chosen: way == model.place) { model.pick(files: way); model.closeMenu() } }
                if !others.isEmpty { Onward(symbol: "arrow.triangle.merge", weight: .regular, name: ways.contains(where: \.isShared) ? "Join another worktree…" : "Join a worktree…", wide: true) { withAnimation(Motion.small) { joining = true } }.padding(.top, 2) }
            }
            .focusable().focusEffectDisabled()
            .onKeyPress(.escape) { model.closeMenu(); return .handled }
            .transition(.opacity)
        }
    }
    private struct Copies: View {
        @Environment(IslandModel.self) private var model
        @Binding var query: String
        var body: some View {
            OptionList(prompt: "Work together with", query: $query,
                       options: model.copies.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.name?.localizedCaseInsensitiveContains(query) == true },
                       key: \.id, chosen: model.sharing?.id, pick: { model.pick(files: .with($0)); model.closeMenu() }) { one in
                Text(one.title).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1).layoutPriority(1)
                if let name = one.name { Text(name).font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1).truncationMode(.head) }
            }
        }
    }
    private struct Line: View {
        let symbol: String, name: String
        /// `about`: what it means for the files of the user.
        var about = "", note = ""
        let chosen: Bool
        let action: () -> Void
        @Kept private var hovering = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            Button(action: action) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(Ink.faint).frame(width: 17)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.system(size: 12.5)).foregroundStyle(enabled ? Ink.text : Ink.faint).lineLimit(1)
                        if !about.isEmpty { Text(about).font(.system(size: 11)).foregroundStyle(Ink.faint).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                    }
                    Spacer(minLength: 6)
                    if !note.isEmpty { Text(note).font(.system(size: 11.5)).foregroundStyle(Ink.faint) }
                    if chosen { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.text) }
                }
                .padding(.horizontal, 10).padding(.vertical, about.isEmpty ? 6 : 8)
                .background(hovering && enabled ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }
}

/// A line that leads on, below a list or a field.
private struct Onward: View {
    let symbol: String, weight: Font.Weight, name: String
    /// In line with names that have a wider sign.
    var wide = false
    let action: () -> Void
    @Kept private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: wide ? 9 : 8) {
                Image(systemName: symbol).font(.system(size: 11, weight: weight)).frame(width: wide ? 17 : 15)
                Text(name).font(.system(size: 12.5)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(hovering ? Ink.text : Ink.soft)
            .padding(.horizontal, 10).frame(height: 29)
            .background(hovering ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}

/// A name is enough: the folder is the one in the settings. Or one that is there already is chosen in its place.
private struct NewProject: View {
    @Environment(IslandModel.self) private var model
    @Kept var name: String
    let choose: () -> Void
    var body: some View {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines), isPath = typed.hasPrefix("/") || typed.hasPrefix("~")
        VStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 3) {
                Asked(symbol: isPath ? "folder" : "folder.badge.plus", prompt: "Project name", text: $name, ready: !typed.isEmpty, does: isPath ? Makes.there : "Create the project") {
                    if isPath { model.addProject(of: typed) } else { model.addProject(typed) }
                }
                Group {
                    if isPath { Text(Makes.there).font(.system(size: 11)).foregroundStyle(Ink.faint).lineLimit(1) } else { Place(folder: model.settings?.projectsFolder ?? "~/projects", name: typed.isEmpty ? "…" : typed) }
                }
                .padding(.leading, 25)
            }
            .padding(.leading, 9).padding(.trailing, 4).padding(.vertical, 5)
            Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8)
            Onward(symbol: "folder", weight: .regular, name: Makes.choose, action: choose)
        }
    }

    /// Where it will be. A click takes another folder for it, and for those after it.
    private struct Place: View {
        @Environment(IslandModel.self) private var model
        let folder: String, name: String
        @Kept private var hovering = false
        var body: some View {
            Button { model.onChooseFolder?() } label: {
                Text(folder + "/" + name).font(.system(size: 11)).foregroundStyle(hovering ? Ink.text : Ink.faint).lineLimit(1).truncationMode(.middle).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(model.snapshot?.here != true)
            .onHover { hovering = $0 && model.snapshot?.here == true }.help(hovering ? "Choose another folder" : "")
        }
    }
}

/// bb runs on another machine, and this Mac cannot show the folders there.
private struct FolderPath: View {
    @Environment(IslandModel.self) private var model
    @Kept private var path = ""
    var body: some View {
        let typed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 3) {
            Asked(symbol: "folder", prompt: "Path of the folder", text: $path, ready: typed.hasPrefix("/") || typed.hasPrefix("~"), does: Makes.there) { model.addProject(of: typed) }
            Text("Where bb runs, from ~ or /").font(.system(size: 11)).foregroundStyle(Ink.faint).lineLimit(1).padding(.leading, 25)
        }
        .padding(.leading, 9).padding(.trailing, 4).padding(.vertical, 5)
    }
}

/// One line to type, and an arrow that is white once there is enough in it.
private struct Asked: View {
    @Environment(IslandModel.self) private var model
    let symbol: String, prompt: String
    @Binding var text: String
    let ready: Bool, does: String
    let action: () -> Void
    @FocusState private var typing: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.soft).frame(width: 17)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Ink.text)
                .focused($typing).onSubmit { if ready { action() } }.onKeyPress(.escape) { model.closeMenu(); return .handled }
            Button(action: action) {
                Image(systemName: "arrow.up").font(.system(size: 10.5, weight: .bold)).foregroundStyle(ready ? .black : Ink.faint)
                    .frame(width: 22, height: 22).background(ready ? .white : Ink.fill, in: Circle())
            }
            .buttonStyle(.plain).disabled(!ready).accessibilityLabel(does)
        }
        .onAppear { typing = true }
    }
}

private struct ModelMenu: View {
    @Environment(IslandModel.self) private var model
    @Kept private var query = ""
    @Kept private var tab: String?

    private var models: [Model] { model.modelsThere.filter { !$0.isAlias } }
    private var providers: [(id: String, name: String)] {
        var seen = Set<String>()
        return models.filter { seen.insert($0.providerId).inserted }.map { ($0.providerId, $0.providerName) }
    }
    private var provider: String? { tab ?? model.model?.providerId ?? providers.first?.id }

    var body: some View {
        let tiers = model.tiers ?? [], marks = MenuMarks(tiers, model.tier, pick: model.speed(up:)), tabs = providers.count > 1 && query.isEmpty
        VStack(spacing: 4) {
            if tabs {
                MarksLine(marks: marks, high: 24) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 2) { ForEach(providers, id: \.id) { tabButton($0.id, $0.name) } }.padding(.trailing, 10)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .mask { HStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 12) } }
                }
            }
            OptionList(prompt: "Model", query: $query, marks: tabs ? nil : marks,
                       options: models.filter { query.isEmpty ? $0.providerId == provider : $0.name.localizedCaseInsensitiveContains(query) },
                       key: \.key, chosen: model.model?.key, pick: { model.pick(model: $0); if !query.isEmpty { model.closeMenu() } }) { option in
                Text(option.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                if !query.isEmpty { Text(option.providerName).font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1) }
            }
            let effort = model.effort.flatMap { level in model.model.flatMap { $0.efforts.count > 1 ? (level, $0.efforts) : nil } }
            if effort != nil || model.mode != nil || tiers.count > 1 {
                Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8).padding(.top, 2)
            }
            if let (level, levels) = effort { Scale(effort: level, of: levels, pick: model.pick(effort:)) }
            if let tier = model.tier, tiers.count > 1 { Scale(speed: tier, of: tiers, pick: model.speed(up:)) }
            if let mode = model.mode { Allowance(provider: model.model?.providerId, mode: mode, modes: model.modes, pick: model.allow) }
        }
    }

    private func tabButton(_ id: String, _ name: String) -> some View {
        Button { withAnimation(Motion.small) { tab = id } } label: {
            Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(id == provider ? Ink.text : Ink.faint)
                .padding(.horizontal, 9).frame(height: 24)
                .background(id == provider ? Ink.hover : .clear, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// What an open thread goes on with.
private struct RunsMenu: View {
    @Environment(IslandModel.self) private var model
    @Kept private var query = ""
    var body: some View {
        if let ahead = model.ahead {
            let tier = model.pinnedId.flatMap(model.tier(of:)), tiers = model.pinnedId.flatMap(model.tiers(of:)) ?? []
            VStack(spacing: 4) {
                OptionList(prompt: "Model", query: $query, marks: MenuMarks(tiers, tier, context: model.pinnedId.flatMap(model.chat(of:))?.context, pick: model.goOn(at:)),
                           options: ahead.others.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) },
                           key: \.key, chosen: ahead.model?.key, pick: { model.goOn(with: $0); if !query.isEmpty { model.closeMenu() } }) { option in
                    Text(option.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                }
                Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8).padding(.top, 2)
                if let chosen = ahead.model, let level = ahead.effort, chosen.efforts.count > 1 {
                    Scale(effort: level, of: chosen.efforts) { model.goOn(effort: $0) }
                }
                if let tier, tiers.count > 1 { Scale(speed: tier, of: tiers, pick: model.goOn(at:)) }
                if let mode = ahead.mode { Allowance(provider: ahead.model?.providerId, mode: mode, modes: ahead.modes, pick: model.goOn(allowing:)) }
                Text("From the next turn on").font(.system(size: 11)).foregroundStyle(Ink.faint)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(height: 24)
            }
        }
    }
}

private struct MenuMarks {
    /// Nil: there is none, or there are several and they are a scale.
    let fast: Tier?, isFast: Bool, context: ContextUse?
    let pick: (String) -> Void
    init(_ tiers: [Tier], _ tier: String?, context: ContextUse? = nil, pick: @escaping (String) -> Void) {
        fast = tier != nil && tiers.count == 1 ? tiers.first : nil
        isFast = fast != nil && fast?.id == tier
        (self.context, self.pick) = (context, pick)
    }
}
/// The signs at the upper end of the menu, in its first line: Fast mode, and how full the context is. Under the pointer the
/// ring says it in numbers, in the place of whatever else stands in that line.
private struct MarksLine<Content: View>: View {
    let marks: MenuMarks?, high: CGFloat
    @ViewBuilder let content: Content
    @Kept private var pointed = false
    private var tells: Bool { pointed && context != nil }
    private var fast: Tier? { marks?.fast }
    private var context: ContextUse? { marks?.context }
    private var room: CGFloat { CGFloat([fast != nil, context != nil].count(where: \.self)) * Marks.size }

    var body: some View {
        content.padding(.trailing, room == 0 ? 0 : room + 2).opacity(tells ? 0 : 1).allowsHitTesting(!tells)
            .overlay(alignment: .leading) { if tells, let context { Told(context: context).transition(.opacity) } }
            .overlay(alignment: .trailing) {
                HStack(spacing: 0) {
                    if let marks, let fast { Bolt(tier: fast, on: marks.isFast) { marks.pick(marks.isFast ? Tier.usual : fast.id) } }
                    if let context {
                        Ring(context: context, lit: tells).frame(width: Marks.size, height: high).contentShape(Rectangle())
                            .background { Capsule().fill(tells ? Ink.hover : .clear).frame(height: 24) }
                            .onHover { on in withAnimation(.easeOut(duration: 0.14)) { pointed = on } }
                            .accessibilityElement().accessibilityLabel("Context: \(context.percent)% used, \(context.words) tokens")
                    }
                }
                .frame(height: high)
            }
    }

    /// Filled: it is fast. Another click, and it goes at the usual speed.
    private struct Bolt: View {
        let tier: Tier, on: Bool, action: () -> Void
        @Kept private var hovering = false
        var body: some View {
            Button(action: action) {
                Image(systemName: on ? Marks.fast : Marks.usual).font(.system(size: Marks.sign, weight: .medium)).contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(on ? Ink.model : hovering ? Ink.text : Ink.faint).frame(width: Marks.size, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .animation(Motion.small, value: on)
            .help(["\(tier.label) mode", tier.about].filter { !$0.isEmpty }.joined(separator: ". "))
            .accessibilityLabel("\(tier.label) mode").accessibilityValue(on ? "On" : "Off").accessibilityAddTraits(.isToggle)
        }
    }
    private struct Told: View {
        let context: ContextUse
        var body: some View {
            HStack(spacing: 6) {
                Text("Context").foregroundStyle(Ink.faint)
                Text(context.words).foregroundStyle(Ink.soft)
                Text("\(context.percent)%").foregroundStyle(context.tint ?? Ink.text)
            }
            .font(.system(size: 11.5, weight: .medium)).monospacedDigit().lineLimit(1).fixedSize().padding(.leading, 9)
        }
    }
    /// The one that stands beside the model in the chat.
    private struct Ring: View {
        let context: ContextUse, lit: Bool
        var body: some View {
            let wide = Marks.ring * 2.5 / 11
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: wide)
                // The round end alone would already look like a few percent.
                if context.percent > 0 {
                    Circle().trim(from: 0, to: max(context.share, 0.01)).stroke(context.tint ?? (lit ? Ink.text : Ink.soft), style: StrokeStyle(lineWidth: wide, lineCap: .round)).rotationEffect(.degrees(-90))
                }
            }
            .frame(width: Marks.ring - wide, height: Marks.ring - wide)
        }
    }
}
private extension ContextUse {
    /// Nil: there is enough of it left.
    var tint: Color? { switch level { case .soft: nil; case .risk: Ink.risk; case .failed: Ink.failed } }
}

/// How hard the model thinks, or how much it may do by itself, as a scale to click on. The pointer previews a level's name.
private struct Scale<Level: Hashable>: View {
    let title: String
    let levels: [Level]
    let level: Level
    let tint: (Level) -> Color
    let name: (Level) -> String
    var about: (Level) -> String = { _ in "" }
    /// Has a sign beside the title, and says when the pointer is on it.
    var explain: ((Bool) -> Void)?
    let pick: (Level) -> Void
    @Kept private var pointed: Level?

    var body: some View {
        let shown = pointed ?? level, reach = levels.firstIndex(of: shown) ?? 0, tint = tint(shown)
        VStack(spacing: 5) {
            HStack(spacing: 0) {
                Text(title).foregroundStyle(Ink.faint)
                if let explain { InfoSign(pointed: explain).frame(height: 14).padding(.leading, 1).accessibilityLabel(levels.map { "\(name($0)): \(about($0))" }.joined(separator: " ")) }
                Spacer(minLength: 8)
                Text(name(shown)).foregroundStyle(tint).contentTransition(.interpolate)
            }
            .font(.system(size: 11.5, weight: .medium)).help(about(shown))
            // With a single one there is something to know and nothing to choose.
            if levels.count > 1 {
                HStack(spacing: 3) {
                    ForEach(Array(levels.enumerated()), id: \.element) { index, item in
                        Button { pick(item) } label: {
                            Capsule().fill(index <= reach ? tint.opacity(pointed == nil ? 0.9 : 0.6) : Ink.hover).frame(height: 5)
                                .frame(height: 18).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(about(item))
                        .onHover { if $0 { pointed = item } else if pointed == item { pointed = nil } }
                        .accessibilityLabel("\(title): \(name(item))")
                    }
                }
            }
        }
        .padding(.horizontal, 10).padding(.top, 7).padding(.bottom, levels.count > 1 ? 3 : 8)
        .animation(Motion.small, value: shown)
    }
}

extension Scale where Level == String {
    init(effort: String, of levels: [String], pick: @escaping (String) -> Void) {
        self.init(title: "Effort", levels: levels, level: effort, tint: { _ in Ink.model }, name: Effort.name, pick: pick)
    }
}

extension Scale where Level == String {
    /// How fast the model answers, where there is more to it than on and off.
    init(speed: String, of tiers: [Tier], pick: @escaping (String) -> Void) {
        func one(_ id: String) -> Tier? { tiers.first { $0.id == id } }
        self.init(title: "Speed", levels: [Tier.usual] + tiers.map(\.id), level: speed, tint: { _ in Ink.model }, name: { one($0)?.label ?? Tier.usualName }, about: { one($0)?.about ?? "" }, pick: pick)
    }
}

/// What the agent may do by itself. Beside the menu stands what each of the modes means with this agent, for as long as the pointer is on the sign.
private struct Allowance: View {
    @Environment(Geometry.self) private var geometry
    let provider: String?, mode: Mode, modes: [Mode]
    let pick: (Mode) -> Void
    @Kept private var explains = false
    @Kept private var end: CGFloat = 0
    private static let width: CGFloat = 250
    var body: some View {
        Scale(title: "Permissions", levels: modes, level: mode, tint: { $0 == .full ? Ink.risk : Ink.soft }, name: \.name, about: { $0.about(for: provider) },
              explain: { on in withAnimation(.easeOut(duration: 0.12)) { explains = on } }, pick: pick)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { end = $0 }
            .overlay(alignment: .bottom) {
                if explains {
                    // At the right, unless that is past the island. Never behind the notch.
                    let away: CGFloat = end + Self.width <= geometry.island.maxX + 40 ? 1 : -1, top = geometry.bandHeight + 6
                    words.besideMenu(width: Self.width)
                        .visualEffect { card, place in card.offset(y: max(0, top - place.frame(in: .global).minY)) }
                        .offset(x: away * (MenuKind.modelsWidth + Self.width + 16) / 2).transition(.opacity.combined(with: .offset(x: away * -6)))
                }
            }
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(modes, id: \.self) { one in
                VStack(alignment: .leading, spacing: 2) {
                    Text(one.name).fontWeight(.medium).foregroundStyle(one == .full ? Ink.risk : Ink.text)
                    Text(one.about(for: provider)).foregroundStyle(Ink.soft).lineSpacing(1.5)
                }
            }
        }
        .font(.system(size: 12))
    }
}

/// Stands above the settings that belong together.
struct MenuTitle: View {
    let title: String, first: Bool
    init(_ title: String, first: Bool = false) { (self.title, self.first) = (title, first) }
    var body: some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.faint)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.top, first ? 5 : 11).padding(.bottom, 3)
            .accessibilityAddTraits(.isHeader)
    }
}

/// So low that all of them fit under the notch of a laptop.
private let settingRow: CGFloat = 31

/// What a setting is for. The words stand beside the menu for as long as the pointer is on the sign.
private struct Info: View {
    struct Said: Equatable, Sendable { let text: String, at: CGFloat }
    static let space = "settings", width: CGFloat = 216
    let text: String
    @Environment(\.explain) private var explain
    @Kept private var at: CGFloat = 0
    var body: some View {
        InfoSign { explain($0 ? Said(text: text, at: at) : nil) }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).midY } action: { at = $0 }
            .padding(.leading, -5)
            .accessibilityLabel(text)
    }
}
private struct InfoSign: View {
    let pointed: (Bool) -> Void
    @Kept private var hovering = false
    var body: some View {
        Image(systemName: "info.circle").font(.system(size: 10.5)).foregroundStyle(hovering ? Ink.text : Ink.faint).opacity(hovering ? 1 : 0.7)
            .frame(width: 20, height: 26).contentShape(Rectangle())
            .onHover { hovering = $0; pointed($0) }
    }
}
private extension View {
    /// Words on a card of their own. The pointer goes through it.
    func besideMenu(width: CGFloat) -> some View {
        fixedSize(horizontal: false, vertical: true).padding(.horizontal, 13).padding(.vertical, 10).frame(width: width, alignment: .leading)
            .background { Card(shape: RoundedRectangle(cornerRadius: 13, style: .continuous)) }.allowsHitTesting(false)
    }
}
private struct ExplainKey: EnvironmentKey { static let defaultValue: @MainActor @Sendable (Info.Said?) -> Void = { _ in } }
private extension EnvironmentValues {
    var explain: @MainActor @Sendable (Info.Said?) -> Void { get { self[ExplainKey.self] } set { self[ExplainKey.self] = newValue } }
}
/// The sign, the name and the words of a setting.
private struct SettingName: View {
    let title: String, symbol: String, info: String
    private var outcome: Outcome?
    init(_ title: String, _ symbol: String, _ info: String) { (self.title, self.symbol, self.info) = (title, symbol, info) }
    init(_ outcome: Outcome) {
        self.init(outcome.setting.name, "", outcome.setting.info)
        self.outcome = outcome
    }
    var body: some View {
        HStack(spacing: 9) {
            Group { if let outcome { OutcomeSign(kind: outcome, size: 11) } else { Image(systemName: symbol).font(.system(size: 11.5)) } }.foregroundStyle(Ink.faint).frame(width: 17)
            Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
            Info(text: info)
        }
    }
}

private struct SettingsMenu: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    @Kept private var said: Info.Said?
    var body: some View {
        // All of it at once, unless the screen is a very low one.
        ScrollView { page }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            .frame(maxHeight: geometry.maxHeight).fixedSize(horizontal: false, vertical: true)
            .coordinateSpace(name: Info.space)
            .environment(\.explain) { next in withAnimation(.easeOut(duration: 0.12)) { said = next } }
            .overlay(alignment: .topLeading) {
                if let said, !model.choosesKeys {
                    Text(said.text).font(.system(size: 12)).foregroundStyle(Ink.text).lineSpacing(1.5).besideMenu(width: Info.width)
                        // Beside its line, however many lines there are.
                        .frame(height: 0).offset(x: -Info.width - 14, y: max(said.at, 30))
                        .transition(.opacity.combined(with: .offset(x: 6))).id(said.text)
                }
            }
    }
    @ViewBuilder private var page: some View {
        if model.choosesKeys { ShortcutsPage { withAnimation(Motion.small) { model.choosesKeys = false } }.transition(.opacity) } else if let settings = model.settings {
            VStack(spacing: 0) {
                if let update = model.update { NewVersion(update: update) }
                MenuTitle("Appearance", first: model.update == nil)
                Darkness()
                row("Lively eyes", "eyes", settings.liveEyes, "liveEyes", "The logo in the notch blinks, and looks around while threads work.")
                MenuTitle("Window")
                row("Sidebar", "sidebar.left", settings.sidebar, "sidebar", "The list of threads stands at the left, beside an open chat, too. Without it the list is below the field of a new thread, and the window is smaller.")
                row("Widen for two columns", "rectangle.split.2x1", settings.widen, "widen", "The window gets wider while chats or files stand side by side, and goes back after that.")
                Either("Side chats and files", "plus.bubble", "Where they open: below their thread, or beside it. A side chat knows what was said in its thread, and says nothing there.", "Below", "Beside", second: settings.sideChat == "beside") { model.set("sideChat", $0 ? "beside" : "below") }
                Row(name: SettingName(.changes), on: settings.showChanges) { model.set("showChanges", !settings.showChanges) }
                Row(name: SettingName(.pull), on: settings.showPullRequest) { model.set("showPullRequest", !settings.showPullRequest) }
                MenuTitle("Threads and projects")
                row("Tell about all threads", "bell", settings.allAlerts, "allAlerts", "When a thread ends, fails or asks you something, a note drops out of the notch. Turned off, that is only for threads you started in Psst.")
                row("Group by project", "square.stack.3d.up", settings.groupByProject, "groupByProject", "In the list, the threads of a project stand together below its name.")
                Either("Order", "arrow.up.arrow.down", Look.sorting.about, Look.sorting.recent, Look.sorting.stable, second: settings.sortOrder == "stable") { model.set("sortOrder", $0 ? "stable" : "recent") }
                ReadAfter(seconds: settings.readAfterSeconds)
                ProjectsFolder(folder: settings.projectsFolder)
                MenuTitle("Words and voice")
                row(Reading.smart.name, "sparkles", settings.smartReading, "smartReading", Reading.smart.about)
                if settings.smartReading { row(Reading.atOnce.name, "return", settings.sendAtOnce, "sendAtOnce", Reading.atOnce.about) }
                row("Send after a pause", "timer", settings.autoSend, "autoSend", "Sends what you dictate as soon as you stop talking. Turned off, you \(settings.smartReading ? "say “send it” or " : "")press Enter.")
                row("Sounds", "speaker.wave.2", settings.sounds, "sounds", "A quiet sound when something is sent, a screenshot is taken, or a thread ends or needs you.")
                Text(model.snapshot?.voice.map { "Dictation is read by \($0), as in bb" } ?? "No dictation: voice is off in bb")
                    .font(.system(size: 11)).foregroundStyle(Ink.faint).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(height: 24)
                MenuTitle("More")
                MoreRow(title: "Shortcuts", symbol: "command", note: model.shortcuts == Shortcuts() ? "" : "Changed") { withAnimation(Motion.small) { model.choosesKeys = true } }
                MoreRow(title: "First steps", symbol: "hand.wave", note: "", action: model.showFirstSteps)
                TurnOff()
            }
            .transition(.opacity)
        }
    }
    private func row(_ title: String, _ symbol: String, _ on: Bool, _ key: String, _ info: String) -> some View { Row(name: SettingName(title, symbol, info), on: on) { model.set(key, !on) } }

    private struct Row: View {
        let name: SettingName, on: Bool
        let flip: () -> Void
        @Kept private var hovering = false
        var body: some View {
            Button(action: flip) {
                HStack(spacing: 9) {
                    name
                    Spacer(minLength: 6)
                    Switch(on: on)
                }
                .padding(.horizontal, 10).frame(height: settingRow)
                .background(hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityValue(on ? "on" : "off")
        }
    }
}

/// What bb can install, and what has become of it.
private struct NewVersion: View {
    @Environment(IslandModel.self) private var model
    let update: Update
    @Kept private var hovering = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                SettingName("Psst \(update.version) is there", "arrow.down.circle", "bb installs it and then builds the app anew on your Mac. Psst leaves the notch for one to three minutes and comes back by itself. Your settings and the permissions stay.")
                Spacer(minLength: 6)
                if update.busy { Text("Installing…").font(.system(size: 12)).foregroundStyle(Ink.soft) } else {
                    Button("Update", action: model.installUpdate).buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.black)
                        .padding(.horizontal, 10).frame(height: 22).background(hovering ? .white : Ink.text, in: Capsule()).contentShape(Capsule())
                        .onHover { hovering = $0 }
                }
            }
            .frame(height: settingRow)
            if let problem = update.problem, !update.busy {
                Text(problem).font(.system(size: 11)).foregroundStyle(Ink.faint).lineLimit(4).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 26).padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 10).padding(.top, 2)
    }
}

/// Takes Psst out of the notch. Only bb can bring it back, so that is said first.
private struct TurnOff: View {
    @Environment(IslandModel.self) private var model
    @Kept private var asks = false
    @Kept private var hovering = false
    @Kept private var pointed = false
    var body: some View {
        Button { asks.toggle() } label: {
            HStack(spacing: 9) {
                Image(systemName: "power").font(.system(size: 11.5)).foregroundStyle(Ink.faint).frame(width: 17)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Turn Psst off").font(.system(size: 12.5)).foregroundStyle(Ink.text)
                    if asks { Text("Back on in bb: Settings → Psst").font(.system(size: 11)).foregroundStyle(Ink.soft).transition(.opacity) }
                }
                .lineLimit(1).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: asks ? 50 : settingRow)
            .background(hovering || asks ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .overlay(alignment: .trailing) {
            if asks {
                Button("Turn off", action: model.turnOff).buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.black)
                    .padding(.horizontal, 12).frame(height: 26).background(pointed ? .white : Ink.text, in: Capsule()).contentShape(Capsule())
                    .onHover { pointed = $0 }
                    .padding(.trailing, 12).transition(.opacity)
            }
        }
        .animation(Motion.small, value: asks)
    }
}

/// Leads to a page of its own.
private struct MoreRow: View {
    let title: String, symbol: String, note: String
    let action: () -> Void
    @Kept private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(Ink.faint).frame(width: 17)
                Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                Spacer(minLength: 6)
                Text(note).font(.system(size: 12)).foregroundStyle(Ink.faint)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.faint)
            }
            .padding(.horizontal, 10).frame(height: settingRow)
            .background(hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Where new projects go.
private struct ProjectsFolder: View {
    let folder: String
    var body: some View {
        HStack(spacing: 9) {
            SettingName("Projects folder", "folder", "A project you make in Psst gets a folder with its name in here.")
            Spacer(minLength: 6)
            FolderPill(folder: folder)
        }
        .padding(.horizontal, 10).frame(height: settingRow)
    }
}

/// The folder for new projects. A click opens the window of macOS for choosing one. If bb runs on another machine, this Mac
/// does not see its folders, and the path is typed in place.
struct FolderPill: View {
    @Environment(IslandModel.self) private var model
    let folder: String
    var size: CGFloat = 12, height: CGFloat = 22
    @Kept private var text: String?
    @Kept private var hovering = false
    @FocusState private var typing: Bool
    var body: some View {
        Group {
            if let text {
                TextField("~/projects", text: Binding { text } set: { self.text = $0 }).textFieldStyle(.plain).foregroundStyle(Ink.text).frame(width: 112)
                    .focused($typing).onSubmit(save)
                    .onKeyPress(.escape) { self.text = nil; return .handled }
                    .task {
                        // Not at once: the click that brought the field here still gives the keyboard to another one.
                        try? await Task.sleep(for: .milliseconds(120))
                        typing = true
                    }
                    .onChange(of: typing) { if !typing { save() } }
            } else {
                Button { if model.snapshot?.here == false { text = folder } else { model.onChooseFolder?() } } label: {
                    Text(short).foregroundStyle(Ink.text).fixedSize()
                        .padding(.horizontal, height * 0.42).frame(height: height).contentShape(Capsule())
                }
                .buttonStyle(.plain).padding(.horizontal, -height * 0.42)
            }
        }
        .font(.system(size: size))
        .padding(.horizontal, height * 0.42).frame(height: height)
        .background(text != nil || hovering ? Ink.hover : Ink.fill, in: Capsule())
        .onHover { hovering = $0 }
        .help(short == folder ? "" : folder)
        .accessibilityLabel("Projects folder: \(folder)")
    }
    /// The end of a long path says most: "…/work/clients".
    private var short: String {
        guard folder.count > 22 else { return folder }
        let end = folder.suffix(21)
        return "…" + (end.dropLast().firstIndex(of: "/").map { end[$0...] } ?? end)
    }
    private func save() {
        guard let typed = text?.trimmingCharacters(in: .whitespaces) else { return }
        text = nil
        // A name alone is meant to be at home.
        let path = typed.hasPrefix("/") || typed.hasPrefix("~") ? typed : "~/" + typed
        if !typed.isEmpty, path != folder { model.set("projectsFolder", path) }
    }
}

/// One of two things. A click anywhere on the line takes the other one.
private struct Either: View {
    let name: SettingName, first: String, other: String, second: Bool
    let pick: (Bool) -> Void
    @Kept private var hovering = false
    init(_ title: String, _ symbol: String, _ info: String, _ first: String, _ other: String, second: Bool, pick: @escaping (Bool) -> Void) {
        (name, self.first, self.other, self.second, self.pick) = (SettingName(title, symbol, info), first, other, second, pick)
    }
    var body: some View {
        Button { pick(!second) } label: {
            HStack(spacing: 9) {
                name
                Spacer(minLength: 6)
                HStack(spacing: 0) {
                    side(first, !second)
                    side(other, second)
                }
                .background(Ink.fill, in: Capsule())
                .animation(Motion.small, value: second)
            }
            .padding(.leading, 10).padding(.trailing, 10).frame(height: settingRow)
            .background(hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityValue(second ? other : first)
    }
    private func side(_ name: String, _ on: Bool) -> some View {
        Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(on ? Ink.text : Ink.faint)
            .padding(.horizontal, 9).frame(height: 22).background(on ? Ink.hover : .clear, in: Capsule())
    }
}

/// How dark the glass is. The window shows it at once, so there is no number to read.
private struct Darkness: View {
    @Environment(IslandModel.self) private var model
    @Kept private var hovering = false
    private static let track: CGFloat = 126, knob: CGFloat = 14
    var body: some View {
        let step = model.darkness, reach = (Self.track - Self.knob) * CGFloat(step) / CGFloat(IslandModel.darkest)
        HStack(spacing: 9) {
            SettingName("Darkness", "circle.lefthalf.filled", "How dark the glass of the window is.")
            Spacer(minLength: 6)
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.hover).frame(height: 4)
                Capsule().fill(Ink.soft).frame(width: reach + Self.knob / 2, height: 4)
                Circle().fill(.white).frame(width: Self.knob, height: Self.knob).offset(x: reach)
            }
            .frame(width: Self.track, height: settingRow).contentShape(Rectangle())
            .animation(Motion.small, value: step)
            .gesture(DragGesture(minimumDistance: 0).onChanged { move(to: $0.location.x) }.onEnded { move(to: $0.location.x, kept: true) })
        }
        .padding(.horizontal, 10).frame(height: settingRow)
        .background(hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore).accessibilityLabel("Darkness").accessibilityValue("\(step) of \(IslandModel.darkest)")
        .accessibilityAdjustableAction { model.dim(to: step + ($0 == .increment ? 1 : -1), kept: true) }
    }
    private func move(to x: CGFloat, kept: Bool = false) {
        let step = Int(((x - Self.knob / 2) / (Self.track - Self.knob) * CGFloat(IslandModel.darkest)).rounded()), next = min(IslandModel.darkest, max(0, step))
        if next != model.darkness { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        model.dim(to: next, kept: kept)
    }
}

/// How long a finished thread has to be looked at to count as read: any number, typed in place. ↑ and ↓ change it, too.
private struct ReadAfter: View {
    @Environment(IslandModel.self) private var model
    let seconds: Double
    @Kept private var text = ""
    @Kept private var hovering = false
    @FocusState private var typing: Bool
    private static let most = 3600.0

    var body: some View {
        HStack(spacing: 9) {
            SettingName("Mark as read after", "eye", "So long a finished thread has to stay open to count as read. One that you leave sooner stays unread.")
            Spacer(minLength: 6)
            HStack(spacing: 3) {
                TextField("0", text: $text).textFieldStyle(.plain).multilineTextAlignment(.trailing).fixedSize()
                    .foregroundStyle(Ink.text).focused($typing)
                    .onKeyPress(.upArrow) { change(by: 1) }
                    .onKeyPress(.downArrow) { change(by: -1) }
                    .onKeyPress(.escape) { text = Self.shown(seconds); typing = false; return .handled }
                    .onSubmit { typing = false }
                    .accessibilityLabel("Seconds until an open thread counts as read")
                Text("s").foregroundStyle(Ink.faint)
            }
            .font(.system(size: 12.5).monospacedDigit())
            .padding(.horizontal, 9).frame(height: 22)
            .background(typing || hovering ? Ink.hover : Ink.fill, in: Capsule())
        }
        .padding(.horizontal, 10).frame(height: settingRow)
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
        .onHover { hovering = $0 }
        .onAppear { text = Self.shown(seconds) }
        .onChange(of: seconds) { if !typing { text = Self.shown(seconds) } }
        .onChange(of: typing) { if !typing { save() } }
        .onDisappear { save() }
    }

    private static func shown(_ seconds: Double) -> String { seconds.formatted(.number.grouping(.never).precision(.fractionLength(0...1))) }
    private var typed: Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite ? min(Self.most, max(0, $0)) : nil }
    }
    private func change(by step: Double) -> KeyPress.Result {
        text = Self.shown(min(Self.most, max(0, (typed ?? seconds) + step)))
        return .handled
    }
    private func save() {
        guard let typed else { return text = Self.shown(seconds) }
        text = Self.shown(typed)
        if typed != seconds { model.set("readAfterSeconds", typed) }
    }
}
