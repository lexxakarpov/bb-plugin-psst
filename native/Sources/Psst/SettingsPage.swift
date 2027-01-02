import AppKit
import PsstCore
import SwiftUI

/// The parts of the settings, each on a page of its own.
enum SettingsTab: CaseIterable {
    case window, threads, words, keys, psst
    var name: String {
        switch self {
        case .window: "Window"
        case .threads: "Threads"
        case .words: "Words and voice"
        case .keys: "Shortcuts"
        case .psst: "Psst"
        }
    }
}

extension IslandModel {
    /// ← and →.
    func turnPage(by step: Int) {
        let all = SettingsTab.allCases, at = all.firstIndex(of: tab)! + step
        if all.indices.contains(at) { withAnimation(Motion.small) { tab = all[at] } }
    }
}

/// The settings. They stand in the place of the field or the chat, beside the sidebar, and all that is said of them is there to read.
struct SettingsPage: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    /// Without the sidebar: the same for all parts, so that the window keeps its size from one to the next.
    private static let height: CGFloat = 480
    /// Longer lines are hard to read, and a switch far from its name is hard to find.
    fileprivate static let most: CGFloat = 640

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SettingsTabs()
                Spacer(minLength: 0)
                IconButton(symbol: "xmark", help: "Close the settings (Esc)", action: model.closeSettings)
            }
            .padding(.leading, 10).padding(.trailing, 12).frame(maxWidth: Self.most).frame(maxWidth: .infinity)
            .padding(.top, 6).padding(.bottom, 4)
            ZStack {
                if let settings = model.settings {
                    Group {
                        switch model.tab {
                        case .window: Paged { WindowPage(settings: settings) }
                        case .threads: Paged { ThreadsPage(settings: settings) }
                        case .words: Paged { WordsPage(settings: settings) }
                        case .keys: ShortcutsPage()
                        case .psst: Paged { PsstPage() }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // What bb did not take.
            if model.error != nil { Notice().padding(.horizontal, 20).padding(.bottom, 12) }
        }
        .frame(height: model.makesRoom ? nil : min(geometry.full, Self.height))
    }
}

/// Scrolls if it has to, and begins at the top each time.
struct Paged<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(spacing: 0) { content }.padding(.horizontal, 10).frame(maxWidth: SettingsPage.most).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
        .safeAreaPadding(.top, 6).safeAreaPadding(.bottom, 20)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0.1)], startPoint: .top, endPoint: .bottom).frame(height: 24)
            }
        }
    }
}

private struct SettingsTabs: View {
    @Environment(IslandModel.self) private var model
    @Namespace private var names
    var body: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases, id: \.self) { tab in
                // The dot of the gear goes on here.
                Tab(name: tab.name, on: model.tab == tab, news: tab == .psst && model.update != nil, names: names) { withAnimation(Motion.small) { model.tab = tab } }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Settings")
    }

    private struct Tab: View {
        let name: String, on: Bool, news: Bool, names: Namespace.ID
        let action: () -> Void
        @Kept private var hovering = false
        var body: some View {
            Button(action: action) {
                Text(name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(on || hovering ? Ink.text : Ink.soft).lineLimit(1).fixedSize()
                    .overlay(alignment: .topTrailing) { if news { Circle().fill(Ink.text).frame(width: 5, height: 5).offset(x: 7, y: 0) } }
                    .padding(.horizontal, 10).frame(height: 26)
                    .background { if on { Capsule().fill(Ink.hover).matchedGeometryEffect(id: "on", in: names) } }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}

// MARK: The parts

private struct WindowPage: View {
    @Environment(IslandModel.self) private var model
    let settings: Snapshot.Settings
    var body: some View {
        Darkness()
        Flip("Lively eyes", "eyes", "The logo in the notch blinks, and looks around while threads work.", settings.liveEyes, "liveEyes")
        Flip(Signs.setting.name, "exclamationmark.questionmark", Signs.setting.about, settings.monochrome, "monochrome")
        Flip("Sidebar", "sidebar.left", "Your threads at the left, beside an open chat, too. Without it they are below the field of a new thread, and the window is smaller.", settings.sidebar, "sidebar")
        Flip("Widen for two columns", "rectangle.split.2x1", "For as long as chats or files stand side by side.", settings.widen, "widen")
        Either("Side chats and files", "plus.bubble", "Where they open. A side chat knows what was said in its thread, and says nothing there.", "Below", "Beside", second: settings.sideChat == "beside") { model.set("sideChat", $0 ? "beside" : "below") }
        Flip(.changes, settings.showChanges, "showChanges")
        Flip(.pull, settings.showPullRequest, "showPullRequest")
    }
}

private struct ThreadsPage: View {
    @Environment(IslandModel.self) private var model
    let settings: Snapshot.Settings
    var body: some View {
        Flip("Tell about all threads", "bell", "When one ends, fails or asks you something, a note drops out of the notch. Off: only for threads you started in Psst.", settings.allAlerts, "allAlerts")
        Flip("Group by project", "square.stack.3d.up", "The threads of a project stand together below its name.", settings.groupByProject, "groupByProject")
        Either("Order", "arrow.up.arrow.down", Look.sorting.about, Look.sorting.recent, Look.sorting.stable, second: settings.sortOrder == "stable") { model.set("sortOrder", $0 ? "stable" : "recent") }
        ReadAfter(seconds: settings.readAfterSeconds)
        Setting("Projects folder", "folder", "A project you make in Psst gets a folder with its name in here.") { FolderPill(folder: settings.projectsFolder) }
    }
}

private struct WordsPage: View {
    @Environment(IslandModel.self) private var model
    let settings: Snapshot.Settings
    var body: some View {
        Flip(Reading.smart.name, "sparkles", Reading.smart.about, settings.smartReading, "smartReading")
        if settings.smartReading { Flip(Reading.atOnce.name, "return", Reading.atOnce.about, settings.sendAtOnce, "sendAtOnce").transition(.opacity) }
        Flip("Send after a pause", "timer", "Sends what you dictate as soon as you stop talking. Off: you \(settings.smartReading ? "say “send it” or " : "")press Enter.", settings.autoSend, "autoSend")
        Flip("Sounds", "speaker.wave.2", "Quiet ones, when something is sent, a screenshot is taken, or a thread ends or needs you.", settings.sounds, "sounds")
        Setting("Dictation", "waveform", model.snapshot?.voice == nil ? "Voice is off in bb." : "bb turns your speech into text, with the service you have chosen there.") {
            Text(model.snapshot?.voice ?? "None").font(.system(size: 12)).foregroundStyle(Ink.soft).lineLimit(1)
        }
    }
}

private struct PsstPage: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        if let update = model.update { NewVersion(update: update) }
        Setting("First steps", "hand.wave", "How the window opens, and what macOS has to allow.") { SettingPill(title: "Show", action: model.showFirstSteps) }
        Setting("More in bb", "arrow.up.forward.app", "Which models read your words, how long a pause is, other names of your projects: Settings → Psst.") { SettingPill(title: "Open bb") { model.showInBB(nil) } }
        TurnOff()
    }
}

// MARK: One setting

/// Its sign, its name, what it is for, and what changes it.
private struct Setting<Control: View>: View {
    let name: String, about: String
    @ViewBuilder let control: Control
    private let symbol: String, outcome: Outcome?
    init(_ name: String, _ symbol: String, _ about: String, outcome: Outcome? = nil, @ViewBuilder control: () -> Control) {
        (self.name, self.symbol, self.about, self.outcome, self.control) = (name, symbol, about, outcome, control())
    }
    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Group { if let outcome { OutcomeSign(kind: outcome, size: 12) } else { Image(systemName: symbol).font(.system(size: 12.5)) } }
                .foregroundStyle(Ink.soft).frame(width: 18, height: 17)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.text).lineLimit(1).frame(height: 17)
                Text(about).font(.system(size: 11.5)).foregroundStyle(Ink.soft).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // A button is taller than the name, and stands level with it.
            control.frame(height: 17).padding(.leading, 12)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
    }
}

/// A click anywhere on it changes it.
private struct Pressed<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @Kept private var hovering = false
    var body: some View {
        Button(action: action) { content.background(hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).contentShape(Rectangle()) }
            .buttonStyle(.plain).onHover { hovering = $0 }
    }
}

private struct Flip: View {
    @Environment(IslandModel.self) private var model
    let name: String, symbol: String, about: String, on: Bool, key: String
    private var outcome: Outcome?
    init(_ name: String, _ symbol: String, _ about: String, _ on: Bool, _ key: String) { (self.name, self.symbol, self.about, self.on, self.key) = (name, symbol, about, on, key) }
    init(_ outcome: Outcome, _ on: Bool, _ key: String) {
        self.init(outcome.setting.name, "", outcome.setting.info, on, key)
        self.outcome = outcome
    }
    var body: some View {
        Pressed { model.set(key, !on) } content: { Setting(name, symbol, about, outcome: outcome) { Switch(on: on) } }
            .accessibilityValue(on ? "on" : "off")
    }
}

/// One of two things. A click takes the other one.
private struct Either: View {
    let name: String, symbol: String, about: String, first: String, other: String, second: Bool
    let pick: (Bool) -> Void
    init(_ name: String, _ symbol: String, _ about: String, _ first: String, _ other: String, second: Bool, pick: @escaping (Bool) -> Void) {
        (self.name, self.symbol, self.about, self.first, self.other, self.second, self.pick) = (name, symbol, about, first, other, second, pick)
    }
    var body: some View {
        Pressed { pick(!second) } content: {
            Setting(name, symbol, about) {
                HStack(spacing: 0) {
                    side(first, !second)
                    side(other, second)
                }
                .background(Ink.fill, in: Capsule())
                .animation(Motion.small, value: second)
            }
        }
        .accessibilityValue(second ? other : first)
    }
    private func side(_ name: String, _ on: Bool) -> some View {
        Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(on ? Ink.text : Ink.faint).fixedSize()
            .padding(.horizontal, 9).frame(height: 22).background(on ? Ink.hover : .clear, in: Capsule())
    }
}

/// A button that does something, and does not switch it.
private struct SettingPill: View {
    let title: String
    var strong = false
    let action: () -> Void
    @Kept private var hovering = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(strong ? Color.black : Ink.text).fixedSize()
                .padding(.horizontal, 11).frame(height: 24)
                .background(strong ? Color.white.opacity(hovering ? 1 : 0.92) : hovering ? Ink.hover : Ink.fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}

/// What bb can install, and what has become of it.
private struct NewVersion: View {
    @Environment(IslandModel.self) private var model
    let update: Update
    var body: some View {
        Setting("Psst \(update.version) is there", "arrow.down.circle", "bb installs it and then builds the app anew on your Mac. Psst leaves the notch for one to three minutes and comes back by itself. Your settings and the permissions stay.") {
            if update.busy { Text("Installing…").font(.system(size: 12)).foregroundStyle(Ink.soft) } else { SettingPill(title: "Update", strong: true, action: model.installUpdate) }
        }
        if let problem = update.problem, !update.busy {
            Text(problem).font(.system(size: 11.5)).foregroundStyle(Ink.status(.needs)).lineLimit(4).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 39).padding(.trailing, 10).padding(.bottom, 9)
        }
    }
}

/// Takes Psst out of the notch. Only bb can bring it back, so it asks once more.
private struct TurnOff: View {
    @Environment(IslandModel.self) private var model
    @Kept private var asks = false
    var body: some View {
        Setting("Turn Psst off", "power", "It leaves the notch. You turn it on again in bb: Settings → Psst.") {
            HStack(spacing: 6) {
                if asks { SettingPill(title: "Cancel") { asks = false }.transition(.opacity) }
                SettingPill(title: "Turn off", strong: asks) { if asks { model.turnOff() } else { asks = true } }
            }
        }
        .animation(Motion.small, value: asks)
        .onChange(of: model.layer) { asks = false }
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

/// How dark the glass is. The window shows it at once, so there is no number to read.
private struct Darkness: View {
    @Environment(IslandModel.self) private var model
    private static let track: CGFloat = 126, knob: CGFloat = 14
    var body: some View {
        let step = model.darkness, reach = (Self.track - Self.knob) * CGFloat(step) / CGFloat(IslandModel.darkest)
        Setting("Darkness", "circle.lefthalf.filled", "How clear or how dark the glass is.") {
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.hover).frame(height: 4)
                Capsule().fill(Ink.soft).frame(width: reach + Self.knob / 2, height: 4)
                Circle().fill(.white).frame(width: Self.knob, height: Self.knob).offset(x: reach)
            }
            .frame(width: Self.track, height: 24).contentShape(Rectangle())
            .animation(Motion.small, value: step)
            .gesture(DragGesture(minimumDistance: 0).onChanged { move(to: $0.location.x) }.onEnded { move(to: $0.location.x, kept: true) })
        }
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
        Setting("Mark as read after", "eye", "So long a finished thread has to stay open. One that you leave sooner stays unread.") {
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
