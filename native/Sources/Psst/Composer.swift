import AppKit
import PsstCore
import SwiftUI

/// A new task, or the first steps while the user has not seen them.
struct NewTask: View {
    @Environment(IslandModel.self) private var model
    var body: some View { if model.welcoming { WelcomeView() } else { ComposerView() } }
}

struct ComposerView: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    /// What the buttons and the edges take of the height.
    private static let foot: CGFloat = 71
    /// Beside the sidebar the narrow window has just enough room for the buttons.
    private var tight: Bool { model.makesRoom && !geometry.isWide }

    private var highlights: [PromptField.Highlight] {
        func mark(_ words: String?, _ color: Color, _ on: Bool = true, _ symbol: String = "sparkles", _ title: String? = nil) -> PromptField.Highlight? {
            on ? words.map { .init(words: $0, color: NSColor(color), chip: title.map { .init(symbol: symbol, title: $0) }) } : nil
        }
        let screen = mark(model.route?.screenWords, Ink.screen)
        if model.opening { return [mark(model.route?.threadWords, Ink.thread, true, "text.bubble.fill", model.candidates.count == 1 && !model.finding ? model.candidates[0].title : nil), screen].compactMap { $0 } }
        // A new project has no chip before it has a name.
        let project = model.wantsProject ? mark(model.route?.newProjectWords, Ink.project, true, "folder.badge.plus", model.route?.newProject) : mark(model.route?.projectWords, Ink.project, model.projectIsHeard, "sparkles", model.projectTitle)
        return model.marks(on: .composer) + [project, mark(model.route?.modelWords, Ink.model, model.modelIsHeard, "sparkles", model.model?.name), screen].compactMap { $0 }
    }

    /// With a sidebar the threads are there and nowhere else.
    private var listed: Bool { !model.makesRoom && !model.threads.isEmpty }
    @Kept private var fold = Fold()

    var body: some View {
        let long = fold.isLong(model.draft, size: 17, titleOf: model.name(of:)), highlights = highlights
        VStack(alignment: .leading, spacing: 0) {
            if let parent = model.parent { Below(parent: parent).transition(.opacity) }
            PromptField(text: model.draft, spoken: model.isSpoken(on: .composer), dictating: model.dictating, placeholder: model.dictating ? "Speak, then say “send it”" : "What needs doing?", highlights: highlights,
                        focusRequest: model.desk == .composer ? model.focusRequest : 0, fontSize: 17, maxHeight: fold.folded ? 0 : model.makesRoom ? geometry.full - Self.foot - (model.parent == nil ? 0 : Below.height) : 190,
                        onType: model.type, onSubmit: { model.submit() }, onEscape: model.escape, onPaste: model.pasteFiles,
                        titleOf: model.name(of:), onSearch: model.search, onSteer: model.steer, onUnfold: { fold.open(); model.focus() }, onPlaces: { geometry.letters[.composer] = $0 }, onAdds: { model.adds[.composer] = $0 })
                .listsThreads()
                .measured(by: fold)
                .padding(.leading, 20).padding(.trailing, 38).padding(.top, 10).padding(.bottom, 14)
                .overlay(alignment: .topTrailing) { if long { FoldButton(fold: fold).padding(.top, 8).padding(.trailing, 8).transition(.opacity) } }
                .onChange(of: long) { if !long { fold.folded = false } }
                // Beside the sidebar the whole column is there to write in.
                .frame(maxHeight: model.makesRoom ? .infinity : nil, alignment: .top)
                .background { if model.makesRoom { Color.clear.contentShape(Rectangle()).onTapGesture(perform: model.focus).pointerStyle(.horizontalText) } }
            AttachmentStrip(attachments: model.draftFiles).padding(.horizontal, 18)
            HStack(spacing: 7) {
                if model.opening { OpeningLabel() } else {
                    ChipRow {
                        ProjectChip()
                        ModelChip()
                        if model.hasCopies || model.severalMachines || model.sharing != nil, !model.wantsProject { PlaceChip(short: tight) }
                    }
                }
                Spacer(minLength: 0)
                PlusButton(desk: .composer)
                SendCluster(desk: .composer)
            }
            .padding(.horizontal, 14)
            Notice().padding(.horizontal, 20).padding(.top, 9)
            Rectangle().fill(listed ? Ink.line : .clear).frame(height: 1)
                .overlay { Comet(on: model.activity != nil && !model.dictating).frame(height: 1.5) }
                .padding(.horizontal, 14).padding(.top, model.makesRoom ? 0 : 13)
            if listed {
                ThreadList(found: model.opening,
                           // They take their room from the list, and the window stays as it is.
                           less: model.draftFiles.isEmpty ? 0 : AttachmentStrip.height)
                    .opacity(model.finding && model.opening ? 0.45 : 1).animation(.easeOut(duration: 0.2), value: model.finding)
                    // It takes the place of the sidebar, and what was in the way goes first.
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.2)), removal: .identity))
            }
        }
        .padding(.bottom, 12)
        .animation(Motion.small, value: model.draftFiles)
        .animation(Motion.small, value: model.draft)
        .animation(Motion.small, value: highlights)
        .animation(Motion.small, value: model.opening)
        .animation(Motion.small, value: model.parent)
    }
}

/// Above the words for a subthread: which thread it will stand below, and whether that one hears how it ends.
private struct Below: View {
    @Environment(IslandModel.self) private var model
    let parent: Parent
    static let height: CGFloat = 30
    @Kept private var hovering = false
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.turn.down.right").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Ink.faint)
            Text("Subthread of \(Text(parent.title).foregroundStyle(Ink.text).fontWeight(.medium))").foregroundStyle(Ink.faint).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            Button { model.reports.toggle() } label: {
                Text(model.reports ? "Reports back" : "Doesn’t report back").foregroundStyle(hovering ? Ink.text : Ink.soft).contentTransition(.opacity).fixedSize()
                    .padding(.horizontal, 8).frame(height: 22).background(hovering ? Ink.hover : Ink.fill, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .help(model.reports ? "The thread above hears how it ends. Click if it need not" : "The thread above hears nothing of it. Click if it should")
            IconButton(symbol: "xmark", help: "Make it a thread of its own", width: 22) { model.standAlone(); model.focus() }
        }
        .font(.system(size: 12)).animation(Motion.small, value: model.reports)
        .padding(.leading, 21).padding(.trailing, 12).padding(.top, 8).frame(height: Self.height)
    }
}

/// The chips in one line. When it is full, what stands beside a name goes first: that of the last one, and then that of the model.
/// After that the name of the project gives way, and then the one of the model.
private struct ChipRow: Layout {
    private static let gap: CGFloat = 7, least: [CGFloat] = [74, 60]
    private func widths(_ proposal: ProposedViewSize, _ views: Subviews) -> [CGFloat] {
        var widths = views.map { $0.sizeThatFits(.unspecified).width }
        var over = widths.reduce(0, +) + Self.gap * CGFloat(max(0, views.count - 1)) - (proposal.width ?? .infinity)
        // A chip takes what it needs of the room it gets: without its detail, or with a name that ends at a letter. The next one follows there.
        func give(_ i: Int, _ room: CGFloat) {
            let width = views[i].sizeThatFits(ProposedViewSize(width: room, height: 26)).width
            over -= widths[i] - width; widths[i] = width
        }
        for i in views.indices.reversed() where over > 0 && views[i][Chip.Detailed.self] { give(i, widths[i] - 1) }
        for (i, least) in Self.least.enumerated() where i < widths.count && over > 0 && widths[i] > least { give(i, max(least, widths[i] - over)) }
        return widths
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: widths(proposal, subviews).reduce(0, +) + Self.gap * CGFloat(max(0, subviews.count - 1)), height: 26)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(ProposedViewSize(bounds.size), subviews)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: 26))
            x += width + Self.gap
        }
    }
}

/// Takes the place of the project and model while the words ask for a thread that already exists.
private struct OpeningLabel: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        HStack(spacing: 7) {
            ZStack {
                if model.finding { Spinner(size: 11, color: Ink.thread) } else { Image(systemName: "text.bubble.fill").font(.system(size: 11)) }
            }
            .frame(width: 14)
            Text(title).lineLimit(2).contentTransition(.opacity)
        }
        .font(.system(size: 12.5, weight: model.question == nil ? .medium : .semibold))
        .foregroundStyle(model.question == nil ? Ink.thread : Ink.text)
        .frame(minHeight: 26)
        .animation(Motion.small, value: title)
        if !model.dictating {
            Button("It’s a new task", action: model.treatAsTask).buttonStyle(.plain)
                .font(.system(size: 12)).foregroundStyle(Ink.soft).help("Start a new thread with this text")
        }
    }
    private var title: String {
        if let question = model.question { return question }
        let name = model.route?.threadWords.map { " “\(Tags.plain($0, titleOf: model.name(of:)))”" } ?? ""
        return (model.finding ? "Looking for thread" : "Open thread") + name
    }
}

private struct ProjectChip: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        Chip(symbol: "folder", title: model.projectTitle, detail: model.wantsProject && model.route?.newProject != nil ? "new" : nil,
             tint: Ink.project, heard: model.projectIsHeard || model.projectIsTagged, mark: model.projectIsTagged ? "at" : model.wantsProject ? "folder.badge.plus" : "sparkles",
             pending: model.routing && !model.projectIsHeard && !model.projectIsTagged, open: model.menu == .project, help: "Project") { model.toggleMenu(.project) }
            .opensMenu(.project)
    }
}

private struct ModelChip: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        Chip(symbol: "cpu", title: model.model?.name ?? "Model", detail: Effort.words(model.effort, model.speed), tint: Ink.model,
             heard: model.modelIsHeard || model.effortIsHeard, pending: model.routing && !model.modelIsHeard,
             open: model.menu == .model, help: "Model" + model.hint(.model)) { model.toggleMenu(.model) }
            .opensMenu(.model)
    }
}

/// On which machine and in whose files. Without Git and with a single machine there is nothing to choose.
private struct PlaceChip: View {
    let short: Bool
    @Environment(IslandModel.self) private var model
    var body: some View {
        let place = model.place, machine = model.machine, name = machine.map { short ? $0.short(among: model.machines) : $0.label }
        // Without a project there is only the machine to tell of. Where the room is small, the sign tells of the files, and files that
        // are shared are where they are.
        let plain = machine != nil && (short ? !place.isShared : model.project?.personal == true && place == .way(.folder))
        Chip(symbol: place.symbol(machine), title: plain ? name! : short ? place.short : place.name, detail: plain || short ? nil : name, tint: Ink.soft, heard: false, open: model.menu == .workspace, help: plain ? Machines.name : place.about) { model.toggleMenu(.workspace) }
            .opensMenu(.workspace)
    }
}
extension IslandModel.Files {
    var id: String { switch self { case .way(let way): way.rawValue; case .with(let one): one.id } }
    var isShared: Bool { if case .with = self { true } else { false } }
    var name: String {
        switch self {
        case .way(let way): way == .folder ? "Project folder" : "New worktree"
        case .with(let one): one.isCopy ? "Shared worktree" : "Shared folder"
        }
    }
    var short: String {
        switch self {
        case .way(let way): way == .folder ? "Folder" : "Worktree"
        case .with: "Shared"
        }
    }
    func symbol(_ machine: Machine?) -> String {
        switch self {
        case .way(.folder): machine?.symbol ?? "laptopcomputer"
        case .way(.worktree): "arrow.triangle.branch"
        case .with: "arrow.triangle.merge"
        }
    }
    var about: String {
        switch self {
        case .way(let way): way == .folder ? "The thread works right in your files" : "The thread gets a copy of the project on a branch of its own"
        case .with(let one): "Together with “\(one.title)”"
        }
    }
}

/// Names of the effort levels, spelled as in bb.
enum Effort {
    /// How hard a model thinks and how fast it answers: "Extra High · Fast".
    static func words(_ level: String?, _ speed: String?) -> String { [level.map(name), speed].compactMap { $0 }.joined(separator: " · ") }
    static func name(_ level: String) -> String { Said.efforts[level] ?? level.capitalized }
}

/// Microphone and send. The ring around send is the pause that will press it. While an agent works and there is nothing
/// to send, the same button stops it.
struct SendCluster: View {
    @Environment(IslandModel.self) private var model
    /// Of the new thread, or of the open one.
    let desk: Desk
    /// The button is still down, and what else there is hangs below it.
    @Kept private var holding = false
    private var menu: MenuKind { .send(desk) }
    private var open: Bool { model.menu == menu }
    private var stops: Bool { model.working && !model.canSend && !model.busy && !model.dictating }
    private var anywhere: String { model.shortcuts[.talk].first.map { ". From any app: \(ShortcutRow.shown($0, .talk))" } ?? "" }
    private var title: String { stops ? "Stop" : model.desk == .chat ? "Send" : model.opening ? "Open the thread" : "Create a thread" }
    private var help: String {
        if stops { return "Stop" + model.hint(.stop) }
        if model.desk == .composer { return model.opening ? title + " (Enter)" : "Create a thread (Enter), or create it and open it in bb" + model.hint(.sendAndOpen) }
        if model.editing != nil { return Waits.save }
        guard model.working, !model.shortcuts[.sendAndOpen].isEmpty else { return title + " (Enter)" }
        let ways = ["send it to the agent now", "have it wait until the agent is done"], usual = model.steers ? 0 : 1
        return ways[usual].prefix(1).uppercased() + ways[usual].dropFirst() + " (Enter), or " + ways[1 - usual] + model.hint(.sendAndOpen)
    }
    var body: some View {
        HStack(spacing: 6) {
            // What does not work is still there: the click says why, and what to do about it.
            IconButton(symbol: model.dictating ? "waveform" : model.speechless ? "mic.slash" : "mic", help: model.dictating ? "Stop dictating" + model.hint(.dictate) : "Dictate" + model.hint(.dictate) + anywhere,
                       active: model.dictating, action: model.toggleDictation)
            Button {
                // The hold itself sends nothing.
                if holding { holding = false } else if stops { model.stopAgent() } else { model.submit() }
            } label: {
                ZStack {
                    Circle().fill(model.canSend ? Color.white : stops ? Ink.hover : Ink.fill)
                    if model.busy { Spinner(size: 14) } else {
                        Image(systemName: stops ? "stop.fill" : "arrow.up").font(.system(size: stops ? 10.5 : 13, weight: .bold))
                            .foregroundStyle(model.canSend ? Color.black : stops ? Ink.text : Ink.faint)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 28, height: 28)
                .padding(3)
                .overlay {
                    Circle().trim(from: 0, to: model.countdown).stroke(
                        Ink.text, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90)).padding(1.2)
                }
            }
            .buttonStyle(Grows(open: open, offers: model.otherWay != nil) { down in
                holding = !down
                if !down { model.toggleMenu(menu) }
            })
            .opensMenu(menu).disabled(!model.canSend && !stops)
            .animation(Motion.small, value: stops)
            .onChange(of: model.otherWay == nil) { if $1, open { model.closeMenu() } }
            .help(help)
            .accessibilityLabel(title)
        }
    }
}

/// It grows under a button that stays down, jumps when the other way is there, and is a little larger as long as it is. A
/// click is over before any of that can be seen.
private struct Grows: ButtonStyle {
    let open: Bool, offers: Bool
    /// True: it went down. False: it has been down for long enough.
    let held: (Bool) -> Void
    @Kept private var size: CGFloat = 1
    @Kept private var wait: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(still ? 1 : size)
            .onChange(of: configuration.isPressed) { _, down in
                wait?.cancel()
                guard down else { if !open { rest(1) }; return }
                held(true)
                guard offers, !open else { return }
                withAnimation(.timingCurve(0.6, 0, 0.7, 0.7, duration: Held.after)) { size = Held.grown }
                wait = Task {
                    guard (try? await Task.sleep(for: .seconds(Held.after))) != nil else { return }
                    withAnimation(.easeOut(duration: 0.11)) { size = Held.most }
                    held(false)
                    guard (try? await Task.sleep(for: .seconds(0.11))) != nil else { return }
                    rest(Held.stays)
                }
            }
            .onChange(of: open) { if !$1 { rest(1) } }
    }
    private func rest(_ next: CGFloat) { withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { size = next } }
}

/// One line for whatever is in the way: an error, the microphone, the router.
struct Notice: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        if model.screenDenied {
            permission("To capture the screen, switch Psst on in the list. macOS then starts it again.", "camera.viewfinder", .screen)
        } else if let error = model.error { line(error, "exclamationmark.triangle.fill", .failed) } else if let problem = model.voiceProblem {
            switch problem {
            case .microphoneDenied:
                permission("To dictate, let Psst use the microphone.", "mic.slash.fill", .microphone)
            case .noMicrophone(let text): line(text, "mic.slash.fill", .needs)
            case .noService:
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    line("To dictate, turn voice on in the settings of bb.", "mic.slash.fill", .needs)
                    action("Open bb") { model.showInBB(nil) }
                }
            case .unread(let reason):
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    line("Your speech could not be read, but the recording is safe. \(reason)", "waveform.badge.exclamationmark", .needs)
                    action("Try again", model.readAgain)
                }
            }
        } else if let question = model.question, !model.opening, model.desk == .composer {
            Label(question, systemImage: "folder.badge.plus").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.project)
        } else if let problem = model.routerProblem, model.desk == .composer {
            line("Choose the project and the model yourself. \(problem)", "sparkles", .needs)
        }
    }
    private func permission(_ text: String, _ symbol: String, _ one: Permissions.One) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            line(text, symbol, .needs)
            action("Open settings") { Permissions.openSettings(one) }
        }
    }
    private func action(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(title, action: run).buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.project).fixedSize()
    }
    private func line(_ text: String, _ symbol: String, _ status: ThreadStatus) -> some View {
        Label { Text(text).foregroundStyle(Ink.soft).lineLimit(3) } icon: { Image(systemName: symbol).foregroundStyle(Ink.status(status)) }
            .font(.system(size: 12)).textSelection(.enabled)
    }
}
