import PsstCore
import SwiftUI

/// All keys, and the way to choose others. A click on some waits for the new ones.
struct ShortcutsPage: View {
    @Environment(IslandModel.self) private var model
    let leave: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                TextButton(title: "Shortcuts", symbol: "chevron.left", tint: Ink.text, action: leave)
                Spacer(minLength: 0)
                if model.shortcuts != Shortcuts() { TextButton(title: "Restore defaults", tint: Ink.soft, action: model.restoreShortcuts) }
            }
            .padding(.horizontal, 2).frame(height: 32)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Shortcuts.Action.Group.allCases, id: \.self) { group in
                            MenuTitle(group.rawValue, first: group == .anywhere)
                            ForEach(Shortcuts.Action.allCases.filter { $0.group == group }, id: \.self) { ShortcutRow(action: $0).id($0) }
                        }
                    }
                }
                .scrollIndicators(.never)
                // What follows a row that waits for its keys stays clear of the faded edge.
                .safeAreaPadding(.bottom, 24)
                .frame(height: 400)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.94), .init(color: .black.opacity(0.15), location: 1)], startPoint: .top, endPoint: .bottom))
                .onChange(of: model.recording) { if let action = model.recording?.action { withAnimation(Motion.small) { scroll.scrollTo(action) } } }
            }
        }
        .onDisappear { if model.recording != nil { model.stopRecording() } }
    }
}

private struct TextButton: View {
    let title: String
    var symbol: String?
    let tint: Color
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.soft) }
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(hovering ? Ink.text : tint)
            }
            .padding(.horizontal, 8).frame(height: 24).background(hovering ? Ink.hover : .clear, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}

struct ShortcutRow: View {
    @Environment(IslandModel.self) private var model
    let action: Shortcuts.Action
    @State private var hovering = false
    private var recording: IslandModel.Recording? { model.recording.flatMap { $0.action == action ? $0 : nil } }

    var body: some View {
        let chords = model.shortcuts[action]
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text(action.title).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1)
                Spacer(minLength: 6)
                if chords.isEmpty, recording == nil { KeyChip(text: "None", faint: true) { model.record(action, insteadOf: nil) } }
                ForEach(chords, id: \.self) { chord in
                    if let recording, recording.old == chord { waiting } else {
                        KeyChip(text: Self.shown(chord, action), warns: model.refusedKeys.contains(chord)) { model.record(action, insteadOf: chord) }
                    }
                }
                if let recording, recording.old == nil { waiting } else if hovering, !chords.isEmpty, chords.count < Shortcuts.most {
                    KeyChip(text: "+", faint: true) { model.record(action, insteadOf: nil) }.help("Another shortcut for the same").transition(.opacity)
                }
            }
            .frame(height: 30)
            if let recording { Explanation(recording: recording).padding(.bottom, 8).transition(.opacity) } else if let lost = chords.first(where: model.refusedKeys.contains) {
                Text("macOS did not give \(lost.shown) to Psst").font(.system(size: 11.5)).foregroundStyle(Ink.status(.needs)).padding(.bottom, 6)
            }
        }
        .padding(.horizontal, 10)
        .background(recording != nil || hovering ? Ink.fill : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.small, value: recording)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityElement(children: .contain)
    }
    private var waiting: some View {
        KeyChip(text: recording?.heard?.shown ?? "Press the keys", waits: true, action: model.stopRecording)
    }
    static func shown(_ chord: Chord, _ action: Shortcuts.Action) -> String { if case .twice = chord, action == .talk { chord.shown + " and hold" } else { chord.shown } }
}

/// What to do now, or what is in the way.
private struct Explanation: View {
    @Environment(IslandModel.self) private var model
    let recording: IslandModel.Recording
    /// Nothing has come for a while. Keys that belong to macOS or to another app never get here.
    @State private var silent = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(words).font(.system(size: 11.5)).foregroundStyle(recording.verdict == nil ? Ink.soft : Ink.status(.needs)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if recording.heard != nil { KeyChip(text: "Use here", action: model.takeKeys).help("Enter") }
        }
        .task(id: recording) {
            silent = false
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            withAnimation(Motion.small) { silent = true }
        }
    }
    private var words: String {
        switch recording.verdict {
        case .refused(let reason): reason
        case .taken(let others):
            "\(recording.heard?.shown ?? "It") is for \(others.map { "“" + $0.title + "”" }.joined(separator: " and ")), which would lose it"
        default:
            if silent { "Nothing yet. Keys that do something else now belong to macOS or another app" } else {
            switch recording.old {
            case let old?: "Esc keeps \(old.shown), ⌫ removes it." + (recording.action.anywhere ? " Two taps of ⌥, ⌘, ⌃ or ⇧ work, too" : "")
            case nil: recording.action.anywhere ? "Keys, or two taps of ⌥, ⌘, ⌃ or ⇧. Esc leaves it" : "Esc leaves it as it is"
            }
            }
        }
    }
}

private struct KeyChip: View {
    let text: String
    var faint = false, warns = false, waits = false
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                .foregroundStyle(warns ? Ink.status(.needs) : waits ? Color.black : faint ? Ink.faint : Ink.text)
                .padding(.horizontal, 8).frame(minWidth: 26).frame(height: 22)
                .background(waits ? Color.white.opacity(0.92) : hovering ? Ink.hover : Ink.fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}
