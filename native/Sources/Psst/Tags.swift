import AppKit
import PsstCore

/// An “@”, a “/” or a “$” somebody has just typed, and what followed it so far.
struct TagSearch {
    let sign: String, at: Int, query: String
    /// Where the sign is in the window.
    let place: @MainActor () -> CGRect?
    /// Puts a tag there instead.
    let take: @MainActor (Tagged) -> Void
}
/// What it may mean. A command has the sign with it that was typed.
enum Tagged: Identifiable, Equatable {
    case thread(ThreadInfo), project(Project), path(FoundPath), command(Command, String)
    var id: String {
        switch self { case .thread(let thread): thread.id; case .project(let project): project.id; case .path(let path): path.mark.text; case .command(let command, let sign): command.source + sign + command.name }
    }
    var name: String {
        switch self { case .thread(let thread): thread.title; case .project(let project): project.name; case .path(let path): path.name; case .command(let command, _): command.name }
    }
    var mark: Picked? { switch self { case .thread, .project: nil; case .path(let path): path.mark; case .command(let command, let sign): command.mark(sign) } }
    /// How it is written in the message.
    var source: String { switch self { case .thread: "@thread:" + id; case .project: "@project:" + id; case .path, .command: mark?.text ?? "" } }
}

/// Threads and projects named in a message. bb writes `@thread:thr_…` and `@project:proj_…`, and so does the text the
/// island keeps. In a field the tag is one piece that bears the name, and so is a command or a file that was picked.
@MainActor
enum Tags {
    /// What was picked for the messages that are being written, by the word that stands for it there.
    static var marks: [String: Picked] = [:]
    static func keep(_ picked: [Picked]) { for mark in picked { marks[mark.text] = mark } }
    /// Those in this text, as bb wants them.
    static func picked(in text: String) -> [[String: Any]] {
        var seen: Set<String> = []
        return Picked.found(marks.values, in: text).filter { seen.insert($0.mark.text).inserted }.map(\.mark.body)
    }

    private static let pattern = try! NSRegularExpression(pattern: #"(?<![\w/@:])@(thread:(?=thr_)|project:(?=proj_))(\w+)(?:#msg=\d+)?"#)
    private static func matches(in text: String) -> [NSTextCheckingResult] {
        guard text.contains("@thread:") || text.contains("@project:") else { return [] }
        return pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }
    /// The projects named in a text, the first one first.
    static func projects(in text: String) -> [String] {
        matches(in: text).compactMap { (text as NSString).substring(with: $0.range(at: 1)) == "project:" ? (text as NSString).substring(with: $0.range(at: 2)) : nil }
    }

    static func threads(in text: String) -> [String] {
        matches(in: text).compactMap { (text as NSString).substring(with: $0.range(at: 1)) == "thread:" ? (text as NSString).substring(with: $0.range(at: 2)) : nil }
    }

    static func look(_ size: CGFloat) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.white.withAlphaComponent(0.94)]
    }

    /// What has no name, because it is gone, stays as it is written.
    private static func named(_ text: String, titleOf: (String) -> String?) -> [(place: NSRange, title: String)] {
        matches(in: text).compactMap { match in titleOf((text as NSString).substring(with: match.range(at: 2))).map { (match.range, $0) } }
    }
    /// `heard`: words that were understood, and a chip takes their place. The text itself keeps them.
    static func drawn(_ text: String, _ look: [NSAttributedString.Key: Any], heard: [PromptField.Highlight] = [], titleOf: (String) -> String?) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: look), whole = text as NSString, font = look[.font] as? NSFont ?? .systemFont(ofSize: 14)
        var pieces = named(text, titleOf: titleOf).map { place, title in
            let source = whole.substring(with: place)
            return (place: place, piece: Piece(source, title, Cell(title, font, NSColor(source.hasPrefix("@project:") ? Ink.project : Ink.thread))))
        }
        for (place, mark) in Picked.found(marks.values, in: text) where !pieces.contains(where: { NSIntersectionRange($0.place, place).length > 0 }) {
            let sign = String(mark.short.prefix(1)), name = String(mark.short.dropFirst())
            pieces.append((place, Piece(mark.text, name, Cell(name, font, NSColor(mark.isPath ? Ink.project : Ink.model), mark: sign))))
        }
        for one in heard {
            guard let chip = one.chip, case let place = one.place(in: whole), place.length > 0, !pieces.contains(where: { NSIntersectionRange($0.place, place).length > 0 }) else { continue }
            pieces.append((place, Piece(one.words, chip.symbol + chip.title, ChipCell(chip, font, one.color))))
        }
        for (place, piece) in pieces.sorted(by: { $0.place.location > $1.place.location }) {
            let drawn = NSMutableAttributedString(attachment: piece)
            drawn.addAttributes(look, range: NSRange(location: 0, length: drawn.length))
            result.replaceCharacters(in: place, with: drawn)
        }
        return result
    }
    static func plain(_ text: String, titleOf: (String) -> String?) -> String {
        let result = NSMutableString(string: text)
        let names = named(text, titleOf: titleOf).map { ($0.place, "@" + $0.title) } + Picked.found(marks.values, in: text).map { ($0.place, $0.mark.short) }
        for (place, name) in names.sorted(by: { $0.0.location > $1.0.location }) { result.replaceCharacters(in: place, with: name) }
        return result as String
    }
    /// What a tag or a chip looks like, and nil for any other letter.
    static func name(of text: NSAttributedString, at place: Int) -> String? {
        (text.attribute(.attachment, at: place, effectiveRange: nil) as? Piece).map { "\u{FFFC}" + $0.look }
    }
    /// The text begins with a command that was picked.
    static func leads(_ text: NSAttributedString) -> Bool {
        guard text.length > 0, let piece = text.attribute(.attachment, at: 0, effectiveRange: nil) as? Piece else { return false }
        return marks[piece.source]?.isPath == false
    }
    /// The same letters, and the same tags and chips.
    static func same(_ one: NSAttributedString, _ i: Int, _ other: NSAttributedString, _ j: Int) -> Bool {
        let letter = (one.string as NSString).character(at: i)
        guard letter == (other.string as NSString).character(at: j) else { return false }
        guard letter == 0xFFFC, let a = one.attribute(.attachment, at: i, effectiveRange: nil) as? Piece, let b = other.attribute(.attachment, at: j, effectiveRange: nil) as? Piece else { return true }
        return a.source == b.source && a.look == b.look
    }

    static func written(_ text: NSAttributedString) -> String {
        let result = NSMutableString(string: text.string)
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: .reverse) { piece, range, _ in
            if let piece = piece as? Piece { result.replaceCharacters(in: range, with: String(repeating: piece.source, count: range.length)) }
        }
        return result as String
    }

    private final class Piece: NSTextAttachment {
        let source: String, look: String
        @MainActor init(_ source: String, _ look: String, _ cell: Cell) {
            (self.source, self.look) = (source, look)
            super.init(data: nil, ofType: nil)
            attachmentCell = cell
        }
        required init?(coder: NSCoder) { nil }
    }

    /// Stands on the line of the words around it and makes the line no taller.
    private class Cell: NSTextAttachmentCell {
        private static let widest: CGFloat = 280
        fileprivate let name: NSAttributedString
        /// Above and below the line. The words around it are set in whole points, too.
        fileprivate let rise: CGFloat, drop: CGFloat
        /// `letters`: of the name itself, if they are not like those of the words around it.
        init(_ title: String, _ font: NSFont, _ color: NSColor, mark: String = "@", letters: NSFont? = nil) {
            func drawn(_ name: String) -> NSAttributedString { NSAttributedString(string: mark + name, attributes: [.font: letters ?? font, .foregroundColor: color]) }
            var whole = drawn(title), start = title[...]
            while whole.size().width > Self.widest {
                start = start.dropLast()
                whole = drawn(start.trimmingCharacters(in: .whitespaces) + "…")
            }
            name = whole
            (rise, drop) = (font.ascender.rounded(), -font.descender.rounded())
            super.init(textCell: "")
            setAccessibilityLabel(mark + title)
        }
        required init(coder: NSCoder) { fatalError("never archived") }
        nonisolated override func cellSize() -> NSSize { MainActor.assumeIsolated { NSSize(width: name.size().width.rounded(.up), height: rise + drop) } }
        nonisolated override func cellBaselineOffset() -> NSPoint { MainActor.assumeIsolated { NSPoint(x: 0, y: -drop) } }
        override func draw(withFrame frame: NSRect, in view: NSView?) { name.draw(with: NSRect(x: frame.minX, y: frame.maxY - drop, width: frame.width, height: frame.height)) }
        /// A click puts the caret beside it, as beside any letter.
        nonisolated override func wantsToTrackMouse() -> Bool { false }
    }

    /// The same chip as below the field, as high as a line.
    private final class ChipCell: Cell {
        private static let edge: CGFloat = 7, gap: CGFloat = 4
        private let symbol: NSImage?, color: NSColor
        init(_ chip: PromptField.Chip, _ font: NSFont, _ color: NSColor) {
            self.color = color
            symbol = NSImage(systemSymbolName: chip.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: font.pointSize * 0.6, weight: .semibold).applying(.init(paletteColors: [color])))
            super.init(chip.title, font, color, mark: "", letters: .systemFont(ofSize: font.pointSize * 0.8, weight: .medium))
        }
        required init(coder: NSCoder) { fatalError("never archived") }
        private var icon: CGFloat { symbol.map { $0.size.width + Self.gap } ?? 0 }
        nonisolated override func cellSize() -> NSSize { MainActor.assumeIsolated { NSSize(width: (name.size().width + icon + 2 * Self.edge + 1).rounded(.up), height: rise + drop) } }
        override func draw(withFrame frame: NSRect, in view: NSView?) {
            let box = frame.insetBy(dx: 1, dy: 0.5), shape = NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2)
            color.withAlphaComponent(0.17).setFill()
            shape.fill()
            let line = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: box.height / 2 - 0.5, yRadius: box.height / 2 - 0.5)
            color.withAlphaComponent(0.45).setStroke()
            line.stroke()
            var x = frame.minX + Self.edge
            if let symbol {
                symbol.draw(in: NSRect(x: x, y: frame.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                x += icon
            }
            let size = name.size()
            name.draw(at: NSPoint(x: x, y: frame.midY - size.height / 2))
        }
    }
}
