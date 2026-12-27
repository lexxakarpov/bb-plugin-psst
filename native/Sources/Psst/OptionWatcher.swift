import AppKit
import PsstCore

/// Watches for a double Option tap, with or without a hold, by reading the system's modifier state.
///
/// Polling needs no Accessibility or Input Monitoring permission: it sees that Option is down and how many
/// keys were pressed in total, never which ones.
@MainActor
final class OptionWatcher {
    var enabled = true { didSet { if enabled != oldValue { detector = DoubleTap() } } }
    private var detector = DoubleTap()
    private var timer: Timer?
    private let fire: (DoubleTap.Gesture) -> Void

    init(fire: @escaping (DoubleTap.Gesture) -> Void) {
        self.fire = fire
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func poll() {
        guard enabled else { return }
        let source = CGEventSourceStateID.combinedSessionState
        let flags = CGEventSource.flagsState(source)
        let count = { CGEventSource.counterForEventType(source, eventType: $0) }
        let sample = DoubleTap.Sample(
            time: ProcessInfo.processInfo.systemUptime,
            option: flags.contains(.maskAlternate),
            otherModifiers: !flags.isDisjoint(with: [.maskCommand, .maskControl, .maskShift, .maskSecondaryFn]),
            otherInput: count(.keyDown) &+ count(.leftMouseDown) &+ count(.rightMouseDown))
        if let gesture = detector.feed(sample) { fire(gesture) }
    }

    /// Option is down for something else.
    func spoil() { detector.spoil() }
    func stop() { timer?.invalidate() }
}
