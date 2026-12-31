import AppKit
import SwiftUI

/// What goes on in the background of a chat: a line of words between its messages and the field, which stays there while
/// the messages scroll. However many tasks there are, it is one line, and the others unfold below it.
@MainActor
final class TaskStrip {
    @MainActor @Observable final class State {
        /// The oldest first: a watcher keeps the line, whatever comes and goes beside it.
        var tasks: [Background] = []
        var shown = false
        var open = false
        var margin: CGFloat = 20
        var narrow = false
    }
    static let line: CGFloat = 22
    /// Free above and below the lines. More above, so that they belong to the field and not to the last message.
    fileprivate static let above: CGFloat = 8, below: CGFloat = 7
    /// More lines than this are scrolled. Half of the next one is seen then.
    fileprivate static let most = 6
    fileprivate static func room(_ lines: Int) -> CGFloat { line * (lines > most ? CGFloat(most) + 0.5 : CGFloat(lines)) }
    /// The lines hang from its upper edge.
    let view = StripView()
    private let state = State()
    private(set) var height: CGFloat = 0
    /// The chat has been read, so from now on every change is news.
    private var known = false
    /// Another height than a moment ago, and whether it is seen to change.
    var onHeight: ((Bool) -> Void)?

    init(_ thread: String, model: IslandModel, geometry: Geometry) {
        view.lines.content = AnyView(Sleeper { TaskLines(state: state, thread: thread) { [weak self] in self?.flip() } }
            .environment(model).environment(geometry).environment(\.colorScheme, .dark).tint(.white))
    }

    /// Nil: the chat has not been read yet.
    func show(_ next: [Background]?) {
        guard let next, !known || next != (state.shown ? state.tasks : []) else { return }
        let news = known
        known = true
        // The last one fades away with its words, before the messages come down over it.
        withAnimation(!news ? nil : next.isEmpty ? .easeOut(duration: 0.12) : Motion.slide) {
            if !next.isEmpty { state.tasks = next }
            state.shown = !next.isEmpty
            if next.count == 1 { state.open = false }
        } completion: { [state] in
            if !state.shown { (state.tasks, state.open) = ([], false) }
        }
        measure(news)
    }
    private func flip() {
        // Folded, they are gone before the field is where they stood.
        withAnimation(.easeOut(duration: state.open ? 0.14 : 0.26)) { state.open.toggle() }
        measure(true)
    }
    private static func height(_ lines: Int) -> CGFloat { lines == 0 ? 0 : above + room(lines) + below }
    private func measure(_ seen: Bool) {
        let next = Self.height(!state.shown ? 0 : state.open ? state.tasks.count : 1)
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
        let all = CGRect(x: 0, y: 0, width: width, height: Self.height(state.tasks.count))
        if view.lines.frame != all { view.lines.frame = all }
        let next = CGRect(x: 0, y: foot - height, width: width, height: height)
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
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) && !isHidden ? super.hitTest(point) ?? self : nil }
    /// The messages scroll under the pointer here, too.
    override func scrollWheel(with event: NSEvent) { wheel?(event) }
}

private struct TaskLines: View {
    let state: TaskStrip.State, thread: String
    let flip: () -> Void
    @State private var place = ScrollPosition(edge: .top)
    var body: some View {
        let others = Array(state.tasks.dropFirst())
        VStack(spacing: 0) {
            if let first = state.tasks.first {
                HStack(spacing: 0) {
                    // One for all of them. It is the one the dot of the thread has in the list.
                    StatusDot(status: .idle, background: true).frame(width: Orbit.size, height: Orbit.size)
                    TaskLine(task: first, thread: thread).id(first.id).transition(.opacity)
                    if !others.isEmpty { MoreButton(count: others.count, open: state.open, short: state.narrow, action: flip).padding(.leading, 14).transition(.opacity) }
                }
            }
            let rows = VStack(spacing: 0) { ForEach(others) { TaskLine(task: $0, thread: thread).padding(.leading, Orbit.size).transition(.opacity) } }
            Group {
                if others.count >= TaskStrip.most {
                    ScrollView { rows }.contentMargins(.bottom, 8, for: .scrollContent).scrollPosition($place).scrollIndicators(.never)
                        .frame(height: TaskStrip.room(others.count + 1) - TaskStrip.line)
                        .mask(LinearGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                        .onChange(of: state.open) { if !state.open { place.scrollTo(edge: .top) } }
                } else { rows }
            }
            .opacity(state.open ? 1 : 0).allowsHitTesting(state.open).accessibilityHidden(!state.open)
        }
        .padding(.horizontal, state.margin).padding(.top, TaskStrip.above)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(state.shown ? 1 : 0).allowsHitTesting(state.shown)
        .accessibilityElement(children: .contain).accessibilityLabel(HoldDot.behind).accessibilityHidden(!state.shown)
    }
}

private struct TaskLine: View {
    @Environment(IslandModel.self) private var model
    let task: Background, thread: String
    @State private var hovering = false
    @State private var halting = false

    var body: some View {
        HStack(spacing: 0) {
            Text(task.title).foregroundStyle(Ink.soft).truncationMode(.tail).padding(.leading, 8).help(task.title)
            Age(task: task).fixedSize().padding(.leading, 8)
            if task.stoppable {
                Text("·").foregroundStyle(Ink.faint).padding(.horizontal, 5).accessibilityHidden(true)
                stop
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12.5)).lineLimit(1).frame(height: TaskStrip.line).geometryGroup()
    }
    private var stop: some View {
        Button {
            halting = true
            model.halt(task, in: thread)
            // Still here: bb has said no.
            Task { try? await Task.sleep(for: .seconds(8)); halting = false }
        } label: {
            Text(halting ? "Stopping" : "Stop").foregroundStyle(hovering && !halting ? Ink.text : Ink.faint)
                .padding(.horizontal, 6).frame(height: 20)
                .background(hovering && !halting ? Ink.hover : .clear, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(halting).onHover { hovering = $0 }.fixedSize().padding(.horizontal, -6)
        .help("Stop only this. The agent goes on").accessibilityLabel("Stop \(task.title)")
    }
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
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                // It keeps its room, so that nothing beside it moves.
                Text(short ? "+\(count)" : "\(count) more").monospacedDigit().opacity(open ? 0 : 1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(open ? 180 : 0))
            }
            .font(.system(size: 12.5)).foregroundStyle(hovering ? Ink.text : Ink.faint)
            .frame(minWidth: 16, minHeight: TaskStrip.line, alignment: .trailing).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize().onHover { hovering = $0 }
        .accessibilityLabel(open ? "Show less" : "\(count) more in the background")
    }
}
