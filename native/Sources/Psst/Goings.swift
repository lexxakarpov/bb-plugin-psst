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

/// A button in the field that opens a list about the chat: a sign, and how many there are in it. What they are is told by the list.
struct CountButton<Sign: View>: View {
    @Environment(IslandModel.self) private var model
    let menu: MenuKind, count: Int
    /// In the place of the number.
    var says: String?
    /// Something in the list has gone wrong.
    var failed = false
    let help: String, label: String
    @ViewBuilder let sign: (Color) -> Sign
    @Kept private var hovering = false
    var body: some View {
        let lit = hovering || model.menu == menu, mono = model.monochrome, color = failed ? model.ink(.failed) : lit ? Ink.text : Ink.soft, says = says ?? "\(count)"
        Button { model.toggleMenu(menu) } label: {
            HStack(spacing: 4) {
                sign(color).frame(minWidth: 14)
                if !says.isEmpty { Text(says).font(.system(size: 12, weight: .medium)).monospacedDigit().contentTransition(.numericText()) }
                if failed, mono { StatusSign(status: .failed, size: 12).frame(width: 12, height: 12).padding(.horizontal, -2) }
            }
            .foregroundStyle(color)
            .padding(.horizontal, 7).frame(height: 26)
            .background(failed && !mono ? color.opacity(lit ? 0.24 : 0.15) : lit ? Ink.hover : .clear, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .opensMenu(menu)
        .help(help).accessibilityLabel(label)
        .animation(Motion.small, value: count)
    }
}

/// Such a list under its name. `about`: what else there is to say of all of it. `seen`: the row to begin with.
struct MenuList<Rows: View>: View {
    @Environment(\.stacked) private var stacked
    let name: String
    var about: String?
    var seen: String?
    @ViewBuilder let rows: Rows
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Ink.soft).accessibilityAddTraits(.isHeader)
                if let about { Text(about).font(.system(size: 11)).foregroundStyle(Ink.faint) }
            }
            .padding(.horizontal, 10).padding(.top, 5).padding(.bottom, 4)
            if stacked { VStack(alignment: .leading, spacing: 0) { rows } } else { MenuScroll(seen: seen) { VStack(alignment: .leading, spacing: 0) { rows } } }
        }
    }
}
private struct StackedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// A list stands with others in one menu, which is scrolled as a whole.
    var stacked: Bool {
        get { self[StackedKey.self] }
        set { self[StackedKey.self] = newValue }
    }
}
/// More than fit are scrolled, and fade where there are more.
struct MenuScroll<Rows: View>: View {
    var seen: String?
    @ViewBuilder let rows: Rows
    /// There are more above, and below.
    @Kept private var beyond = [false, false]
    private static var most: CGFloat { 358 }
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView { rows.frame(maxWidth: .infinity, alignment: .leading) }
                .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Self.most).fixedSize(horizontal: false, vertical: true)
                .onScrollGeometryChange(for: [Bool].self) { [$0.visibleRect.minY > 4, $0.visibleRect.maxY < $0.contentSize.height - 4] } action: { beyond = $1 }
                .onAppear { if let seen { scroll.scrollTo(seen) } }
        }
        .mask(LinearGradient(stops: [.init(color: .black.opacity(beyond[0] ? 0.15 : 1), location: 0), .init(color: .black, location: 0.08), .init(color: .black, location: 0.92), .init(color: .black.opacity(beyond[1] ? 0.15 : 1), location: 1)], startPoint: .top, endPoint: .bottom))
    }
}
extension View {
    /// A hair above a row, from where its words begin. Beside one that is lit there is none.
    func hair(_ shown: Bool, from start: CGFloat = 10) -> some View {
        overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, start).padding(.trailing, 10).opacity(shown ? 1 : 0).allowsHitTesting(false) }
    }
}

/// Rows with a hair between them, but for the one under the pointer.
struct MenuRows<Row: Identifiable, Line: View>: View where Row.ID == String {
    let all: [Row]
    @ViewBuilder let line: (Row) -> Line
    @Kept private var lit: String?
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(all.enumerated()), id: \.element.id) { at, row in
                line(row)
                    .hair(at > 0 && ![row.id, all[max(at - 1, 0)].id].contains(lit))
                    .onHover { if $0 { lit = row.id } else if lit == row.id { lit = nil } }
                    .transition(.opacity)
            }
        }
    }
}
/// One of them that only does something.
struct MenuRow<Label: View>: View {
    let help: String, action: () -> Void
    @ViewBuilder let label: Label
    var body: some View {
        Lit(help: help, action: action) { _ in
            HStack(alignment: .firstTextBaseline, spacing: 7) { label }.padding(.horizontal, 10).frame(height: 31)
        }
        .font(.system(size: 12.5))
    }
}

/// The button that says something of a kind goes on.
struct GoingsButton: View {
    @Environment(IslandModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.asleep) private var asleep
    let kind: Beside
    var body: some View {
        let all = model.goings.filter { $0.kind == kind }, asks = all.contains(where: \.asks)
        CountButton(menu: .goings(kind), count: all.count, help: ([kind.name] + all.map(\.title)).joined(separator: "\n"), label: "\(kind.name): \(all.count)") { color in
            if let sign = kind.sign {
                Image(systemName: sign).font(.system(size: 11.5, weight: .semibold))
            } else {
                let sign = asks && model.monochrome, orbit = sign ? Signs.orbit : Look.orbit
                ZStack {
                    if sign { StatusSign(status: .needs).frame(width: Signs.box, height: Signs.box) } else { Circle().fill(asks ? Ink.needs : color).frame(width: 5, height: 5) }
                    Orbit(size: orbit, turns: !still && !asleep).id(orbit)
                }
                .frame(width: orbit, height: orbit)
            }
        }
    }
}

/// What it opens. A thread is there to look into, and the others to be stopped.
struct GoingsMenu: View {
    @Environment(IslandModel.self) private var model
    let kind: Beside
    /// While the menu goes, it still says what it said.
    @Kept private var last: [Going] = []
    @Kept private var whole: String?
    var body: some View {
        let now = model.goings.filter { $0.kind == kind }, all = now.isEmpty ? last : now
        MenuList(name: kind.name) {
            MenuRows(all: all) { row in GoingRow(going: row, whole: whole == row.id) { whole = whole == row.id ? nil : row.id } }
        }
        .animation(Motion.small, value: all.map(\.id)).animation(Motion.small, value: whole)
        .onChange(of: now, initial: true) { if !now.isEmpty { last = now } }
    }
}

private struct GoingRow: View {
    @Environment(IslandModel.self) private var model
    private static let line: CGFloat = 31
    let going: Going, whole: Bool
    /// Shows all of its words, or one line of them again.
    let unfold: () -> Void
    @Kept private var halting = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Lit(help: going.task == nil ? "Open “\(going.title)”" : going.title) {
                if going.task == nil { model.closeMenu(); model.openChat(going.id) } else { unfold() }
            } label: { _ in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(going.title).foregroundStyle(Ink.text).lineLimit(whole ? 8 : 1).truncationMode(.tail).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        if let task = going.task { if halting { Text(Beside.stopping) } else { Age(task: task) } } else if going.asks { Text("Needs you").foregroundStyle(model.ink(.needs)) } else { Text("›") }
                    }
                    .font(.system(size: 11.5)).foregroundStyle(Ink.faint).fixedSize()
                }
                .padding(.leading, 10).padding(.trailing, going.task?.stoppable == true ? 4 : 10).padding(.vertical, whole ? 6 : 0).frame(minHeight: Self.line)
            }
            if let task = going.task, task.stoppable {
                Lit(help: Beside.stop.about) {
                    halting = true
                    model.halt(task, in: model.chat?.id ?? "")
                    // Still here: bb has said no.
                    Task { try? await Task.sleep(for: .seconds(8)); halting = false }
                } label: { lit in
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(lit ? Ink.text : Ink.faint).frame(width: 8, height: 8).frame(width: Self.line, height: Self.line)
                }
                .disabled(halting).accessibilityLabel("\(Beside.stop.name) \(task.title)")
            }
        }
        .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
        .opacity(halting ? 0.5 : 1).animation(.easeOut(duration: 0.16), value: halting)
    }
}
/// A part of a row that lights up under the pointer, and does something.
struct Lit<Label: View>: View {
    let help: String, action: () -> Void
    @ViewBuilder let label: (Bool) -> Label
    @Kept private var hovering = false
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
