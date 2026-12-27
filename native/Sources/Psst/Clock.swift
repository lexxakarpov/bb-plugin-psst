import AppKit
import PsstCore

/// How things move, as in `Motion`, for what is moved without SwiftUI.
struct Pull {
    let response: CGFloat, damping: CGFloat
    static let open = Pull(response: 0.42, damping: 0.80)
    static let close = Pull(response: 0.40, damping: 1)
    static let small = Pull(response: 0.28, damping: 0.86)
    static let slide = Pull(response: 0.34, damping: 1)

    func spring(at value: CGFloat) -> Swing { Swing(value, response: response, damping: damping) }

    /// From one value to another.
    func whole(_ path: String) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: path), pace = 2 * CGFloat.pi / response
        (spring.mass, spring.stiffness, spring.damping) = (1, pace * pace, 2 * damping * pace)
        spring.duration = spring.settlingDuration
        return spring
    }

    /// Goes from a difference to none, on top of whatever is under way already. So a motion that is turned round in the
    /// middle keeps its momentum. The system plays it: the app may be busy with anything meanwhile.
    fileprivate func animation(_ path: String, from: NSValue, to: NSValue) -> CASpringAnimation {
        let spring = whole(path)
        spring.isAdditive = true
        (spring.fromValue, spring.toValue) = (from, to)
        spring.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        return spring
    }
}

extension CALayer {
    /// The layer is in its new place already and is seen to go there.
    func glide(from old: CGPoint, _ pull: Pull) { glide(by: CGPoint(x: old.x - position.x, y: old.y - position.y), pull) }
    func glide(by way: CGPoint, _ pull: Pull) {
        guard abs(way.x) > 0.01 || abs(way.y) > 0.01 else { return }
        add(pull.animation("position", from: NSValue(point: way), to: NSValue(point: .zero)), forKey: nil)
    }
    func glide(fromBounds old: CGRect, _ pull: Pull) {
        if abs(old.width - bounds.width) > 0.01 || abs(old.height - bounds.height) > 0.01 {
            add(pull.animation("bounds.size", from: NSValue(size: NSSize(width: old.width - bounds.width, height: old.height - bounds.height)), to: NSValue(size: .zero)), forKey: nil)
        }
        if abs(old.minX - bounds.minX) > 0.01 || abs(old.minY - bounds.minY) > 0.01 {
            add(pull.animation("bounds.origin", from: NSValue(point: NSPoint(x: old.minX - bounds.minX, y: old.minY - bounds.minY)), to: NSValue(point: .zero)), forKey: nil)
        }
    }
    func glide(_ path: String, from old: CGFloat, to new: CGFloat, _ pull: Pull) {
        if abs(old - new) > 0.0001 { add(pull.animation(path, from: NSNumber(value: old - new), to: NSNumber(value: 0)), forKey: nil) }
    }
    func glide(fromInside old: CATransform3D, _ pull: Pull) {
        let way = CATransform3DConcat(old, CATransform3DInvert(sublayerTransform))
        guard !CATransform3DEqualToTransform(old, sublayerTransform) else { return }
        add(pull.animation("sublayerTransform", from: NSValue(caTransform3D: way), to: NSValue(caTransform3D: CATransform3DIdentity)), forKey: nil)
    }
    /// From what is seen now to `opacity`.
    func fade(to next: Float, _ duration: CFTimeInterval, after pause: CFTimeInterval = 0, _ curve: CAMediaTimingFunctionName = .easeOut) {
        let now = animation(forKey: "fade") == nil ? opacity : presentation()?.opacity ?? opacity
        removeAnimation(forKey: "fade")
        opacity = next
        guard duration > 0, now != next else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration) = (now, next, duration)
        fade.timingFunction = CAMediaTimingFunction(name: curve)
        if pause > 0 { (fade.beginTime, fade.fillMode) = (convertTime(CACurrentMediaTime(), from: nil) + pause, .backwards) }
        add(fade, forKey: "fade")
    }
}

/// Everything that has to be done anew for every frame, because words have to find their lines, happens here, in one go.
/// So what belongs together never comes apart, however late a frame is.
@MainActor
final class Clock: NSObject {
    static let shared = Clock()
    /// Gets the time since the last frame, and says whether it has to go on.
    typealias Work = (TimeInterval) -> Bool
    private var works: [ObjectIdentifier: Work] = [:]
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    /// After a pause things go on where they were, and do not leap to where they would have been.
    private static let most: TimeInterval = 1 / 30

    func run(for owner: AnyObject, on screen: NSScreen? = nil, _ work: @escaping Work) {
        works[ObjectIdentifier(owner)] = work
        guard link == nil, let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        last = 0
        link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
    }
    func stop(for owner: AnyObject) { works[ObjectIdentifier(owner)] = nil }
    func runs(for owner: AnyObject) -> Bool { works[ObjectIdentifier(owner)] != nil }

    @objc private func tick(_ link: CADisplayLink) {
        let time = last > 0 ? min(Self.most, max(0, link.targetTimestamp - last)) : link.targetTimestamp - link.timestamp
        last = link.targetTimestamp
        now {
            for (owner, work) in works where !work(time) { works[owner] = nil }
        }
        if works.isEmpty { self.link?.invalidate(); self.link = nil }
    }
}

/// Changes layers without any motion of their own.
@MainActor
func now(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    NSAnimationContext.beginGrouping()
    NSAnimationContext.current.allowsImplicitAnimation = false
    change()
    NSAnimationContext.endGrouping()
    CATransaction.commit()
}

/// Reads the model, and does it again after what was read has changed.
@MainActor
final class Watch {
    private let read: @MainActor () -> Void
    private var over = false
    init(_ read: @escaping @MainActor () -> Void) { self.read = read; run() }
    func stop() { over = true }
    private func run() {
        guard !over else { return }
        withObservationTracking(read) { [weak self] in DispatchQueue.main.async { self?.run() } }
    }
}
