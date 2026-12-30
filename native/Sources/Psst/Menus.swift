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
/// A field where an “@” opens the list of threads and projects. The list hangs from the “@” and follows it when the field grows.
private struct TagField: ViewModifier {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { _ in if model.menu == .thread { geometry.nudges += 1 } }
    }
}
extension View {
    func opensMenu(_ kind: MenuKind) -> some View { modifier(MenuAnchor(kind: kind)) }
    func listsThreads() -> some View { modifier(TagField()) }
}

struct MenuLayer: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    private static let tallest: CGFloat = 370

    var body: some View {
        let _ = geometry.nudges
        ZStack(alignment: .topLeading) {
            if let kind = model.menu, let anchor = kind == .thread ? model.tagSearch?.place() : geometry.anchors[kind]?() {
                let width: CGFloat = switch kind {
                case .chat: MenuKind.chatWidth
                case .attach: 236
                case .project: 232
                case .model, .runs: MenuKind.modelsWidth
                case .workspace: 292
                case .thread: 300
                case .settings: 318
                }
                // At the foot of a tall window there is no room for it below the button. What is attached comes out of the field.
                let up = kind == .attach(.chat) || geometry.maxHeight + 50 - anchor.maxY < Self.tallest, middle = kind == .attach(.chat) || kind == .attach(.composer)
                let ends = kind == .settings || kind == .runs || kind == .chat, last = geometry.island.maxX - 20
                let x = kind == .settings ? anchor.maxX - width : ends ? max(geometry.island.minX + 20, min(anchor.maxX, last) - width) : middle ? min(anchor.midX - width / 2, last - width) : min(anchor.minX, last - width)
                Group {
                    switch kind {
                    case .project: ProjectMenu()
                    case .model: ModelMenu()
                    case .runs: RunsMenu()
                    case .workspace: WorkspaceMenu()
                    case .settings: SettingsMenu()
                    case .thread: TagMenu()
                    case .chat: ChatMenu()
                    case .attach: AttachMenu()
                    }
                }
                .padding(6)
                .frame(width: width)
                .background { Card(shape: RoundedRectangle(cornerRadius: 18, style: .continuous)) }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { geometry.card = $0 }
                .onDisappear { geometry.card = .zero }
                .transition(.scale(scale: middle ? 0.86 : 0.93, anchor: middle ? up ? .bottom : .top : ends ? .topTrailing : up ? .bottomLeading : .topLeading).combined(with: .opacity))
                .frame(height: up ? max(0, anchor.minY - 7) : nil, alignment: .bottom)
                .offset(x: x, y: up ? 0 : anchor.maxY + 7)
                .id(kind)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(Motion.small, value: model.menu)
    }
}

/// A filter field over a list of options. Arrows move, Enter picks, Esc closes.
private struct OptionList<Option, Label: View>: View {
    @Environment(IslandModel.self) private var model
    let prompt: String
    @Binding var query: String
    let options: [Option]
    let key: KeyPath<Option, String>
    let chosen: String?
    let pick: (Option) -> Void
    /// Enter on a name that is not in the list.
    var missing: () -> Void = {}
    @ViewBuilder let label: (Option) -> Label
    @State private var cursor: String?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 4) {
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
private struct OptionRows<Option, Label: View>: View {
    let options: [Option]
    let key: KeyPath<Option, String>
    let chosen: String?
    @Binding var cursor: String?
    let pick: (Option) -> Void
    @ViewBuilder let label: (Option) -> Label
    /// Where the pointer lay when the rows came or moved under it. It means nothing until it is moved.
    @State private var resting = NSEvent.mouseLocation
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

/// What an “@” may mean. The names are typed in the message itself, so there is no field.
private struct TagMenu: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        OptionRows(options: model.taggable, key: \.id, chosen: nil,
                   // Enter always takes one, also when the pointer has left the list.
                   cursor: Binding { model.tagRow } set: { if let id = $0 { model.tagRow = id } }, pick: model.tag) { item in
            switch item {
            case .thread(let thread):
                StatusDot(status: thread.status, background: thread.background).frame(width: 15)
                Text(thread.title).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1).layoutPriority(1)
                if thread.projectName != "Personal" { Text(thread.projectName).font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1) }
            case .project(let project):
                Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(Ink.faint).frame(width: 15)
                Text(project.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1).layoutPriority(1)
                Text("project").font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1)
            }
        }
    }
}

private struct ProjectMenu: View {
    @Environment(IslandModel.self) private var model
    @State private var query = ""
    @State private var naming = false
    @State private var hovering = false
    private var known: Bool { model.projects.contains { $0.label.localizedCaseInsensitiveCompare(query) == .orderedSame } }

    var body: some View {
        if naming { NewProject(name: query.isEmpty ? model.route?.newProject ?? "" : query) } else {
            VStack(spacing: 4) {
                OptionList(prompt: "Project", query: $query,
                           options: model.projects.filter { query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) },
                           key: \.id, chosen: model.wantsProject ? nil : model.project?.id, pick: { model.pick(project: $0); model.closeMenu() }, missing: name) { project in
                    Image(systemName: project.personal ? "tray" : "folder").font(.system(size: 11)).foregroundStyle(Ink.faint).frame(width: 15)
                    Text(project.label).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                }
                Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8)
                Button(action: name) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).frame(width: 15)
                        Text(query.isEmpty || known ? "New project" : "Create “\(query)”").font(.system(size: 12.5)).lineLimit(1)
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
    }
    private func name() {
        if known { query = "" }
        withAnimation(Motion.small) { naming = true }
    }
}

/// Two ways to work, and what each of them means for the files of the user.
private struct WorkspaceMenu: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        VStack(spacing: 0) { ForEach(Workspace.allCases, id: \.self) { Row(one: $0, chosen: $0 == model.workspace) } }
            .focusable().focusEffectDisabled()
            .onKeyPress(.escape) { model.closeMenu(); return .handled }
    }
    private struct Row: View {
        @Environment(IslandModel.self) private var model
        let one: Workspace, chosen: Bool
        @State private var hovering = false
        var body: some View {
            Button { model.pick(workspace: one); model.closeMenu() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: one.symbol).font(.system(size: 11.5)).foregroundStyle(Ink.faint).frame(width: 17)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(one.name).font(.system(size: 12.5)).foregroundStyle(Ink.text)
                        Text(one.about).font(.system(size: 11)).foregroundStyle(Ink.faint).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    if chosen { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Ink.text) }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(hovering ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }
}

/// What can be done with the open thread, and with which keys.
private struct ChatMenu: View {
    @Environment(IslandModel.self) private var model
    @FocusState private var ready: Bool
    @State private var cursor: String?
    private struct Deed: Identifiable {
        let id: String, symbol: String
        var keys: Shortcuts.Action?
        let run: () -> Void
    }
    private var deeds: [Deed] {
        guard let id = model.pinnedId else { return [] }
        var deeds: [Deed] = []
        if model.canFork { deeds.append(Deed(id: "Side chat", symbol: "plus.bubble", keys: .sideChat) { model.closeMenu(); model.sideChat(of: id) }) }
        // The name takes the keyboard, so the field below must not ask for it.
        deeds.append(Deed(id: "Rename", symbol: "character.cursor.ibeam", keys: .rename) { model.rename(id) })
        if model.chat(of: id)?.status.unread != nil { deeds.append(Deed(id: "Mark unread", symbol: "circle.fill", keys: .unread) { model.closeMenu(); model.setAside(id) }) }
        deeds.append(Deed(id: "Open in bb", symbol: "arrow.up.right", keys: .openInBB) { model.closeMenu(); model.showInBB(id) })
        deeds.append(Deed(id: "Archive", symbol: "archivebox") { model.closeMenu(); model.archive(id) })
        return deeds
    }
    var body: some View {
        let deeds = deeds
        VStack(spacing: 0) {
            ForEach(deeds) { deed in
                if deed.id == "Archive" { Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 4) }
                row(deed)
            }
        }
        .focusable().focusEffectDisabled().focused($ready)
        .onAppear { ready = true }
        .onKeyPress(.downArrow) { move(1, deeds) }
        .onKeyPress(.upArrow) { move(-1, deeds) }
        .onKeyPress(.return) { deeds.first { $0.id == cursor }?.run(); return .handled }
        .onKeyPress(.escape) { model.closeMenu(); return .handled }
    }
    private func move(_ step: Int, _ deeds: [Deed]) -> KeyPress.Result {
        let next = (deeds.firstIndex { $0.id == cursor } ?? (step > 0 ? -1 : deeds.count)) + step
        if deeds.indices.contains(next) { cursor = deeds[next].id }
        return .handled
    }
    private func row(_ deed: Deed) -> some View {
        Button(action: deed.run) {
            HStack(spacing: 9) {
                Image(systemName: deed.symbol).font(.system(size: deed.symbol == "circle.fill" ? 7.5 : 11.5)).foregroundStyle(Ink.soft).frame(width: 16)
                Text(deed.id).font(.system(size: 12.5)).foregroundStyle(Ink.text)
                Spacer(minLength: 6)
                if let keys = deed.keys.flatMap({ model.shortcuts[$0].first?.shown }) { Text(keys).font(.system(size: 11.5)).foregroundStyle(Ink.faint) }
            }
            .padding(.horizontal, 10).frame(height: 29)
            .background(cursor == deed.id ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { cursor = deed.id } else if cursor == deed.id { cursor = nil } }
    }
}

/// Comes out of the field: a picture of the screen, or files.
private struct AttachMenu: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Tile(symbol: "camera.viewfinder", name: "Screenshot", help: "Attach a picture of the screen the pointer is on", at: 0) { model.captureScreen() }
                Tile(symbol: "doc", name: "Files", help: "Choose files", at: 1) { model.onChoose?() }
            }
            Text("You can also paste or drop them").font(.system(size: 11)).foregroundStyle(Ink.faint)
        }
        .padding(.bottom, 4)
    }
    private struct Tile: View {
        @Environment(IslandModel.self) private var model
        @Environment(\.accessibilityReduceMotion) private var still
        let symbol: String, name: String, help: String, at: Double
        let run: () -> Void
        @State private var hovering = false
        @State private var out = false
        var body: some View {
            Button { model.closeMenu(); run() } label: {
                VStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 20, weight: .light)).frame(height: 24)
                        .scaleEffect(hovering && !still ? 1.08 : 1)
                    Text(name).font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(hovering ? Color.white : Ink.text)
                .frame(maxWidth: .infinity).frame(height: 78)
                .background(hovering ? Ink.hover : Ink.fill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(help).onHover { hovering = $0 }
            .animation(Motion.small, value: hovering)
            .offset(y: out || still ? 0 : 12).opacity(out ? 1 : 0)
            .onAppear { withAnimation(Motion.open.delay(at * 0.045)) { out = true } }
        }
    }
}

/// Only the name is asked for. The folder is the one in the settings.
private struct NewProject: View {
    @Environment(IslandModel.self) private var model
    @State var name: String
    @FocusState private var typing: Bool
    private var ready: String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "folder.badge.plus").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.project).frame(width: 17)
                TextField("Project name", text: $name).textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Ink.text)
                    .focused($typing).onSubmit(create).onKeyPress(.escape) { model.closeMenu(); return .handled }
                Button(action: create) {
                    Image(systemName: "arrow.up").font(.system(size: 10.5, weight: .bold)).foregroundStyle(ready == nil ? Ink.faint : .black)
                        .frame(width: 22, height: 22).background(ready == nil ? Ink.fill : .white, in: Circle())
                }
                .buttonStyle(.plain).disabled(ready == nil).accessibilityLabel("Create the project")
            }
            Place(folder: model.settings?.projectsFolder ?? "~/projects", name: ready ?? "…").padding(.leading, 25)
        }
        .padding(.leading, 9).padding(.trailing, 4).padding(.vertical, 5)
        .onAppear { typing = true }
    }
    private func create() { if let ready { model.addProject(ready) } }
}

private struct ModelMenu: View {
    @Environment(IslandModel.self) private var model
    @State private var query = ""
    @State private var tab: String?

    private var models: [Model] { model.models.filter { !$0.isAlias && $0.works(in: model.project) } }
    private var providers: [(id: String, name: String)] {
        var seen = Set<String>()
        return models.filter { seen.insert($0.providerId).inserted }.map { ($0.providerId, $0.providerName) }
    }
    private var provider: String? { tab ?? model.model?.providerId ?? providers.first?.id }

    var body: some View {
        VStack(spacing: 4) {
            if providers.count > 1, query.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) { ForEach(providers, id: \.id) { tabButton($0.id, $0.name) } }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            OptionList(prompt: "Model", query: $query,
                       options: models.filter { query.isEmpty ? $0.providerId == provider : $0.name.localizedCaseInsensitiveContains(query) },
                       key: \.key, chosen: model.model?.key, pick: { model.pick(model: $0); if !query.isEmpty { model.closeMenu() } }) { option in
                Text(option.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                if !query.isEmpty { Text(option.providerName).font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1) }
            }
            if let chosen = model.model, let level = model.effort, chosen.efforts.count > 1 {
                Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8).padding(.top, 2)
                EffortScale(levels: chosen.efforts, level: level, pick: model.pick(effort:))
            }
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
    @State private var query = ""
    var body: some View {
        if let ahead = model.ahead {
            VStack(spacing: 4) {
                OptionList(prompt: "Model", query: $query,
                           options: ahead.others.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) },
                           key: \.key, chosen: ahead.model?.key, pick: { model.goOn(with: $0); if !query.isEmpty { model.closeMenu() } }) { option in
                    Text(option.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                }
                Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8).padding(.top, 2)
                if let chosen = ahead.model, let level = ahead.effort, chosen.efforts.count > 1 {
                    EffortScale(levels: chosen.efforts, level: level) { model.goOn(effort: $0) }
                }
                Text("From the next turn on").font(.system(size: 11)).foregroundStyle(Ink.faint)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(height: 24)
            }
        }
    }
}

/// How hard the model thinks, as a scale to click on. The pointer previews a level's name.
private struct EffortScale: View {
    let levels: [String]
    let level: String
    let pick: (String) -> Void
    @State private var pointed: String?

    var body: some View {
        let shown = pointed ?? level, reach = levels.firstIndex(of: shown) ?? 0
        VStack(spacing: 5) {
            HStack {
                Text("Effort").foregroundStyle(Ink.faint)
                Spacer(minLength: 0)
                Text(Effort.name(shown)).foregroundStyle(Ink.model).contentTransition(.interpolate)
            }
            .font(.system(size: 11.5, weight: .medium))
            HStack(spacing: 3) {
                ForEach(Array(levels.enumerated()), id: \.element) { index, item in
                    Button { pick(item) } label: {
                        Capsule().fill(index <= reach ? Ink.model.opacity(pointed == nil ? 0.9 : 0.6) : Ink.hover).frame(height: 5)
                            .frame(height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { if $0 { pointed = item } else if pointed == item { pointed = nil } }
                    .accessibilityLabel("Effort: \(Effort.name(item))")
                }
            }
        }
        .padding(.horizontal, 10).padding(.top, 7).padding(.bottom, 3)
        .animation(Motion.small, value: shown)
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

private struct SettingsMenu: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        if model.choosesKeys { ShortcutsPage { withAnimation(Motion.small) { model.choosesKeys = false } }.transition(.opacity) } else if let settings = model.settings {
            VStack(spacing: 0) {
                MenuTitle("Appearance", first: true)
                Darkness()
                row("Lively eyes", "eyes", settings.liveEyes, "liveEyes")
                MenuTitle("Window")
                row("Sidebar", "sidebar.left", settings.sidebar, "sidebar")
                row("Widen for two columns", "rectangle.split.2x1", settings.widen, "widen")
                SideChats(beside: settings.sideChat == "beside")
                MenuTitle("Threads")
                row("Tell about all threads", "bell", settings.allAlerts, "allAlerts")
                row("Group by project", "square.stack.3d.up", settings.groupByProject, "groupByProject")
                ReadAfter(seconds: settings.readAfterSeconds)
                MenuTitle("Voice and sound")
                row("Send after a pause", "timer", settings.autoSend, "autoSend")
                row("Sounds", "speaker.wave.2", settings.sounds, "sounds")
                Text(model.snapshot?.voice.map { "Dictation is read by \($0), as in bb" } ?? "No dictation: voice is off in bb")
                    .font(.system(size: 11)).foregroundStyle(Ink.faint).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(height: 24)
                MenuTitle("Keyboard")
                MoreRow(title: "Shortcuts", symbol: "command", note: model.shortcuts == Shortcuts() ? "" : "Changed") { withAnimation(Motion.small) { model.choosesKeys = true } }
                MoreRow(title: "First steps", symbol: "hand.wave", note: "", action: model.showFirstSteps)
            }
            .transition(.opacity)
        }
    }
    private func row(_ title: String, _ symbol: String, _ on: Bool, _ key: String) -> some View { Row(title: title, symbol: symbol, on: on) { model.set(key, !on) } }

    private struct Row: View {
        let title: String, symbol: String, on: Bool
        let flip: () -> Void
        @State private var hovering = false
        var body: some View {
            Button(action: flip) {
                HStack(spacing: 9) {
                    Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(Ink.faint).frame(width: 17)
                    Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                    Spacer(minLength: 6)
                    Switch(on: on)
                }
                .padding(.horizontal, 10).frame(height: 34)
                .background(hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityValue(on ? "on" : "off")
        }
    }
}

/// Leads to a page of its own.
private struct MoreRow: View {
    let title: String, symbol: String, note: String
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(Ink.faint).frame(width: 17)
                Text(title).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                Spacer(minLength: 6)
                Text(note).font(.system(size: 12)).foregroundStyle(Ink.faint)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.faint)
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Which side of its thread a side chat or a file opens on.
private struct SideChats: View {
    @Environment(IslandModel.self) private var model
    let beside: Bool
    @State private var hovering = false
    var body: some View {
        Button { model.set("sideChat", beside ? "below" : "beside") } label: {
            HStack(spacing: 9) {
                Image(systemName: "plus.bubble").font(.system(size: 11.5)).foregroundStyle(Ink.faint).frame(width: 17)
                Text("Side chats and files").font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                Spacer(minLength: 6)
                HStack(spacing: 0) {
                    side("Below", !beside)
                    side("Beside", beside)
                }
                .background(Ink.fill, in: Capsule())
                .animation(Motion.small, value: beside)
            }
            .padding(.leading, 10).padding(.trailing, 10).frame(height: 34)
            .background(hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityValue(beside ? "beside its thread" : "below its thread")
    }
    private func side(_ name: String, _ on: Bool) -> some View {
        Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(on ? Ink.text : Ink.faint)
            .padding(.horizontal, 9).frame(height: 22).background(on ? Ink.hover : .clear, in: Capsule())
    }
}

/// How dark the glass is. The window shows it at once, so there is no number to read.
private struct Darkness: View {
    @Environment(IslandModel.self) private var model
    @State private var hovering = false
    private static let track: CGFloat = 126, knob: CGFloat = 14
    var body: some View {
        let step = model.darkness, reach = (Self.track - Self.knob) * CGFloat(step) / CGFloat(IslandModel.darkest)
        HStack(spacing: 9) {
            Image(systemName: "circle.lefthalf.filled").font(.system(size: 11.5)).foregroundStyle(Ink.faint).frame(width: 17)
            Text("Darkness").font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
            Spacer(minLength: 6)
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.hover).frame(height: 4)
                Capsule().fill(Ink.soft).frame(width: reach + Self.knob / 2, height: 4)
                Circle().fill(.white).frame(width: Self.knob, height: Self.knob).offset(x: reach)
            }
            .frame(width: Self.track, height: 34).contentShape(Rectangle())
            .animation(Motion.small, value: step)
            .gesture(DragGesture(minimumDistance: 0).onChanged { move(to: $0.location.x) }.onEnded { move(to: $0.location.x, kept: true) })
        }
        .padding(.horizontal, 10).frame(height: 34)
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
    @State private var text = ""
    @State private var hovering = false
    @FocusState private var typing: Bool
    private static let most = 3600.0

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "eye").font(.system(size: 11.5)).foregroundStyle(Ink.faint).frame(width: 17)
            Text("Mark as read after").font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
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
        .padding(.horizontal, 10).frame(height: 34)
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
        .onHover { hovering = $0 }
        .help("A thread left sooner stays unread")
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
