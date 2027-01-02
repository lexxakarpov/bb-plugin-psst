import SwiftUI

extension Ink {
    static let screen = Color(red: 1.0, green: 0.76, blue: 0.42)
    static func status(_ status: ThreadStatus) -> Color {
        switch status {
        case .needs: Look.needs
        case .failed: Look.failed
        case .running: Look.running
        case .done: Look.done
        case .idle: Color.white.opacity(0.26)
        }
    }
}

enum Motion {
    static let open = Animation.spring(response: 0.42, dampingFraction: 0.80)
    /// No bounce: the island must not dip under the notch and come back.
    static let close = Animation.spring(response: 0.40, dampingFraction: 1)
    static let small = Animation.spring(response: 0.28, dampingFraction: 0.86)
    /// What is folded in the list goes first, and the lines below close up after it.
    static let fold = Animation.timingCurve(0.3, 0.3, 0.2, 1, duration: 0.3)
    /// The sidebar, out of the edge and back.
    static let slide = Animation.spring(response: 0.34, dampingFraction: 1)
}

/// What a picker lies on: the glass of the island. It needs no shade of its own, the one of the island shows through.
struct Card<Outline: InsettableShape>: View {
    let shape: Outline
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        ZStack {
            // Around the card only: under the glass its own shadow would make it a grey slab.
            shape.fill(.black).shadow(color: .black.opacity(0.36), radius: 16, y: 8)
                .overlay { shape.fill(.black).blendMode(.destinationOut) }
                .compositingGroup()
            if solid { shape.fill(Color(white: 0.11)) } else { Color.clear.glassEffect(.regular, in: shape) }
            shape.strokeBorder(.white.opacity(0.13), lineWidth: 1)
        }
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    var active = false
    /// Its menu is open.
    var held = false
    /// There is something new behind it.
    var news = false
    var width: CGFloat = 26
    /// So far its sign is turned: a plus is a cross then.
    var turn: Angle = .zero
    let action: () -> Void
    @Kept private var hovering = false
    /// A symbol is centred together with what sticks out of it: a pencil at the top, a tail at the foot. So the bodies of these
    /// stand a point off their neighbours.
    private static let shifts: [String: CGFloat] = ["square.and.pencil": -1]
    var body: some View {
        Button(action: action) { face }.buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(help)
            .accessibilityLabel(help)
    }
    private var face: some View {
        Image(systemName: symbol)
            .font(.system(size: 12.5, weight: .medium))
            .offset(y: Self.shifts[symbol] ?? 0)
            .rotationEffect(turn)
            .foregroundStyle(active ? Color.black : hovering || held ? Ink.text : Ink.soft)
            .frame(width: width, height: width)
            .background(active ? Color.white : hovering || held ? Ink.hover : .clear, in: Circle())
            .overlay(alignment: .topTrailing) { if news { Circle().fill(Ink.text).frame(width: 5, height: 5).offset(x: -3, y: 3) } }
            .contentShape(Circle())
    }
}

/// The sign of something that can be done with a thread. Apple draws some larger than others and centres each in its own way.
/// Here they have one size for the eye, and stand in one line with the words beside them.
struct Icon: View {
    let symbol: String
    /// By how much it is smaller or larger than the others, and how far down it goes: half a point is one pixel.
    private static let fits: [String: (scale: CGFloat, down: CGFloat)] = [
        "clock": (1, -0.5), "pause.circle": (1, -0.5), "pin": (0.92, 0), "pin.slash": (0.92, 0), "plus.bubble": (0.96, 0), "archivebox": (1, -0.5), "trash": (0.95, -0.5),
        "rectangle.split.2x1": (0.94, -0.5), "link": (0.94, -0.5), "arrow.up.forward.app": (1, -0.5), "envelope.badge": (0.88, -0.5), "envelope.open": (0.9, -0.5),
        "pencil": (1.1, -0.5), "plus": (1, -0.5), "arrow.clockwise": (0.94, -0.5), "arrow.turn.down.right": (1, -0.5),
    ]
    var body: some View {
        let fit = Self.fits[symbol] ?? (1, -0.5)
        Image(systemName: symbol).font(.system(size: 12 * fit.scale)).offset(y: fit.down)
    }
}

/// The button that opens a picker. It lights up when the words themselves chose the value.
struct Chip: View {
    let symbol: String
    let title: String
    var detail: String?
    let tint: Color
    let heard: Bool
    /// Shown in place of the mark for a value taken from the words.
    var mark = "sparkles"
    /// The model is still reading the words, so the value may change.
    var pending = false
    let open: Bool
    let help: String
    let action: () -> Void
    @Kept private var hovering = false
    @Kept private var pop = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: heard ? mark : symbol).font(.system(size: 10.5, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                HStack(spacing: 0) {
                    Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).contentTransition(.interpolate).layoutPriority(1)
                    if let detail, !detail.isEmpty {
                        // A part of it says nothing.
                        ViewThatFits(in: .horizontal) {
                            Text(detail).font(.system(size: 12)).opacity(0.62).lineLimit(1).contentTransition(.interpolate).padding(.leading, 5)
                            Color.clear.frame(width: 0, height: 0)
                        }
                    }
                }
            }
            .foregroundStyle(heard ? tint : hovering || open ? Ink.text : Ink.soft)
            .shimmer(pending)
            .padding(.horizontal, 10).frame(height: 26)
            .background(heard ? tint.opacity(0.17) : hovering || open ? Ink.hover : Ink.fill, in: Capsule())
            .overlay(Capsule().strokeBorder(heard ? tint.opacity(0.45) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .scaleEffect(pop ? 1.09 : 1)
        .onHover { hovering = $0 }
        .animation(Motion.small, value: heard)
        .animation(Motion.small, value: title)
        .animation(Motion.small, value: detail)
        .animation(Motion.small, value: open)
        .onChange(of: title) {
            guard heard else { return }
            withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) { pop = true }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.6).delay(0.13)) { pop = false }
        }
        .help(help)
        .accessibilityLabel("\(help): \(title)")
        .layoutValue(key: Detailed.self, value: detail?.isEmpty == false)
    }
    /// There is something beside its title that it can do without.
    struct Detailed: LayoutValueKey { static let defaultValue = false }
}

/// A light that runs over a label while its value is being worked out.
private struct Shimmer: ViewModifier {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.asleep) private var asleep
    func body(content: Content) -> some View {
        content
            .opacity(on ? 0.6 : 1)
            .overlay { if on, !still, !asleep { Sweep().mask { content }.transition(.opacity) } }
            .animation(.easeOut(duration: 0.25), value: on)
    }
    private struct Sweep: View {
        @Kept private var run = false
        var body: some View {
            GeometryReader { box in
                LinearGradient(colors: [.white.opacity(0), .white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: max(36, box.size.width * 0.55))
                    .offset(x: run ? box.size.width : -max(36, box.size.width * 0.55))
            }
            .onAppear { withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) { run = true } }
        }
    }
}
extension View { func shimmer(_ on: Bool) -> some View { modifier(Shimmer(on: on)) } }

/// One beside the other, and those without room in the next line.
struct Flow: Layout {
    var gap: CGFloat = 8
    /// The lines end at the right.
    var trailing = false

    private func lines(_ room: CGFloat, _ views: Subviews) -> [(views: [(Int, CGSize)], size: CGSize)] {
        views.indices.reduce(into: []) { lines, at in
            var size = views[at].sizeThatFits(.unspecified)
            size.width = min(size.width, room)
            if let last = lines.last, last.size.width + gap + size.width <= room {
                lines[lines.count - 1].views.append((at, size))
                lines[lines.count - 1].size = CGSize(width: last.size.width + gap + size.width, height: max(last.size.height, size.height))
            } else { lines.append(([(at, size)], size)) }
        }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(proposal.width ?? .infinity, subviews)
        return CGSize(width: lines.map(\.size.width).max() ?? 0, height: lines.reduce(CGFloat(max(0, lines.count - 1)) * gap) { $0 + $1.size.height })
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(bounds.width, subviews) {
            var x = trailing ? bounds.maxX - line.size.width : bounds.minX
            for (at, size) in line.views {
                subviews[at].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + gap
            }
            y += line.size.height + gap
        }
    }
}

/// The island's own progress ring.
struct Spinner: View {
    var size: CGFloat = 13
    var color = Color.white
    @Kept private var turn = false
    @Environment(\.asleep) private var asleep
    var body: some View {
        Circle().trim(from: 0, to: 0.7)
            .stroke(AngularGradient(colors: [color.opacity(0), color], center: .center, startAngle: .zero, endAngle: .degrees(252)), style: StrokeStyle(lineWidth: size * 0.14, lineCap: .round))
            .frame(width: size, height: size).padding(size * 0.07)
            .rotationEffect(.degrees(turn ? 360 : 0))
            .onAppear { if !asleep { withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) { turn = true } } }
            .id(asleep)
            .accessibilityLabel("Please wait")
    }
}

/// An on/off switch in the island's own look.
struct Switch: View {
    let on: Bool
    var body: some View {
        Capsule().fill(on ? Color.white : Ink.hover).frame(width: 30, height: 18)
            .overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? Color.black : Ink.soft).padding(2.5) }
            .animation(Motion.small, value: on)
    }
}
