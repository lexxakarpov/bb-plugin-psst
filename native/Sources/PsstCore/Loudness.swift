/// What the loudness of a moment says about it.
public enum Loudness: Sendable {
    case voice
    /// Louder than the room, but not by much: a soft voice, or a noise.
    case stir
    case silence
}

/// Tells a voice from the room. The room is as loud as the quietest moment of the last seconds: even the most
/// fluent speech has gaps, while an average of it soon takes the voice itself for the room.
public struct LoudnessGate: Sendable {
    /// Moments of 50 ms in a second, and how many seconds are remembered.
    private static let second = 20, memory = 10
    /// The quietest moment of each second. The first one is a usual room, for as long as nothing is known.
    private var lows: [Float] = [0.004]
    private var low = Float.infinity
    private var moments = 0, streak = 0
    private var recent: [Float] = []

    public init() {}

    /// The loudest moment lately. It fades, so that a cough does not dwarf the voice for long.
    private var loudest = Self.faint
    private static let faint: Float = 0.02

    var room: Float { max(0.0004, min(low, lows.min() ?? low)) }
    /// Where a moment is between the room and the loudest voice, 0...1. A soft voice moves things as much as a loud one.
    public func share(of level: Float) -> Float { min(1, max(0, level - room * 1.5) / max(0.001, loudest - room * 1.5)) }

    public mutating func feed(_ level: Float) -> Loudness {
        // Nothing at all comes only from a microphone that is still starting.
        guard level > 0.00005 else { streak = 0; return .silence }
        recent = recent.suffix(2) + [level]
        if recent.count == 3 { low = min(low, recent.reduce(0, +) / 3) }
        loudest = max(loudest * 0.997, level, Self.faint)
        moments += 1
        if moments == Self.second {
            lows = lows.suffix(Self.memory - 1) + [low]
            (low, moments) = (.infinity, 0)
        }
        streak = level > max(room * 3, 0.004) ? streak + 1 : 0
        // A single loud moment is a click.
        return streak >= 2 ? .voice : level > max(room * 1.7, 0.0015) ? .stir : .silence
    }
}
