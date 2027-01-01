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
    @State private var fold = Fold()

    var body: some View {
        let long = fold.isLong(model.draft, size: 17, titleOf: model.name(of:)), highlights = highlights
        VStack(alignment: .leading, spacing: 0) {
            PromptField(text: model.draft, spoken: model.isSpoken(on: .composer), dictating: model.dictating, placeholder: model.dictating ? "Speak, then say “send it”" : "What needs doing?", highlights: highlights,
                        focusRequest: model.desk == .composer ? model.focusRequest : 0, fontSize: 17, maxHeight: fold.folded ? 0 : model.makesRoom ? geometry.full - Self.foot : 190,
                        onType: model.type, onSubmit: { model.submit() }, onEscape: model.escape, onPaste: model.pasteFiles,
                        titleOf: model.name(of:), onSearch: model.search, onSteer: model.steer, onUnfold: { fold.open(); model.focus() }, onPlaces: { geometry.letters[.composer] = $0 })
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
                if model.opening { OpeningLabel() } else if model.delivers { RecipientLabel() } else {
                    ChipRow {
                        ProjectChip()
                        ModelChip()
                        if model.project?.repo == true, !model.wantsProject {
                            // The paperclip needs its place while it is open.
                            let covered = tight && model.menu == .attach(.composer)
                            WorkspaceChip(short: tight).opacity(covered ? 0 : 1).allowsHitTesting(!covered).animation(Motion.small, value: covered)
                        }
                    }
                }
                Spacer(minLength: 0)
                AttachButton(desk: .composer, covers: tight)
                SendCluster(desk: .composer)
            }
            .padding(.horizontal, 14)
            Notice().padding(.horizontal, 20).padding(.top, 9)
            Rectangle().fill(listed ? Ink.line : .clear).frame(height: 1)
                .overlay { Comet(on: model.activity != nil && !model.dictating).frame(height: 1.5) }
                .padding(.horizontal, 14).padding(.top, model.makesRoom ? 0 : 13)
            if listed {
                ThreadList(sections: model.opening ? model.found : model.sections, numbered: model.opening && model.listed.count > 1,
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
        .animation(Motion.small, value: model.delivers)
    }
}

/// The chips in one line. When it is full, the name of the project gives way first, and then the one of the model.
private struct ChipRow: Layout {
    private static let gap: CGFloat = 7, least: [CGFloat] = [74, 96]
    private func widths(_ proposal: ProposedViewSize, _ views: Subviews) -> [CGFloat] {
        var widths = views.map { $0.sizeThatFits(.unspecified).width }
        var over = widths.reduce(0, +) + Self.gap * CGFloat(max(0, views.count - 1)) - (proposal.width ?? .infinity)
        for (i, least) in Self.least.enumerated() where i < widths.count && over > 0 {
            let less = min(over, max(0, widths[i] - least))
            if less == 0 { continue }
            // A name that is cut short ends at a letter, and the next chip follows there.
            let width = views[i].sizeThatFits(ProposedViewSize(width: widths[i] - less, height: 26)).width
            over -= widths[i] - width; widths[i] = width
        }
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
        let name = model.route?.threadWords.map { " “\($0)”" } ?? ""
        return (model.finding ? "Looking for thread" : "Open thread") + name
    }
}

/// Takes the place of the project and the model while the words are a message for a thread that already exists.
private struct RecipientLabel: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        let known = model.recipients.compactMap(model.thread(for:)), all = known.count == model.recipients.count
        HStack(spacing: 7) {
            ZStack { if model.finding { Spinner(size: 11, color: Ink.thread) } else { Image(systemName: "arrow.turn.down.right").font(.system(size: 11, weight: .semibold)) } }.frame(width: 14)
            Text(title(known, all)).lineLimit(1).contentTransition(.opacity)
            if all, known.count == 1, known[0].projectName != "Personal" { Text(known[0].projectName).foregroundStyle(Ink.faint).lineLimit(1) }
        }
        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.thread).frame(minHeight: 26)
        .animation(Motion.small, value: title(known, all))
        if !model.dictating {
            Button("It’s a new task", action: model.treatAsTask).buttonStyle(.plain)
                .font(.system(size: 12)).foregroundStyle(Ink.soft).help("Start a new thread with this text")
        }
    }
    private func title(_ known: [ThreadInfo], _ all: Bool) -> String {
        if let question = model.question { return question }
        if let stranger = model.stranger { return "No thread is called “\(stranger.name)”" }
        return all ? "To " + known.map { "“\($0.title)”" }.joined(separator: " and ") : "To a thread"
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

/// Only Git can make a copy of a project, so without it there is nothing to choose.
private struct WorkspaceChip: View {
    let short: Bool
    @Environment(IslandModel.self) private var model
    var body: some View {
        Chip(symbol: model.workspace.symbol, title: short ? model.workspace.short : model.workspace.name, tint: Ink.soft, heard: false, open: model.menu == .workspace, help: model.workspace.about) { model.toggleMenu(.workspace) }
            .opensMenu(.workspace)
    }
}
extension Workspace {
    var name: String { self == .folder ? "Project folder" : "New worktree" }
    var short: String { self == .folder ? "Folder" : "Worktree" }
    var symbol: String { self == .folder ? "laptopcomputer" : "arrow.triangle.branch" }
    var about: String { self == .folder ? "The thread works right in your files" : "The thread gets a copy of the project on a branch of its own" }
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
    @State private var holding = false
    private var menu: MenuKind { .send(desk) }
    private var open: Bool { model.menu == menu }
    private var stops: Bool { model.working && !model.canSend && !model.busy && !model.dictating }
    private var anywhere: String { model.shortcuts[.talk].first.map { ". From any app: \(ShortcutRow.shown($0, .talk))" } ?? "" }
    private var title: String { stops ? "Stop" : model.desk == .chat ? "Send" : model.opening ? "Open the thread" : model.delivers ? "Send to the thread" : "Create a thread" }
    private var help: String {
        if stops { return "Stop" + model.hint(.stop) }
        if model.desk == .composer { return model.opening || model.delivers ? title + " (Enter)" : "Create a thread (Enter), or create it and open it in bb" + model.hint(.sendAndOpen) }
        if model.editing != nil { return "Save the message (Enter)" }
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
    @State private var size: CGFloat = 1
    @State private var wait: Task<Void, Never>?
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
        } else if let question = model.question, !model.opening, !model.delivers, model.desk == .composer {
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
