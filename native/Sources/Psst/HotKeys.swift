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
    /// The first of two keys is down, and what it is for shows with the second one.
    var onBeginning: (() -> Void)?
    /// These keys were for nobody here. Whoever would have got them does.
    var onOthers: ((Chord) -> Void)?
    /// All that macOS is asked for: also the first of two keys on its own.
    private var chords: [Chord] = []
    private var keys: [EventHotKeyRef] = []
    private var beginning: (chord: Chord, used: Bool)?
    private let press: (Shortcuts.Action) -> Void

    init(press: @escaping (Shortcuts.Action) -> Void) {
        self.press = press
        var kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, owner in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard let owner else { return OSStatus(eventNotHandledErr) }
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated {
                let me = Unmanaged<HotKeys>.fromOpaque(owner).takeUnretainedValue()
                guard me.chords.indices.contains(Int(key.id)) else { return }
                if down { me.pressed(me.chords[Int(key.id)]) } else { me.released(me.chords[Int(key.id)]) }
            }
            return noErr
        }, kinds.count, &kinds, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func pressed(_ chord: Chord) {
        if let first = beginning?.chord, let pair = held.first(where: { $0.chord.beginning == first && $0.chord.ending == chord }) {
            beginning?.used = true
            return press(pair.action)
        }
        if chord == beginning?.chord { return }
        giveBack()
        if let key = held.first(where: { $0.chord == chord }) { press(key.action) } else if held.contains(where: { $0.chord.beginning == chord }) {
            beginning = (chord, false)
            onBeginning?()
        } else { onOthers?(chord) }
    }
    func released(_ chord: Chord) {
        guard chord == beginning?.chord else { return }
        giveBack()
        beginning = nil
    }
    /// Nothing has followed the first key, so it was one for the text.
    func giveBack() {
        guard let beginning, !beginning.used else { return }
        self.beginning?.used = true
        onOthers?(beginning.chord)
    }

    private func change() {
        for key in keys { UnregisterEventHotKey(key) }
        (keys, refused, beginning) = ([], [], nil)
        chords = held.flatMap { key -> [Chord] in
            if let first = key.chord.beginning, let second = key.chord.ending { [first, second] } else { [key.chord] }
        }
        chords = chords.enumerated().filter { !chords.prefix($0).contains($1) }.map(\.element)
        for (at, chord) in chords.enumerated() {
            guard case .keys(let modifiers, let name) = chord, let code = Chord.codes[name] else { continue }
            var made: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), Keys.carbon(modifiers), EventHotKeyID(signature: 0x5073_7374, id: UInt32(at)), GetEventDispatcherTarget(), 0, &made)
            if let made { keys.append(made) } else { refused += held.map(\.chord).filter { $0 == chord || $0.beginning == chord || $0.ending == chord } }
        }
    }
}
