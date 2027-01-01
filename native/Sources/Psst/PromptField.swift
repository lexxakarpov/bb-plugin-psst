import AppKit
import PsstCore
import SwiftUI

/// A growing text view: Return sends, Shift-Return breaks the line, recognised words are tinted or give way to a chip, an “@” tags a thread,
/// a project or a file, and a “/” or a “$” picks a command or a skill.
struct PromptField: NSViewRepresentable {
    struct Chip: Equatable { let symbol: String, title: String }
    struct Highlight: Equatable {
        let words: String, color: NSColor
        var chip: Chip?
        /// More words around them. The same name may stand in another place, too.
        var within: String?
        func place(in text: NSString) -> NSRange {
            guard let within else { return text.range(of: words) }
            let around = text.range(of: within)
            return around.length > 0 ? text.range(of: words, range: around) : around
        }
    }

    let text: String
    /// The text is what a dictation wrote, and nobody has changed it since.
    let spoken: Bool
    /// The dictation goes on.
    let dictating: Bool
    let placeholder: String
    let highlights: [Highlight]
    let focusRequest: Int
    let fontSize: CGFloat
    let maxHeight: CGFloat
    let onType: (String) -> Void
    let onSubmit: () -> Void
    let onEscape: () -> Void
    /// Returns false when the pasteboard holds no picture, so that the text is pasted.
    let onPaste: () -> Bool
    /// What a tagged thread or project is called.
    let titleOf: (String) -> String?
    /// An “@”, a “/” or a “$” was typed, or more after it. Nil: the caret is no longer there.
    let onSearch: (TagSearch?) -> Void
    /// A key for the list that opens there. Returns false when none is open.
    let onSteer: (Selector) -> Bool
    /// The one line that is left of a folded text was clicked.
    var onUnfold: () -> Void = {}
    /// Hands over what tells where in the window a letter of the text is.
    var onPlaces: ((@escaping @MainActor (Int) -> CGRect?) -> Void)?
    /// Hands over what writes into the text what the plus offers.
    var onAdds: ((@escaping @MainActor (Extra) -> Void) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = PromptTextView(usingTextLayoutManager: false)
        view.textContainer?.replaceLayoutManager(VeiledLayout())
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.look = Tags.look(fontSize)
        view.font = view.look[.font] as? NSFont
        view.textColor = view.look[.foregroundColor] as? NSColor
        view.insertionPointColor = .white
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.setAccessibilityLabel(placeholder)
        let scroll = PromptScroll()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.documentView = view
        onPlaces? { [weak view] in view?.place(ofWritten: $0) }
        onAdds? { [weak view] in view?.add($0) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? PromptTextView else { return }
        context.coordinator.parent = self
        view.placeholder = placeholder
        view.onEscape = onEscape
        view.onPaste = onPaste
        view.titleOf = titleOf
        view.onUnfold = onUnfold
        // Where the words of a dictation end is no news to whoever is speaking.
        view.insertionPointColor = dictating && !text.isEmpty ? .clear : .white
        // Never replace text that an input method is still composing.
        if !view.hasMarkedText() {
            if view.written != text {
                if context.coordinator.searching {
                    context.coordinator.searching = false
                    DispatchQueue.main.async { onSearch(nil) }
                }
                view.write(text, highlights, spoken: spoken)
                // What was typed before belongs to another text.
                view.undoManager?.removeAllActions()
            } else if !context.coordinator.searching { view.mark(highlights, spoken: spoken) }
        }
        if view.folded != (maxHeight == 0) { view.folded.toggle() }
        view.tint(highlights)
        // 0 while the other desk's field is the one in use.
        if focusRequest > 0, context.coordinator.focused != focusRequest {
            context.coordinator.focused = focusRequest
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let line = fontSize * 1.35
        // Never more than there is room for, or it would push out what stands below it.
        let most = min(maxHeight, proposal.height ?? .infinity)
        // Folded, there is nothing to measure.
        let view = nsView.documentView as? PromptTextView, chips = view?.chips(highlights, in: text, spoken: spoken) ?? []
        let height = most <= line ? line : min(most, max(line, Self.height(of: text, size: fontSize, width: width, chips: chips, titleOf: titleOf)))
        view?.room = height
        return CGSize(width: width, height: height)
    }
    static func height(of text: String, size: CGFloat, width: CGFloat, chips: [Highlight] = [], titleOf: (String) -> String?) -> CGFloat {
        let sample = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        return Tags.drawn(sample, Tags.look(size), heard: chips, titleOf: titleOf)
            .boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height.rounded(.up) + 1
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PromptField
        var focused = 0
        /// The caret is behind such a sign.
        var searching = false
        init(_ parent: PromptField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? PromptTextView else { return }
            view.needsDisplay = true
            let written = view.written
            if written != parent.text { parent.onType(written) }
            let search = view.search
            if search != nil || searching { parent.onSearch(search) }
            searching = search != nil
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard searching, let view = notification.object as? PromptTextView, view.search == nil else { return }
            searching = false
            parent.onSearch(nil)
        }
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            let returns = selector == #selector(NSResponder.insertNewline(_:))
            if returns, NSApp.currentEvent?.modifierFlags.contains(.shift) == true { view.insertNewlineIgnoringFieldEditor(nil) } else if !parent.onSteer(selector) {
                guard returns else { return false }
                parent.onSubmit()
            }
            return true
        }
    }
}

/// While it shrinks to one line, or because a picture needs room, and while it grows again, the caret stays in sight. The
/// text can be scrolled through in that one line, too, and comes to rest with a whole line in it.
private final class PromptScroll: NSScrollView {
    private var height: CGFloat = 0, resting: Task<Void, Never>?
    override func tile() {
        let view = documentView as? PromptTextView, changes = frame.height != height
        // Whoever has scrolled away from the caret stays there.
        let follows = changes && view.map { $0.folded || $0.caret.map(contentView.bounds.intersects) == true } == true
        super.tile()
        guard changes else { return }
        height = frame.height
        if follows, let view { view.follow() }
    }
    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        guard let view = documentView as? PromptTextView, view.folded else { return }
        resting?.cancel()
        // The fingers are off and the text has run out.
        guard event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended || event.phase == [] && event.momentumPhase == [] else { return }
        resting = Task { [weak self, weak view] in
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            guard let self, let view, let line = view.line(at: contentView.bounds.midY) else { return }
            let y = max(0, min(line.midY - contentView.bounds.height / 2, view.frame.height - contentView.bounds.height))
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0.16
            contentView.animator().setBoundsOrigin(CGPoint(x: 0, y: y))
            NSAnimationContext.endGrouping()
        }
    }
}

final class PromptTextView: NSTextView {
    var placeholder = "" { didSet { if placeholder != oldValue { needsDisplay = true } } }
    var onEscape: (() -> Void)?
    var onPaste: (() -> Bool)?
    var titleOf: (String) -> String? = { _ in nil }
    var look: [NSAttributedString.Key: Any] = [:]
    var onUnfold: () -> Void = {}
    /// Only one line is seen. It is the one that is written in, or the last one.
    var folded = false
    override func mouseDown(with event: NSEvent) { if folded { onUnfold() } else { super.mouseDown(with: event) } }
    /// Where the caret is in the text.
    var caret: CGRect? {
        guard let window else { return nil }
        let place = convert(window.convertFromScreen(firstRect(forCharacterRange: NSRange(location: NSMaxRange(selectedRange()), length: 0), actualRange: nil)), from: nil)
        // It has no width, and nothing meets what is empty.
        return CGRect(x: 0, y: place.minY, width: 1, height: max(1, place.height))
    }
    /// The line of the text at this height.
    func line(at y: CGFloat) -> CGRect? {
        guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else { return nil }
        let glyph = layoutManager.glyphIndex(for: CGPoint(x: 0, y: y), in: textContainer)
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    }
    private var tinted: [PromptField.Highlight] = []
    private var tintedText = ""

    func tint(_ all: [PromptField.Highlight]) {
        let highlights = all.filter { !marked.contains($0) }
        guard highlights != tinted || string != tintedText, let layoutManager else { return }
        tinted = highlights
        tintedText = string
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: (string as NSString).length))
        for (range, color) in Self.tinted(string, highlights) { layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range) }
    }
    /// Where they are, if no chip has taken their place.
    static func tinted(_ text: String, _ highlights: [PromptField.Highlight]) -> [(NSRange, NSColor)] {
        highlights.map { one in
            // What stands around it may be a chip already.
            let place = one.place(in: text as NSString)
            return (place.length > 0 ? place : (text as NSString).range(of: one.words), one.color)
        }
        .filter { $0.0.location != NSNotFound }
    }

    /// How high the field is going to be. It takes a moment to get there.
    var room: CGFloat = 0
    /// Shows the caret. While the field still grows for all of the text, the first line stays where it is, and the last one comes to light.
    func follow(softly: Bool = false) {
        guard let layoutManager, let textContainer, let clip = enclosingScrollView?.contentView else { return }
        let whole = layoutManager.usedRect(for: textContainer).height, end = whole - clip.bounds.height
        if !folded, whole <= room + 1 { if clip.bounds.minY != 0 { clip.scroll(to: .zero) } } else if softly, !folded, end > clip.bounds.minY, end - clip.bounds.minY < 60 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                clip.animator().setBoundsOrigin(CGPoint(x: 0, y: end))
            }
        } else { scrollRangeToVisible(selectedRange()) }
    }

    // MARK: Words that come and go

    private var flow: WordFlow?
    private func flowing() -> WordFlow {
        if let flow { return flow }
        let made = WordFlow(self)
        addSubview(made)
        flow = made
        return made
    }
    /// What is typed, or set in another width, is where it belongs at once.
    override func didChangeText() { flow?.finish(); super.didChangeText() }
    override func setFrameSize(_ size: NSSize) {
        if size.width != frame.width { flow?.finish() }
        super.setFrameSize(size)
    }

    /// The words that give way to a chip. Whoever is typing them right now is not done with them.
    func chips(_ highlights: [PromptField.Highlight], in text: String, spoken: Bool) -> [PromptField.Highlight] {
        let chips = highlights.filter { $0.chip != nil }
        guard !spoken, !chips.isEmpty, let textStorage else { return chips }
        let caret = (Tags.written(textStorage.attributedSubstring(from: NSRange(location: 0, length: selectedRange().location))) as NSString).length
        return chips.filter { one in
            let place = one.place(in: text as NSString)
            return place.location != NSNotFound && (caret <= place.location || caret > NSMaxRange(place)) || marked.contains(one)
        }
    }
    /// The chips that are there.
    private var marked: [PromptField.Highlight] = []

    /// The text stays, and other words of it are understood.
    func mark(_ highlights: [PromptField.Highlight], spoken: Bool) {
        let text = written, chips = chips(highlights, in: text, spoken: spoken)
        guard chips != marked else { return }
        marked = chips
        let next = Tags.drawn(text, look, heard: chips, titleOf: titleOf)
        // Counted in the text as it is written, the caret stays where it is.
        let caret = textStorage.map { (Tags.written($0.attributedSubstring(from: NSRange(location: 0, length: selectedRange().location))) as NSString).length } ?? 0
        change(to: next, highlights, softly: true, undo: !spoken)
        setSelectedRange(NSRange(location: Self.shown(caret, in: next), length: 0))
    }
    /// Where a letter of the text as it is written stands among those that are drawn.
    private static func shown(_ written: Int, in text: NSAttributedString) -> Int {
        var at = 0, passed = 0
        while at < text.length, passed < written {
            passed += (Tags.written(text.attributedSubstring(from: NSRange(location: at, length: 1))) as NSString).length
            at += 1
        }
        return at
    }
    /// The same for a letter of the text as it is written.
    func place(ofWritten character: Int) -> CGRect? { textStorage.flatMap { place(of: Self.shown(character, in: $0)) } }

    /// Only what is different is replaced, and all else stays as it is.
    private func change(to next: NSAttributedString, _ highlights: [PromptField.Highlight], softly: Bool, undo: Bool) {
        guard let textStorage else { return }
        let (old, new) = (textStorage.string as NSString, next.string as NSString), shorter = min(old.length, new.length)
        func splits(_ text: NSString, _ at: Int) -> Bool { at > 0 && at < text.length && text.rangeOfComposedCharacterSequence(at: at).location != at }
        var head = 0, tail = 0
        while head < shorter, Tags.same(textStorage, head, next, head) { head += 1 }
        while head > 0, splits(old, head) || splits(new, head) { head -= 1 }
        while tail < shorter - head, Tags.same(textStorage, old.length - tail - 1, next, new.length - tail - 1) { tail += 1 }
        while tail > 0, splits(old, old.length - tail) || splits(new, new.length - tail) { tail -= 1 }
        let place = NSRange(location: head, length: old.length - tail - head), piece = next.attributedSubstring(from: NSRange(location: head, length: new.length - tail - head))
        guard place.length > 0 || piece.length > 0 else { return }
        func replace() {
            if undo {
                breakUndoCoalescing()
                guard shouldChangeText(in: place, replacementString: piece.string) else { return }
            }
            textStorage.replaceCharacters(in: place, with: piece)
            if undo { super.didChangeText() }
            typingAttributes = look
        }
        if softly, !folded { flowing().follow(next, tints: tinted, highlights.filter { !marked.contains($0) }, change: replace) } else { flow?.finish(); replace() }
    }

    // MARK: Tags

    /// The text as bb gets it.
    var written: String { textStorage.map(Tags.written) ?? string }

    func write(_ text: String, _ highlights: [PromptField.Highlight], spoken: Bool) {
        marked = chips(highlights, in: text, spoken: spoken)
        change(to: Tags.drawn(text, look, heard: marked, titleOf: titleOf), highlights, softly: spoken, undo: false)
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        // First the field learns how high it is going to be.
        if spoken { DispatchQueue.main.async { [weak self] in self?.follow(softly: true) } } else { scrollRangeToVisible(selectedRange()) }
    }

    /// As if it had been typed: it can be undone, and the model learns of it.
    private func put(_ piece: NSAttributedString, at range: NSRange) {
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: piece.string) else { return }
        textStorage?.replaceCharacters(in: range, with: piece)
        typingAttributes = look
        setSelectedRange(NSRange(location: range.location + piece.length, length: 0))
        didChangeText()
        scrollRangeToVisible(selectedRange())
    }

    /// The sign before the caret and all that was typed after it. A command is one word. Names have spaces in them, so an “@”
    /// goes on until nothing is called like that. An “@” inside a word belongs to an address.
    private var asked: NSRange? {
        let caret = selectedRange(), text = string as NSString
        guard caret.length == 0, !hasMarkedText() else { return nil }
        let line = text.lineRange(for: NSRange(location: caret.location, length: 0)).location
        if let (_, query) = Hints.asked(before: text.substring(with: NSRange(location: line, length: caret.location - line))) {
            let length = (query as NSString).length + 1
            return NSRange(location: caret.location - length, length: length)
        }
        let at = text.range(of: "@", options: .backwards, range: NSRange(location: 0, length: caret.location)).location
        guard at != NSNotFound, caret.location - at < 100 else { return nil }
        if at > 0, let before = Unicode.Scalar(text.character(at: at - 1)), CharacterSet.alphanumerics.contains(before) || "_@/:".unicodeScalars.contains(before) { return nil }
        let query = text.substring(with: NSRange(location: at + 1, length: caret.location - at - 1))
        guard query.first?.isWhitespace != true, !query.contains(where: { $0.isNewline || $0 == "\u{FFFC}" }) else { return nil }
        return NSRange(location: at, length: caret.location - at)
    }
    var search: TagSearch? {
        guard let asked else { return nil }
        let typed = (string as NSString).substring(with: asked), query = typed.dropFirst().trimmingCharacters(in: .whitespaces)
        return TagSearch(sign: String(typed.prefix(1)), at: asked.location, query: query, place: { [weak self] in self?.place(of: asked.location) }, take: { [weak self] in self?.tag($0) })
    }
    private func tag(_ meant: Tagged) {
        guard let asked else { return }
        let text = string as NSString, end = NSMaxRange(asked)
        let piece = NSMutableAttributedString(attributedString: Tags.drawn(meant.source, look) { _ in meant.name })
        if end == text.length || Unicode.Scalar(text.character(at: end)).map(CharacterSet.alphanumerics.contains) == true { piece.append(NSAttributedString(string: " ", attributes: look)) }
        put(piece, at: asked)
    }
    /// Skills open their list where the caret is, and a sign does that only where a word begins. All else begins the message: a
    /// command takes the place of the one before it, and nothing is said twice.
    func add(_ extra: Extra) {
        guard let textStorage, !hasMarkedText() else { return }
        let text = string as NSString
        guard extra.kind != .skills else {
            let caret = selectedRange(), before = caret.location > 0 ? Unicode.Scalar(text.character(at: caret.location - 1)) : " "
            let begins = before.map { CharacterSet.whitespacesAndNewlines.contains($0) || "([{".unicodeScalars.contains($0) } == true
            return put(NSAttributedString(string: (begins ? "" : " ") + extra.text, attributes: look), at: caret)
        }
        if let command = extra.command { Tags.keep([Picked(command: command.name, behind: command.trigger)]) }
        var from = Tags.leads(textStorage) ? 1 : 0
        while from < text.length, let next = Unicode.Scalar(text.character(at: from)), CharacterSet.whitespacesAndNewlines.contains(next) { from += 1 }
        let there = extra.command == nil && text.substring(from: from).hasPrefix(extra.text.trimmingCharacters(in: .whitespaces))
        put(Tags.drawn(there ? "" : extra.text, look, titleOf: titleOf), at: NSRange(location: 0, length: from))
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
    }
    /// Counted from the top left corner of the window.
    private func place(of character: Int) -> CGRect? {
        guard let window else { return nil }
        let place = window.convertFromScreen(firstRect(forCharacterRange: NSRange(location: character, length: 1), actualRange: nil))
        return CGRect(x: place.minX, y: window.frame.height - place.maxY, width: place.width, height: place.height)
    }

    /// Elsewhere a tag is what bb makes of it.
    override func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let piece = textStorage?.attributedSubstring(from: selectedRange()), piece.containsAttachments(in: NSRange(location: 0, length: piece.length)) else {
            return super.writeSelection(to: pasteboard, types: types)
        }
        pasteboard.clearContents()
        return pasteboard.setString(Tags.written(piece), forType: .string)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }

    /// What is dragged is for the window, wherever in it it is let go.
    override func updateDragTypeRegistration() { unregisterDraggedTypes() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        window?.firstResponder === self && edits(event) || super.performKeyEquivalent(with: event)
    }
    override func pasteAsPlainText(_ sender: Any?) {
        if onPaste?() == true { return }
        let piece = Tags.drawn(NSPasteboard.general.string(forType: .string) ?? "", look, titleOf: titleOf)
        if piece.containsAttachments(in: NSRange(location: 0, length: piece.length)) { put(piece, at: selectedRange()) } else { super.pasteAsPlainText(sender) }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText(), let font else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (placeholder as NSString).draw(in: NSRect(origin: textContainerOrigin, size: NSSize(width: bounds.width, height: font.pointSize * 1.6)), withAttributes: [
            .font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.34), .paragraphStyle: style,
        ])
    }
}

extension NSTextView {
    /// An accessory app has no Edit menu, so the usual shortcuts are wired up here.
    func edits(_ event: NSEvent) -> Bool {
        switch (Keys.name(event), event.modifierFlags.intersection([.command, .shift, .option, .control])) {
        case ("a", .command): selectAll(nil)
        case ("c", .command): copy(nil)
        case ("x", .command): cut(nil)
        case ("v", .command): pasteAsPlainText(nil)
        case ("z", .command): undoManager?.undo()
        case ("z", [.command, .shift]): undoManager?.redo()
        default: return false
        }
        return true
    }
}
