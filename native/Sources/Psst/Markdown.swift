import PsstCore
import SwiftUI

/// Draws an agent's Markdown. Foundation does the parsing; this lays the parsed blocks out.
struct Markdown: View {
    /// `typed`: written by a person, who breaks a line where it should end.
    struct Source: Hashable { let text: String, typed: Bool }
    static let threadScheme = "psst-thread"
    let source: Source
    init(source: String, typed: Bool = false) { self.source = Source(text: source, typed: typed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.parsed(source).enumerated()), id: \.offset) { _, passage in
                if passage.quoted {
                    VStack(alignment: .leading, spacing: 8) { views(passage.blocks, Ink.soft) }
                        .padding(.leading, 11)
                        .overlay(alignment: .leading) { Capsule().fill(Ink.faint).frame(width: 2.5) }
                } else { views(passage.blocks, Ink.text) }
            }
        }
        // What a person wrote is as wide as its words.
        .frame(maxWidth: source.typed ? nil : .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    enum Kind: Equatable { case text, heading, code, rule, table }
    struct Block: Equatable {
        var id: Int
        var kind: Kind
        /// Of a heading, 1 for the topmost.
        var level = 0
        /// Code that says what has changed.
        var diff = false
        /// It stands in a file, where headings are larger than in a message.
        var large = false
        var text = AttributedString()
        /// List nesting; 0 outside lists. Only the first paragraph of an item carries the marker.
        var depth = 0
        var marker: String?
        var rows: [[AttributedString]] = []
        /// Its first row names the columns. In Markdown those names may be left empty.
        var headed = false
        /// How narrow each column of the table may get.
        var least: [CGFloat] = []
        /// The quote it belongs to, the outermost one.
        var quote: Int?
        /// All that is written in it.
        var words: String { kind == .table ? rows.map { $0.map { String($0.characters) }.joined(separator: "\t") }.joined(separator: "\n") : String(text.characters) }
    }
    /// What a block of a file is known by: only what is written in it.
    @MainActor static func sheet(_ block: Block) -> Block {
        var block = block
        (block.id, block.quote, block.large) = (0, block.quote.map { _ in 0 }, true)
        return block
    }
    /// Blocks in a row that share a quote, or that are in none.
    struct Passage: Equatable { var blocks: [Block]; var quoted: Bool { blocks[0].quote != nil } }

    /// A chat is redrawn on every new step of the agent, and its older messages have not changed. Counted in bytes of text.
    @MainActor private static var cache = Recent<Source, [Passage]>(limit: 4_000_000)
    @MainActor static func parsed(_ source: Source) -> [Passage] {
        if let ready = cache.find(source) { return ready }
        let fresh = passages(source)
        cache.keep(fresh, for: source, cost: source.text.utf8.count)
        return fresh
    }

    @MainActor static func knows(_ source: Source) -> Bool { cache.has(source) }
    /// Reads messages before they are shown, out of the way of what moves.
    @MainActor static func prepare(_ sources: [Source]) async {
        let new = sources.filter { !cache.has($0) }
        for (source, passages) in await Task.detached(priority: .userInitiated, operation: { new.map { ($0, passages($0)) } }).value {
            cache.keep(passages, for: source, cost: source.text.utf8.count)
        }
    }

    static func passages(_ source: Source) -> [Passage] {
        blocks(source).reduce(into: []) { passages, block in
            if let last = passages.last?.blocks.last, last.quote == block.quote { passages[passages.count - 1].blocks.append(block) } else { passages.append(Passage(blocks: [block])) }
        }
    }

    private static func blocks(_ source: Source) -> [Block] {
        guard let parsed = try? AttributedString(markdown: source.text, options: .init(interpretedSyntax: .full)) else {
            return [Block(id: 0, kind: .text, text: AttributedString(source.text))]
        }
        var blocks: [Block] = [], marked = Set<Int>(), cell = 0, line = 0
        for run in parsed.runs {
            // The path from the innermost block outwards: paragraph, list item, list.
            let path = run.presentationIntent?.components ?? []
            var piece = AttributedString(parsed[run.range])
            // Counts the blocks before it. Without that, it is the same text wherever it stands.
            piece.presentationIntent = nil
            if source.typed, run.inlinePresentationIntent?.contains(.softBreak) == true { piece = AttributedString("\n") }
            if let link = run.link {
                if link.scheme == threadScheme { piece.foregroundColor = Ink.thread } else { piece.underlineStyle = .single }
            }
            let quote = path.last { if case .blockQuote = $0.kind { true } else { false } }?.identity
            if let table = path.first(where: { if case .table = $0.kind { true } else { false } }), path.count >= 3 {
                if blocks.last?.id != table.identity { blocks.append(Block(id: table.identity, kind: .table, quote: quote)); (cell, line) = (0, 0) }
                let last = blocks.count - 1
                if path[0].identity == cell, let row = blocks[last].rows.indices.last {
                    blocks[last].rows[row][blocks[last].rows[row].count - 1] += piece
                } else {
                    // Empty cells have no text of their own, so they are skipped by the parser, and so are empty rows.
                    if case .tableCell(let column) = path[0].kind {
                        if path[1].identity != line { blocks[last].rows.append([]); line = path[1].identity }
                        if path[1].kind == .tableHeaderRow { blocks[last].headed = true }
                        let row = blocks[last].rows.count - 1
                        while blocks[last].rows[row].count < column { blocks[last].rows[row].append(AttributedString()) }
                        blocks[last].rows[row].append(piece)
                    }
                    cell = path[0].identity
                }
                continue
            }
            let id = path.first?.identity ?? 0
            if blocks.last?.id == id, blocks.last?.kind != .table { blocks[blocks.count - 1].text += piece; continue }
            var block = Block(id: id, kind: .text, text: piece, quote: quote), ordinal: Int?
            for component in path {
                switch component.kind {
                case .header(let level): (block.kind, block.level) = (.heading, level)
                case .codeBlock(let language): (block.kind, block.diff) = (.code, language == "diff")
                case .thematicBreak: block.kind = .rule
                case .listItem(let number):
                    // The innermost item is the one this paragraph belongs to.
                    if block.depth == 0, marked.insert(component.identity).inserted { block.marker = "•"; ordinal = number }
                    block.depth += 1
                case .orderedList: if let number = ordinal { block.marker = "\(number)."; ordinal = nil }
                case .unorderedList: ordinal = nil
                default: break
                }
            }
            blocks.append(block)
        }
        // A list of things to do.
        for at in blocks.indices where blocks[at].marker != nil && blocks[at].kind == .text {
            let start = String(blocks[at].text.characters.prefix(4)).lowercased()
            guard start == "[ ] " || start == "[x] " else { continue }
            blocks[at].marker = start == "[ ] " ? "☐" : "☑"
            blocks[at].text.characters.removeFirst(4)
        }
        for at in blocks.indices where blocks[at].kind == .table { blocks[at].least = least(blocks[at].rows) }
        return blocks
    }

    /// No word of a table is broken in two, unless it is very long.
    private static func least(_ rows: [[AttributedString]]) -> [CGFloat] {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        return (0..<(rows.map(\.count).max() ?? 0)).map { column in
            // A line may also end behind a dash or a slash.
            let words = rows.compactMap { row in column < row.count ? String(row[column].characters).split { $0.isWhitespace || "-–—/".contains($0) }.max { $0.count < $1.count } : nil }
            return min(140, words.map { NSString(string: $0 + "–").size(withAttributes: [.font: font]).width.rounded(.up) }.max() ?? 0)
        }
    }

    private func views(_ blocks: [Block], _ ink: Color) -> some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in view(block, ink) }
    }
    @ViewBuilder private func view(_ block: Block, _ ink: Color) -> some View {
        switch block.kind {
        case .rule: Divider().overlay(Ink.line)
        case .table: table(block, ink)
        default:
            if block.depth > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(block.marker ?? "").foregroundStyle(Ink.faint).font(.system(size: 13)).monospacedDigit().frame(minWidth: 7, alignment: .leading)
                    content(block, ink)
                }
                .padding(.leading, CGFloat(block.depth - 1) * 15)
            } else { content(block, ink) }
        }
    }

    @ViewBuilder private func content(_ block: Block, _ ink: Color) -> some View {
        switch block.kind {
        case .heading: Text(block.text).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(ink).padding(.top, 3)
        case .code:
            ScrollView(.horizontal, showsIndicators: false) {
                Text(String(block.text.characters).trimmingCharacters(in: .newlines))
                    .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(ink).padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        default: Text(block.text).font(.system(size: 13)).foregroundStyle(ink)
        }
    }

    @ViewBuilder private func table(_ block: Block, _ ink: Color) -> some View {
        let rows = block.rows, columns = block.least.count
        let cells = Columns(words: block.least, headed: block.headed) {
            ForEach(0..<rows.count * columns, id: \.self) { at in
                let row = at / columns, column = at % columns
                Text(column < rows[row].count ? rows[row][column] : AttributedString())
                    .font(.system(size: 12, weight: row == 0 && block.headed ? .semibold : .regular)).foregroundStyle(ink)
            }
            Rectangle().fill(block.headed ? Ink.line : .clear)
        }
        .padding(10)
        // Only a table that cannot be squeezed any further is wider than the chat, and scrolled.
        ViewThatFits(in: .horizontal) {
            cells
            ScrollView(.horizontal, showsIndicators: false) { cells }
        }
        .frame(maxWidth: source.typed ? nil : .infinity, alignment: .leading)
        .background(Ink.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// A table whose columns are as wide as their words while there is room. Then those give way that have more than they
/// need, and their words go on in the next line. The last view is the line under the first row.
private struct Columns: Layout {
    private static let gap: CGFloat = 16, lead: CGFloat = 7
    /// The longest word of each column.
    let words: [CGFloat]
    let headed: Bool
    private var count: Int { words.count }

    struct Plan { var widths: [CGFloat] = [], heights: [CGFloat] = [] }
    /// `narrow`: as narrow as it gets. That is asked for each time to find out whether there is room for it.
    /// `line`: with it, no row but the first needs a second line. A column full of sentences has none.
    struct Cache { var ideal: [CGFloat], line: [CGFloat], room: CGFloat = -1, plan = Plan(), narrow: Plan? = nil }

    func makeCache(subviews: Subviews) -> Cache {
        var ideal = [CGFloat](repeating: 0, count: count), line = ideal
        for at in 0..<subviews.count - 1 {
            let width = subviews[at].sizeThatFits(.unspecified).width.rounded(.up)
            ideal[at % count] = max(ideal[at % count], width)
            if at >= count || !headed { line[at % count] = max(line[at % count], width) }
        }
        return Cache(ideal: ideal, line: line.map { $0 <= 140 ? $0 : 0 })
    }

    private func plan(_ room: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> Plan {
        if let room, cache.room == room { return cache.plan }
        if room == nil, let narrow = cache.narrow { return narrow }
        // Whole sentences need more than their longest word, or they would be read from top to bottom.
        var widths = cache.ideal.indices.map { min(cache.ideal[$0], max(words[$0], min(cache.ideal[$0] / 4, 150))) }
        if let room {
            var left = max(0, room - widths.reduce(Self.gap * CGFloat(count - 1), +))
            // First numbers and names get their one line, then the rest is for the others.
            for wish in [cache.line, cache.ideal] {
                let need = widths.indices.map { max(0, wish[$0] - widths[$0]) }
                // Those that need the least get it, the others share what is left.
                for (served, column) in need.indices.sorted(by: { need[$0] < need[$1] }).enumerated() {
                    let more = min(need[column], (left / CGFloat(count - served)).rounded(.down))
                    widths[column] += more
                    left -= more
                }
            }
        }
        let heights = stride(from: 0, to: subviews.count - 1, by: count).map { row in
            (0..<count).map { subviews[row + $0].sizeThatFits(ProposedViewSize(width: widths[$0], height: nil)).height }.max() ?? 0
        }
        let plan = Plan(widths: widths, heights: heights)
        if let room { (cache.room, cache.plan) = (room, plan) } else { cache.narrow = plan }
        return plan
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let plan = plan(proposal.width, subviews, &cache)
        return CGSize(width: plan.widths.reduce(Self.gap * CGFloat(count - 1), +), height: plan.heights.reduce(Self.lead * CGFloat(plan.heights.count - (headed ? 0 : 1)), +))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let plan = plan(proposal.width, subviews, &cache)
        var y = bounds.minY
        for (row, height) in plan.heights.enumerated() {
            var x = bounds.minX
            for (column, width) in plan.widths.enumerated() {
                subviews[row * count + column].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: height))
                x += width + Self.gap
            }
            y += height + Self.lead
            if row == 0, headed {
                subviews[subviews.count - 1].place(at: CGPoint(x: bounds.minX, y: y - 1), proposal: ProposedViewSize(width: bounds.width, height: 1))
                y += Self.lead
            }
        }
    }
}
