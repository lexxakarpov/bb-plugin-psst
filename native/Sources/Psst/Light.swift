import AppKit
import SwiftUI

/// Holds layers and has nothing to draw itself. An ordinary view gets a new canvas on every change of its size.
class LayerView: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The voice as four bars, for where there is no room for the light.
struct VoiceBars: NSViewRepresentable {
    let meter: VoiceMeter
    func makeNSView(context: Context) -> VoiceBarsView { VoiceBarsView() }
    func updateNSView(_ view: VoiceBarsView, context: Context) { view.rise(CGFloat(meter.level)) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: VoiceBarsView, context: Context) -> CGSize? { VoiceBarsView.size }
}

final class VoiceBarsView: LayerView {
    static let size = CGSize(width: 15, height: 15)
    private static let shares: [CGFloat] = [0.55, 1, 0.75, 0.4]
    private let bars = shares.map { _ in CALayer() }

    override init() {
        super.init()
        for (index, bar) in bars.enumerated() {
            bar.backgroundColor = NSColor.white.withAlphaComponent(0.94).cgColor
            bar.cornerRadius = 1.1
            bar.position = CGPoint(x: 1.5 + CGFloat(index) * 4.2, y: Self.size.height / 2)
            bar.bounds = CGRect(x: 0, y: 0, width: 2.2, height: 3)
            layer?.addSublayer(bar)
        }
    }
    required init?(coder: NSCoder) { nil }

    func rise(_ level: CGFloat) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)
        for (bar, share) in zip(bars, Self.shares) { bar.bounds.size.height = 3 + 11 * share * level }
        CATransaction.commit()
    }
}

/// A dot that fades and comes back for as long as an agent works. There are many of them, and one is always in the
/// notch, so Core Animation moves them: SwiftUI would draw the window again for every step.
struct Pulse: NSViewRepresentable {
    let color: Color
    func makeNSView(context: Context) -> PulseView { PulseView() }
    func updateNSView(_ view: PulseView, context: Context) { view.color = NSColor(color).cgColor }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PulseView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions(by: .zero) }
}

final class PulseView: LayerView {
    private let dot = CALayer()
    var color: CGColor? { didSet { dot.backgroundColor = color } }

    override init() {
        super.init()
        layer?.addSublayer(dot)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.frame = bounds
        dot.cornerRadius = bounds.height / 2
        CATransaction.commit()
    }
    /// Off a window a layer loses its animations.
    override func viewDidMoveToWindow() {
        guard window != nil else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = Look.low
        fade.duration = Look.beat
        fade.autoreverses = true
        fade.repeatCount = .infinity
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.add(fade, forKey: "pulse")
    }
}

/// A light that goes round the dot of a thread for as long as something goes on in its background. The dot itself keeps
/// its colour, for that says how the thread stands. Some watchers run for days, so it goes slowly and with few frames.
struct Orbit: NSViewRepresentable {
    static let size = Look.orbit
    let turns: Bool
    func makeNSView(context: Context) -> OrbitView { OrbitView() }
    func updateNSView(_ view: OrbitView, context: Context) { view.turns = turns }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: OrbitView, context: Context) -> CGSize? { CGSize(width: Self.size, height: Self.size) }
}

final class OrbitView: LayerView {
    private static let line: CGFloat = 1.2
    private let track = CAShapeLayer(), light = CAGradientLayer()
    var turns = false { didSet { if turns != oldValue { turn() } } }

    override init() {
        super.init()
        let frame = CGRect(x: 0, y: 0, width: Orbit.size, height: Orbit.size), arc = CAShapeLayer()
        for ring in [track, arc] {
            ring.frame = frame
            ring.path = CGPath(ellipseIn: frame.insetBy(dx: Self.line / 2, dy: Self.line / 2), transform: nil)
            (ring.fillColor, ring.strokeColor, ring.lineWidth) = (nil, Paint.white(1), Self.line)
        }
        track.opacity = 0.16
        (arc.strokeStart, arc.strokeEnd, arc.lineCap) = (0.08, 0.5, .round)
        light.type = .conic
        (light.startPoint, light.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 0.5))
        (light.colors, light.locations) = ([Paint.white(0), Paint.white(0.85), Paint.white(0.85)], [0.04, 0.48, 1])
        light.frame = frame
        light.mask = arc
        layer?.addSublayer(track)
        layer?.addSublayer(light)
        turn()
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    /// Off a window a layer loses its animations.
    override func viewDidMoveToWindow() { if window != nil { turn() } }
    private func turn() {
        light.removeAnimation(forKey: "turn")
        // Standing still, a piece of a ring looks broken.
        now { light.opacity = turns ? 1 : 0; track.opacity = turns ? 0.16 : 0.42 }
        guard turns else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        (turn.fromValue, turn.toValue, turn.duration, turn.repeatCount) = (0, 2 * Double.pi, Look.turn, .infinity)
        turn.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 40, preferred: 30)
        light.add(turn, forKey: "turn")
    }
}

/// A light running along a hairline: the island is waiting for someone. Also drawn by Core Animation.
struct Comet: NSViewRepresentable {
    let on: Bool
    func makeNSView(context: Context) -> CometView { CometView() }
    func updateNSView(_ view: CometView, context: Context) { view.run(on) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CometView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions(by: .zero) }
}

final class CometView: LayerView {
    private let tail = CAGradientLayer()
    private var running = false

    override init() {
        super.init()
        tail.colors = [0, 0.2, 0.55, 0.2, 0].map { NSColor.white.withAlphaComponent($0).cgColor }
        tail.startPoint = CGPoint(x: 0, y: 0.5)
        tail.endPoint = CGPoint(x: 1, y: 0.5)
        tail.opacity = 0
        layer?.addSublayer(tail)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tail.frame = bounds
        CATransaction.commit()
    }

    func run(_ on: Bool) {
        guard on != running else { return }
        running = on
        if on {
            let slide = CABasicAnimation(keyPath: "locations")
            slide.fromValue = [-0.6, -0.4, -0.25, -0.1, 0]
            slide.toValue = [1, 1.2, 1.35, 1.5, 1.6]
            slide.duration = 1.25
            slide.repeatCount = .infinity
            slide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            tail.add(slide, forKey: "slide")
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.3)
        if !on { CATransaction.setCompletionBlock { [weak self] in if let self, !running { tail.removeAnimation(forKey: "slide") } } }
        tail.opacity = on ? 1 : 0
        CATransaction.commit()
    }
}
