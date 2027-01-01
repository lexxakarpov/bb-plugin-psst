import SwiftUI

/// Something that goes on beside the agent of a chat: a task of it in the background, or a thread below this one.
struct Going: Identifiable, Equatable {
    let id: String, kind: Beside, title: String
    /// It waits for an answer.
    var asks = false
    /// Nil: a thread. That can be opened, and has nothing to stop here.
    var task: Background?
}
extension Going {
    init(_ task: Background) { self.init(id: task.id, kind: task.kind, title: task.title, task: task) }
    init(_ thread: ThreadInfo) { self.init(id: thread.id, kind: .child, title: thread.title, asks: thread.status == .needs) }
}

/// A button in the field that opens a list about the chat: a sign, and how many there are if they are several.
struct CountButton<Sign: View>: View {
    @Environment(IslandModel.self) private var model
    let menu: MenuKind, count: Int
    var tint: Color?
    let help: String, label: String
    @ViewBuilder let sign: (Color) -> Sign
    @State private var hovering = false
    var body: some View {
        let lit = hovering || model.menu == menu, color = tint ?? (lit ? Ink.text : Ink.soft)
        Button { model.toggleMenu(menu) } label: {
            HStack(spacing: 6) {
                sign(color)
                if count > 1 { Text("\(count)").font(.system(size: 12, weight: .medium)).monospacedDigit().contentTransition(.numericText()).transition(.opacity) }
            }
            .foregroundStyle(color)
            .padding(.horizontal, count > 1 ? 8 : 0).frame(minWidth: 26).frame(height: 26)
            .background(tint.map { $0.opacity(lit ? 0.24 : 0.15) } ?? (lit ? Ink.hover : .clear), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .opensMenu(menu)
        .help(help).accessibilityLabel(label)
        .animation(Motion.small, value: count)
    }
}

/// The rows of such a list. More than fit are scrolled, and fade where there are more. `seen`: the row to begin with.
struct MenuList<Rows: View>: View {
    var seen: String?
    @ViewBuilder let rows: Rows
    /// There are more above, and below.
    @State private var beyond = [false, false]
    private static var most: CGFloat { 358 }
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView { VStack(alignment: .leading, spacing: 6) { rows }.frame(maxWidth: .infinity, alignment: .leading) }
                .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Self.most).fixedSize(horizontal: false, vertical: true)
                .onScrollGeometryChange(for: [Bool].self) { [$0.visibleRect.minY > 4, $0.visibleRect.maxY < $0.contentSize.height - 4] } action: { beyond = $1 }
                .onAppear { if let seen { scroll.scrollTo(seen) } }
        }
        .mask(LinearGradient(stops: [.init(color: .black.opacity(beyond[0] ? 0.15 : 1), location: 0), .init(color: .black, location: 0.08), .init(color: .black, location: 0.92), .init(color: .black.opacity(beyond[1] ? 0.15 : 1), location: 1)], startPoint: .top, endPoint: .bottom))
    }
}
struct MenuSection<Rows: View>: View {
    let name: String
    @ViewBuilder let rows: Rows
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.faint)
                .padding(.horizontal, 10).padding(.top, 5).padding(.bottom, 3).accessibilityAddTraits(.isHeader)
            rows
        }
    }
}

/// The button that says something goes on, with the light that goes round the dot of such a thread.
struct GoingsButton: View {
    @Environment(IslandModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.asleep) private var asleep
    var body: some View {
        let all = model.goings, asks = all.contains(where: \.asks)
        CountButton(menu: .goings, count: all.count, help: all.map(\.title).joined(separator: "\n"), label: "Running: \(all.count)") { color in
            Circle().fill(asks ? Ink.needs : color).frame(width: 5, height: 5)
                .frame(width: Orbit.size, height: Orbit.size)
                .overlay { Orbit(turns: !still && !asleep) }
        }
    }
}

/// What it opens: each of them under the name of its kind. A thread is there to look into, and the others to be stopped.
struct GoingsMenu: View {
    @Environment(IslandModel.self) private var model
    /// While the menu goes, it still says what it said.
    @State private var last: [Going] = []
    @State private var whole: String?
    var body: some View {
        let now = model.goings, all = now.isEmpty ? last : now
        MenuList {
            ForEach(Beside.allCases, id: \.self) { kind in
                let rows = all.filter { $0.kind == kind }
                if !rows.isEmpty {
                    MenuSection(name: kind.name) {
                        ForEach(rows) { row in GoingRow(going: row, whole: whole == row.id) { whole = whole == row.id ? nil : row.id }.transition(.opacity) }
                    }
                }
            }
        }
        .animation(Motion.small, value: all.map(\.id)).animation(Motion.small, value: whole)
        .onChange(of: now, initial: true) { if !now.isEmpty { last = now } }
        .onChange(of: now.isEmpty) { if $1, model.menu == .goings { model.closeMenu() } }
    }
}

private struct GoingRow: View {
    @Environment(IslandModel.self) private var model
    let going: Going, whole: Bool
    /// Shows all of its words, or one line of them again.
    let unfold: () -> Void
    @State private var halting = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Lit(help: going.task == nil ? "Open “\(going.title)”" : going.title) {
                if going.task == nil { model.closeMenu(); model.openChat(going.id) } else { unfold() }
            } label: { _ in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(going.title).foregroundStyle(Ink.text).lineLimit(whole ? 8 : 1).truncationMode(.tail).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        if let task = going.task { if halting { Text(Beside.stopping) } else { Age(task: task) } } else if going.asks { Text("Needs you").foregroundStyle(Ink.needs) } else { Text("›") }
                    }
                    .font(.system(size: 11.5)).foregroundStyle(Ink.faint).fixedSize()
                }
                .padding(.leading, 10).padding(.trailing, going.task?.stoppable == true ? 4 : 10).padding(.vertical, whole ? 6 : 0).frame(minHeight: 29)
            }
            if let task = going.task, task.stoppable {
                Lit(help: Beside.stop.about) {
                    halting = true
                    model.halt(task, in: model.chat?.id ?? "")
                    // Still here: bb has said no.
                    Task { try? await Task.sleep(for: .seconds(8)); halting = false }
                } label: { lit in
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(lit ? Ink.text : Ink.faint).frame(width: 8, height: 8).frame(width: 29, height: 29)
                }
                .disabled(halting).accessibilityLabel("\(Beside.stop.name) \(task.title)")
            }
        }
        .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
        .opacity(halting ? 0.5 : 1).animation(.easeOut(duration: 0.16), value: halting)
    }
}
/// A part of a row that lights up under the pointer, and does something.
private struct Lit<Label: View>: View {
    let help: String, action: () -> Void
    @ViewBuilder let label: (Bool) -> Label
    @State private var hovering = false
    @Environment(\.isEnabled) private var works
    var body: some View {
        Button(action: action) {
            label(hovering && works)
                .background(hovering && works ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help)
    }
}

private struct Age: View {
    @Environment(\.asleep) private var asleep
    let task: Background
    var body: some View {
        // Nobody reads it while the window is folded.
        if asleep { time(.now) } else { TimelineView(.periodic(from: Date(timeIntervalSince1970: task.startedAt / 1000), by: 1)) { time($0.date) } }
    }
    private func time(_ now: Date) -> some View { Text(task.age(at: now)).monospacedDigit() }
}
