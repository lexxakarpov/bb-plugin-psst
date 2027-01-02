import AppKit
import SwiftUI

/// How a thread stands, without a colour: one dot and one line, and they become each other. At rest the dot is small and grey, and bright
/// when there is something to read. A line goes round while the agent works. A question or a failure takes the dot to its foot and is drawn
/// above it. The shapes and the sizes are those of Quiet Sidebar. Core Animation moves them, as it does with the dots.
@MainActor
final class SignDrawing {
    let root = PlainLayer()
    private let dot = CALayer(), ring = CAShapeLayer()
    private let signs: [(ThreadStatus, CAShapeLayer)] = [(.needs, CAShapeLayer()), (.failed, CAShapeLayer())]
    private let foot: CGFloat
    private var now: (status: ThreadStatus, background: Bool)?
    private var spins = false
    private static let bright = NSColor(Signs.bright).cgColor
    private static let out = CAMediaTimingFunction(controlPoints: 0.25, 0.9, 0.3, 1), beyond = CAMediaTimingFunction(controlPoints: 0.3, 1.2, 0.4, 1), plain = CAMediaTimingFunction(name: .easeOut)

    init(size: CGFloat) {
        let box = CGRect(x: 0, y: 0, width: size, height: size), part = size / Signs.box, middle = CGPoint(x: size / 2, y: size / 2)
        foot = Signs.foot * part
        root.frame = box
        dot.bounds.size = CGSize(width: 2 * Signs.dot * part, height: 2 * Signs.dot * part)
        dot.cornerRadius = Signs.dot * part
        dot.position = middle
        root.addSublayer(dot)
        let round = CGMutablePath()
        // It begins at the top.
        round.addArc(center: middle, radius: Signs.ring * part, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
        (ring.path, ring.strokeColor) = (round, Paint.white(Signs.calm))
        for (status, sign) in signs { (sign.path, sign.strokeColor) = (Self.path(status == .needs ? Signs.needs : Signs.failed, part, middle), Self.bright) }
        for line in [ring] + signs.map(\.1) {
            line.frame = box
            (line.fillColor, line.lineWidth, line.lineCap, line.strokeEnd, line.opacity) = (nil, Signs.line * part, .round, 0, 0)
            root.addSublayer(line)
        }
    }
    /// Where it begins, and then three points for every curve.
    private static func path(_ numbers: [CGFloat], _ part: CGFloat, _ middle: CGPoint) -> CGPath {
        let points = stride(from: 0, to: numbers.count, by: 2).map { CGPoint(x: middle.x + numbers[$0] * part, y: middle.y + numbers[$0 + 1] * part) }, path = CGMutablePath()
        path.move(to: points[0])
        for at in stride(from: 1, to: points.count, by: 3) { path.addCurve(to: points[at + 2], control1: points[at], control2: points[at + 1]) }
        return path
    }

    /// `moves`: it is seen becoming that.
    func show(_ status: ThreadStatus, background: Bool, moves: Bool) {
        guard now?.status != status || now?.background != background else { return }
        let moves = moves && now != nil, works = status == .running, low = status == .needs || status == .failed
        now = (status, background)
        let share = Signs.size[status] ?? 1
        lead(dot, "transform", to: NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(0, low ? foot : 0, 0), share, share, 1)), moves ? 0.35 : 0, Self.beyond)
        lead(dot, "backgroundColor", to: works || status == .idle ? Paint.white(Signs.grey) : Self.bright, moves ? 0.25 : 0, Self.plain)
        lead(dot, "opacity", to: works && !background ? 0 : 1, moves ? 0.2 : 0, Self.plain)
        lead(ring, "strokeEnd", to: works ? Signs.arc : 0, moves ? 0.45 : 0, Self.out)
        lead(ring, "opacity", to: works ? 1 : 0, moves ? 0.2 : 0, Self.plain)
        for (one, sign) in signs {
            let shown = one == status, pause = shown ? 0.12 : 0
            lead(sign, "strokeEnd", to: shown ? 1 : 0, moves ? 0.35 : 0, Self.out, after: pause)
            lead(sign, "opacity", to: shown ? 1 : 0, moves ? 0.2 : 0, Self.plain, after: pause)
        }
    }
    /// The line goes round, slowly and with few frames: some threads work for hours. Off a window a layer loses its animations, so this is
    /// said again there.
    func turn(_ on: Bool) {
        spins = on && now?.status == .running
        if spins {
            guard ring.animation(forKey: "turn") == nil else { return }
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            (turn.fromValue, turn.toValue, turn.duration, turn.repeatCount) = (0, 2 * Double.pi, Signs.turn, .infinity)
            turn.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 40, preferred: 30)
            ring.add(turn, forKey: "turn")
        } else if now?.status == .running { ring.removeAnimation(forKey: "turn") } else {
            // It fades before it stops.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in if let self, !spins { ring.removeAnimation(forKey: "turn") } }
        }
    }
    private func lead(_ layer: CALayer, _ path: String, to next: Any, _ duration: CFTimeInterval, _ curve: CAMediaTimingFunction, after pause: CFTimeInterval = 0) {
        let old = (layer.presentation() ?? layer).value(forKeyPath: path)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: path)
        layer.setValue(next, forKeyPath: path)
        CATransaction.commit()
        guard duration > 0 else { return }
        let way = CABasicAnimation(keyPath: path)
        (way.fromValue, way.toValue, way.duration, way.timingFunction) = (old, next, duration, curve)
        if pause > 0 { (way.beginTime, way.fillMode) = (layer.convertTime(CACurrentMediaTime(), from: nil) + pause, .backwards) }
        layer.add(way, forKey: path)
    }
}

/// `turns`: what works goes round. What is folded away stands still.
struct StatusSign: NSViewRepresentable {
    let status: ThreadStatus
    var background = false, size = Signs.box, turns = true
    @Environment(\.accessibilityReduceMotion) private var still
    func makeNSView(context: Context) -> StatusSignView { StatusSignView(size) }
    func updateNSView(_ view: StatusSignView, context: Context) { view.show(status, background: background, turns: turns && !still, moves: !still) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: StatusSignView, context: Context) -> CGSize? { CGSize(width: size, height: size) }
}

final class StatusSignView: LayerView {
    private let sign: SignDrawing
    private var turns = false
    init(_ size: CGFloat) {
        sign = SignDrawing(size: size)
        super.init()
        layer?.addSublayer(sign.root)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    func show(_ status: ThreadStatus, background: Bool, turns: Bool, moves: Bool) {
        self.turns = turns
        sign.show(status, background: background, moves: moves && window != nil)
        sign.turn(turns && window != nil)
    }
    override func viewDidMoveToWindow() { sign.turn(turns && window != nil) }
}
