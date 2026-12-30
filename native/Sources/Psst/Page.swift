import AppKit
import PsstCore
import SwiftUI

/// The messages of one chat.
///
/// Everything in it hangs from its end: older messages come above it, a wider window breaks its lines anew, and what is
/// being read stays where it is, because nothing below it has moved. While the window moves, only what is in sight is
/// laid out. The rest follows when nothing moves any more.
///
/// A file is one long message that is read from its beginning.
@MainActor
final class PageView: NSView, Shelf {
    /// Its place among the open chats, and the thread it belongs to.
    let id: String, thread: String, isFile: Bool
    let model: IslandModel, geometry: Geometry
    private let scroll = PageScroll(), doc = PageDocument()
    /// What there is to read, and where the part begins that has blocks. A long history gets them when somebody goes there.
    private var items: [ChatItem] = [], start = 0
    private var chat: Chat?
    private struct Entry { let item: ChatItem?; var blocks: [Block], made: [String: (what: Spec.What, block: Block)], closing: [String: Block] = [:] }
    private var entries: [Entry] = [], foot = Entry(item: nil, blocks: [], made: [:])
    private(set) var blocks: [Block] = []
    private var reader = Reader()
    /// Asked for step by step, and only as long as the step is open.
    private var asking: [String: (step: Step, task: Task<Void, Never>)] = [:]
    /// The end stays in sight, whatever comes. Until the user goes up, or unfolds a step to read it. Never in a file.
    private(set) var following: Bool
    /// How tall all of it is.
    private(set) var total: CGFloat = 0
    /// Another height than a moment ago.
    var onHeight: (() -> Void)?
    private static let edge: CGFloat = 14
    /// Our own hand on the scroller, not the user's.
    private var holding = false
    private var version = 0, reading: Task<Void, Never>?, digging: Task<Void, Never>?
    private let waiting = SpinLayer(12)

    init(_ id: String, model: IslandModel, geometry: Geometry) {
        let owner = Tiles.owner(of: id)
        (self.id, thread, isFile, following) = (id, owner ?? id, owner != nil, owner == nil)
        (self.model, self.geometry) = (model, geometry)
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        scroll.documentView = doc
        addSubview(scroll)
        doc.page = self
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        waiting.opacity = 0
        doc.layer?.addSublayer(waiting)
        let shade = CAGradientLayer()
        shade.colors = [Paint.white(0), Paint.white(1), Paint.white(1), Paint.white(0)]
        scroll.layer?.mask = shade
        self.shade = shade
    }
    required init?(coder: NSCoder) { nil }
    private var shade: CAGradientLayer?
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    // MARK: What is in it

    /// `pull`: how what is there makes room. Nil: at once.
    func show(_ next: Chat?, _ pull: Pull?) {
        guard next != chat || blocks.isEmpty else { return }
        version += 1
        reading?.cancel()
        let sources = (next?.items ?? []).suffix(chat == nil ? 10 : 30).flatMap(Self.sources).filter { !Markdown.knows($0) }
        // The first messages of a chat are read at once: there is nothing to show meanwhile.
        guard chat != nil, !sources.isEmpty else { return put(next, pull) }
        coming = next
        reading = Task { [version] in
            await Markdown.prepare(sources)
            guard !Task.isCancelled, version == self.version else { return }
            put(next, pull)
        }
    }
    private static func sources(_ item: ChatItem) -> [Markdown.Source] { item.parts.compactMap { $0.text.map { Markdown.Source(text: $0, typed: item.role == .user) } } }

    private func put(_ next: Chat?, _ pull: Pull?) {
        let first = chat == nil || isFile && chat?.id != next?.id, old = items, was = !blocks.isEmpty
        if first, isFile, let chat { places[chat.id] = above }
        (chat, coming) = (next, nil)
        items = next?.items ?? []
        if first { following = !isFile } else if let edited, place(of: edited, in: old) != nil, place(of: edited, in: items) == nil {
            // It has been sent anew, and the answer to it is what matters now.
            (following, attending) = (true, false)
        }
        change(first ? nil : pull) {
            if old.isEmpty || first { (entries, start) = ([], items.count) } else if let known = entries.first?.item?.id, let at = items.firstIndex(where: { $0.id == known }) { start = at } else { start = items.count - min(items.count, entries.count) }
            rebuild()
            if entries.isEmpty { reach(screen * 1.3) }
        } then: { arrive() }
        // It takes the place of the bars that stood there while it was read.
        if first, next != nil, was { doc.layer?.opacity = 0; doc.layer?.fade(to: 1, 0.14) }
        if wanted != edited { turn(to: wanted) } else if first { attendAgain() }
        ask()
        lookBack()
    }

    // MARK: A message that is being changed

    /// The number bb knows it by, and what it will be once the messages have come that are being read.
    private var edited: Int?, wanted: Int?, coming: Chat?
    /// It is kept in sight until the user scrolls. `home`: that was the end before, and will be again.
    private var attending = false, home = false
    private var seeking: Task<Void, Never>?
    /// The button is down on this one.
    private var lit: String?
    private func place(of seq: Int, in items: [ChatItem]) -> Int? { items.lastIndex { $0.edit == seq } }

    /// The user changes this message. What came after it will be gone, and stands back. Nil: none.
    func edit(_ seq: Int?) {
        wanted = seq
        // Sent by now, it goes together with what came after it.
        if seq == nil, let edited, let coming, place(of: edited, in: coming.items) == nil { return }
        turn(to: seq)
    }
    private func turn(to seq: Int?) {
        guard seq != edited else { return }
        if edited == nil { home = following }
        edited = seq
        seeking?.cancel()
        tone(0.24)
        if seq != nil {
            (following, attending, revealing) = (false, true, nil)
            attend()
        } else if attending {
            attending = false
            following = home
            change(geometry.still && window != nil ? .small : nil) {}
        }
    }
    /// The chat is shown from its end, but that is not what the user was at.
    private func attendAgain() {
        guard edited != nil else { return }
        (home, following, attending) = (true, false, true)
        attend()
    }
    /// Goes to it, also if it has no blocks yet because it is far above.
    private func attend() {
        guard let edited, let at = place(of: edited, in: items) else { return }
        guard at < start else { return change(geometry.still && window != nil ? .small : nil) {} }
        seeking = Task {
            while let at = place(of: edited, in: items), at < start {
                await Markdown.prepare(items[max(at, start - 20)..<start].flatMap(Self.sources))
                while held != nil { try? await Task.sleep(for: .milliseconds(30)) }
                guard !Task.isCancelled, attending else { return }
                let before = start
                add(screen * 2)
                guard start < before else { return }
                // So that no frame is late.
                try? await Task.sleep(for: .milliseconds(8))
            }
            if !Task.isCancelled, attending { attend() }
        }
    }
    /// Scrolls just enough to have it in sight, or at least its beginning.
    private func stay() {
        guard let edited, let entry = entries.last(where: { $0.item?.edit == edited }), let first = entry.blocks.first, let last = entry.blocks.last else { return }
        let hidden = origin + low - (last.y + lift), room = top(of: first) - Self.edge
        if room < 0 { go(to: origin - room) } else if hidden > 0 { go(to: origin - min(hidden, room)) }
    }
    /// How strong everything is. `time`: 0 for what nobody has seen yet.
    private func tone(_ time: Double) {
        let at = edited.flatMap { place(of: $0, in: items) }
        func paint(_ block: Block, back: Bool) {
            let next = block.tone * (back ? 0.3 : 1)
            if block.root.opacity != next { block.root.fade(to: next, time) }
        }
        for (row, entry) in entries.enumerated() {
            for block in entry.blocks { paint(block, back: at.map { start + row > $0 } ?? false); block.rim(start + row == at || lit != nil && entry.item?.id == lit, time) }
        }
        for block in foot.blocks { paint(block, back: at != nil) }
    }

    /// The message of the user's that a block belongs to.
    func own(_ block: Block) -> ChatItem? { entries.last { $0.item?.own == true && $0.blocks.contains { $0 === block } }?.item }
    func changes(_ item: ChatItem) -> Bool { item.edit != nil && item.edit != edited && chat?.editable == true }
    /// The button is down on it, and soon it is meant.
    func light(_ item: ChatItem, _ on: Bool) {
        lit = nil
        guard changes(item) else { return }
        if on { lit = item.id }
        for block in entries.last(where: { $0.item?.id == item.id })?.blocks ?? [] { block.rim(on, on ? Look.hold : 0.16) }
    }
    func takeBack(_ item: ChatItem) {
        lit = nil
        model.change(item, in: thread)
        if model.edits[thread]?.seq != item.edit { light(item, false) }
    }
    /// The message at this place that can be changed, or that cannot, for a reason worth a word, and where it stands. What is
    /// free below belongs to it, for the word “Edit”.
    func offer(at point: CGPoint) -> (item: ChatItem, block: Block, frame: CGRect)? {
        guard edited == nil else { return nil }
        for entry in entries.reversed() {
            guard let item = entry.item, item.own, changes(item) || item.midway == true && chat?.editable == true, let last = entry.blocks.last, entry.blocks.contains(where: \.near) else { continue }
            let all = entry.blocks.reduce(CGRect.null) { $0.union(extent(of: $1)) }
            guard CGRect(x: all.minX, y: all.minY - PageDocument.under, width: all.width, height: all.height + PageDocument.under).contains(point) else { continue }
            return (item, last, extent(of: last))
        }
        return nil
    }

    // MARK: A file

    private var visit = 0, goal: Sheet.Goal?
    /// How far down the files were read that were left for another one.
    private var places: [String: CGFloat] = [:]
    /// What is hidden above the upper edge.
    private var above: CGFloat { max(0, doc.frame.height - origin - clip.bounds.height) }

    func show(_ sheet: Sheet, _ pull: Pull?) {
        if sheet.visit != visit { (visit, goal) = (sheet.visit, sheet.goal) }
        show(sheet.chat, pull)
        if chat == sheet.chat { now { arrive(); see() } }
    }
    /// Goes where the link has led that opened the file.
    private func arrive() {
        guard let goal, let chat else { return }
        self.goal = nil
        doc.select(nil, nil)
        func bring(_ block: Block, _ y: CGFloat = 0, down: CGFloat) { go(to: block.y + lift + block.height - y + down - clip.bounds.height) }
        /// Lights the words up, a little below the edge: what stands before them matters, too.
        func light(_ block: Block, _ leaf: Int, _ range: Range<Int>) {
            let found = block.leaves[leaf]
            bring(block, found.at.y + (found.words.areas(of: range).first?.minY ?? 0), down: screen * 0.25)
            doc.select(.init(block: block, leaf: leaf, at: range.lowerBound), .init(block: block, leaf: leaf, at: range.upperBound))
        }
        switch goal {
        case .top: break
        case .back: return go(to: doc.frame.height - clip.bounds.height - (places[chat.id] ?? 0))
        case .line(let line):
            // One without a word in it has nothing to light up.
            for near in stride(from: line, to: 0, by: -1) {
                guard let code = blocks.first(where: { $0 is CodeBlock }), let row = code.leaves[0].words.row(near) else { continue }
                if !row.isEmpty { return light(code, 0, row) }
            }
        case .heading(let name):
            func plain(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            let found = entries.flatMap(\.made.values).filter { if case .words(let block) = $0.what { block.kind == .heading && plain(block.words) == plain(name) } else { false } }
            if let first = found.map(\.block).max(by: { $0.y < $1.y }) { return bring(first, down: Self.edge) }
        case .text(let text):
            for block in blocks {
                for (at, leaf) in block.leaves.enumerated() {
                    let found = (leaf.words.text.string as NSString).range(of: text)
                    if found.location != NSNotFound { return light(block, at, found.location..<NSMaxRange(found)) }
                }
            }
        }
        go(to: doc.frame.height)
    }

    /// Makes blocks for what is new, and keeps the others.
    private func rebuild() {
        let old = Dictionary(entries.compactMap { entry in entry.item.map { ($0.id, entry) } }) { first, _ in first }
        entries = items[min(start, items.count)...].map { item in
            guard let entry = old[item.id] else { return make(item, from: nil) }
            return entry.item == item && !changed.contains(item.id) ? entry : make(item, from: entry)
        }
        changed = []
        var specs: [Spec] = []
        if let chat {
            if chat.status == .running, chat.items.last?.pending != true { specs.append(Spec(key: "thinking", what: .thinking)) }
            specs += chat.asks.flatMap(reader.read)
            if chat.items.isEmpty, chat.status != .running, model.info(chat.id)?.side == true { specs.append(Spec(key: "hint", what: .hint)) }
            if isFile, chat.items.allSatisfy(\.parts.isEmpty) { specs.append(Spec(key: "empty", what: .small("This file is empty", failed: false))) }
        } else { specs.append(Spec(key: "skeleton", what: .skeleton)) }
        foot = make(specs, nil, from: foot)
        collect()
    }
    private func collect() {
        for (own, next) in zip(entries, entries.dropFirst() + [foot]) where own.item?.own == true { if let first = next.blocks.first { first.gap = max(first.gap, PageDocument.under) } }
        blocks = entries.flatMap(\.blocks) + foot.blocks
        tone(0)
    }
    /// The items something has been unfolded in.
    private var changed: Set<String> = []

    private func make(_ item: ChatItem, from old: Entry?) -> Entry { make(isFile ? reader.sheet(item) : reader.read(item), item, from: old) }
    private func make(_ specs: [Spec], _ item: ChatItem?, from old: Entry?) -> Entry {
        var entry = Entry(item: item, blocks: [], made: [:])
        for spec in specs {
            let block: Block
            if let known = old?.made[spec.key], known.what == spec.what { block = known.block } else if let known = old?.made[spec.key]?.block, Reader.change(known, to: spec.what, on: self) {
                block = known
                if block.width > 0 { block.fit(block.width, anew: true) }
            } else {
                block = Reader.make(spec.what, spec.key, on: self)
                if spec.faint { block.tone = 0.75 }
            }
            (block.gap, block.inset) = (spec.gap, spec.inset)
            entry.made[spec.key] = (spec.what, block)
            for key in spec.closes { entry.closing[key] = block }
            entry.blocks.append(block)
        }
        return entry
    }

    // MARK: Layout

    private var clip: NSClipView { scroll.contentView }
    private var screen: CGFloat { max(60, clip.bounds.height) }
    /// From the end of the chat to the lower edge of what is seen.
    private var origin: CGFloat { clip.bounds.minY }
    private var margin: CGFloat { Self.margin(bounds.width) }
    static func margin(_ width: CGFloat) -> CGFloat { min(20, max(10, (width * 0.12).rounded() / 2)) }
    private var column: CGFloat { max(40, bounds.width - 2 * margin) }
    /// A chat that is shorter than its window begins at the top.
    private var lift: CGFloat = 0
    private var more: Bool { start > 0 || chat?.before != nil }
    /// The room the ring takes that says that there is more to come.
    private var head: CGFloat { more ? 40 : edge }
    /// So much of its lower end belongs to what stands there. The messages end above it.
    private var given: CGFloat = 0
    private var low: CGFloat { edge + given }
    /// What scrolls in itself goes up to the edges, and fades there like everything else.
    private var edge: CGFloat { blocks.first?.fills == true ? 0 : Self.edge }
    var pane: CGFloat { max(60, clip.bounds.height - given) }
    func give(_ next: CGFloat, _ pull: Pull?) {
        guard next != given else { return }
        let work = { self.given = next; self.veil(pull) }
        if held == nil { return change(pull, work) }
        work()
        if following || !hang() { stand() }
    }
    /// What goes past its edges fades away there.
    private func veil(_ pull: Pull? = nil) {
        guard let shade else { return }
        let old = (shade.position, shade.bounds), size = CGSize(width: bounds.width, height: max(1, bounds.height - given)), part = Double(min(0.4, Self.edge / size.height))
        shade.frame = CGRect(origin: .zero, size: size)
        shade.locations = [0, NSNumber(value: part), NSNumber(value: 1 - part), 1]
        guard let pull else { return }
        shade.glide(from: old.0, pull)
        shade.glide(fromBounds: old.1, pull)
    }
    func wheel(_ event: NSEvent) { scroll.scrollWheel(with: event) }

    /// Lays out all of it.
    private func settle() {
        var y = low
        for block in blocks.reversed() {
            block.fit(column - block.inset, anew: block.fills)
            block.y = y
            y += block.height + block.gap
        }
        measure(blocks.first.map { $0.y + $0.height } ?? 0)
    }
    private func measure(_ top: CGFloat) {
        let next = top + head
        lift = max(0, bounds.height - next)
        let size = CGSize(width: bounds.width, height: max(next, bounds.height))
        if doc.frame.size != size { hold { doc.setFrameSize(size) } }
        if next != total {
            total = next
            onHeight?()
        }
        for block in blocks where block.near { place(block) }
        waiting.position = CGPoint(x: bounds.width / 2, y: size.height - 20)
    }
    private func place(_ block: Block) {
        let frame = CGRect(x: margin + block.inset, y: block.y + lift, width: block.width, height: block.height)
        if let view = block.view { if view.frame != frame { view.frame = frame } } else {
            if block.root.bounds.size != frame.size { block.root.bounds.size = frame.size }
            block.root.position = frame.origin
        }
    }
    private func hold(_ work: () -> Void) {
        let before = holding
        holding = true
        work()
        holding = before
    }
    private func go(to y: CGFloat) {
        let y = max(0, min(y, doc.frame.height - clip.bounds.height))
        guard abs(y - origin) > 0.01 else { return }
        hold { clip.setBoundsOrigin(CGPoint(x: 0, y: y)); scroll.reflectScrolledClipView(clip) }
    }

    /// Something that is being looked at, and how far it is from the upper edge.
    private struct Anchor {
        let block: Block, part: CGFloat, away: CGFloat
        /// So far below its top. Lines of code that come after it do not matter then.
        let down: CGFloat?
        @MainActor init(block: Block, share: CGFloat, away: CGFloat) {
            (self.block, part, self.away) = (block, share, away)
            down = block is CodeBlock ? share * block.height : nil
        }
        /// How much of it is above the edge.
        @MainActor var share: CGFloat { down.map { min(1, $0 / max(1, block.height)) } ?? part }
    }
    private func anchor() -> Anchor? {
        let top = origin + clip.bounds.height
        guard let block = blocks.last(where: { $0.y + lift + $0.height >= top }) ?? blocks.first, block.height > 0 else { return nil }
        // A long paragraph is held at the line that is at the edge.
        let share = min(1, max(0, (block.y + lift + block.height - top) / block.height))
        return Anchor(block: block, share: share, away: top - (block.y + lift + block.height * (1 - share)))
    }
    /// If what stood at the edge is gone, what came next after it stays where it is.
    private func heir(of anchor: Anchor?, _ shown: [Block], _ tops: [ObjectIdentifier: CGFloat]) -> Anchor? {
        guard let anchor, !following, !blocks.contains(where: { $0 === anchor.block }) else { return anchor }
        let left = Set(blocks.map(ObjectIdentifier.init)), at = shown.firstIndex { $0 === anchor.block } ?? 0
        guard let next = shown[at...].first(where: { left.contains(ObjectIdentifier($0)) }) ?? shown[..<at].last(where: { left.contains(ObjectIdentifier($0)) }) else { return anchor }
        return Anchor(block: next, share: 0, away: tops[ObjectIdentifier(next)] ?? 0)
    }
    private func keep(_ anchor: Anchor?) {
        guard !following, let anchor else { return go(to: 0) }
        go(to: anchor.block.y + lift + anchor.block.height * (1 - anchor.share) + anchor.away - clip.bounds.height)
    }

    /// Everything that changes in it goes through here: what is seen glides from where it was to where it is now.
    private func change(_ pull: Pull?, at fixed: Block? = nil, _ work: () -> Void, then: () -> Void = {}) {
        let (anchor, shown) = (fixed.map { Anchor(block: $0, share: 0, away: top(of: $0)) } ?? anchor(), blocks.filter(\.near))
        let before = Dictionary(uniqueKeysWithValues: shown.map { (ObjectIdentifier($0), top(of: $0)) })
        now {
            work()
            settle()
            keep(heir(of: anchor, shown, before))
            then()
            if attending { stay() }
            let left = Set(blocks.map(ObjectIdentifier.init))
            for block in shown where !left.contains(ObjectIdentifier(block)) { leave(block, at: before[ObjectIdentifier(block)] ?? 0, pull != nil) }
            see()
        }
        doc.offer()
        guard let pull else { return }
        var way: CGFloat = 0
        for block in blocks where block.near {
            let old = before[ObjectIdentifier(block)]
            if let old { way = old - top(of: block) }
            block.root.glide(by: CGPoint(x: 0, y: -way), pull)
            if block === doc.offered?.block { doc.edit?.layer?.glide(by: CGPoint(x: 0, y: -way), pull) }
            if old == nil, top(of: block) < clip.bounds.height {
                let seen = block.root.opacity
                block.root.opacity = 0
                block.root.fade(to: seen, 0.2)
            }
        }
    }
    /// From the upper edge of what is seen.
    private func top(of block: Block) -> CGFloat { origin + clip.bounds.height - (block.y + lift + block.height) }

    private func leave(_ block: Block, at top: CGFloat, _ fades: Bool) {
        guard fades else { return hide(block) }
        let y = origin + clip.bounds.height - top - block.height
        if let view = block.view { view.setFrameOrigin(CGPoint(x: view.frame.minX, y: y)) } else { block.root.position.y = y }
        block.root.fade(to: 0, 0.1)
        block.near = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { if let view = block.view { view.removeFromSuperview() } else { block.root.removeFromSuperlayer() } }
    }

    // MARK: What is near the window

    private func see() {
        let low = origin - screen * 0.6, high = origin + screen * 1.6
        for block in blocks {
            let foot = block.y + lift, near = foot < high && foot + block.height > low
            // Not at the very edge, or it would come and go.
            if near { reveal(block) } else if block.near, foot > high + 200 || foot + block.height < low - 200 { hide(block) }
        }
    }
    private func reveal(_ block: Block) {
        if !block.near {
            // The chat counts from its end, and what is in a block from its top.
            if let view = block.view { doc.addSubview(view) } else { block.root.isGeometryFlipped = true; doc.layer?.addSublayer(block.root) }
            block.turn(near: true)
            place(block)
        }
        if block.height > WordsLayer.long {
            let top = block.y + lift + block.height
            block.look(at: top - origin - screen * 1.6...top - origin + screen * 0.6)
        }
    }
    private func hide(_ block: Block) {
        guard block.near else { return }
        block.turn(near: false)
        if let view = block.view { view.removeFromSuperview() } else { block.root.removeFromSuperlayer() }
    }

    @objc private func scrolled() {
        guard !holding else { return }
        following = !isFile && origin <= 20
        (revealing, attending) = (nil, false)
        now { see() }
        doc.offer()
        lookBack()
    }

    // MARK: Another size

    /// Where it stood when the window began to move.
    private var held: Anchor??
    /// `moves`: there will be another size with the next frame, so only what is in sight finds its lines.
    func resize(to size: CGSize, moves: Bool, _ pull: Pull? = nil) {
        if !moves, held == nil {
            guard size != bounds.size else { return }
            return change(pull) { setSize(size) }
        }
        if held == nil { held = .some(following ? nil : anchor()) }
        guard size != bounds.size else { return }
        setSize(size)
        if following || !hang() { stand() }
    }
    /// The size it has now will stay.
    func rest() {
        guard let held else { return }
        self.held = nil
        now {
            settle()
            keep(held)
            if attending { stay() }
            see()
        }
        lookBack()
    }
    private func setSize(_ size: CGSize) {
        hold {
            setFrameSize(size)
            scroll.frame = bounds
            scroll.tile()
            veil()
            if doc.frame.width != size.width || doc.frame.height < size.height { doc.setFrameSize(CGSize(width: size.width, height: max(doc.frame.height, size.height))) }
        }
    }
    /// From the end upwards, as far as it is seen.
    private func stand() {
        var y = low, seen: Set<ObjectIdentifier> = []
        for block in blocks.reversed() {
            if y > bounds.height + 40 { break }
            if block.flows { block.fit(column - block.inset) }
            block.y = y
            y += block.height + block.gap
            seen.insert(ObjectIdentifier(block))
        }
        if seen.count == blocks.count, let first = blocks.first {
            lift = max(0, bounds.height - (y - first.gap) - head)
            if total != y - first.gap + head { total = y - first.gap + head; onHeight?() }
        } else { lift = 0 }
        if origin != 0 { hold { clip.setBoundsOrigin(.zero) } }
        show(only: seen)
    }
    /// From what is held at the upper edge downwards. Returns false if the end has come into sight.
    private func hang() -> Bool {
        guard let anchor = held ?? nil, let at = blocks.firstIndex(where: { $0 === anchor.block }) else { return false }
        var seen: Set<ObjectIdentifier> = [], y: CGFloat = 0
        for (place, block) in blocks[at...].enumerated() {
            if block.flows { block.fit(column - block.inset) }
            if place == 0 { y = origin + bounds.height - anchor.away - lift - block.height * (1 - anchor.share) } else { y -= block.gap + block.height }
            block.y = y
            seen.insert(ObjectIdentifier(block))
            if y + lift < origin - 40 { show(only: seen); return true }
        }
        guard y + lift > origin + low else { show(only: seen); return true }
        return false
    }
    private func show(only seen: Set<ObjectIdentifier>) {
        for block in blocks { if seen.contains(ObjectIdentifier(block)) { block.near ? place(block) : reveal(block) } else { hide(block) } }
    }

    // MARK: Older messages

    /// Gives blocks to so much more of the history. Nothing below it moves.
    private func reach(_ room: CGFloat) {
        var height: CGFloat = 0, more: [Entry] = []
        while start > 0, height < room {
            let item = items[start - 1]
            guard more.isEmpty && entries.isEmpty || Self.sources(item).allSatisfy(Markdown.knows) else { break }
            start -= 1
            let entry = make(item, from: nil)
            for block in entry.blocks { block.fit(column - block.inset); height += block.height + block.gap }
            more.append(entry)
        }
        guard !more.isEmpty else { return }
        entries = more.reversed() + entries
        collect()
    }
    /// Whoever goes up finds more there, long before the top is reached.
    private func lookBack() {
        let above = above
        waiting.opacity = more && !blocks.isEmpty && total > bounds.height ? 0.5 : 0
        guard held == nil, digging == nil, above < screen * 3, chat != nil, bounds.width > 40 else { return }
        if start == 0 { if above < screen * 2, !isFile { model.dig(thread) }; return }
        if above < screen { add(screen) }
        guard start > 0 else { return }
        digging = Task {
            await Markdown.prepare(items[max(0, start - 40)..<start].flatMap(Self.sources))
            // Little by little, so that no frame is late.
            try? await Task.sleep(for: .milliseconds(above < screen ? 0 : 50))
            digging = nil
            guard !Task.isCancelled else { return }
            if held == nil, !geometry.asleep { add(screen * 0.5) }
            lookBack()
        }
    }
    private func add(_ room: CGFloat) {
        guard start > 0 else { return }
        let last = blocks.first
        reach(room)
        guard let last, let at = blocks.firstIndex(where: { $0 === last }), at > 0 else { return }
        var y = last.y + last.height + last.gap
        for block in blocks[..<at].reversed() { block.y = y; y += block.height + block.gap }
        let old = lift
        now {
            measure(blocks[0].y + blocks[0].height)
            if following { go(to: 0) } else if old != lift { go(to: origin + lift - old) }
            see()
        }
    }
    /// Nobody sees it. What has piled up is let go, unless the user had gone up in it.
    func sleep() {
        digging?.cancel()
        digging = nil
        guard following, entries.count > 40 else { return }
        var height: CGFloat = 0, count = 0
        for entry in entries.reversed() where height < screen * 4 { height += entry.blocks.reduce(0) { $0 + $1.height + $1.gap }; count += 1 }
        guard count < entries.count else { return }
        change(nil) {
            for block in entries.dropLast(count).flatMap(\.blocks) { hide(block) }
            start += entries.count - count
            entries.removeFirst(entries.count - count)
            collect()
        }
    }
    func wake() { lookBack() }
    /// Nothing moves any more: what is under the pointer may be something else.
    func look() { doc.look() }
    /// Back to the end, as if it had just been opened. In a file nobody loses their place.
    func rewind() {
        // It may have been put away while the window was moving. Nobody told it that this was over, and as long as it waits
        // for that, it takes in no older messages.
        rest()
        following = !isFile
        now { if following { go(to: 0) }; see() }
        attendAgain()
    }

    // MARK: Steps

    func resized(_ block: Block) {
        guard held == nil, blocks.contains(where: { $0 === block }) else { return }
        change(geometry.still && window != nil ? .small : nil) { block.fit(column - block.inset, anew: true) }
    }

    /// What has just been unfolded, until the user goes on scrolling.
    private var revealing: String?
    func flip(_ key: String) {
        let opens = reader.open.insert(key).inserted
        if !opens { reader.open.remove(key); (reader.details[key], reader.failures[key]) = (nil, nil) }
        revealing = opens ? key : nil
        // The line stays under the pointer, and what it opens goes down from it.
        (following, attending) = (false, false)
        renew(key)
        if !opens { following = origin <= 20 }
        ask()
    }
    /// What a line has unfolded is another now.
    private func renew(_ key: String) {
        guard let entry = entries.first(where: { $0.made[key] != nil }), let id = entry.item?.id, let line = entry.made[key]?.block else { return }
        changed.insert(id)
        change(.small, at: !following && line.near ? line : nil) { rebuild() } then: { if revealing == key { bring(key) } }
    }
    /// Scrolls just enough to show what has unfolded.
    private func bring(_ key: String) {
        guard let entry = entries.first(where: { $0.made[key] != nil }), let line = entry.made[key]?.block, let last = entry.closing[key] else { return }
        let hidden = origin + low - (last.y + lift), room = top(of: line) - Self.edge
        if hidden > 0, room > 0 { go(to: origin - min(hidden, room)) }
    }

    /// Reads what came out of the open steps, and again when they have gone on.
    private func ask() {
        var open: [String: Step] = [:]
        func look(_ items: some Sequence<ChatItem>) {
            for step in items.lazy.flatMap(\.steps) where step.more != nil && reader.open.contains(step.id) {
                open[step.id] = step
                if let inside = reader.details[step.id]?.items { look(inside) }
            }
        }
        look(items)
        for (id, now) in asking where open[id] != now.step { now.task.cancel(); asking[id] = nil }
        for (id, step) in open where asking[id] == nil {
            asking[id] = (step, Task {
                do {
                    let detail = try await model.step(step.more ?? "", in: thread)
                    await Markdown.prepare(detail.parts.compactMap(\.text).map { .init(text: $0, typed: false) } + detail.items.flatMap(Self.sources))
                    guard !Task.isCancelled, detail != reader.details[id] else { return }
                    (reader.details[id], reader.failures[id]) = (detail, nil)
                } catch is CancellationError { return } catch {
                    guard !Task.isCancelled else { return }
                    reader.failures[id] = error.localizedDescription
                }
                renew(id)
                // There may be open steps in it.
                ask()
            })
        }
    }

    // MARK: Reading and copying

    func block(at point: CGPoint) -> (block: Block, place: CGPoint)? {
        guard let block = blocks.first(where: { $0.near && $0.y + lift <= point.y && point.y < $0.y + lift + $0.height }) else { return nil }
        return (block, inside(block, point))
    }
    func inside(_ block: Block, _ point: CGPoint) -> CGPoint { CGPoint(x: point.x - margin - block.inset, y: block.y + lift + block.height - point.y) }
    private func extent(of block: Block) -> CGRect {
        let part = block.extent, whole = frame(of: block)
        return CGRect(x: whole.minX + part.minX, y: whole.maxY - part.maxY, width: part.width, height: part.height)
    }
    func frame(of block: Block) -> CGRect { CGRect(x: margin + block.inset, y: block.y + lift, width: block.width, height: block.height) }
    /// The nearest place between two letters.
    func spot(at point: CGPoint) -> PageDocument.Spot? {
        let near = blocks.filter { $0.near && !$0.leaves.isEmpty }
        guard let block = near.min(by: { away($0, point.y) < away($1, point.y) }) else { return nil }
        let place = inside(block, point), leaves = block.leaves
        func far(_ leaf: Block.Leaf) -> CGFloat {
            let y = max(0, leaf.at.y - place.y, place.y - leaf.at.y - leaf.words.height), x = max(0, leaf.at.x - place.x, place.x - leaf.at.x - leaf.words.widest)
            return y * 1000 + x
        }
        let at = leaves.indices.min { far(leaves[$0]) < far(leaves[$1]) }!
        return .init(block: block, leaf: at, at: leaves[at].words.index(at: CGPoint(x: place.x - leaves[at].at.x, y: place.y - leaves[at].at.y)))
    }
    private func away(_ block: Block, _ y: CGFloat) -> CGFloat { max(0, block.y + lift - y, y - block.y - lift - block.height) }
    var copied: String? { doc.selected }
    func forget() { doc.select(nil, nil) }
    func follow(_ link: URL) { model.follow(link, in: thread, file: isFile) }
    func enlarge(_ part: ChatPart, from layer: CALayer) {
        // One of an unfolded step stands for itself.
        var all: [ChatPart] = []
        for next in items.flatMap(\.parts) where next.kind == .image && next.link == nil && !all.contains(next) { all.append(next) }
        if !all.contains(part) { all = [part] }
        model.onView?(Viewing(pictures: all.map { .sent($0, thread: thread) }, at: all.firstIndex(of: part)!, layer: layer))
    }
}

/// Lies under the messages and takes the pointer for them.
@MainActor
final class PageDocument: NSView {
    weak var page: PageView?
    struct Spot { let block: Block, leaf: Int, at: Int }
    private var ends: (Spot, Spot)?
    private var marked: [(block: Block, leaf: Int)] = []
    private var hovered: Block?
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    // MARK: The pointer

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    override func mouseMoved(with event: NSEvent) { hover(point(event)) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    private var pointer: CGPoint? { window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }.flatMap { visibleRect.contains($0) ? $0 : nil } }
    /// Something has moved under the pointer.
    func look() { hover(pointer) }
    private func hover(_ point: CGPoint?) {
        // A picture lies over it.
        let point = page?.model.viewing == true ? nil : point
        offer(point)
        edit?.hovering = offered != nil && point.map { edit?.frame.contains($0) == true } == true
        let found = point.flatMap { page?.block(at: $0) }
        now {
            if let hovered, hovered !== found?.block { hovered.point(at: nil) }
            hovered = found?.block
            found?.block.point(at: found?.place)
        }
        guard point != nil else { return toolTip = nil }
        let hint = found.flatMap { $0.block.hint(at: $0.place) }
        if toolTip != hint { toolTip = hint }
        if let edit, edit.hovering { return edit.live ? NSCursor.pointingHand.set() : NSCursor.arrow.set() }
        guard let found else { return NSCursor.arrow.set() }
        if link(found.block, found.place) != nil || found.block.press(at: found.place) != nil { NSCursor.pointingHand.set() } else if words(found.block, found.place) != nil { NSCursor.iBeam.set() } else { NSCursor.arrow.set() }
    }
    private func own(_ found: (block: Block, place: CGPoint)) -> ChatItem? { found.block.extent.contains(found.place) ? page?.own(found.block) : nil }
    private func words(_ block: Block, _ place: CGPoint) -> Block.Leaf? {
        block.leaves.first { CGRect(x: $0.at.x - 4, y: $0.at.y, width: $0.words.widest + 8, height: $0.words.height).contains(place) }
    }
    private func link(_ block: Block, _ place: CGPoint) -> URL? {
        words(block, place).flatMap { $0.words.link(at: CGPoint(x: place.x - $0.at.x, y: place.y - $0.at.y)) }
    }
    /// What letting go of the button does, if the pointer has not moved.
    private var click: (() -> Void)?
    private var began = CGPoint.zero

    /// Held down on a message of the user's, the button takes it back into the field. Then letting go is no click any more.
    private var holding: (item: ChatItem, task: Task<Void, Never>)?
    private func hold(_ item: ChatItem) {
        page?.light(item, true)
        holding = (item, Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Look.hold)) } catch { return }
            guard let self, window != nil else { return }
            (holding, click) = (nil, nil)
            select(nil, nil)
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            page?.takeBack(item)
        })
    }
    private func letGo() {
        guard let (item, task) = holding else { return }
        task.cancel()
        holding = nil
        page?.light(item, false)
    }

    override func mouseDown(with event: NSEvent) {
        letGo()
        let point = point(event), found = page?.block(at: point)
        (began, click) = (point, nil)
        if event.clickCount == 1, let found {
            if let link = link(found.block, found.place) { click = { [weak self] in self?.page?.follow(link) } } else { click = found.block.press(at: found.place) }
            if event.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command]), let item = own(found) { hold(item) }
        }
        guard let spot = page?.spot(at: point), let found, found.block === spot.block, click == nil || link(found.block, found.place) != nil else { return select(nil, nil) }
        let whole = spot.block.leaves[spot.leaf].words
        switch event.clickCount {
        case 1:
            if event.modifierFlags.contains(.shift), let ends { select(ends.0, spot) } else { select(nil, nil); ends = (spot, spot) }
        case 2:
            let word = whole.word(at: spot.at)
            select(Spot(block: spot.block, leaf: spot.leaf, at: word.lowerBound), Spot(block: spot.block, leaf: spot.leaf, at: word.upperBound))
        default: select(Spot(block: spot.block, leaf: spot.leaf, at: 0), Spot(block: spot.block, leaf: spot.leaf, at: whole.text.length))
        }
    }
    override func mouseDragged(with event: NSEvent) {
        let point = point(event)
        if hypot(point.x - began.x, point.y - began.y) > 3 { click = nil; letGo() }
        guard click == nil, let ends, let spot = page?.spot(at: point) else { return }
        select(ends.0, spot)
        autoscroll(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        letGo()
        let click = click
        self.click = nil
        if let ends, ends.0.block === ends.1.block, ends.0.leaf == ends.1.leaf, ends.0.at == ends.1.at { self.ends = nil }
        click?()
    }

    /// What scrolls in itself, a long printout or a wide table, gets the wheel as long as it can go that way. Otherwise the
    /// chat goes on, whatever is under the pointer.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let hit, let event = NSApp.currentEvent, event.type == .scrollWheel else { return hit }
        let inside = sequence(first: hit, next: \.superview).prefix { $0 !== self }.compactMap { $0 as? NSScrollView }
        return inside.isEmpty || inside.contains { $0.goes(event.scrollingDeltaX, event.scrollingDeltaY) } ? hit : self
    }

    // MARK: The selection

    func select(_ from: Spot?, _ to: Spot?) {
        now {
            for (block, leaf) in marked { block.mark(leaf, nil) }
            marked = []
            guard let from, let to else { return ends = nil }
            ends = (from, to)
            for (block, leaf, range) in parts { block.mark(leaf, range); marked.append((block, leaf)) }
        }
    }
    private var parts: [(block: Block, leaf: Int, range: Range<Int>)] {
        guard let page, let ends, let a = page.blocks.firstIndex(where: { $0 === ends.0.block }), let b = page.blocks.firstIndex(where: { $0 === ends.1.block }) else { return [] }
        let turned = (a, ends.0.leaf, ends.0.at) > (b, ends.1.leaf, ends.1.at)
        let (first, last) = turned ? (ends.1, ends.0) : (ends.0, ends.1), (from, to) = turned ? (b, a) : (a, b)
        return (from...to).flatMap { at -> [(block: Block, leaf: Int, range: Range<Int>)] in
            let block = page.blocks[at], leaves = block.leaves
            return leaves.indices.compactMap { leaf in
                if at == from, leaf < first.leaf || at == to && leaf > last.leaf { return nil }
                if at == to, leaf > last.leaf { return nil }
                let low = at == from && leaf == first.leaf ? first.at : 0, high = at == to && leaf == last.leaf ? last.at : leaves[leaf].words.text.length
                return low < high ? (block, leaf, low..<high) : nil
            }
        }
    }
    var selected: String? {
        let parts = parts
        guard !parts.isEmpty else { return nil }
        return parts.enumerated().reduce(into: "") { all, part in
            let leaf = part.element.block.leaves[part.element.leaf]
            if part.offset > 0 { all += leaf.joint }
            all += (leaf.words.text.string as NSString).substring(with: NSRange(part.element.range))
        }
    }
    @objc private func copySelected() {
        guard let selected else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selected, forType: .string)
    }
    @objc private func copyLink(_ item: NSMenuItem) {
        guard let link = item.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.absoluteString, forType: .string)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = point(event), menu = NSMenu()
        if let found = page?.block(at: point), let link = link(found.block, found.place), link.scheme != Markdown.threadScheme {
            menu.addItem(withTitle: "Copy Link", action: #selector(copyLink), keyEquivalent: "").representedObject = link
        }
        if selected == nil, let spot = page?.spot(at: point) {
            let word = spot.block.leaves[spot.leaf].words.word(at: spot.at)
            select(Spot(block: spot.block, leaf: spot.leaf, at: word.lowerBound), Spot(block: spot.block, leaf: spot.leaf, at: word.upperBound))
        }
        if selected != nil { menu.addItem(withTitle: "Copy", action: #selector(copySelected), keyEquivalent: "") }
        menu.items.forEach { $0.target = self }
        return menu.items.isEmpty ? nil : menu
    }

    // MARK: “Edit”

    /// Below a message of the user's so much stays free for it.
    static let under: CGFloat = 24
    private(set) var edit: WordButton?
    private(set) var offered: (item: ChatItem, block: Block)?
    /// Shows it below the message that the pointer is on.
    func offer() { if offered != nil || pointer != nil { offer(pointer) } }
    private func offer(_ point: CGPoint?) {
        let old = offered
        if let (item, block, frame) = point.flatMap({ page?.offer(at: $0) }) {
            offered = (item, block)
            let edit = edit ?? WordButton("Edit") { [weak self] in self?.takeBack() }
            if self.edit == nil { self.edit = edit; addSubview(edit) }
            if item.edit == nil { edit.tell("Sent while the agent worked, so it can’t be edited") } else { edit.name("Edit") }
            now { edit.setFrameOrigin(CGPoint(x: (frame.maxX - edit.frame.width - 4).rounded(), y: frame.minY - 2 - edit.frame.height)) }
            if old?.item.id != item.id { edit.isHidden = false; edit.layer?.opacity = 0; edit.layer?.fade(to: 1, 0.14) }
        } else if old != nil {
            offered = nil
            edit?.layer?.fade(to: 0, 0.1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in if let self, offered == nil { edit?.isHidden = true } }
        }
    }
    private func takeBack() {
        guard let item = offered?.item, item.edit != nil else { return }
        select(nil, nil)
        page?.takeBack(item)
        offer(nil)
    }

    // MARK: For VoiceOver

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        guard let page else { return nil }
        return page.blocks.filter(\.near).compactMap { block -> Any? in
            if let view = block.view { return view }
            let place = page.frame(of: block)
            let words = (block as? LineBlock)?.spoken ?? block.leaves.map(\.words.text.string).joined(separator: " ")
            guard !words.isEmpty else { return nil }
            let element = Spoken(role: block is LineBlock ? .button : .staticText, words, place, in: self)
            element.press = block.press(at: CGPoint(x: 4, y: 4))
            if let item = page.own(block), page.changes(item) {
                element.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Edit Message") { [weak page] in page?.takeBack(item); return page != nil }])
            }
            return element
        }
    }
}

/// A piece of a chat as VoiceOver finds it.
final class Spoken: NSAccessibilityElement {
    var press: (() -> Void)?
    init(role: NSAccessibility.Role, _ words: String, _ place: CGRect, in parent: NSView) {
        super.init()
        setAccessibilityRole(role)
        if role == .button { setAccessibilityLabel(words) } else { setAccessibilityValue(words) }
        setAccessibilityFrameInParentSpace(place)
        setAccessibilityParent(parent)
    }
    override func accessibilityPerformPress() -> Bool { press?(); return press != nil }
}

private extension NSScrollView {
    /// Whether there is more to see that way. Two fingers that only lie there may go up or down.
    func goes(_ x: CGFloat, _ y: CGFloat) -> Bool {
        guard let all = documentView?.frame else { return false }
        let seen = contentView.bounds
        if abs(x) > abs(y) { return x > 0 ? seen.minX > all.minX + 1 : seen.maxX < all.maxX - 1 }
        if y == 0 { return seen.height < all.height - 1 }
        return (y > 0) == contentView.isFlipped ? seen.minY > all.minY + 1 : seen.maxY < all.maxY - 1
    }
}

@MainActor
private final class PageScroll: NSScrollView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        (hasVerticalScroller, hasHorizontalScroller) = (false, false)
        (verticalScrollElasticity, horizontalScrollElasticity) = (.allowed, .none)
        contentView.wantsLayer = true
        contentView.layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { nil }
    /// A gesture goes one way from its beginning to its end.
    private var sideways: Block?
    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || event.phase == [] && event.momentumPhase == [] {
            sideways = nil
            if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY), let doc = documentView as? PageDocument, let found = doc.page?.block(at: doc.convert(event.locationInWindow, from: nil)),
               found.block.slide(by: 0, at: found.place) { sideways = found.block }
        }
        if let sideways, let doc = documentView as? PageDocument, let page = doc.page {
            _ = sideways.slide(by: event.scrollingDeltaX, at: page.inside(sideways, doc.convert(event.locationInWindow, from: nil)))
        } else { super.scrollWheel(with: event) }
    }
}
