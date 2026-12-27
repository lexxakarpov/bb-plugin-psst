import AppKit
import SwiftUI

/// The bb mark, whose two rings are the eyes of Psst. The letters stay as they are; what moves is what is inside
/// the rings: it blinks, looks around while thinking, widens while listening and smiles when a task is done.
struct Eyes: View {
    enum Mood: Equatable { case calm, listening, thinking, happy, worried }
    var mood = Mood.calm
    /// The height of the letters.
    var size: CGFloat = 14
    /// Off: just the mark, whatever happens.
    var alive = true
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Face(mood: alive ? mood : .calm, moves: alive && !still)
            .frame(width: size * BBMark.box.width / BBMark.box.height, height: size)
            .accessibilityHidden(true)
    }
    private struct Face: NSViewRepresentable {
        let mood: Mood, moves: Bool
        func makeNSView(context: Context) -> FaceView { FaceView() }
        func updateNSView(_ view: FaceView, context: Context) { view.show(mood, moves: moves) }
        static func dismantleNSView(_ view: FaceView, coordinator: ()) { view.stop() }
    }
}

/// The system draws every step on its own, so the eyes may move all day at no cost.
private final class FaceView: NSView {
    private let shape = CAShapeLayer()
    private var mark = BBMark(), mood = Eyes.Mood.calm, moves = false, closed = false, life: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        shape.fillColor = CGColor(gray: 1, alpha: 1)
        shape.fillRule = .evenOdd
        shape.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull()]
        layer?.addSublayer(shape)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeBackingProperties() { shape.contentsScale = window?.backingScaleFactor ?? 2 }
    override func setFrameSize(_ size: NSSize) {
        guard size != frame.size else { return }
        super.setFrameSize(size)
        shape.frame = bounds
        shape.path = mark.path(in: bounds).cgPath
    }

    func show(_ mood: Eyes.Mood, moves: Bool) {
        guard mood != self.mood || moves != self.moves || life == nil && moves else { return }
        let lives = moves != self.moves || (mood == .thinking) != (self.mood == .thinking) || life == nil
        (self.mood, self.moves) = (mood, moves)
        turn(Pull.small.whole("path"))
        if lives { live() }
    }
    func stop() { life?.cancel(); life = nil }

    private func turn(_ animation: CABasicAnimation) {
        let wide: CGFloat = switch mood {
        case .listening: 1.16
        case .worried: 0.62
        default: 1
        }
        let smile: CGFloat = mood == .happy ? 1 : 0, opening = closed ? 0.12 : wide
        guard mark.opening != opening || mark.glance != look || mark.smile != smile else { return }
        // A smile has other corners, so one shape cannot become the other.
        let same = mark.smile == smile
        (mark.opening, mark.glance, mark.smile) = (opening, look, smile)
        let next = mark.path(in: bounds).cgPath
        animation.fromValue = shape.presentation()?.path ?? shape.path
        animation.toValue = next
        shape.path = next
        if same, window != nil { shape.add(animation, forKey: "path") } else { shape.removeAnimation(forKey: "path") }
    }
    private var look: CGFloat = 0

    private func live() {
        life?.cancel()
        (closed, look) = (false, 0)
        turn(Pull.small.whole("path"))
        guard moves else { return life = nil }
        let busy = mood == .thinking
        life = Task { [weak self] in
            func pause(_ time: Duration) async -> Bool { (try? await Task.sleep(for: time)) != nil }
            func ease(_ time: Double, _ curve: CAMediaTimingFunctionName) -> CABasicAnimation {
                let ease = CABasicAnimation(keyPath: "path")
                (ease.duration, ease.timingFunction) = (time, CAMediaTimingFunction(name: curve))
                return ease
            }
            while await pause(.seconds(busy ? .random(in: 0.6...1.3) : .random(in: 3...7))) {
                if busy { self?.look = [-1, 0, 1].randomElement()!; self?.turn(Pull.small.whole("path")) }
                guard !busy || Bool.random() else { continue }
                self?.closed = true
                self?.turn(ease(0.07, .easeIn))
                guard await pause(.milliseconds(100)) else { break }
                self?.closed = false
                self?.turn(ease(0.12, .easeOut))
            }
        }
    }
}

/// The outline of the bb logo, to be filled by the even-odd rule.
struct BBMark: Shape {
    static let box = CGSize(width: 490, height: 389)
    /// How far the eyes are open: 1 is the logo itself.
    var opening: CGFloat = 1
    /// Where they look, from -1 (left) to 1 (right).
    var glance: CGFloat = 0
    /// 1: the lower lids are up, as in a smile.
    var smile: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var mark = Self.letters
        for eye in [Self.left, Self.right] {
            let middle = CGPoint(x: eye.boundingRect.midX, y: eye.boundingRect.midY)
            var shape = eye.applying(.init(translationX: -middle.x, y: -middle.y))
            if smile > 0 { shape = shape.subtracting(shape.applying(.init(scaleX: 1.25, y: 1).translatedBy(x: 0, y: 190 - 118 * smile))) }
            mark.addPath(shape.applying(.init(translationX: middle.x + glance * 32, y: middle.y).scaledBy(x: 1 + (opening - 1) * (opening > 1 ? 0.6 : 0), y: opening)))
        }
        let scale = min(rect.width / Self.box.width, rect.height / Self.box.height)
        return mark.applying(.init(translationX: rect.midX - Self.box.width * scale / 2, y: rect.midY - Self.box.height * scale / 2).scaledBy(x: scale, y: scale))
    }

    private static let letters = Path { path in
        path.move(to: .init(x: 243.173, y: 132.901))
        path.curve(209.16, 110.325, 161.732, 109.355, 117.39, 127.537)
        path.addLine(to: .init(x: 138.53, y: 49.419))
        path.curve(143.962, 29.344, 132.062, 8.673, 111.974, 3.291)
        path.curve(91.943, -2.077, 71.348, 9.793, 65.95, 29.816)
        path.addLine(to: .init(x: 8.449, y: 243.115))
        path.curve(-5.35, 287.398, 2.824, 332.057, 34.741, 360.27)
        path.curve(81.38, 401.497, 162.048, 392.94, 221.66, 343.061)
        path.curve(226.111, 349.8, 231.053, 354.963, 237.39, 360.565)
        path.curve(287.404, 404.775, 376.886, 391.327, 437.242, 330.885)
        path.curve(497.598, 270.443, 506.288, 185.578, 456.275, 141.368)
        path.curve(422.463, 111.479, 370.582, 107.952, 321.904, 127.469)
        path.addLine(to: .init(x: 342.81, y: 49.115))
        path.curve(348.113, 29.238, 336.312, 8.822, 316.441, 3.498)
        path.curve(296.555, -1.831, 276.113, 9.971, 270.785, 29.857)
        path.closeSubpath()
    }
    private static let left = Path { path in
        path.move(to: .init(x: 219.168, y: 226.258))
        path.curve(218.73, 242.98, 212.813, 261.289, 201.226, 278.189)
        path.curve(174.244, 316.766, 129.249, 332.936, 99.663, 315.193)
        path.curve(70.077, 297.449, 67.626, 251.559, 93.243, 213.428)
        path.curve(119.516, 175.108, 164.988, 158.541, 194.807, 176.423)
        path.curve(210.476, 185.82, 218.698, 206.643, 219.168, 226.258)
        path.closeSubpath()
    }
    private static let right = Path { path in
        path.move(to: .init(x: 279.815, y: 258.612))
        path.curve(282.467, 247.201, 289.832, 224.61, 297.282, 213.521)
        path.curve(323.555, 175.201, 369.028, 158.632, 398.847, 176.515)
        path.curve(428.666, 194.398, 431.54, 239.961, 405.266, 278.281)
        path.curve(378.283, 316.857, 333.288, 333.029, 303.702, 315.286)
        path.curve(285.262, 304.227, 277.126, 282.582, 279.815, 258.612)
        path.closeSubpath()
    }
}

private extension Path {
    mutating func curve(_ ax: CGFloat, _ ay: CGFloat, _ bx: CGFloat, _ by: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addCurve(to: .init(x: x, y: y), control1: .init(x: ax, y: ay), control2: .init(x: bx, y: by))
    }
}
