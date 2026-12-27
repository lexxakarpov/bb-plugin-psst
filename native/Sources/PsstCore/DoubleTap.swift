import Foundation

/// Recognises two quick taps of Option on its own, from polled keyboard state. The second one may be held.
public struct DoubleTap: Sendable {
    /// `first`: one tap is done, and the second may follow. `press`: it does, and will end as a `tap`, a `hold`
    /// or, when it was meant for a shortcut, as `nothing`.
    public enum Gesture: Sendable { case first, press, tap, hold, nothing }
    public struct Sample: Sendable {
        public let time: TimeInterval
        public let option: Bool
        public let otherModifiers: Bool
        /// Total key presses and clicks so far. Any change means Option was part of a shortcut.
        public let otherInput: UInt32
        public init(time: TimeInterval, option: Bool, otherModifiers: Bool, otherInput: UInt32) {
            self.time = time; self.option = option; self.otherModifiers = otherModifiers; self.otherInput = otherInput
        }
    }

    private enum Phase {
        case idle, spoiled
        case down(since: TimeInterval, input: UInt32, second: Bool)
        case tapped(at: TimeInterval, input: UInt32)
    }
    private static let longestTap = 0.32
    private static let longestGap = 0.38
    private static let hold = 0.4
    private var phase = Phase.idle

    public init() {}

    /// Whatever Option is held for now, it is no tap.
    public mutating func spoil() { phase = .spoiled }

    /// A tap is told on the release that completes it, a hold while the key is still down.
    public mutating func feed(_ sample: Sample) -> Gesture? {
        if sample.otherModifiers {
            defer { phase = .spoiled }
            if case .down(_, _, true) = phase { return .nothing }
            return nil
        }
        switch phase {
        case .spoiled:
            if !sample.option { phase = .idle }
        case .idle:
            if sample.option { phase = .down(since: sample.time, input: sample.otherInput, second: false) }
        case .down(let since, let input, let second):
            if input != sample.otherInput || !second && sample.time - since > Self.longestTap {
                phase = sample.option ? .spoiled : .idle
                if second { return .nothing }
            } else if !sample.option {
                phase = second ? .idle : .tapped(at: sample.time, input: input)
                return second ? .tap : .first
            } else if second, sample.time - since > Self.hold {
                phase = .spoiled
                return .hold
            }
        case .tapped(let at, let input):
            if input != sample.otherInput || sample.time - at > Self.longestGap {
                phase = sample.option ? .down(since: sample.time, input: sample.otherInput, second: false) : .idle
            } else if sample.option {
                phase = .down(since: sample.time, input: input, second: true)
                return .press
            }
        }
        return nil
    }
}
