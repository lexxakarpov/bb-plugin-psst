import PsstCore
import SwiftUI

/// The button in the field that says messages wait for the agent, beside those of what goes on. It is red if one could not go.
struct WaitsButton: View {
    @Environment(IslandModel.self) private var model
    @State private var pops = 0
    private struct News: Equatable { let chat: String?, count: Int }
    var body: some View {
        let rows = model.chat?.queue ?? [], failed = rows.count(where: \.failed), wrong = failed > 0 ? ", \(failed) \(Waits.failed)" : ""
        CountButton(menu: .waits, count: rows.count, tint: failed > 0 ? Ink.failed : nil, help: ([Waits.waits + wrong] + rows.map { $0.title.words(at: .now) }).joined(separator: "\n"), label: "\(Waits.waits): \(rows.count)\(wrong)") { _ in
            Image(systemName: Waits.sign).font(.system(size: 11.5, weight: .semibold)).symbolEffect(.bounce, value: pops)
        }
        // One more: this is where it has gone.
        .onChange(of: News(chat: model.chat?.id, count: rows.count)) { if $0.chat == $1.chat, $1.count > $0.count { pops += 1 } }
    }
}

/// What it opens: the messages in the order they go. A click takes one into the field, and dragging moves it.
struct WaitsMenu: View {
    @Environment(IslandModel.self) private var model
    /// While the menu goes, it still says what it said.
    @State private var last: [Queued] = []
    /// The one the pointer has taken hold of, and how far it is from its place.
    @State private var drag: (id: String, way: CGFloat)?
    @State private var lit: String?

    var body: some View {
        let now = model.chat?.queue ?? [], rows = now.isEmpty ? last : now
        // One that could not go has something to say.
        MenuList(name: Waits.waits, seen: rows.first(where: \.failed)?.id) { lines(rows, in: model.chat?.id ?? "") }
        .animation(Motion.small, value: rows.map(\.id))
        .onChange(of: now, initial: true) { if !now.isEmpty { last = now } }
        .onChange(of: now.isEmpty) { if $1, model.menu == .waits { model.closeMenu() } }
    }
    private func lines(_ rows: [Queued], in thread: String) -> some View {
        let heights = rows.map(WaitRow.height), from = drag.flatMap { drag in rows.firstIndex { $0.id == drag.id } }
        let to = from.map { Rows.place(of: $0, draggedBy: drag?.way ?? 0, heights: heights) }
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { at, row in
                let held = at == from
                let off = held ? 0 : shift(at, from, to, heights)
                WaitRow(row: row, place: held ? (to ?? at) + 1 : at + 1 + (off > 0 ? 1 : off < 0 ? -1 : 0), thread: thread, held: held, rests: drag == nil)
                    .hair(at > 0 && drag == nil && ![row.id, rows[max(at - 1, 0)].id].contains(lit), from: WaitRow.words)
                    .onHover { if $0 { lit = row.id } else if lit == row.id { lit = nil } }
                    .offset(y: held ? kept(drag?.way ?? 0, from: at, heights) : off)
                    .animation(held ? nil : Motion.small, value: to)
                    .zIndex(held ? 1 : 0)
                    .gesture(take(row, in: thread), isEnabled: row.moves && rows.count > 1)
                    .transition(.opacity)
            }
        }
    }
    /// The others make room for the one that is held.
    private func shift(_ at: Int, _ from: Int?, _ to: Int?, _ heights: [CGFloat]) -> CGFloat {
        guard let from, let to else { return 0 }
        return at > from && at <= to ? -heights[from] : at < from && at >= to ? heights[from] : 0
    }
    /// It does not leave the list.
    private func kept(_ way: CGFloat, from at: Int, _ heights: [CGFloat]) -> CGFloat {
        min(max(way, -heights[..<at].reduce(0, +)), heights[(at + 1)...].reduce(0, +))
    }
    private func take(_ row: Queued, in thread: String) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag = (row.id, $0.translation.height) }
            .onEnded { touch in
                // Let go, it goes to its place from where it is.
                withAnimation(Motion.small) {
                    drag = nil
                    guard let rows = model.chat(of: thread)?.queue, let at = rows.firstIndex(where: { $0.id == row.id }) else { return }
                    model.move(row, to: Rows.place(of: at, draggedBy: touch.translation.height, heights: rows.map(WaitRow.height)), in: thread)
                }
            }
    }
}

private struct WaitRow: View {
    @Environment(IslandModel.self) private var model
    /// `place`: where it stands, or would if it were let go now. `rests`: none of them is being dragged.
    let row: Queued, place: Int, thread: String, held: Bool, rests: Bool
    @State private var hovering = false

    private static let line: CGFloat = 31, reason: CGFloat = 18, number: CGFloat = 12
    /// Where the words begin.
    static let words: CGFloat = 10 + number + 9
    static func height(_ row: Queued) -> CGFloat { row.failed ? line + reason : line }
    private var idle: Bool { row.going || model.handled.contains(row.id) || model.edits[thread]?.queued?.id == row.id }
    private var offers: Bool { hovering && rests && !idle }

    var body: some View {
        Moments(ticks: row.title.at != nil || row.waits?.at != nil) { now in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text("\(place)").font(.system(size: 10.5)).foregroundStyle(Ink.faint).monospacedDigit().contentTransition(.numericText()).fixedSize().frame(width: Self.number).padding(.trailing, 9)
                    Text(row.title.words(at: now)).foregroundStyle(Ink.text).frame(maxWidth: .infinity, alignment: .leading)
                    // What can be done takes the place of what is only good to know.
                    if offers { does.padding(.leading, 8) } else if case let known = known(now), !known.isEmpty { Text(known).font(.system(size: 11.5)).foregroundStyle(Ink.faint).monospacedDigit().padding(.leading, 12) }
                }
                .frame(height: Self.line)
                if row.failed, let reason = row.waits {
                    Text(reason.words(at: now)).font(.system(size: 11.5)).foregroundStyle(Ink.failed).frame(height: Self.reason, alignment: .top).offset(y: -5).padding(.leading, Self.words - 10)
                }
            }
            .help([row.text.map { String($0.prefix(1200)) }.flatMap { $0.isEmpty ? nil : $0 } ?? row.title.words(at: now), row.failed ? row.waits?.words(at: now) ?? "" : known(now), row.joined ? Waits.joined : ""].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        }
        .font(.system(size: 12.5)).lineLimit(1).truncationMode(.tail)
        .padding(.leading, 10).padding(.trailing, offers ? 4 : 10)
        .background(held ? Color(white: 0.23) : offers ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        // The two go together.
        .overlay(alignment: .bottomLeading) { if row.joined, rests { Rectangle().fill(.white.opacity(0.32)).frame(width: 1, height: Self.line - 16).offset(x: 10 + Self.number / 2 - 0.5, y: Self.line / 2 - 8) } }
        .opacity(idle ? 0.5 : 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if !idle { model.change(row, in: thread) } }
        .animation(.easeOut(duration: 0.16), value: idle)
        .geometryGroup()
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityActions {
            if let way = row.sends { Button(way == .now ? Waits.sendNow.name : Waits.sendReady.name) { model.sendNow(row, in: thread) } }
            if row.text != nil { Button(Waits.edit.name) { model.change(row, in: thread) } }
            Button(Waits.delete.name) { model.delete(row, in: thread) }
        }
    }
    private var does: some View {
        HStack(spacing: 0) {
            if let way = row.sends { Does(way == .now ? Waits.sendNow : Waits.sendReady) { model.sendNow(row, in: thread) } }
            if row.text != nil { Does(Waits.edit) { model.change(row, in: thread) } }
            Does(Waits.delete) { model.delete(row, in: thread) }
        }
        .fixedSize()
    }
    /// What there is to know beside the words.
    private func known(_ now: Date) -> String {
        let files = row.text?.isEmpty == true || row.files.isEmpty ? "" : row.files.count == 1 ? "1 file" : "\(row.files.count) files"
        return [files, row.from.map { "from “\($0)”" } ?? "", row.failed ? "" : row.waits?.words(at: now) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
/// Something to do with a message, as a sign in its line.
private struct Does: View {
    let name: String, sign: String, help: String, action: () -> Void
    @State private var hovering = false
    init(_ words: (name: String, sign: String, about: String), action: @escaping () -> Void) { (name, sign, help, self.action) = (words.name, words.sign, "\(words.name). \(words.about)", action) }
    var body: some View {
        Button(action: action) {
            Image(systemName: sign).font(.system(size: 12, weight: .medium)).foregroundStyle(hovering ? Ink.text : Ink.soft)
                .frame(width: 26, height: 24)
                .background(hovering ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help).accessibilityLabel(name)
    }
}
/// Tells the time to what has one in it, as long as somebody can see it.
private struct Moments<Content: View>: View {
    @Environment(\.asleep) private var asleep
    let ticks: Bool
    @ViewBuilder let content: (Date) -> Content
    var body: some View { if ticks, !asleep { TimelineView(.periodic(from: .now, by: 1)) { content($0.date) } } else { content(.now) } }
}
