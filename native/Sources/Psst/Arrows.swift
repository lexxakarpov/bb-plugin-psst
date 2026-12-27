import AppKit
import Carbon.HIToolbox

/// ⌥↓ and ⌥↑. In other apps they move the caret or a line of code, so they are taken only while the window is open
/// or is just opening. A hot key needs no permission, and the app underneath does not get to see it.
@MainActor
final class Arrows {
    var on = false { didSet { if on != oldValue { on ? take() : leave() } } }
    private var keys: [EventHotKeyRef] = []
    private let step: (Int) -> Void

    init(step: @escaping (_ by: Int) -> Void) {
        self.step = step
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, owner in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard let owner else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated { Unmanaged<Arrows>.fromOpaque(owner).takeUnretainedValue().step(key.id == kVK_UpArrow ? -1 : 1) }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    private func take() {
        for code in [kVK_DownArrow, kVK_UpArrow] {
            var key: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), UInt32(optionKey), EventHotKeyID(signature: 0x5073_7374, id: UInt32(code)), GetEventDispatcherTarget(), 0, &key)
            if let key { keys.append(key) }
        }
    }
    private func leave() {
        for key in keys { UnregisterEventHotKey(key) }
        keys = []
    }
}
