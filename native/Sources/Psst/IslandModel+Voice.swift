import AppKit
import PsstCore
import SwiftUI

/// The dictation, and the keys.
extension IslandModel {
    // MARK: Shortcuts

    /// Behind the name of what a button does.
    func hint(_ action: Shortcuts.Action) -> String { shortcuts[action].first.map { " (\($0.shown))" } ?? "" }
    /// Keys that worked although another app is in front.
    func press(_ action: Shortcuts.Action) {
        switch action {
        case .open: toggle(); triedKeys = true
        // Without a key to let go of, the same keys end it.
        case .talk: if wide, dictating { toggleDictation() } else { listen() }
        case .nextThread: step(1)
        case .previousThread: step(-1)
        case .next: step(1, active: true)
        case .previous: step(-1, active: true)
        default: onPress?(action)
        }
    }
    /// The first of two keys: the second press of ⌥⌥ was held for them, not for another app.
    func keepOpen() { pressed = false }

    /// `old`: the new keys come in its place.
    func record(_ action: Shortcuts.Action, insteadOf old: Chord?) {
        systemKeys = Keys.system
        recording = Recording(action: action, old: old)
    }
    func stopRecording() { recording = nil }
    func hear(_ heard: KeyRecorder.Heard) {
        guard let now = recording else { return }
        switch heard {
        case .escape: stopRecording()
        case .enter: if now.heard != nil { takeKeys() } else { recording?.verdict = shortcuts.verdict(on: .keys([], "return"), for: now.action) }
        case .delete:
            var next = shortcuts
            if let old = now.old { next.take(old, from: now.action) }
            keep(next)
        case .chord(let chord):
            let verdict = shortcuts.verdict(on: chord, for: now.action, system: systemKeys)
            switch verdict {
            case .free, .onlyWithoutText:
                var next = shortcuts
                next.give(chord, to: now.action, insteadOf: now.old)
                keep(next)
            case .taken: recording = Recording(action: now.action, old: now.old, heard: chord, verdict: verdict)
            case .refused: recording = Recording(action: now.action, old: now.old, verdict: verdict)
            }
        }
    }
    /// The other one may lose them.
    func takeKeys() {
        guard let now = recording, let chord = now.heard else { return }
        var next = shortcuts
        next.give(chord, to: now.action, insteadOf: now.old)
        keep(next)
    }
    func restoreShortcuts() { keep(Shortcuts()) }
    func keep(_ next: Shortcuts) {
        recording = nil
        guard next != shortcuts else { return }
        let text = next.changes
        (shortcuts, keptKeys) = (next, text)
        onLayout?()
        tellingKeys += 1
        perform { [self] in
            defer { tellingKeys -= 1 }
            do { try await client.post("settings", ["shortcuts": text]) } catch {
                if keptKeys == text { keptKeys = settings?.shortcuts ?? ""; shortcuts = Shortcuts(keptKeys); onLayout?() }
                throw error
            }
        }
    }

    func pick(workspace: Workspace) {
        settling = workspace
        perform { [self] in
            do { try await client.post("settings", ["workspace": workspace.rawValue]) } catch {
                if settling == workspace { settling = nil }
                throw error
            }
        }
    }

    /// `kept`: this is the one it stays at.
    func dim(to step: Int, kept: Bool) {
        let step = min(Self.darkest, max(0, step))
        if darkness != step { dimming = step }
        guard kept, let dimming else { return }
        guard dimming != settings?.darkness else { return self.dimming = nil }
        perform { [self] in
            do { try await client.post("settings", ["darkness": step]) } catch {
                if self.dimming == step { self.dimming = nil }
                throw error
            }
        }
    }

    // MARK: Voice

    /// Some of what was said is not in the words, and the user knows it.
    var unread: Bool { if case .unread = voiceProblem { true } else { false } }
    func readAgain() { voiceProblem = nil; voice.retry(); onLayout?() }
    func forgetDictation() {
        voice.forget()
        if unread { voiceProblem = nil }
    }

    /// A new dictation waits until the last words of the one before are sent.
    func toggleDictation() { if dictating { stopDictation() } else if !busy { startDictation() } }

    func startDictation() {
        permissions.look()
        if permissions[.microphone] == .unasked, snapshot?.voice != nil { return ask(for: .microphone) { [weak self] in self?.startDictation() } }
        voiceProblem = snapshot?.voice == nil ? .noService : permissions[.microphone] == .refused ? .microphoneDenied : nil
        guard voiceProblem == nil else { onLayout?(); return }
        if menu == .thread { closeMenu() }
        closeSettings()
        let current = words
        dictation = Dictation(desk: desk, prefix: current.isEmpty || current.hasSuffix(" ") || current.hasSuffix("\n") ? current : current + " ", written: current)
        dictating = true
        countdown = 0
        voice.start(snapshot?.sparing == true ? .sparing : .quick)
        dictationTimer?.invalidate()
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.dictationTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dictationTimer = timer
    }

    /// What the empty field says meanwhile. An order is obeyed only if somebody reads it.
    var toSpeak: String { reads ? "Speak, then say “send it”" : "Speak" }
    /// The words on this desk are what the dictation wrote.
    func isSpoken(on desk: Desk) -> Bool { dictation.desk == desk && !dictation.isEmpty && (desk == .chat ? reply : draft) == dictation.written }

    /// Lets go of the microphone; the window stays as it is.
    func endListening() {
        dictating = false
        if countdown != 0 { countdown = 0 }
        dictationTimer?.invalidate()
        dictationTimer = nil
        voice.stop()
    }

    /// The user is done talking. A folded island shows what is not sent yet, or has nothing left to show.
    func stopDictation() {
        endListening()
        if unread || !trimmed(desk).isEmpty { surface() } else if layer == .live { collapse() }
    }

    func heard(_ transcript: String, said: TimeInterval) {
        // Words replace only what the dictation itself wrote. An edited or emptied field is left alone.
        guard desk == dictation.desk, words == dictation.written else { return }
        self.said = said
        dictation.transcript = transcript
        let next = dictation.prefix + dictation.cuts.left(of: transcript)
        guard next != words, !transcript.isEmpty else { return }
        if desk == .chat { replyIsSpoken = true }
        dictation.written = next
        edit(next)
    }

    /// So long nothing may follow an order: "go ahead" may also be the beginning of the next sentence.
    private static let afterOrder: TimeInterval = 1.5
    /// After so long a silence the microphone is closed. Shorter ones happen while thinking.
    private static let asleep: TimeInterval = 60

    private func dictationTick() {
        let silent = voice.quiet
        func count(_ value: Double) { if countdown != value { countdown = value } }
        func passed(_ pause: TimeInterval) -> Double { max(0, min(1, (silent - 0.5) / (pause - 0.5))) }
        // A question that was asked about these very words waits for new ones.
        let answered = desk == .composer && !opening && answeredText == trimmed(.composer)
        guard !busy, !dictation.isEmpty, !answered else {
            count(0)
            // Called by mistake: nobody said anything.
            if silent > 12, !busy { stopDictation(); if files.isEmpty, layer == .composer, !unread, answered || trimmed(.composer).isEmpty { collapse() } }
            return
        }
        takeChoice()
        askWhich()
        if asking != nil {
            count(0)
            // It can only be answered where the threads are on screen.
            if silent > Self.afterOrder { surface() }
            if silent > Self.asleep { stopDictation() }
            return
        }
        if desk == .composer, opening {
            let ready = command != nil && answeredText != trimmed(.composer)
            count(ready && candidates.count == 1 ? passed(Self.afterOrder) : 0)
            if ready, silent > Self.afterOrder { answerRequest(listening: true) } else if silent > Self.asleep { stopDictation() }
            return
        }
        // A pause alone says nothing: people stop to think. Unless they chose otherwise, it takes a word to send.
        guard let pause = ordered ? Self.afterOrder : settings?.autoSend == true ? settings?.autoSendSeconds : nil else {
            count(0)
            if silent > Self.asleep { stopDictation() }
            return
        }
        count(passed(pause))
        if countdown >= 1 { send(confirmed: false) }
    }

    func stop() {
        voice.forget()
        dictationTimer?.invalidate()
        followers.values.forEach { $0.cancel() }
        client.stop()
    }
}
