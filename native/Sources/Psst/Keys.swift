import AppKit
import Carbon.HIToolbox
import PsstCore

/// From the keyboard to the names of the keys.
enum Keys {
    private static let kinds: [(one: Chord.Modifiers, flag: NSEvent.ModifierFlags, carbon: Int)] = [
        (.control, .control, controlKey), (.option, .option, optionKey), (.shift, .shift, shiftKey), (.command, .command, cmdKey),
    ]
    static func modifiers(_ event: NSEvent) -> Chord.Modifiers { Chord.Modifiers(kinds.filter { event.modifierFlags.contains($0.flag) }.map(\.one)) }
    static func carbon(_ modifiers: Chord.Modifiers) -> UInt32 { kinds.reduce(0) { $0 | (modifiers.contains($1.one) ? UInt32($1.carbon) : 0) } }

    /// In a layout without Latin letters the place of the key decides.
    static func name(_ event: NSEvent) -> String? {
        if let typed = event.charactersIgnoringModifiers?.lowercased(), typed.count == 1, typed >= "a", typed <= "z" { return typed }
        return Chord.names[event.keyCode]
    }
    static func chord(_ event: NSEvent) -> Chord? { name(event).map { .keys(modifiers(event), $0) } }

    private static let globe = Int(kEventKeyModifierFnMask)
    /// What macOS does with keys of its own, such as Spotlight or the way to another space. Most of these no app gets to see.
    static var system: Set<Chord> {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Set(all.compactMap { key in
            guard key[kHISymbolicHotKeyEnabled as String] as? Bool == true, let code = key[kHISymbolicHotKeyCode as String] as? Int, let held = key[kHISymbolicHotKeyModifiers as String] as? Int,
                  let code = UInt16(exactly: code), let name = Chord.names[code] else { return nil }
            let chord = Chord.keys(Chord.Modifiers(kinds.filter { held & $0.carbon != 0 }.map(\.one)), name)
            // The list has keys with 🌐, too, which are others. But an F key or an arrow always counts as one with it, so there it
            // says nothing. The arrows that move the caret do get to every app.
            if held & globe != 0, chord.movesCaret || !(chord.isFunction || Chord.arrows.contains(name)) { return nil }
            return chord
        })
    }
}

/// Listens to the keyboard while new keys are being chosen.
@MainActor
final class KeyRecorder {
    enum Heard { case chord(Chord), escape, delete, enter }
    private var last: (one: Chord.Modifiers, at: TimeInterval)?
    private static let gap = 0.45

    func hear(_ event: NSEvent) -> Heard? {
        let held = Keys.modifiers(event)
        guard event.type == .flagsChanged else {
            last = nil
            if event.isARepeat { return nil }
            switch (held.isEmpty, Keys.name(event)) {
            case (true, "escape"): return .escape
            case (true, "delete"), (true, "forwarddelete"): return .delete
            case (true, "return"): return .enter
            default: return Keys.chord(event).map(Heard.chord)
            }
        }
        guard [.control, .option, .shift, .command].contains(held) else {
            // Released, which says nothing, or there are two of them.
            if !held.isEmpty { last = nil }
            return nil
        }
        if let last, last.one == held, event.timestamp - last.at < Self.gap { self.last = nil; return .chord(.twice(held)) }
        last = (held, event.timestamp)
        return nil
    }
}
