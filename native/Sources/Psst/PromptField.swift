import AppKit
import SwiftUI

/// A growing text view: Return sends, Shift-Return breaks the line, recognised words are tinted, and an “@” tags a thread or a project.
struct PromptField: NSViewRepresentable {
    struct Highlight: Equatable { let words: String; let color: NSColor }

    let text: String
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
    /// An “@” was typed, or more after it. Nil: the caret is no longer there.
    let onSearch: (TagSearch?) -> Void
    /// A key for the list of threads. Returns false when none is open.
    let onSteer: (Selector) -> Bool
    /// The one line that is left of a folded text was clicked.
    var onUnfold: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = PromptTextView(usingTextLayoutManager: false)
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
        // Never replace text that an input method is still composing.
        if view.written != text, !view.hasMarkedText() {
            if context.coordinator.searching {
                context.coordinator.searching = false
                DispatchQueue.main.async { onSearch(nil) }
            }
            view.write(text)
            // What was typed before belongs to another text.
            view.undoManager?.removeAllActions()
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
        return CGSize(width: width, height: most <= line ? line : min(most, max(line, Self.height(of: text, size: fontSize, width: width, titleOf: titleOf))))
    }
    static func height(of text: String, size: CGFloat, width: CGFloat, titleOf: (String) -> String?) -> CGFloat {
        let sample = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        return Tags.drawn(sample, Tags.look(size), titleOf: titleOf)
            .boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).height.rounded(.up) + 1
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PromptField
        var focused = 0
        /// The caret is behind an “@”.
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
        if follows, let view { view.scrollRangeToVisible(view.selectedRange()) }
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

    func tint(_ highlights: [PromptField.Highlight]) {
        guard highlights != tinted || string != tintedText, let layoutManager else { return }
        tinted = highlights
        tintedText = string
        let all = NSRange(location: 0, length: (string as NSString).length)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
        for highlight in highlights {
            let range = (string as NSString).range(of: highlight.words)
            if range.location != NSNotFound { layoutManager.addTemporaryAttribute(.foregroundColor, value: highlight.color, forCharacterRange: range) }
        }
    }

    // MARK: Tags

    /// The text as bb gets it.
    var written: String { textStorage.map(Tags.written) ?? string }

    func write(_ text: String) {
        textStorage?.setAttributedString(Tags.drawn(text, look, titleOf: titleOf))
        typingAttributes = look
        setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        scrollRangeToVisible(selectedRange())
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

    /// The “@” before the caret and all that was typed after it. Names have spaces in them, so it goes on until nothing
    /// is called like that. An “@” inside a word belongs to an address.
    private var asked: NSRange? {
        let caret = selectedRange(), text = string as NSString
        guard caret.length == 0, !hasMarkedText() else { return nil }
        let at = text.range(of: "@", options: .backwards, range: NSRange(location: 0, length: caret.location)).location
        guard at != NSNotFound, caret.location - at < 100 else { return nil }
        if at > 0, let before = Unicode.Scalar(text.character(at: at - 1)), CharacterSet.alphanumerics.contains(before) || "_@/:".unicodeScalars.contains(before) { return nil }
        let query = text.substring(with: NSRange(location: at + 1, length: caret.location - at - 1))
        guard query.first?.isWhitespace != true, !query.contains(where: { $0.isNewline || $0 == "\u{FFFC}" }) else { return nil }
        return NSRange(location: at, length: caret.location - at)
    }
    var search: TagSearch? {
        guard let asked else { return nil }
        let query = (string as NSString).substring(with: asked).dropFirst().trimmingCharacters(in: .whitespaces)
        return TagSearch(at: asked.location, query: query, place: { [weak self] in self?.place(of: asked.location) }, take: { [weak self] in self?.tag($0) })
    }
    private func tag(_ meant: Tagged) {
        guard let asked else { return }
        let text = string as NSString, end = NSMaxRange(asked)
        let piece = NSMutableAttributedString(attributedString: Tags.drawn(meant.source, look) { _ in meant.name })
        if end == text.length || Unicode.Scalar(text.character(at: end)).map(CharacterSet.alphanumerics.contains) == true { piece.append(NSAttributedString(string: " ", attributes: look)) }
        put(piece, at: asked)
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
        switch (Keys.latin(event), event.modifierFlags.intersection([.command, .shift, .option, .control])) {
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
