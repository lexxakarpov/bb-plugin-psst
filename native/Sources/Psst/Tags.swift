import AppKit

/// An “@” somebody has just typed, and what followed it so far.
struct TagSearch {
    let at: Int, query: String
    /// Where the “@” is in the window.
    let place: @MainActor () -> CGRect?
    /// Puts a tag there instead.
    let take: @MainActor (Tagged) -> Void
}
/// What an “@” may mean.
enum Tagged: Identifiable, Equatable {
    case thread(ThreadInfo), project(Project)
    var id: String { switch self { case .thread(let thread): thread.id; case .project(let project): project.id } }
    var name: String { switch self { case .thread(let thread): thread.title; case .project(let project): project.name } }
    var source: String { switch self { case .thread: "@thread:" + id; case .project: "@project:" + id } }
}

/// Threads and projects named in a message. bb writes `@thread:thr_…` and `@project:proj_…`, and so does the text the
/// island keeps. In a field the tag is one piece that bears the name.
@MainActor
enum Tags {
    private static let pattern = try! NSRegularExpression(pattern: #"(?<![\w/@:])@(thread:(?=thr_)|project:(?=proj_))(\w+)(?:#msg=\d+)?"#)
    private static func matches(in text: String) -> [NSTextCheckingResult] {
        guard text.contains("@thread:") || text.contains("@project:") else { return [] }
        return pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }
    /// The projects named in a text, the first one first.
    static func projects(in text: String) -> [String] {
        matches(in: text).compactMap { (text as NSString).substring(with: $0.range(at: 1)) == "project:" ? (text as NSString).substring(with: $0.range(at: 2)) : nil }
    }

    static func look(_ size: CGFloat) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.white.withAlphaComponent(0.94)]
    }

    /// What has no name, because it is gone, stays as it is written.
    private static func replaced(_ text: String, in result: NSMutableAttributedString, titleOf: (String) -> String?, by piece: (_ source: String, _ title: String) -> NSAttributedString) {
        let whole = text as NSString
        for match in matches(in: text).reversed() {
            guard let title = titleOf(whole.substring(with: match.range(at: 2))) else { continue }
            result.replaceCharacters(in: match.range, with: piece(whole.substring(with: match.range), title))
        }
    }
    static func drawn(_ text: String, _ look: [NSAttributedString.Key: Any], titleOf: (String) -> String?) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: look)
        replaced(text, in: result, titleOf: titleOf) { source, title in
            let piece = NSMutableAttributedString(attachment: Piece(source, title, look[.font] as? NSFont ?? .systemFont(ofSize: 14)))
            piece.addAttributes(look, range: NSRange(location: 0, length: piece.length))
            return piece
        }
        return result
    }
    static func plain(_ text: String, titleOf: (String) -> String?) -> String {
        let result = NSMutableAttributedString(string: text)
        replaced(text, in: result, titleOf: titleOf) { NSAttributedString(string: "@" + $1) }
        return result.string
    }

    static func written(_ text: NSAttributedString) -> String {
        let result = NSMutableString(string: text.string)
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: .reverse) { piece, range, _ in
            if let piece = piece as? Piece { result.replaceCharacters(in: range, with: String(repeating: piece.source, count: range.length)) }
        }
        return result as String
    }

    private final class Piece: NSTextAttachment {
        let source: String
        @MainActor init(_ source: String, _ title: String, _ font: NSFont) {
            self.source = source
            super.init(data: nil, ofType: nil)
            attachmentCell = Cell(title, font, NSColor(source.hasPrefix("@project:") ? Ink.project : Ink.thread))
        }
        required init?(coder: NSCoder) { nil }
    }

    /// Stands on the line of the words around it and makes the line no taller.
    private final class Cell: NSTextAttachmentCell {
        private static let widest: CGFloat = 280
        private let name: NSAttributedString
        /// Above and below the line. The words around it are set in whole points, too.
        private let rise: CGFloat, drop: CGFloat
        init(_ title: String, _ font: NSFont, _ color: NSColor) {
            func drawn(_ name: String) -> NSAttributedString { NSAttributedString(string: "@" + name, attributes: [.font: font, .foregroundColor: color]) }
            var whole = drawn(title), start = title[...]
            while whole.size().width > Self.widest {
                start = start.dropLast()
                whole = drawn(start.trimmingCharacters(in: .whitespaces) + "…")
            }
            name = whole
            (rise, drop) = (font.ascender.rounded(), -font.descender.rounded())
            super.init(textCell: "")
            setAccessibilityLabel("@" + title)
        }
        required init(coder: NSCoder) { fatalError("never archived") }
        nonisolated override func cellSize() -> NSSize { MainActor.assumeIsolated { NSSize(width: name.size().width.rounded(.up), height: rise + drop) } }
        nonisolated override func cellBaselineOffset() -> NSPoint { MainActor.assumeIsolated { NSPoint(x: 0, y: -drop) } }
        override func draw(withFrame frame: NSRect, in view: NSView?) { name.draw(with: NSRect(x: frame.minX, y: frame.maxY - drop, width: frame.width, height: frame.height)) }
        /// A click puts the caret beside it, as beside any letter.
        nonisolated override func wantsToTrackMouse() -> Bool { false }
    }
}
