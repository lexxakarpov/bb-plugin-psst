import AppKit
import PsstCore

/// Watches for double taps of Option or another modifier, with or without a hold, by reading the system's modifier state.
///
/// Polling needs no Accessibility or Input Monitoring permission: it sees which modifiers are down and how many
/// keys were pressed in total, never which ones.
@MainActor
final class TapWatcher {
    private static let flags: [(one: Chord.Modifiers, flag: CGEventFlags)] = [(.control, .maskControl), (.option, .maskAlternate), (.shift, .maskShift), (.command, .maskCommand)]
    /// The modifiers whose taps are wanted now.
    private let watched: () -> [Chord.Modifiers]
    private let fire: (Chord.Modifiers, DoubleTap.Gesture) -> Void
    private var detectors: [Chord.Modifiers: DoubleTap] = [:]
    private var timer: Timer?

    init(_ watched: @escaping () -> [Chord.Modifiers], fire: @escaping (Chord.Modifiers, DoubleTap.Gesture) -> Void) {
        (self.watched, self.fire) = (watched, fire)
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func poll() {
        let watched = watched()
        for one in detectors.keys where !watched.contains(one) { detectors[one] = nil }
        guard !watched.isEmpty else { return }
        let source = CGEventSourceStateID.combinedSessionState, held = CGEventSource.flagsState(source), time = ProcessInfo.processInfo.systemUptime
        let count = { CGEventSource.counterForEventType(source, eventType: $0) }
        let input = count(.keyDown) &+ count(.leftMouseDown) &+ count(.rightMouseDown)
        for one in watched {
            let others = Self.flags.contains { $0.one != one && held.contains($0.flag) } || held.contains(.maskSecondaryFn)
            let down = Self.flags.contains { $0.one == one && held.contains($0.flag) }
            var detector = detectors[one] ?? DoubleTap()
            let gesture = detector.feed(.init(time: time, down: down, otherModifiers: others, otherInput: input))
            detectors[one] = detector
            if let gesture { fire(one, gesture) }
        }
    }

    /// The modifiers are down for something else.
    func spoil() { for one in detectors.keys { detectors[one]?.spoil() } }
    func stop() { timer?.invalidate() }
}
