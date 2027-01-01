import AppKit
import SwiftUI

/// Something that goes on beside the agent of a chat: a task of it in the background, or a thread below this one.
struct SideLine: Identifiable, Equatable {
    let id: String, sign: LineSign, title: String
    /// It waits for an answer.
    var asks = false
    /// Nil: a thread. That can be opened, and has nothing to stop here.
    var task: Background?
}
extension SideLine {
    init(_ task: Background) { self.init(id: task.id, sign: task.sign, title: task.title, task: task) }
    init(_ thread: ThreadInfo) { self.init(id: thread.id, sign: .thread, title: thread.title, asks: thread.status == .needs) }
}

/// What goes on beside a chat: a line of words between its messages and the field, which stays there while the messages
/// scroll. However many there are of a kind, it is one line, and the others unfold below it.
@MainActor
final class SideStrip {
    @MainActor @Observable final class State {
        /// The oldest first: a watcher keeps the line, whatever comes and goes beside it.
        var lines: [SideLine] = []
        var shown = false
        var open = false
        var margin: CGFloat = 20
        var narrow = false
    }
    /// What two of them share where one stands on the other: their lines follow each other without a gap.
    static let shared = Lines.above + Lines.below
    /// More lines than this are scrolled. Half of the next one is seen then.
    fileprivate static let most = 6
    fileprivate static func room(_ lines: Int) -> CGFloat { Lines.high * (lines > most ? CGFloat(most) + 0.5 : CGFloat(lines)) }
    /// The lines hang from its upper edge.
    let view = StripView()
    private let state = State()
    private(set) var height: CGFloat = 0
    /// The chat has been read, so from now on every change is news.
    private var known = false
    /// Another height than a moment ago, and whether it is seen to change.
    var onHeight: ((Bool) -> Void)?

    init(_ name: String, in thread: String, model: IslandModel, geometry: Geometry) {
        view.lines.content = AnyView(Sleeper { SideLines(name: name, state: state, thread: thread) { [weak self] in self?.flip() } }
            .environment(model).environment(geometry).environment(\.colorScheme, .dark).tint(.white))
    }

    /// Nil: the chat has not been read yet.
    func show(_ next: [SideLine]?) {
        guard let next, !known || next != (state.shown ? state.lines : []) else { return }
        let news = known
        known = true
        // The last one fades away with its words, before the messages come down over it.
        withAnimation(!news ? nil : next.isEmpty ? .easeOut(duration: 0.12) : Motion.slide) {
            if !next.isEmpty { state.lines = next }
            state.shown = !next.isEmpty
            if next.count == 1 { state.open = false }
        } completion: { [state] in
            if !state.shown { (state.lines, state.open) = ([], false) }
        }
        measure(news)
    }
    private func flip() {
        // Folded, they are gone before the field is where they stood.
        withAnimation(.easeOut(duration: state.open ? 0.14 : 0.26)) { state.open.toggle() }
        measure(true)
    }
    private static func height(_ lines: Int) -> CGFloat { lines == 0 ? 0 : Lines.above + room(lines) + Lines.below }
    private func measure(_ seen: Bool) {
        let next = Self.height(!state.shown ? 0 : state.open ? state.lines.count : 1)
        guard next != height else { return }
        height = next
        onHeight?(seen)
    }

    /// `foot`: where its lower edge is in the chat.
    func place(on foot: CGFloat, width: CGFloat, _ pull: Pull?) {
        let margin = PageView.margin(width), narrow = width < 330
        if state.margin != margin { state.margin = margin }
        if state.narrow != narrow { state.narrow = narrow }
        // All lines are there already, and wait below its edge. So nothing is laid out while it unfolds.
        let all = CGRect(x: 0, y: 0, width: width, height: Self.height(state.lines.count))
        if view.lines.frame != all { view.lines.frame = all }
        // It ends with its last line. What is free below that belongs to whatever stands there, which a line on its way would lie on.
        let next = CGRect(x: 0, y: foot - height, width: width, height: max(0, height - Lines.below))
        guard let layer = view.layer, view.frame != next else { return }
        let old = (layer.position, layer.bounds)
        view.frame = next
        guard let pull else { return }
        layer.glide(from: old.0, pull)
        layer.glide(fromBounds: old.1, pull)
    }
}

/// Lines between the messages and the field. Its edges cover and uncover them.
final class StripView: FlatView {
    let lines = Slip()
    var wheel: ((NSEvent) -> Void)?
    init() {
        super.init(frame: .zero)
        layer?.masksToBounds = true
        addSubview(lines)
    }
    required init?(coder: NSCoder) { nil }
    /// Where its lines are, without what is free above them.
    private var written: CGRect { CGRect(x: frame.minX, y: frame.minY + Lines.above, width: frame.width, height: max(0, frame.height - Lines.above)) }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.contains(point), !isHidden else { return nil }
        // One stands a little on the other. The one whose line is there is meant.
        if !written.contains(point), let other = superview?.subviews.lazy.compactMap({ $0 as? StripView }).first(where: { $0 !== self && $0.written.contains(point) }) { return other.hitTest(point) }
        return super.hitTest(point) ?? self
    }
    /// The messages scroll under the pointer here, too.
    override func scrollWheel(with event: NSEvent) { wheel?(event) }
}

private struct SideLines: View {
    let name: String, state: SideStrip.State, thread: String
    let flip: () -> Void
    @State private var place = ScrollPosition(edge: .top)
    var body: some View {
        let others = Array(state.lines.dropFirst())
        VStack(spacing: 0) {
            if let first = state.lines.first {
                LineView(line: first, thread: thread) {
                    if !others.isEmpty { MoreButton(count: others.count, open: state.open, short: state.narrow, action: flip).transition(.opacity) }
                }
                .id(first.id).transition(.opacity)
            }
            let rows = VStack(spacing: 0) { ForEach(others) { LineView(line: $0, thread: thread) { EmptyView() }.transition(.opacity) } }
            Group {
                if others.count >= SideStrip.most {
                    ScrollView { rows }.contentMargins(.bottom, 8, for: .scrollContent).scrollPosition($place).scrollIndicators(.never)
                        .frame(height: SideStrip.room(others.count + 1) - Lines.high)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                        .onChange(of: state.open) { if !state.open { place.scrollTo(edge: .top) } }
                } else { rows }
            }
            .opacity(state.open ? 1 : 0).allowsHitTesting(state.open).accessibilityHidden(!state.open)
        }
        .padding(.horizontal, state.margin).padding(.top, Lines.above)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(state.shown ? 1 : 0).allowsHitTesting(state.shown)
        .accessibilityElement(children: .contain).accessibilityLabel(name).accessibilityHidden(!state.shown)
    }
}

/// A sign for its kind, what it is called, and at the end what there is to know and to do.
private struct LineView<More: View>: View {
    @Environment(IslandModel.self) private var model
    let line: SideLine, thread: String
    @ViewBuilder let more: More
    @State private var halting = false

    var body: some View {
        HStack(spacing: Lines.apart) {
            if line.task == nil {
                Lit(help: "Open “\(line.title)”") { model.openChat(line.id) } label: { lit in name(lit ? Ink.text : Ink.soft) }
            } else { name(Ink.soft).help(line.title) }
            more
            if line.asks { Text("Needs you").foregroundStyle(Ink.needs).fixedSize() }
            if let task = line.task {
                Age(task: task).fixedSize()
                if task.stoppable { stop(task) }
            }
        }
        .font(.system(size: Lines.letters)).lineLimit(1).frame(height: Lines.high).geometryGroup()
    }
    private func name(_ ink: Color) -> some View {
        HStack(spacing: Lines.gap) {
            Image(systemName: line.sign.symbol).font(.system(size: Lines.sign)).foregroundStyle(line.asks ? Ink.needs : line.sign.tint).frame(width: Lines.place)
            Text(line.title).foregroundStyle(ink).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: Lines.high).contentShape(Rectangle())
    }
    private func stop(_ task: Background) -> some View {
        Lit(help: "Stop only this. The agent goes on") {
            halting = true
            model.halt(task, in: thread)
            // Still here: bb has said no.
            Task { try? await Task.sleep(for: .seconds(8)); halting = false }
        } label: { lit in
            Text(halting ? "Stopping" : "Stop").fontWeight(.medium).foregroundStyle(halting ? Ink.faint : lit ? Ink.text : Ink.soft).frame(height: Lines.high).contentShape(Rectangle())
        }
        .disabled(halting).fixedSize().accessibilityLabel("Stop \(task.title)")
    }
}
/// Words that light up under the pointer, and do something.
private struct Lit<Label: View>: View {
    let help: String, action: () -> Void
    @ViewBuilder let label: (Bool) -> Label
    @State private var hovering = false
    var body: some View { Button(action: action) { label(hovering) }.buttonStyle(.plain).onHover { hovering = $0 }.help(help) }
}

private struct Age: View {
    @Environment(\.asleep) private var asleep
    let task: Background
    var body: some View {
        // Nobody reads it while the window is folded.
        if asleep { time(.now) } else { TimelineView(.periodic(from: Date(timeIntervalSince1970: task.startedAt / 1000), by: 1)) { time($0.date) } }
    }
    private func time(_ now: Date) -> some View { Text(task.age(at: now)).monospacedDigit().foregroundStyle(Ink.faint) }
}

private struct MoreButton: View {
    let count: Int, open: Bool, short: Bool
    let action: () -> Void
    var body: some View {
        Lit(help: "", action: action) { lit in
            // Both keep their room, so that nothing beside them moves.
            ZStack(alignment: .trailing) {
                Text(short ? "+\(count)" : "\(count) more").monospacedDigit().opacity(open ? 0 : 1)
                Text("Less").opacity(open ? 1 : 0)
            }
            .foregroundStyle(lit ? Ink.text : Ink.faint).frame(height: Lines.high).contentShape(Rectangle())
        }
        .fixedSize().accessibilityLabel(open ? "Show less" : "\(count) more")
    }
}
