import AppKit
import os

/// Writes down how every opening went, because what is slow is slow only on a busy Mac, after a while of waiting:
/// `log show --last 1h --info --predicate 'subsystem == "psst"'`
@MainActor
final class Openings: NSObject {
    private static let log = Logger(subsystem: "psst", category: "openings")
    private struct Costs {
        var decompressions = 0, faults = 0, cpu = 0.0
        static var now: Costs {
            var vm = task_vm_info_data_t(), events = task_events_info(), usage = rusage()
            var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: Int32.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) } }
            var length = mach_msg_type_number_t(MemoryLayout<task_events_info>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &events) { $0.withMemoryRebound(to: Int32.self, capacity: Int(length)) { task_info(mach_task_self_, task_flavor_t(TASK_EVENTS_INFO), $0, &length) } }
            getrusage(RUSAGE_SELF, &usage)
            return Costs(decompressions: Int(vm.decompressions), faults: Int(events.pageins),
                         cpu: Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6)
        }
    }

    private var asked = 0.0, folded = CACurrentMediaTime(), last = 0.0, moved = 0.0
    private var before = Costs()
    private var slow: [String] = [], what = "", hinted = 0.0
    private var link: CADisplayLink?

    /// Half of ⌥⌥, or the pointer on the notch.
    func hint() { if link == nil { (hinted, before) = (CACurrentMediaTime(), Costs.now) } }
    /// The user wants the window.
    func ask() {
        guard link == nil else { return }
        asked = CACurrentMediaTime()
        if asked - hinted > 2 { (hinted, before) = (asked, Costs.now) }
    }
    func move(to layer: Layer, on screen: NSScreen) {
        guard layer != .collapsed else {
            finish()
            folded = CACurrentMediaTime()
            return
        }
        guard link == nil else { return }
        (last, moved, slow, what) = (0, CACurrentMediaTime(), [], "\(layer)")
        if moved - asked > 2 { ask() }
        link = screen.displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }
    @objc private func tick() {
        let now = CACurrentMediaTime(), gap = now - (last > 0 ? last : moved)
        if gap > 0.0125 { slow.append("\(Int((now - gap - asked) * 1000))+\(Int(gap * 1000))") }
        last = now
        if now - moved > 1.5 { finish() }
    }
    private func finish() {
        guard link != nil else { return }
        link?.invalidate()
        link = nil
        let after = Costs.now
        let line = "\(what) after \(Int(asked - folded)) s: hint \(Int((asked - hinted) * 1000)) ms before, moved \(Int((moved - asked) * 1000)) ms after, slow frames \(slow.joined(separator: " ")), "
            + "decompressed \(after.decompressions - before.decompressions), paged in \(after.faults - before.faults), cpu \(Int((after.cpu - before.cpu) * 1000)) ms"
        Self.log.notice("\(line, privacy: .public)")
    }
}
