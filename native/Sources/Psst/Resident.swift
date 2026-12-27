import Darwin
import os

/// Keeps what the app has in memory there.
///
/// A helper mostly waits, and on a busy Mac the system takes the memory of whoever waits away within seconds. The
/// next ⌥⌥ would have to bring thousands of pages back one by one, in the middle of the motion.
enum Resident {
    private static let queue = DispatchQueue(label: "resident", qos: .utility)
    private static let page = UInt(getpagesize())
    /// More than this is not held: it would be a leak.
    private static let most = 300 << 20
    /// Heap, stacks and what the drawing libraries keep. The rest is code, shared with other apps, or belongs to the
    /// graphics card.
    private static let kinds: Set<UInt32> = Set([
        VM_MEMORY_MALLOC, VM_MEMORY_MALLOC_SMALL, VM_MEMORY_MALLOC_LARGE, VM_MEMORY_MALLOC_HUGE, VM_MEMORY_MALLOC_TINY,
        VM_MEMORY_MALLOC_LARGE_REUSED, VM_MEMORY_MALLOC_NANO, VM_MEMORY_MALLOC_MEDIUM, VM_MEMORY_STACK, VM_MEMORY_LAYERKIT,
        VM_MEMORY_CGIMAGE, VM_MEMORY_COREGRAPHICS, VM_MEMORY_COREGRAPHICS_DATA, VM_MEMORY_LIBDISPATCH, VM_MEMORY_COREUI,
        VM_MEMORY_SWIFT_RUNTIME, VM_MEMORY_SWIFT_METADATA, VM_MEMORY_FOUNDATION, VM_MEMORY_APPKIT,
    ].map(UInt32.init))

    @MainActor private static var waiting: Task<Void, Never>?
    /// Takes in whatever has come since the last time. While it does, nobody else in the app gets new memory, so it waits
    /// until the window has been folded for a while.
    @MainActor static func holdSoon() {
        waiting?.cancel()
        waiting = Task {
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            hold()
        }
    }
    @MainActor static func letBe() { waiting?.cancel() }
    private static func hold() {
        queue.async {
            let began = DispatchTime.now(), held = pass()
            Logger(subsystem: "psst", category: "openings").info("held \(held >> 10) KB in \((DispatchTime.now().uptimeNanoseconds - began.uptimeNanoseconds) / 1_000_000) ms")
        }
    }

    /// Returns the number of bytes held by this pass.
    static func pass() -> Int {
        var address: mach_vm_address_t = 0, depth: natural_t = 0, held = 0, all = 0
        var states = [CChar]()
        while all < most {
            var size: mach_vm_size_t = 0, info = vm_region_submap_info_64()
            var count = mach_msg_type_number_t(MemoryLayout<vm_region_submap_info_64>.size / MemoryLayout<natural_t>.size)
            let found = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: Int32.self, capacity: Int(count)) { mach_vm_region_recurse(mach_task_self_, &address, &size, &depth, $0, &count) }
            }
            guard found == KERN_SUCCESS else { break }
            if info.is_submap != 0 { depth += 1; continue }
            defer { address += size }
            // Libraries keep their variables in regions without a kind; the parts of them in use are private to the app.
            let known = kinds.contains(info.user_tag) || info.user_tag == 0 && info.share_mode != SM_EMPTY
            guard known, info.protection & VM_PROT_WRITE != 0, info.user_wired_count == 0,
                  info.pages_resident + info.pages_swapped_out > 0, size < 1 << 30 else { continue }
            let pages = Int(size / UInt64(page))
            states = [CChar](repeating: 0, count: pages)
            guard mincore(UnsafeRawPointer(bitPattern: UInt(address)), Int(size), &states) == 0 else { continue }
            // Only pages that hold something: the others would be filled with zeroes for nothing.
            var index = 0
            while index < pages {
                guard used(states[index]) else { index += 1; continue }
                let first = index
                while index < pages, used(states[index]) { index += 1 }
                let bytes = (index - first) * Int(page)
                all += bytes
                if mlock(UnsafeRawPointer(bitPattern: UInt(address) + UInt(first) * page), bytes) == 0 { held += bytes }
            }
        }
        return held
    }
    private static func used(_ state: CChar) -> Bool { Int32(state) & (MINCORE_PAGED_OUT | MINCORE_MODIFIED) != 0 }
}
