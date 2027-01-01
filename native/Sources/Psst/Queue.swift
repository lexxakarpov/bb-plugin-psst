import AppKit
import PsstCore
import SwiftUI

/// The messages that wait for the agent of a chat, right above the field, in the order they go. They stand on the field:
/// when the first one goes, those behind it stay where they are.
@MainActor
final class QueueStrip {
    @MainActor @Observable final class State {
        var rows: [Queued] = []
        var margin: CGFloat = 20
        var narrow = false
        var most = QueueStrip.most
    }
    static let line = Lines.high, reason: CGFloat = 16
    fileprivate static let above = Lines.above, below = Lines.below
    /// Lines of tasks right above are nearer than messages would be.
    static let nearer: CGFloat = 9
    /// More than this is scrolled. Half of the next one is seen then.
    fileprivate static let most: CGFloat = 5.5 * line, least: CGFloat = 2.5 * line
    /// Nobody has to scroll for half a line.
    fileprivate static func seen(_ whole: CGFloat, _ most: CGFloat) -> CGFloat { whole <= most + line / 2 ? whole : most }
    /// Higher than it ever gets.
    private static let tallest: CGFloat = above + most + line / 2 + below
    static func height(_ row: Queued) -> CGFloat { row.failed ? line + reason : line }
    fileprivate static func whole(_ rows: [Queued]) -> CGFloat { rows.reduce(0) { $0 + height($1) } }
    let view = StripView()
    private let state = State()
    private(set) var height: CGFloat = 0
    /// The chat has been read, so from now on every change is news.
    private var known = false
    /// Another height than a moment ago, and whether it is seen to change.
    var onHeight: ((Bool) -> Void)?

    init(_ thread: String, model: IslandModel, geometry: Geometry) {
        view.lines.content = AnyView(Sleeper { QueueLines(state: state, thread: thread) }
            .environment(model).environment(geometry).environment(\.colorScheme, .dark).tint(.white))
    }

    /// Nil: the chat has not been read yet.
    func show(_ next: [Queued]?) {
        guard let next, !known || next != state.rows else { return }
        let news = known, same = next.map(\.id) == state.rows.map(\.id)
        known = true
        withAnimation(!news || same && next.map(Self.height) == state.rows.map(Self.height) ? nil : Motion.slide) { state.rows = next }
        if measure() { onHeight?(news) }
    }
    private func measure() -> Bool {
        let whole = Self.whole(state.rows), next = whole == 0 ? 0 : Self.above + Self.seen(whole, state.most) + Self.below
        guard next != height else { return false }
        height = next
        return true
    }
    /// How tall the chat is. In a low one fewer of them are seen at once.
    func fit(in room: CGFloat) {
        let most = room < 360 ? Self.least : Self.most
        if state.most != most { state.most = most; _ = measure() }
    }

    /// `foot`: where its lower edge is in the chat.
    func place(on foot: CGFloat, width: CGFloat, _ pull: Pull?) {
        let margin = PageView.margin(width), narrow = width < 330
        if state.margin != margin { state.margin = margin }
        if state.narrow != narrow { state.narrow = narrow }
        let next = CGRect(x: 0, y: foot - height, width: width, height: height), all = CGRect(x: 0, y: height - Self.tallest, width: width, height: Self.tallest)
        guard let layer = view.layer, let inside = view.lines.layer, view.frame != next || view.lines.frame != all else { return }
        let old = (layer.position, layer.bounds, inside.position)
        view.frame = next
        view.lines.frame = all
        guard let pull else { return }
        // Only its upper edge moves. The lines keep their place on the field.
        layer.glide(from: old.0, pull)
        layer.glide(fromBounds: old.1, pull)
        inside.glide(from: old.2, pull)
    }
}

private struct QueueLines: View {
    @Environment(IslandModel.self) private var model
    let state: QueueStrip.State, thread: String
    /// The one the pointer has taken hold of, and how far it is from its place.
    @State private var drag: (id: String, way: CGFloat)?

    var body: some View {
        let whole = QueueStrip.whole(state.rows)
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if whole > QueueStrip.seen(whole, state.most) {
                ScrollView { lines }.scrollIndicators(.never).frame(height: state.most)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            } else { lines }
        }
        .padding(.horizontal, state.margin).padding(.bottom, QueueStrip.below)
        .accessibilityElement(children: .contain).accessibilityLabel("Waiting messages").accessibilityHidden(state.rows.isEmpty)
    }
    private var lines: some View {
        let heights = state.rows.map(QueueStrip.height), from = drag.flatMap { drag in state.rows.firstIndex { $0.id == drag.id } }
        let to = from.map { Rows.place(of: $0, draggedBy: drag?.way ?? 0, heights: heights) }
        return VStack(spacing: 0) {
            ForEach(Array(state.rows.enumerated()), id: \.element.id) { at, row in
                let held = at == from
                QueueLine(row: row, thread: thread, narrow: state.narrow, joined: row.joined && drag == nil, held: held)
                    .offset(y: held ? kept(drag?.way ?? 0, from: at, heights) : shift(at, from, to, heights))
                    .animation(held ? nil : Motion.small, value: to)
                    .zIndex(held ? 1 : 0)
                    .gesture(take(row, at, heights), isEnabled: row.moves && state.rows.count > 1)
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
    private func take(_ row: Queued, _ at: Int, _ heights: [CGFloat]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag = (row.id, $0.translation.height) }
            .onEnded { touch in
                let place = state.rows.firstIndex { $0.id == row.id }.map { Rows.place(of: $0, draggedBy: touch.translation.height, heights: state.rows.map(QueueStrip.height)) }
                // Let go, it goes to its place from where it is.
                withAnimation(Motion.small) {
                    drag = nil
                    if let place, let now = state.rows.firstIndex(where: { $0.id == row.id }), place != now {
                        state.rows = Rows.moved(state.rows, from: now, to: place)
                        model.move(row, to: place, in: thread)
                    }
                }
            }
    }
}

private struct QueueLine: View {
    @Environment(IslandModel.self) private var model
    let row: Queued, thread: String, narrow: Bool, joined: Bool, held: Bool
    @State private var hovering = false
    /// How much room the words for what can be done take.
    @State private var tail: CGFloat = 0

    private var edited: Bool { model.edits[thread]?.queued?.id == row.id }
    private var busy: Bool { row.going || model.handled.contains(row.id) }
    private var offers: Bool { hovering && !busy && !edited && !held }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Image(systemName: "arrow.turn.down.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Ink.faint)
                .frame(width: Lines.place, height: QueueStrip.line)
                .overlay(alignment: .top) {
                    if joined {
                        Rectangle().fill(Ink.faint.opacity(0.7)).frame(width: 1, height: QueueStrip.height(row) - 14).offset(y: 18)
                            .help("Goes together with the next one")
                    }
                }
            VStack(alignment: .leading, spacing: 0) {
                Moments(ticks: row.title.at != nil || row.waits?.at != nil) { now in
                    HStack(spacing: 0) {
                        Text(row.title.words(at: now)).foregroundStyle(Ink.soft).truncationMode(.tail)
                            .contentShape(Rectangle()).onTapGesture { if !busy, !edited { model.change(row, in: thread) } }
                        // A time is worth more than the end of the words.
                        Text(aside(now)).foregroundStyle(Ink.faint).truncationMode(.tail).padding(.leading, 8).layoutPriority(row.waits?.at == nil ? 0 : 1)
                        Spacer(minLength: 0)
                    }
                    .frame(height: QueueStrip.line)
                    // The words do not move for what appears at the end of the line. They fade below it.
                    .mask {
                        HStack(spacing: 0) {
                            Rectangle()
                            LinearGradient(colors: [.black, .black.opacity(offers ? 0 : 1)], startPoint: .leading, endPoint: .trailing).frame(width: 24)
                            Rectangle().opacity(offers ? 0 : 1).frame(width: tail)
                        }
                    }
                    .help(help(now))
                    if row.failed, let reason = row.waits {
                        Text(reason.words(at: now)).font(.system(size: 11.5)).foregroundStyle(Ink.status(.failed)).truncationMode(.tail)
                            .frame(height: QueueStrip.reason - 2, alignment: .top).help(reason.words(at: now))
                    }
                }
            }
            .padding(.leading, Lines.gap)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 2) {
                if let way = row.sends { Word(way == .now ? narrow ? "Send" : "Send now" : narrow ? "Steer" : "Steer when ready", way == .now ? "Send it to the agent now" : "It goes to the agent as soon as that is up") { model.sendNow(row, in: thread) } }
                if row.text != nil { Word("Edit", "Change it. It waits until you are done") { model.change(row, in: thread) } }
                Word("Delete", "It is not sent") { model.delete(row, in: thread) }
            }
            .frame(height: QueueStrip.line).padding(.trailing, -6)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tail = max(0, $0 - 6) }
            .opacity(offers ? 1 : 0).allowsHitTesting(offers)
        }
        .font(.system(size: Lines.letters)).lineLimit(1).frame(height: QueueStrip.height(row), alignment: .top)
        .background { if held { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Ink.hover).padding(.horizontal, -6) } }
        .opacity(busy || edited ? 0.4 : 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: offers)
        .animation(.easeOut(duration: 0.16), value: busy || edited)
        .geometryGroup()
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if row.sends != nil { Button("Send now") { model.sendNow(row, in: thread) } }
            if row.text != nil { Button("Edit") { model.change(row, in: thread) } }
            Button("Delete") { model.delete(row, in: thread) }
        }
    }
    /// What there is to know beside the words.
    private func aside(_ now: Date) -> String {
        let files = row.text?.isEmpty == true || row.files.isEmpty ? "" : row.files.count == 1 ? "1 file" : "\(row.files.count) files"
        return [files, row.from.map { "from “\($0)”" } ?? "", row.failed ? "" : row.waits?.words(at: now) ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private func help(_ now: Date) -> String {
        [row.text.map { String($0.prefix(1200)) }.flatMap { $0.isEmpty ? nil : $0 } ?? row.title.words(at: now), aside(now)].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
/// Something to do with a line, as a word at its end.
private struct Word: View {
    let title: String, help: String, action: () -> Void
    @State private var hovering = false
    init(_ title: String, _ help: String, action: @escaping () -> Void) { (self.title, self.help, self.action) = (title, help, action) }
    var body: some View {
        Button(action: action) {
            Text(title).foregroundStyle(hovering ? Ink.text : Ink.faint)
                .padding(.horizontal, 6).frame(height: 20)
                .background(hovering ? Ink.hover : .clear, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize().onHover { hovering = $0 }.help(help)
    }
}
/// Tells the time to what has one in it, as long as somebody can see it.
private struct Moments<Content: View>: View {
    @Environment(\.asleep) private var asleep
    let ticks: Bool
    @ViewBuilder let content: (Date) -> Content
    var body: some View { if ticks, !asleep { TimelineView(.periodic(from: .now, by: 1)) { content($0.date) } } else { content(.now) } }
}
