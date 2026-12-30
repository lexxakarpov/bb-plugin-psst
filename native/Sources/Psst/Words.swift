import AppKit
import CoreText
import SwiftUI

extension NSAttributedString.Key {
    static let ink = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
}

/// The colours of `Ink` for what is drawn without SwiftUI.
enum Paint {
    static let text = white(0.94), soft = white(0.70), faint = white(0.48), fill = white(0.08), hover = white(0.13), line = white(0.09)
    static let thread = NSColor(Ink.thread).cgColor
    static func white(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }
    @MainActor static func status(_ status: ThreadStatus) -> CGColor { NSColor(Ink.status(status)).cgColor }

    static func words(_ text: String, _ font: NSFont, _ ink: CGColor) -> NSAttributedString { NSAttributedString(string: text, attributes: [.font: font, .ink: ink]) }

    /// What Foundation has read from Markdown, in the fonts SwiftUI would take for it.
    static func words(_ text: AttributedString, size: CGFloat, weight: NSFont.Weight = .regular, _ ink: CGColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in text.runs {
            let kind = run.inlinePresentationIntent ?? []
            let weight = kind.contains(.stronglyEmphasized) && weight == .regular ? .bold : weight
            var font = kind.contains(.code) ? NSFont.monospacedSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
            if kind.contains(.emphasized) { font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic)), size: size) ?? font }
            var look: [NSAttributedString.Key: Any] = [.font: font, .ink: ink]
            if let link = run.link {
                look[.link] = link
                if link.scheme == Markdown.threadScheme { look[.ink] = thread } else { look[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            }
            if kind.contains(.strikethrough) { look[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: String(text[run.range].characters), attributes: look))
        }
        return result
    }
}

/// A paragraph that knows where its lines end. The letters are shaped once; another width only moves the ends of the
/// lines, and that takes microseconds.
@MainActor
final class Words {
    let text: NSAttributedString
    /// How far apart the lines are, and how far below its top a line stands. The same numbers as in SwiftUI.
    let line: CGFloat, base: CGFloat
    private let setter: CTTypesetter
    /// Where the lines end that the text itself ends.
    private let stops: [Int]
    private(set) var ends: [Int] = []
    private var cut: [CTLine]?

    init(_ text: NSAttributedString) {
        self.text = text
        let font = text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil, look = font ?? .systemFont(ofSize: 13)
        base = look.ascender.rounded()
        line = base + (-look.descender).rounded(.up)
        setter = CTTypesetterCreateWithAttributedString(text)
        let whole = text.string as NSString
        var stops: [Int] = [], at = 0
        while at < whole.length {
            let next = whole.rangeOfCharacter(from: .newlines, range: NSRange(location: at, length: whole.length - at))
            at = next.location == NSNotFound ? whole.length : NSMaxRange(next)
            stops.append(at)
        }
        self.stops = stops.isEmpty ? [0] : stops
    }
    var height: CGFloat { CGFloat(ends.count) * line }

    /// How wide it is if no line is broken.
    private(set) lazy var natural: CGFloat = {
        var at = 0, widest: CGFloat = 0
        for stop in stops {
            widest = max(widest, Self.width(CTTypesetterCreateLine(setter, CFRange(location: at, length: stop - at))))
            at = stop
        }
        return widest.rounded(.up)
    }()

    /// Returns whether a line has changed.
    @discardableResult
    func wrap(_ width: CGFloat) -> Bool {
        var next = stops
        if natural > width {
            next = []
            var at = 0, stop = 0, piece: (setter: CTTypesetter, from: Int, end: Int)?
            while at < text.length {
                // For each line the system reads a paragraph up to its end. One that is as long as a book is given to it in
                // pieces, or it would take seconds.
                if stops[stop] - at > 4000 {
                    if at + 2000 > piece?.end ?? 0 {
                        let range = NSRange(location: at, length: min(4000, stops[stop] - at))
                        piece = (CTTypesetterCreateWithAttributedString(text.attributedSubstring(from: range)), at, NSMaxRange(range))
                    }
                    // In a piece some emoji are narrower than in the whole, so the line is measured before it is taken.
                    var room = max(8, width), count: Int
                    repeat {
                        count = max(1, CTTypesetterSuggestLineBreak(piece!.setter, at - piece!.from, Double(room)))
                        room *= 0.8
                    } while count > 1 && Self.width(CTTypesetterCreateLine(setter, CFRange(location: at, length: count))) > max(8, width)
                    at += count
                } else { at += max(1, CTTypesetterSuggestLineBreak(setter, at, Double(max(8, width)))) }
                next.append(at)
                while stop < stops.count - 1, stops[stop] <= at { stop += 1 }
            }
        }
        guard next != ends else { return false }
        (ends, cut) = (next, nil)
        return true
    }
    var lines: [CTLine] {
        if let cut { return cut }
        var at = 0
        let lines = ends.map { end in
            defer { at = end }
            return CTTypesetterCreateLine(setter, CFRange(location: at, length: end - at))
        }
        cut = lines
        return lines
    }
    /// How wide the longest line is.
    var widest: CGFloat { ends == stops ? natural : (lines.map(Self.width).max() ?? 0).rounded(.up) }
    private static func width(_ line: CTLine) -> CGFloat { CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line) }

    /// Draws some of the lines. The first of them has its top at `top`; y goes down.
    func draw(_ some: Range<Int>, in context: CGContext, top: CGFloat) {
        let lines = lines
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for at in some.clamped(to: 0..<lines.count) {
            let y = top + CGFloat(at - some.lowerBound) * line + base
            context.textPosition = CGPoint(x: 0, y: y)
            CTLineDraw(lines[at], context)
            guard struck else { continue }
            for run in CTLineGetGlyphRuns(lines[at]) as! [CTRun] {
                let look = CTRunGetAttributes(run) as! [NSAttributedString.Key: Any]
                guard look[.strikethroughStyle] != nil, let font = look[.font] as? NSFont else { continue }
                var place = CGPoint.zero
                CTRunGetPositions(run, CFRange(location: 0, length: 1), &place)
                context.setFillColor(look[.ink] as! CGColor)
                context.fill(CGRect(x: place.x, y: y - font.xHeight / 2 - 0.5, width: CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil), height: 1))
            }
        }
    }
    /// Core Text draws no such line.
    private lazy var struck: Bool = {
        var found = false
        text.enumerateAttribute(.strikethroughStyle, in: NSRange(location: 0, length: text.length)) { value, _, _ in if value != nil { found = true } }
        return found
    }()

    // MARK: Places in it

    /// The place between two letters that is nearest.
    func index(at point: CGPoint) -> Int {
        guard !ends.isEmpty else { return 0 }
        let row = min(ends.count - 1, max(0, Int((point.y / line).rounded(.down))))
        if point.y < 0 { return 0 }
        if point.y > height { return text.length }
        let start = row == 0 ? 0 : ends[row - 1], at = CTLineGetStringIndexForPosition(lines[row], CGPoint(x: point.x, y: 0))
        // Behind the last letter of a line, not in front of the first one of the next.
        let last = row == ends.count - 1 ? ends[row] : max(start, ends[row] - 1)
        return min(last, max(start, at == kCFNotFound ? start : at))
    }
    /// The letter that is there.
    func letter(at point: CGPoint) -> Int? {
        let row = Int((point.y / line).rounded(.down))
        guard ends.indices.contains(row), point.x >= 0, point.x <= Self.width(lines[row]) else { return nil }
        let at = index(at: point)
        let x = CTLineGetOffsetForStringIndex(lines[row], at, nil)
        return x > point.x ? max(row == 0 ? 0 : ends[row - 1], at - 1) : min(at, text.length - 1)
    }
    func link(at point: CGPoint) -> URL? { letter(at: point).flatMap { $0 >= 0 ? text.attribute(.link, at: $0, effectiveRange: nil) as? URL : nil } }
    /// One line of the text itself, however it is broken here. The first one is 1.
    func row(_ line: Int) -> Range<Int>? {
        guard stops.indices.contains(line - 1) else { return nil }
        let from = line == 1 ? 0 : stops[line - 2], whole = (text.string as NSString).substring(with: NSRange(from..<stops[line - 1]))
        return from..<from + (whole.trimmingCharacters(in: .newlines) as NSString).length
    }
    func word(at index: Int) -> Range<Int> {
        guard text.length > 0 else { return 0..<0 }
        return Range(text.doubleClick(at: min(index, text.length - 1))) ?? 0..<0
    }
    func areas(of range: Range<Int>) -> [CGRect] {
        guard !range.isEmpty else { return [] }
        var start = 0
        return ends.enumerated().compactMap { row, end in
            defer { start = end }
            let part = range.clamped(to: start..<end)
            guard !part.isEmpty else { return nil }
            let from = CTLineGetOffsetForStringIndex(lines[row], part.lowerBound, nil)
            let to = part.upperBound == end ? Self.width(lines[row]) : CTLineGetOffsetForStringIndex(lines[row], part.upperBound, nil)
            return CGRect(x: from, y: CGFloat(row) * line, width: max(to - from, 3), height: line)
        }
    }
}

/// Shows words. It is drawn only when a line has changed, and only as much of a long text as is near the window.
@MainActor
final class WordsLayer: CALayer {
    let words: Words
    private var strips: [Strip] = []
    private var marks: CAShapeLayer?
    /// What is near the window, in the layer's own points. A long text is not drawn before that is known.
    private var seen = CGFloat.infinity...CGFloat.infinity
    /// Taller than this, it is told what of it is near the window.
    static let long: CGFloat = 1200
    /// How many lines are drawn as one picture.
    private static let share = 40
    /// Letters may stick out of their line a little.
    private static let bleed: CGFloat = 3

    @MainActor
    private final class Strip: CALayer {
        var words: Words?, rows = 0..<0
        override func draw(in context: CGContext) {
            MainActor.assumeIsolated {
                context.setAllowsFontSmoothing(true)
                context.setShouldSmoothFonts(false)
                if !contentsAreFlipped() { context.translateBy(x: 0, y: bounds.height); context.scaleBy(x: 1, y: -1) }
                context.translateBy(x: WordsLayer.bleed, y: WordsLayer.bleed)
                words?.draw(rows, in: context, top: 0)
            }
        }
        override func action(forKey event: String) -> (any CAAction)? { nil }
    }

    init(_ words: Words) {
        self.words = words
        super.init()
        anchorPoint = .zero
    }
    override init(layer: Any) { words = (layer as! WordsLayer).words; super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }
    override func action(forKey event: String) -> (any CAAction)? { nil }

    /// Breaks the lines for this width. Returns the height.
    func fit(_ width: CGFloat) -> CGFloat {
        if words.wrap(width) || strips.isEmpty { rebuild() }
        return words.height
    }
    private func rebuild() {
        let count = (words.ends.count + Self.share - 1) / Self.share
        while strips.count > count { strips.removeLast().removeFromSuperlayer() }
        while strips.count < count {
            let strip = Strip()
            strip.words = words
            strip.contentsScale = Self.scale
            strip.contentsFormat = .RGBA8Uint
            strip.anchorPoint = .zero
            addSublayer(strip)
            strips.append(strip)
        }
        let width = words.widest + 2 * Self.bleed
        for (at, strip) in strips.enumerated() {
            strip.rows = at * Self.share..<min(words.ends.count, (at + 1) * Self.share)
            strip.bounds.size = CGSize(width: width, height: CGFloat(strip.rows.count) * words.line + 2 * Self.bleed)
            strip.position = CGPoint(x: -Self.bleed, y: CGFloat(strip.rows.lowerBound) * words.line - Self.bleed)
            strip.contents = nil
            show(strip)
        }
        if marked != nil { mark(marked) }
    }
    private func show(_ strip: Strip) {
        let near = strips.count == 1 || words.height <= Self.long || strip.position.y < seen.upperBound && strip.position.y + strip.bounds.height > seen.lowerBound
        if near { if strip.contents == nil { strip.setNeedsDisplay() } } else if strip.contents != nil { strip.contents = nil }
    }
    func look(at part: ClosedRange<CGFloat>) {
        seen = part
        if strips.count > 1 { strips.forEach(show) }
    }

    private var marked: Range<Int>?
    /// Puts a light behind a part of it.
    func mark(_ range: Range<Int>?) {
        marked = range.flatMap { $0.isEmpty ? nil : $0 }
        guard let marked else { marks?.removeFromSuperlayer(); return marks = nil }
        let light = marks ?? CAShapeLayer()
        if marks == nil {
            light.fillColor = Paint.white(0.2)
            light.actions = ["path": NSNull()]
            insertSublayer(light, at: 0)
            marks = light
        }
        let path = CGMutablePath()
        for area in words.areas(of: marked) { path.addRect(area) }
        light.path = path
    }

    nonisolated(unsafe) static var scale: CGFloat = 2
}

/// One line that ends in “…” when there is no room for it.
@MainActor
final class LabelLayer: CALayer {
    private var line: CTLine?, natural: CGFloat = 0, shown: CTLine?
    /// How far below its top it stands.
    private(set) var base: CGFloat = 0
    private(set) var height: CGFloat = 0
    private(set) var text: NSAttributedString?
    private var room: CGFloat = -1

    override init() { super.init(); setUp() }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }
    private func setUp() { (contentsScale, contentsFormat, anchorPoint, needsDisplayOnBoundsChange) = (WordsLayer.scale, .RGBA8Uint, .zero, false) }
    override func action(forKey event: String) -> (any CAAction)? { nil }

    /// Its full width.
    var width: CGFloat { natural.rounded(.up) }

    func write(_ next: NSAttributedString) {
        guard next != text else { return }
        // Only the colour is new, and nobody will place it again for that.
        let stays = next.string == text?.string ? room : -1
        text = next
        let line = CTLineCreateWithAttributedString(next), font = next.length > 0 ? next.attribute(.font, at: 0, effectiveRange: nil) as! NSFont : .systemFont(ofSize: 13)
        (self.line, shown, room) = (line, nil, -1)
        natural = CTLineGetTypographicBounds(line, nil, nil, nil)
        base = font.ascender.rounded()
        height = base + (-font.descender).rounded(.up)
        if stays >= 0 { fit(stays) }
    }
    /// Its top left corner, and how much room there is.
    func place(_ point: CGPoint, room next: CGFloat = .infinity) {
        fit(next)
        position = CGPoint(x: point.x - 2, y: point.y - 1)
    }
    private func fit(_ next: CGFloat) {
        guard let line, let text else { return }
        let next = max(0, min(next, width))
        if next != room {
            let whole = next >= natural.rounded(.down), was = room
            room = next
            if whole { if shown == nil || was < natural.rounded(.down) { shown = line; setNeedsDisplay() } } else {
                let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: text.attributes(at: 0, effectiveRange: nil)))
                shown = CTLineCreateTruncatedLine(line, Double(next), .end, dots)
                setNeedsDisplay()
            }
            bounds.size = CGSize(width: next + 4, height: height + 2)
        }
    }
    override func draw(in context: CGContext) {
        MainActor.assumeIsolated {
            guard let shown else { return }
            context.setAllowsFontSmoothing(true)
            context.setShouldSmoothFonts(false)
            if !contentsAreFlipped() { context.translateBy(x: 0, y: bounds.height); context.scaleBy(x: 1, y: -1) }
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: 2, y: 1 + base)
            CTLineDraw(shown, context)
        }
    }
}

/// A symbol of the system as a white picture. Its strength comes from the layer that shows it.
@MainActor
enum Glyph {
    private static var made: [String: (image: CGImage, size: CGSize)] = [:]
    static func picture(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> (image: CGImage, size: CGSize)? {
        let key = "\(name) \(size) \(weight.rawValue)"
        if let ready = made[key] { return ready }
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [.white]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return nil }
        let scale = WordsLayer.scale, room = CGSize(width: symbol.size.width.rounded(.up), height: symbol.size.height.rounded(.up))
        guard let context = CGContext(data: nil, width: Int(room.width * scale), height: Int(room.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        symbol.draw(in: CGRect(x: (room.width - symbol.size.width) / 2, y: (room.height - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height))
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { return nil }
        made[key] = (image, room)
        return (image, room)
    }
}

@MainActor
final class GlyphLayer: CALayer {
    private var symbol = ""
    override init() { super.init(); contentsScale = WordsLayer.scale }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }
    override func action(forKey event: String) -> (any CAAction)? { nil }
    func show(_ next: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) {
        guard next != symbol, let picture = Glyph.picture(next, size, weight) else { return }
        symbol = next
        contents = picture.image
        bounds.size = picture.size
    }
}
