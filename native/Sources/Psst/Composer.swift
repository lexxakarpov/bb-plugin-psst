import AppKit
import SwiftUI

struct ComposerView: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    /// What the buttons and the edges take of the height.
    private static let foot: CGFloat = 71

    private var highlights: [PromptField.Highlight] {
        func mark(_ words: String?, _ color: Color, _ on: Bool = true) -> PromptField.Highlight? {
            on ? words.map { .init(words: $0, color: NSColor(color)) } : nil
        }
        let screen = mark(model.route?.screenWords, Ink.screen)
        if model.opening { return [mark(model.route?.threadWords, Ink.thread), screen].compactMap { $0 } }
        return [mark(model.wantsProject ? model.route?.newProjectWords : model.route?.projectWords, Ink.project, model.projectIsHeard),
                mark(model.route?.modelWords, Ink.model, model.modelIsHeard), screen].compactMap { $0 }
    }

    /// With a sidebar the threads are there and nowhere else.
    private var listed: Bool { !model.makesRoom && !model.threads.isEmpty }
    @State private var fold = Fold()

    var body: some View {
        let long = fold.isLong(model.draft, size: 17, titleOf: model.name(of:))
        VStack(alignment: .leading, spacing: 0) {
            PromptField(text: model.draft, placeholder: model.dictating ? "Speak, then say “send it”" : "What needs doing?", highlights: highlights,
                        focusRequest: model.desk == .composer ? model.focusRequest : 0, fontSize: 17, maxHeight: fold.folded ? 0 : model.makesRoom ? geometry.full - Self.foot : 190,
                        onType: model.type, onSubmit: { model.submit() }, onEscape: model.escape, onPaste: model.pastePictures,
                        titleOf: model.name(of:), onSearch: model.search, onSteer: model.steer, onUnfold: { fold.open(); model.focus() })
                .listsThreads()
                .measured(by: fold)
                .padding(.leading, 20).padding(.trailing, 38).padding(.top, 10).padding(.bottom, 14)
                .overlay(alignment: .topTrailing) { if long { FoldButton(fold: fold).padding(.top, 8).padding(.trailing, 8).transition(.opacity) } }
                .onChange(of: long) { if !long { fold.folded = false } }
                // Beside the sidebar the whole column is there to write in.
                .frame(maxHeight: model.makesRoom ? .infinity : nil, alignment: .top)
                .background { if model.makesRoom { Color.clear.contentShape(Rectangle()).onTapGesture(perform: model.focus).pointerStyle(.horizontalText) } }
            ShotStrip(shots: model.draftShots).padding(.horizontal, 18)
            HStack(spacing: 7) {
                if model.opening { OpeningLabel() } else {
                    ProjectChip()
                    ModelChip()
                }
                CaptureButton()
                Spacer(minLength: 8)
                SendCluster()
            }
            .padding(.horizontal, 14)
            Notice().padding(.horizontal, 20).padding(.top, 9)
            Rectangle().fill(listed ? Ink.line : .clear).frame(height: 1)
                .overlay { Comet(on: model.activity != nil && !model.dictating).frame(height: 1.5) }
                .padding(.horizontal, 14).padding(.top, model.makesRoom ? 0 : 13)
            if listed {
                ThreadList(threads: model.listed, numbered: model.opening && model.listed.count > 1, grouped: model.settings?.groupByProject == true && !model.opening,
                           // Pictures take their room from the list, and the window stays as it is.
                           less: model.draftShots.isEmpty ? 0 : ShotStrip.height)
                    .opacity(model.finding ? 0.45 : 1).animation(.easeOut(duration: 0.2), value: model.finding)
                    // It takes the place of the sidebar, and what was in the way goes first.
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.2)), removal: .identity))
            }
        }
        .padding(.bottom, 12)
        .animation(Motion.small, value: model.draftShots)
        .animation(Motion.small, value: model.draft)
        .animation(Motion.small, value: model.opening)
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

private struct ProjectChip: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        Chip(symbol: "folder", title: model.projectTitle, detail: model.wantsProject && model.route?.newProject != nil ? "new" : nil,
             tint: Ink.project, heard: model.projectIsHeard, mark: model.wantsProject ? "folder.badge.plus" : "sparkles",
             pending: model.routing && !model.projectIsHeard, open: model.menu == .project, help: "Project") { model.toggleMenu(.project) }
            .opensMenu(.project)
    }
}

private struct ModelChip: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        Chip(symbol: "cpu", title: model.model?.name ?? "Model", detail: model.effort.map(Effort.name), tint: Ink.model,
             heard: model.modelIsHeard || model.effortIsHeard, pending: model.routing && !model.modelIsHeard,
             open: model.menu == .model, help: "Model") { model.toggleMenu(.model) }
            .opensMenu(.model)
    }
}

/// Names of the effort levels, spelled as in bb.
enum Effort {
    static func name(_ level: String) -> String { level == "xhigh" ? "Extra High" : level.capitalized }
}

struct CaptureButton: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        IconButton(symbol: "camera.viewfinder", help: "Attach a screenshot", action: model.captureScreen)
    }
}

/// Screenshots and pasted pictures that will go with the message.
struct ShotStrip: View {
    let shots: [Shot]
    static let height: CGFloat = Thumb.height + 18
    var body: some View {
        if !shots.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(shots) { Thumbnail(shot: $0) } }.padding(.vertical, 5)
            }
            .scrollBounceBehavior(.basedOnSize)
            .padding(.bottom, 8)
            .transition(.opacity)
        }
    }

    private struct Thumbnail: View {
        @Environment(IslandModel.self) private var model
        let shot: Shot
        @State private var hovering = false
        var body: some View {
            Thumb(image: shot.preview)
                .overlay(alignment: .topTrailing) {
                    Button { model.remove(shot) } label: {
                        Image(systemName: "xmark").font(.system(size: 7.5, weight: .heavy)).foregroundStyle(.black)
                            .frame(width: 16, height: 16).background(.white, in: Circle()).contentShape(Circle())
                    }
                    .buttonStyle(.plain).offset(x: 5, y: -5).opacity(hovering ? 1 : 0).accessibilityLabel("Remove the picture")
                }
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
                .help(shot.name)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }
}

/// A picture as small as a stamp: it says which one it is and takes no room from the words.
struct Thumb: View {
    let image: NSImage
    static let height: CGFloat = 52
    var body: some View {
        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            .frame(width: min(110, max(40, Self.height * image.size.width / max(1, image.size.height))), height: Self.height)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
            .contentShape(Rectangle())
    }
}

/// Microphone and send. The ring around send is the pause that will press it. While an agent works and there is nothing
/// to send, the same button stops it.
struct SendCluster: View {
    @Environment(IslandModel.self) private var model
    private var stops: Bool { model.working && !model.canSend && !model.busy && !model.dictating }
    private var title: String { stops ? "Stop" : model.desk == .chat ? "Send" : model.opening ? "Open the thread" : "Create a thread" }
    var body: some View {
        HStack(spacing: 6) {
            IconButton(symbol: model.dictating ? "waveform" : "mic", help: model.dictating ? "Stop dictating (⌘D)" : "Dictate (⌘D). From any app: ⌥⌥, holding the second press",
                       active: model.dictating, action: model.toggleDictation)
            Button { if stops { model.stopAgent() } else { model.submit() } } label: {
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
            .buttonStyle(.plain).disabled(!model.canSend && !stops)
            .animation(Motion.small, value: stops)
            .help(stops ? "Stop (⌘.)" : model.desk == .composer && !model.opening ? "Create a thread (Enter), or create it and open it in bb (⌘Enter)" : title + " (Enter)")
            .accessibilityLabel(title)
        }
    }
}

/// One line for whatever is in the way: an error, the microphone, the router.
struct Notice: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        if model.screenDenied {
            permission("To capture the screen, switch Psst on in the list and let macOS reopen it.", "camera.viewfinder", pane: "Privacy_ScreenCapture")
        } else if let error = model.error { line(error, "exclamationmark.triangle.fill", .failed) } else if let problem = model.voiceProblem {
            switch problem {
            case .microphoneDenied:
                permission("Psst may not use the microphone.", "mic.slash.fill", pane: "Privacy_Microphone")
            case .noMicrophone(let text): line(text, "mic.slash.fill", .needs)
            case .noService: line("Voice is off in bb. Turn it on in the settings of bb.", "mic.slash.fill", .needs)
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
    private func permission(_ text: String, _ symbol: String, pane: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            line(text, symbol, .needs)
            action("Open settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) { NSWorkspace.shared.open(url) }
            }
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
