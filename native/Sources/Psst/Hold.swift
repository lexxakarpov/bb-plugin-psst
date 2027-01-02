import SwiftUI

/// A click does one thing, holding the button down another, and moving it a third. The gestures of SwiftUI do not tell the two apart on
/// a Mac: either the click is lost, or it follows the hold.
private struct Press: ViewModifier {
    static let length = Look.hold
    let tap: () -> Void
    let hold: () -> Void
    let onDown: (Bool) -> Void
    /// The other button, or a click with ⌃, and where.
    let other: ((CGPoint) -> Void)?
    /// Taken somewhere with the button down.
    let carry: ((Carry) -> Void)?
    @GestureState private var down = false
    @Kept private var timer: Task<Void, Never>?
    /// It was held long enough, or the pointer has left: letting go is no click any more.
    @Kept private var over = false
    @Kept private var carrying = false

    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).updating($down) { _, down, _ in down = true }
                .onChanged { touch in
                    let way = hypot(touch.translation.width, touch.translation.height)
                    if timer == nil { if let other, Self.isOther { (timer, over) = (Task {}, true); other(touch.location) } else { begin() } } else if !over, way > (carry == nil ? 12 : 5) {
                        cancel()
                        carrying = carry != nil
                    }
                    if carrying { carry?(.to(touch.location)) }
                }
                .onEnded { _ in
                    end()
                    if carrying { carrying = false; carry?(.drop) } else if !over { tap() }
                })
            // Taken away in the middle, a gesture ends only in its state.
            .onChange(of: down) { if !down { end(); letGo() } }
            .onDisappear { timer?.cancel(); letGo() }
    }
    private static var isOther: Bool {
        guard let event = NSApp.currentEvent else { return false }
        return [.rightMouseDown, .rightMouseDragged, .rightMouseUp].contains(event.type) || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
    }
    private func begin() {
        over = false
        onDown(true)
        timer = Task {
            do { try await Task.sleep(for: .seconds(Self.length)) } catch { return }
            over = true
            hold()
        }
    }
    private func letGo() { if carrying { carrying = false; carry?(.cancel) } }
    private func cancel() { over = true; timer?.cancel(); onDown(false) }
    private func end() {
        guard let timer else { return }
        timer.cancel()
        self.timer = nil
        onDown(false)
    }
}

extension View {
    func press(tap: @escaping () -> Void, hold: @escaping () -> Void, onDown: @escaping (Bool) -> Void = { _ in }, other: ((CGPoint) -> Void)? = nil, carry: ((Carry) -> Void)? = nil) -> some View {
        modifier(Press(tap: tap, hold: hold, onDown: onDown, other: other, carry: carry))
    }
}

/// The dot of a thread. While it is held down, a ring closes round it, and then the thread is unread, or read again.
struct HoldDot: View {
    @Environment(IslandModel.self) private var model
    static let behind = "Running in the background"
    let status: ThreadStatus
    /// Something goes on in the thread beside its agent.
    var background = false
    /// What holding makes of the thread. Nil: nothing, it works or waits for an answer.
    let next: ThreadStatus?
    let help: String
    var tap: () -> Void = {}
    /// Called once the change has been seen.
    let turn: () -> Void
    @Kept private var hovering = false
    @Kept private var held = false
    @Kept private var popped = false
    @Kept private var ring: CGFloat = 0
    /// What the thread has just become. The dot shows it before bb has answered.
    @Kept private var turned: ThreadStatus?
    /// The colour of the ring that has just let go.
    @Kept private var burst: Color?
    @Environment(\.accessibilityReduceMotion) private var still
    private static let size = Look.ring

    var body: some View {
        // The ring to be closed takes the place of the light that goes round.
        StatusDot(status: turned ?? status, background: background && (next == nil || !hovering && !held))
            .scaleEffect(popped ? 1.5 : held ? 0.6 : hovering && next != nil ? 1.2 : 1)
            .overlay {
                ZStack {
                    Circle().stroke(Ink.hover, lineWidth: 1.5).opacity(next != nil && turned == nil && (hovering || held) ? 1 : 0)
                    if let next {
                        Circle().trim(from: 0, to: ring).stroke(color(next), style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).rotationEffect(.degrees(-90))
                    }
                    if let burst { Burst(color: burst) }
                }
                .frame(width: Self.size, height: Self.size)
            }
            .padding(10)
            .press(tap: tap, hold: complete, onDown: follow)
            .onHover { over in withAnimation(Motion.small) { hovering = over } }
            .help([background ? Self.behind : "", next == nil ? "" : help].filter { !$0.isEmpty }.joined(separator: ". "))
            .padding(-10)
            .onChange(of: status) { turned = nil }
    }

    private func color(_ status: ThreadStatus) -> Color { status == .idle ? Ink.soft : model.ink(status) }

    private func follow(_ down: Bool) {
        guard next != nil, turned == nil else { return }
        withAnimation(Motion.small) { held = down }
        // A click is over before the ring has begun.
        withAnimation(down ? .linear(duration: Press.length - 0.1).delay(0.1) : .easeOut(duration: 0.18)) { ring = down ? 1 : 0 }
    }

    private func complete() {
        guard let next, turned == nil else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        ring = 0
        if !still { burst = color(next) }
        withAnimation(.spring(response: 0.17, dampingFraction: 0.7)) { popped = true; held = false; turned = next }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.55).delay(0.13)) { popped = false }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            turn()
            try? await Task.sleep(for: .milliseconds(300))
            burst = nil
            // Still here: bb has said no.
            try? await Task.sleep(for: .seconds(2))
            withAnimation(Motion.small) { turned = nil }
        }
    }
}

/// The closed ring lets go of the dot and is gone.
private struct Burst: View {
    let color: Color
    @Kept private var gone = false
    var body: some View {
        Circle().stroke(color, lineWidth: gone ? 0.4 : 1.5).scaleEffect(gone ? 1.85 : 1).opacity(gone ? 0 : 0.95)
            .onAppear { withAnimation(.easeOut(duration: 0.5)) { gone = true } }
    }
}
