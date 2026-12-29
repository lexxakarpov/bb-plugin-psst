import AppKit
import Carbon.HIToolbox
import PsstCore

/// Keys that work whatever app is in front, because that app does not get to see them. They need no permission.
@MainActor
final class HotKeys {
    struct Key: Equatable { let action: Shortcuts.Action, chord: Chord }
    /// The steps from thread to thread move the caret or a line of code elsewhere, so they are here only while the window is
    /// open or is just opening.
    var held: [Key] = [] { didSet { if held != oldValue { change() } } }
    /// Those that macOS has not given.
    private(set) var refused: [Chord] = []
    private var keys: [EventHotKeyRef] = []
    private let press: (Shortcuts.Action) -> Void

    init(press: @escaping (Shortcuts.Action) -> Void) {
        self.press = press
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, owner in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard let owner else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                let me = Unmanaged<HotKeys>.fromOpaque(owner).takeUnretainedValue()
                if me.held.indices.contains(Int(key.id)) { me.press(me.held[Int(key.id)].action) }
            }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    private func change() {
        for key in keys { UnregisterEventHotKey(key) }
        (keys, refused) = ([], [])
        for (at, key) in held.enumerated() {
            guard case .keys(let modifiers, let name) = key.chord, let code = Chord.codes[name] else { continue }
            var made: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), Keys.carbon(modifiers), EventHotKeyID(signature: 0x5073_7374, id: UInt32(at)), GetEventDispatcherTarget(), 0, &made)
            if let made { keys.append(made) } else { refused.append(key.chord) }
        }
    }
}
