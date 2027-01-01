import AppKit
import SwiftUI

/// The button of a list.
struct ListButton: View {
    let kind: MenuKind
    var body: some View {
        switch kind {
        case let .goings(kind): GoingsButton(kind: kind)
        case .waits: WaitsButton()
        case .outcome(.changes): ChangesButton()
        case .outcome(.pull): PullButton()
        default: RestButton()
        }
    }
}
/// And the list itself.
struct ListMenu: View {
    let kind: MenuKind
    var body: some View {
        switch kind {
        case let .goings(kind): GoingsMenu(kind: kind)
        case .waits: WaitsMenu()
        case .outcome(.changes): ChangesMenu()
        case .outcome(.pull): PullMenu()
        default: RestMenu()
        }
    }
}

/// Its sign, for the button and for the setting.
struct OutcomeSign: View {
    let kind: Outcome, size: CGFloat
    var body: some View {
        switch kind {
        case .changes: Image(systemName: Outcome.changesSign).font(.system(size: size, weight: .semibold))
        case .pull: Image(nsImage: Self.pull).renderingMode(.template).resizable().frame(width: size + 2.5, height: size + 2.5)
        }
    }
    private static let pull = NSImage(data: Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 16 16\" fill=\"none\" stroke=\"#000\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"\(Outcome.pullSign)\"/></svg>".utf8)) ?? NSImage()
}

// MARK: Changed files

private struct ChangesButton: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        let changes = model.changes, count = changes?.count ?? 0
        CountButton(menu: .outcome(.changes), count: count, help: ([Outcome.changes.name] + (changes?.files.prefix(12).map(\.path) ?? []) + (count > 12 ? ["…"] : [])).joined(separator: "\n"), label: "\(Outcome.changes.name): \(count)") { _ in
            OutcomeSign(kind: .changes, size: 11.5)
        }
    }
}
/// A click shows what is new in a file, beside the chat.
private struct ChangesMenu: View {
    @Environment(IslandModel.self) private var model
    /// While the menu goes, it still says what it said.
    @Kept private var last: Changes?
    var body: some View {
        let now = model.changes, changes = now ?? last
        MenuList(name: Outcome.changes.name, about: changes?.about) {
            MenuRows(all: changes?.files ?? []) { file in
                MenuRow(help: "\(file.status): \(file.path)") {
                    guard let id = model.pinnedId else { return }
                    model.closeMenu()
                    model.open(change: file.path, in: id)
                } label: {
                    Text(file.name).foregroundStyle(Ink.text).lineLimit(1).layoutPriority(1)
                    Text(file.folder).font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading)
                    lines(of: file).font(.system(size: 11.5)).monospacedDigit().fixedSize()
                }
            }
            if let more = changes?.more { Text(more).font(.system(size: 11.5)).foregroundStyle(Ink.faint).padding(.horizontal, 10).frame(height: 28) }
        }
        .onChange(of: now, initial: true) { if let now { last = now } }
        .onAppear { if let id = model.pinnedId { model.readResults(of: id, fresh: false) } }
    }
    private func lines(of file: Changes.File) -> Text {
        let added = Text("+\(file.added)").foregroundStyle(Ink.done), removed = Text("−\(file.removed)").foregroundStyle(Ink.failed)
        return switch (file.added > 0, file.removed > 0) {
        case (true, true): Text("\(added) \(removed)")
        case (true, false): added
        case (false, true): removed
        case (false, false): Text(file.status).foregroundStyle(Ink.faint)
        }
    }
}

// MARK: Pull request

private struct PullButton: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        let pulls = model.pulls, says = pulls.count == 1 ? "#\(pulls[0].number)" : "\(pulls.count)", wrong = pulls.filter(\.failed).map(\.says)
        CountButton(menu: .outcome(.pull), count: pulls.count, says: says, tint: wrong.isEmpty ? nil : Ink.failed, help: ([Outcome.pull.name] + pulls.map { "#\($0.number) \($0.title)\n\($0.says)" }).joined(separator: "\n"), label: ([Outcome.pull.name + ": " + says] + wrong).joined(separator: ", ")) { _ in
            OutcomeSign(kind: .pull, size: 11.5)
        }
    }
}
/// How it stands, the way to GitHub, and what bb can do with the only one.
private struct PullMenu: View {
    @Environment(IslandModel.self) private var model
    @Kept private var last: [PullRequest] = []
    @Kept private var going: PullAct?
    private struct Row: Identifiable { let id: String, pull: PullRequest, act: PullAct? }
    var body: some View {
        let now = model.pulls, pulls = now.isEmpty ? last : now
        let acts = pulls.count == 1 ? pulls[0].acts.map { Row(id: $0.rawValue, pull: pulls[0], act: $0) } : []
        MenuList(name: Outcome.pull.name) {
            MenuRows(all: pulls.map { Row(id: $0.id, pull: $0, act: nil) } + acts) { row in
                if let act = row.act {
                    MenuRow(help: act.name) { run(act, row.pull) } label: {
                        Text(going == act ? act.going : act.name).foregroundStyle(Ink.text).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(going != nil).opacity(going == nil || going == act ? 1 : 0.5)
                } else { way(to: row.pull) }
            }
        }
        .animation(.easeOut(duration: 0.16), value: going)
        .onChange(of: now, initial: true) { if !now.isEmpty { last = now } }
        .onAppear { if let id = model.pinnedId { model.readResults(of: id, fresh: true) } }
    }
    private func way(to pull: PullRequest) -> some View {
        MenuRow(help: "#\(pull.number) \(pull.title)\n\(pull.says)\nOpen it on GitHub") {
            model.closeMenu()
            if let link = URL(string: pull.url), ["https", "http"].contains(link.scheme) { NSWorkspace.shared.open(link) }
        } label: {
            Text(pull.title).foregroundStyle(Ink.text).lineLimit(1).layoutPriority(1)
            Text("#\(pull.number)").font(.system(size: 11.5)).foregroundStyle(Ink.faint).monospacedDigit().fixedSize()
            Text(pull.says).font(.system(size: 11.5)).foregroundStyle(pull.failed ? Ink.failed : Ink.faint).fixedSize().frame(maxWidth: .infinity, alignment: .trailing)
            Image(systemName: Outcome.outSign).font(.system(size: 9, weight: .semibold)).foregroundStyle(Ink.faint)
        }
    }
    private func run(_ act: PullAct, _ pull: PullRequest) {
        guard let id = model.pinnedId else { return }
        going = act
        Task { await model.act(act, on: pull, in: id); going = nil }
    }
}

// MARK: The rest

/// Where there is no room for all buttons, this one stands for the last of them.
private struct RestButton: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        let rest = model.lists.rest, failed = rest.contains(.waits) && model.chat?.queue.contains(where: \.failed) == true || rest.contains(.outcome(.pull)) && model.pulls.contains(where: \.failed)
        CountButton(menu: .rest, count: rest.count, says: "", tint: failed ? Ink.failed : nil, help: rest.compactMap(Self.name).joined(separator: "\n"), label: "\(Outcome.rest.name): \(rest.count)") { _ in
            Image(systemName: Outcome.rest.sign).font(.system(size: 12, weight: .medium))
        }
    }
    private static func name(_ kind: MenuKind) -> String? {
        switch kind {
        case .goings(let kind): kind.name
        case .waits: Waits.waits
        case .outcome(let kind): kind.name
        default: nil
        }
    }
}
/// Their lists, one below the other.
private struct RestMenu: View {
    @Environment(IslandModel.self) private var model
    @Kept private var last: [MenuKind] = []
    var body: some View {
        let now = model.lists.rest, rest = now.isEmpty ? last : now
        MenuScroll {
            VStack(alignment: .leading, spacing: 6) { ForEach(rest, id: \.self) { ListMenu(kind: $0) } }
        }
        .environment(\.stacked, true)
        .onChange(of: now, initial: true) { if !now.isEmpty { last = now } }
    }
}
