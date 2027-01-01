import AppKit
import SwiftUI

/// What stands in a chat, before anything of it is drawn. A block whose spec is still the same is not made again.
struct Spec {
    enum What: Equatable {
        case words(Markdown.Block), quote([Markdown.Block]), bubble([Markdown.Passage])
        case letter(Sender, [Markdown.Passage], open: Bool), event(Sender)
        case sent([ChatPart]), picture(ChatPart, most: CGFloat), page(ChatPart, whole: Bool)
        case line(LineBlock.Line), printout(StepDetail), small(String, failed: Bool), error(String), spinner
        case thinking, skeleton, hint, ask(Ask)
    }
    var key: String
    var gap: CGFloat = 13, inset: CGFloat = 0
    var faint = false
    /// The lines whose contents end with it.
    var closes: [String] = []
    var what: What
}

/// Turns what bb tells about a chat into what is seen of it.
@MainActor
struct Reader {
    /// The steps, groups and letters that are unfolded.
    var open: Set<String> = []
    var details: [String: StepDetail] = [:], failures: [String: String] = [:]

    func read(_ item: ChatItem, inset: CGFloat = 0, faint: Bool = false) -> [Spec] {
        switch item.role {
        case .user:
            let sent = item.parts.filter { $0.kind == .image || $0.kind == .file }
            var specs: [Spec] = sent.isEmpty ? [] : [Spec(key: item.id + " sent", inset: inset, what: .sent(sent))]
            let text = item.parts.last { $0.kind == .text }?.text
            if let from = item.from {
                if let text, !text.isEmpty { specs.append(Spec(key: item.id, inset: inset, what: .letter(from, Markdown.parsed(.init(text: text, typed: false)), open: open.contains(item.id)))) } else {
                    specs.append(Spec(key: item.id, inset: inset, what: .event(from)))
                }
            } else if let text { specs.append(Spec(key: item.id, inset: inset, what: .bubble(Markdown.parsed(.init(text: text, typed: true))))) }
            return specs
        case .assistant: return read(item.parts, item.id, inset: inset, gap: 13, most: MediaStore.room.height)
        case .error: return [Spec(key: item.id, inset: inset, what: .error(item.text))]
        case .work:
            guard !item.text.isEmpty else { return steps(item.steps, inset: inset, gap: 13) }
            let open = open.contains(item.id)
            let line = LineBlock.Line(key: item.id, verb: item.text, note: item.note, group: true, pending: item.pending, opens: true, open: open)
            var specs = [Spec(key: item.id, inset: inset, what: .line(line))]
            if open { specs += steps(item.steps, inset: inset, gap: 7) }
            specs[specs.count - 1].closes.append(item.id)
            return specs
        }
    }
    /// What an agent asks. A short plan is read in the chat, right above the buttons.
    func read(_ ask: Ask) -> [Spec] {
        let key = "ask " + ask.id, plan = ask.kind == .plan && !ask.long ? ask.plan : ""
        return read([ChatPart(plan)], key + " plan", inset: 0, gap: 13, most: 300) + [Spec(key: key, what: .ask(ask))]
    }
    /// A file. Its blocks are known by what is written in them: when it changes, those that nobody has touched stay.
    func sheet(_ item: ChatItem) -> [Spec] {
        if item.parts.count == 1, item.parts[0].isWeb { return [Spec(key: item.id, what: .page(item.parts[0], whole: true))] }
        var specs = read(item), count: [Int: Int] = [:]
        for at in specs.indices {
            var name = 0
            switch specs[at].what {
            case .words(let block):
                specs[at].what = .words(Markdown.sheet(block))
                if block.kind == .heading { specs[at].gap = block.level < 3 ? 18 : 13 }
                // Code that is all of a file, whatever is in it.
                if block.kind != .code || specs.count > 2 { name = block.words.hashValue }
            case .quote(let blocks):
                specs[at].what = .quote(blocks.map(Markdown.sheet))
                name = blocks.map(\.words).hashValue
            case .picture(let part, _): name = (part.path ?? "").hashValue
            default: break
            }
            count[name, default: 0] += 1
            specs[at].key = "\(name) \(count[name]!)"
        }
        return specs
    }
    private func read(_ parts: [ChatPart], _ key: String, inset: CGFloat, gap: CGFloat, most: CGFloat, faint: Bool = false) -> [Spec] {
        var specs: [Spec] = []
        for (at, part) in parts.enumerated() {
            let key = "\(key) \(at)", gap = at == 0 ? gap : faint ? 13 : 10
            switch part.kind {
            case .image: specs.append(Spec(key: key, gap: gap, inset: inset, what: .picture(part, most: most)))
            case .page: specs.append(Spec(key: key, gap: gap, inset: inset, what: .page(part, whole: false)))
            case .file: specs.append(Spec(key: key, gap: gap, inset: inset, what: .sent([part])))
            case .text:
                var first = true
                for (row, passage) in Markdown.parsed(.init(text: part.text ?? "", typed: false)).enumerated() {
                    if passage.quoted { specs.append(Spec(key: "\(key) \(row)", gap: first ? gap : 8, inset: inset, faint: faint, what: .quote(passage.blocks))); first = false; continue }
                    for (place, block) in passage.blocks.enumerated() {
                        specs.append(Spec(key: "\(key) \(row) \(place)", gap: first ? gap : 8, inset: inset, faint: faint, what: .words(block)))
                        first = false
                    }
                }
            }
        }
        return specs
    }
    private func steps(_ steps: [Step], inset: CGFloat, gap: CGFloat) -> [Spec] {
        steps.enumerated().flatMap { at, step -> [Spec] in
            let open = step.more != nil && open.contains(step.id), inside = inset + (step.icon.isEmpty ? 0 : 21)
            let line = LineBlock.Line(key: step.id, icon: step.icon, verb: step.verb, subject: step.subject, note: step.note, pending: step.pending, opens: step.more != nil, open: open)
            var specs = [Spec(key: step.id, gap: at == 0 ? gap : 7, inset: inset, what: .line(line))]
            guard open else { return specs }
            func add(_ name: String, _ what: Spec.What) { specs.append(Spec(key: step.id + " " + name, gap: specs.count == 1 ? 7 : 13, inset: inside, what: what)) }
            func closed() -> [Spec] { specs[specs.count - 1].closes.append(step.id); return specs }
            guard let detail = details[step.id] else {
                if let failure = failures[step.id] { add("failure", .small(failure, failed: true)) } else { add("wait", .spinner) }
                return closed()
            }
            if detail.printed { add("print", .printout(StepDetail(command: detail.command, input: detail.input, output: detail.output, diff: detail.diff, parts: [], items: []))) }
            specs += read(detail.parts, step.id + " part", inset: inside, gap: specs.count == 1 ? 7 : 13, most: 300, faint: true)
            for item in detail.items {
                var more = read(item, inset: inside)
                if specs.count == 1, !more.isEmpty { more[0].gap = 7 }
                specs += more
            }
            if detail.isEmpty { add("empty", .small(step.pending ? "Nothing yet" : "Nothing here", failed: false)) }
            return closed()
        }
    }

    // MARK: Blocks

    static func make(_ what: Spec.What, _ key: String, on shelf: Shelf) -> Block {
        switch what {
        case .words(let block): return words(block, Paint.text)
        case .quote(let blocks): return StackBlock(blocks.map { words($0, Paint.soft) }, .init(lead: 11, bar: true))
        case .bubble(let passages): return StackBlock(all(passages, Paint.text), .init(side: 13, edge: 9, most: 440, hugs: true, right: true, fill: Paint.hover, corner: 16))
        case .event(let sender): return SenderBlock(sender, on: shelf)
        case .letter(let sender, let passages, let open): return LetterBlock(sender, passages, open: open, key, on: shelf)
        case .sent(let parts): return SentBlock(parts, on: shelf)
        case .picture(let part, let most): return PictureBlock(part, most: most, on: shelf)
        case .page(let part, let whole): return HostBlock(InlinePage(part: part, thread: shelf.thread, whole: whole), fills: whole, on: shelf)
        case .line(let line): return LineBlock(line, on: shelf)
        case .printout(let detail): return HostBlock(Printout(detail: detail), on: shelf)
        case .small(let text, let failed): return TextBlock(Paint.words(text, .systemFont(ofSize: 12), failed ? Paint.status(.failed) : Paint.faint))
        case .error(let text): return ErrorBlock(text)
        case .spinner: return SpinBlock()
        case .thinking: return HostBlock(Thinking(), fixed: 15, on: shelf)
        case .skeleton: return HostBlock(Skeleton(), fixed: 85, on: shelf)
        case .hint: return TextBlock(Paint.words("Ask anything on the side. This chat knows the thread it came from, and nothing said here goes back there.", .systemFont(ofSize: 12.5), Paint.faint))
        case .ask(let ask): return HostBlock(AskCard(ask: ask, thread: shelf.thread), on: shelf)
        }
    }
    /// Some blocks go on living while what they show changes.
    static func change(_ block: Block, to what: Spec.What, on shelf: Shelf) -> Bool {
        switch (block, what) {
        case (let block as LineBlock, .line(let line)): block.take(line)
        case (let block as HostBlock, .ask(let ask)): block.take(AskCard(ask: ask, thread: shelf.thread))
        case (let block as HostBlock, .printout(let detail)): block.take(Printout(detail: detail))
        case (let block as CodeBlock, .words(let code)) where code.kind == .code && code.depth == 0: block.take(Self.code(code, Paint.text))
        case (let block as LetterBlock, .letter(let sender, let passages, let open)): return block.take(sender, passages, open)
        default: return false
        }
        return true
    }
    static func all(_ passages: [Markdown.Passage], _ ink: CGColor) -> [Block] {
        passages.flatMap { passage in passage.quoted ? [StackBlock(passage.blocks.map { words($0, Paint.soft) }, .init(lead: 11, hugs: true, bar: true))] : passage.blocks.map { words($0, ink) } }
    }
    private static func code(_ block: Markdown.Block, _ ink: CGColor) -> NSAttributedString {
        let text = Paint.words(String(block.text.characters).trimmingCharacters(in: .newlines), .monospacedSystemFont(ofSize: 11.5, weight: .regular), block.diff ? Paint.soft : ink)
        guard block.diff else { return text }
        let all = NSMutableAttributedString(attributedString: text), words = text.string as NSString
        words.enumerateSubstrings(in: NSRange(location: 0, length: words.length), options: .byLines) { line, range, _, _ in
            let ink: CGColor? = switch line?.first {
            case "+": Paint.status(.done)
            case "-": Paint.status(.failed)
            case "@", "⋯": Paint.faint
            default: nil
            }
            if let ink { all.addAttribute(.ink, value: ink, range: range) }
        }
        return all
    }
    fileprivate static func words(_ block: Markdown.Block, _ ink: CGColor) -> Block {
        switch block.kind {
        case .rule: return RuleBlock()
        case .table: return TableBlock(block.rows, least: block.least, headed: block.headed, ink)
        case .code:
            let code = CodeBlock(code(block, ink))
            return block.depth > 0 ? StackBlock([code], .init(lead: CGFloat(block.depth) * 15)) : code
        case .heading, .text:
            let heading = block.kind == .heading
            let text = Paint.words(block.text, size: !heading ? 13 : !block.large || block.level > 2 ? 14.5 : block.level == 1 ? 19 : 16.5, weight: heading ? .semibold : .regular, ink)
            // Boxes to tick are equally wide only in this font.
            let sign = block.marker.map { Paint.words($0, ["☐", "☑"].contains($0) ? NSFont(name: "AppleSymbols", size: 15) ?? .systemFont(ofSize: 13) : .monospacedDigitSystemFont(ofSize: 13, weight: .regular), Paint.faint) }
            return TextBlock(text, sign: sign, depth: block.depth, top: heading ? 3 : 0)
        }
    }
}

/// What another thread has written, below its name.
final class LetterBlock: Block {
    private static let limit: CGFloat = 150
    private let sender: Sender, passages: [Markdown.Passage], stack: StackBlock, body: StackBlock, key: String
    private var open: Bool, foot: MoreBlock?
    private weak var shelf: Shelf?
    init(_ sender: Sender, _ passages: [Markdown.Passage], open: Bool, _ key: String, on shelf: Shelf) {
        (self.sender, self.passages, self.open, self.key, self.shelf) = (sender, passages, open, key, shelf)
        body = StackBlock(Reader.all(passages, Paint.white(0.86)), .init(hugs: true, cut: open ? nil : Self.limit))
        stack = StackBlock([SenderBlock(sender, on: shelf), body], .init(gap: 6, side: 13, edge: 10, most: 480, hugs: true, fill: Paint.white(0.055), corner: 16))
        super.init()
        root.addSublayer(stack.root)
    }
    func take(_ sender: Sender, _ passages: [Markdown.Passage], _ open: Bool) -> Bool {
        guard sender == self.sender, passages == self.passages else { return false }
        self.open = open
        body.look.cut = open ? nil : Self.limit
        foot?.root.removeFromSuperlayer()
        foot = nil
        return true
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        body.fit(body.width, anew: true)
        stack.fit(width, anew: true)
        stack.root.frame = CGRect(x: 0, y: 0, width: width, height: stack.height)
        // Whether there is more is known only now.
        guard body.hidden || open else { foot?.root.removeFromSuperlayer(); foot = nil; return stack.height }
        if foot == nil, let shelf {
            let next = MoreBlock(open ? "Show less" : "Show more", key, on: shelf)
            root.addSublayer(next.root)
            foot = next
        }
        foot?.fit(width)
        foot?.root.frame = CGRect(x: 13, y: stack.height + 5, width: width - 13, height: 15)
        return stack.height + 20
    }
    override var used: CGFloat { stack.used }
    override func look(at part: ClosedRange<CGFloat>) { stack.look(at: part) }
    override var leaves: [Leaf] { stack.leaves }
    override func mark(_ leaf: Int, _ range: Range<Int>?) { stack.mark(leaf, range) }
    override func point(at place: CGPoint?) {
        stack.point(at: place.flatMap { $0.y < stack.height ? $0 : nil })
        foot?.point(at: place.flatMap { $0.y > stack.height ? CGPoint(x: $0.x - 13, y: 0) : nil })
    }
    override func press(at place: CGPoint) -> (() -> Void)? {
        place.y > stack.height ? foot?.press(at: CGPoint(x: place.x - 13, y: 0)) : stack.press(at: place)
    }
    override func hint(at place: CGPoint) -> String? { place.y < stack.height ? stack.hint(at: place) : nil }
    override func slide(by way: CGFloat, at place: CGPoint) -> Bool { place.y < stack.height && stack.slide(by: way, at: place) }
    override func turn(near: Bool) { super.turn(near: near); stack.turn(near: near) }
}

final class ErrorBlock: Block {
    private let icon = GlyphLayer(), tint = PlainLayer(), layer: WordsLayer
    init(_ text: String) {
        layer = WordsLayer(Words(Paint.words(text, .systemFont(ofSize: 12.5), Paint.status(.failed))))
        super.init()
        icon.show("exclamationmark.triangle.fill", 12.5)
        icon.anchorPoint = .zero
        tint.backgroundColor = Paint.status(.failed)
        tint.bounds.size = icon.bounds.size
        tint.mask = icon
        root.addSublayer(tint)
        root.addSublayer(layer)
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        tint.position = CGPoint(x: 0, y: max(0, (15 - icon.bounds.height) / 2))
        layer.position = CGPoint(x: 21, y: 0)
        return layer.fit(width - 21)
    }
    override var leaves: [Leaf] { [Leaf(words: layer.words, at: CGPoint(x: 21, y: 0), joint: "\n\n")] }
    override func mark(_ leaf: Int, _ range: Range<Int>?) { layer.mark(range) }
    override func look(at part: ClosedRange<CGFloat>) { layer.look(at: part) }
}

final class SpinBlock: Block {
    private let spinner = SpinLayer(11)
    init() { super.init(); root.addSublayer(spinner) }
    override func measure(_ width: CGFloat) -> CGFloat { spinner.position = CGPoint(x: 7, y: 9); return 17 }
}
