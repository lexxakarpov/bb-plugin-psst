import PsstCore
import SwiftUI

/// The first steps: how the window opens, and the permissions. It stands in the place of a new task until the user starts,
/// and comes back from the settings.
struct WelcomeView: View {
    @Environment(IslandModel.self) private var model
    /// "Option twice", "⌃Space"
    private var keys: String? {
        switch model.shortcuts[.open].first {
        case .twice(let one)?: [Chord.Modifiers.control: "Control", .option: "Option", .shift: "Shift", .command: "Command"][one].map { $0 + " twice" }
        case let chord?: chord.shown
        case nil: nil
        }
    }

    private static var screen: String { if #available(macOS 27, *) { "Show an agent what you see, and cover no icons." } else { "Show an agent what you see." } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Psst, bb is up here").font(.system(size: 20, weight: .semibold)).foregroundStyle(Ink.text)
            Text("All your threads and new tasks, over any app.").font(.system(size: 13)).foregroundStyle(Ink.soft).padding(.top, 3)
            VStack(spacing: 4) {
                Step(symbol: "option", title: keys.map { "Press \($0)" } ?? "Point at the notch", about: keys == nil ? "And click. No keys are set." : "Opens this window and folds it. Hold the second press to talk.", done: model.triedKeys) {
                    Pill(title: "Other keys") { model.showKeys() }
                }
                Step(symbol: "mic", title: "Microphone", about: model.snapshot?.voice == nil ? "To talk instead of typing, turn voice on in bb first." : "Talk instead of typing.", done: model.permissions[.microphone] == .allowed) {
                    if model.snapshot?.voice == nil { Pill(title: "Open bb") { model.showInBB(nil) } } else { Consent(one: .microphone) }
                }
                Step(symbol: "camera.viewfinder", title: "Screen", about: model.permissions[.screen] == .refused ? "Switch Psst on in the list. macOS then starts it again." : Self.screen, done: model.permissions[.screen] == .allowed) {
                    Consent(one: .screen)
                }
                // Since macOS 27 the screen does for both (Neighbours.swift).
                if #unavailable(macOS 27) {
                    Step(symbol: "accessibility", title: "Accessibility", about: model.permissions[.menus] == .refused ? "Switch Psst on in the list." : "To see where menus end, and cover none.", done: model.permissions[.menus] == .allowed) {
                        Consent(one: .menus)
                    }
                }
                if let folder = model.settings?.projectsFolder {
                    Step(symbol: "folder", title: "Projects folder", about: "New projects get their folders in here.", done: false) { FolderPill(folder: folder, size: 12.5, height: 27) }
                }
            }
            .padding(.horizontal, -10).padding(.top, 14)
            HStack(spacing: 12) {
                Text("All of it can wait. Psst asks when it needs something.").font(.system(size: 12)).foregroundStyle(Ink.faint)
                Spacer(minLength: 8)
                Pill(title: "Start", strong: true, action: model.start)
            }
            .padding(.top, 14)
        }
        .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 18)
        .task {
            // The user is in System Settings, and macOS does not tell when something is allowed there.
            while !Task.isCancelled {
                model.permissions.look()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    private struct Step<Trailing: View>: View {
        let symbol: String, title: String, about: String, done: Bool
        @ViewBuilder let trailing: Trailing
        var body: some View {
            HStack(spacing: 12) {
                Image(systemName: done ? "checkmark" : symbol).font(.system(size: 13, weight: .semibold)).contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(done ? Color.black : Ink.text)
                    .frame(width: 32, height: 32).background(done ? Color.white : Ink.fill, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.text)
                    Text(about).font(.system(size: 12)).foregroundStyle(Ink.soft)
                }
                .accessibilityElement(children: .combine).accessibilityValue(done ? "done" : "")
                Spacer(minLength: 8)
                trailing
            }
            .padding(.horizontal, 10).frame(height: 48)
            .animation(Motion.small, value: done)
        }
    }

    private struct Consent: View {
        @Environment(IslandModel.self) private var model
        let one: Permissions.One
        var body: some View {
            switch model.permissions[one] {
            case .unasked: Pill(title: "Allow") { model.ask(for: one) }
            case .refused: Pill(title: "Open settings") { Permissions.openSettings(one) }
            case .allowed: EmptyView()
            }
        }
    }
}

private struct Pill: View {
    let title: String
    var strong = false
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(strong ? Color.black : Ink.text)
                .padding(.horizontal, strong ? 18 : 13).frame(height: strong ? 30 : 27)
                .background(strong ? Color.white.opacity(hovering ? 1 : 0.92) : hovering ? Ink.hover : Ink.fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}
