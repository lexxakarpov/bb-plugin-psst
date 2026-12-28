import Foundation

/// A number on its way to another one, the way a spring gets there. Asked for the state after some time, it does not go
/// there in small steps, so a late frame is as right as a punctual one.
public struct Swing: Equatable {
    public private(set) var value: CGFloat
    public private(set) var velocity: CGFloat = 0
    public var target: CGFloat
    /// The same two numbers as in SwiftUI.
    public let response: CGFloat, damping: CGFloat

    public init(_ value: CGFloat, response: CGFloat, damping: CGFloat) {
        (self.value, target, self.response, self.damping) = (value, value, response, damping)
    }
    /// Its value and its speed are told in another measure from now on. The target is one in that measure already.
    public mutating func rescale(by share: CGFloat) { (value, velocity) = (value * share, velocity * share) }
    public mutating func jump(to next: CGFloat) { (value, velocity, target) = (next, 0, next) }

    public mutating func advance(_ time: TimeInterval) {
        guard time > 0, value != target || velocity != 0 else { return }
        let pace = 2 * .pi / response, away = value - target, t = CGFloat(time)
        if damping < 1 {
            let swing = pace * (1 - damping * damping).squareRoot(), fade = exp(-damping * pace * t)
            let b = (velocity + damping * pace * away) / swing, (c, s) = (cos(swing * t), sin(swing * t))
            value = target + fade * (away * c + b * s)
            velocity = fade * ((b * swing - damping * pace * away) * c - (away * swing + damping * pace * b) * s)
        } else {
            let b = velocity + pace * away, fade = exp(-pace * t)
            value = target + (away + b * t) * fade
            velocity = (b - pace * (away + b * t)) * fade
        }
    }
    /// Nobody would see the rest of the way.
    public mutating func settles(within close: CGFloat) -> Bool {
        guard abs(value - target) < close, abs(velocity) < close * 20 else { return false }
        jump(to: target)
        return true
    }
}
