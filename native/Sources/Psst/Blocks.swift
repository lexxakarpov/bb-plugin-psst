import AppKit
import SwiftUI

/// What the blocks of a chat ask of the page they stand on.
@MainActor
protocol Shelf: AnyObject {
    var model: IslandModel { get }
    var geometry: Geometry { get }
    /// The thread whose chat this is.
    var thread: String { get }
    /// So much of it is seen at once.
    var pane: CGFloat { get }
    /// A block has become taller or shorter by itself.
    func resized(_ block: Block)
    func flip(_ key: String)
    /// Goes where a link in it leads.
    func follow(_ link: URL)
    /// Shows a picture over all of the window. It comes out of this layer.
    func enlarge(_ part: ChatPart, from layer: CALayer)
}

/// Moves nothing by itself.
final class PlainLayer: CALayer {
    override init() { super.init(); anchorPoint = .zero }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

/// A piece of a chat: a paragraph, a table, a picture. It takes the width it is given and says how tall it is with it.
@MainActor
class Block {
    let root: CALayer
    /// Some are drawn by SwiftUI or by a browser.
    var view: NSView? { nil }
    /// What is left free above it, and to its left.
    var gap: CGFloat = 0, inset: CGFloat = 0
    private(set) var width: CGFloat = -1, height: CGFloat = 0
    /// How far its lower edge is from the end of the chat.
    var y: CGFloat = 0
    /// It is near the window, and drawn.
    var near = false
    /// How strong it is when nothing stands back.
    var tone: Float = 1
    /// Its lines find their place anew with every frame. The others are given their width when nothing moves.
    var flows: Bool { true }
    /// It is as tall as what is seen at once, and scrolls in itself.
    var fills: Bool { false }

    init(_ root: CALayer = PlainLayer()) { self.root = root }

    /// Returns whether it has another height now.
    @discardableResult
    final func fit(_ room: CGFloat, anew: Bool = false) -> Bool {
        guard anew || room != width else { return false }
        let old = height
        width = room
        height = measure(room)
        return old != height
    }
    func measure(_ width: CGFloat) -> CGFloat { 0 }
    /// How much of the width it needs.
    var used: CGFloat { width }

    /// Something in it can be selected.
    struct Leaf { let words: Words, at: CGPoint, joint: String }
    var leaves: [Leaf] { [] }
    func mark(_ leaf: Int, _ range: Range<Int>?) {}

    /// The pointer is there, counted from its top left corner. Nil: it is gone.
    func point(at place: CGPoint?) {}
    /// What a click there does.
    func press(at place: CGPoint) -> (() -> Void)? { nil }
    func hint(at place: CGPoint) -> String? { nil }
    /// What it fills. It may be narrower than its place.
    var extent: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }
    /// A fine line round it: this one is meant.
    func rim(_ on: Bool, _ time: Double) {}
    /// Scrolls sideways. Returns whether there is anything to scroll.
    func slide(by way: CGFloat, at place: CGPoint) -> Bool { false }
    /// What of it is near the window.
    func look(at part: ClosedRange<CGFloat>) {}
    /// It has come near the window, or gone.
    func turn(near: Bool) { self.near = near }
}

// MARK: Words

/// A paragraph, with what stands before it in a list.
final class TextBlock: Block {
    private let layer: WordsLayer, sign: LabelLayer?, start: CGFloat, top: CGFloat, joint: String

    init(_ text: NSAttributedString, sign: NSAttributedString? = nil, depth: Int = 0, top: CGFloat = 0, joint: String = "\n\n") {
        layer = WordsLayer(Words(text))
        self.top = top
        self.joint = joint
        let indent = CGFloat(max(0, depth - 1)) * 15
        if depth > 0 {
            let label = LabelLayer()
            if let sign { label.write(sign) }
            self.sign = sign == nil ? nil : label
            start = indent + max(7, sign == nil ? 7 : label.width) + 7
        } else { (self.sign, start) = (nil, 0) }
        super.init()
        root.addSublayer(layer)
        if let label = self.sign {
            root.addSublayer(label)
            label.place(CGPoint(x: indent, y: top + layer.words.base - label.base))
        }
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        let height = layer.fit(width - start)
        layer.position = CGPoint(x: start, y: top)
        return top + height
    }
    override var used: CGFloat { start + layer.words.widest }
    override var leaves: [Leaf] { [Leaf(words: layer.words, at: CGPoint(x: start, y: top), joint: joint)] }
    override func mark(_ leaf: Int, _ range: Range<Int>?) { layer.mark(range) }
    override func look(at part: ClosedRange<CGFloat>) { layer.look(at: part) }
    override func press(at place: CGPoint) -> (() -> Void)? { nil }
}

/// Lines that are not broken. Those too long for the chat are scrolled.
final class CodeBlock: Block {
    private var layer: WordsLayer
    private let window = PlainLayer(), pad: CGFloat = 10
    /// Nobody scrolls that far: data without line breaks, or a program made small. It goes on in the next line.
    private var wraps: Bool { layer.words.natural > 2000 }
    override var flows: Bool { !wraps || layer.words.text.length < 20_000 }
    private var offset: CGFloat = 0
    init(_ text: NSAttributedString) {
        layer = WordsLayer(Words(text))
        super.init()
        root.backgroundColor = Paint.fill
        root.cornerRadius = 9
        root.cornerCurve = .continuous
        window.masksToBounds = true
        window.cornerRadius = 9
        window.addSublayer(layer)
        root.addSublayer(window)
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        let height = layer.fit(wraps ? width - 2 * pad : .infinity) + 2 * pad
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        move(to: offset)
        return height
    }
    func take(_ text: NSAttributedString) {
        let next = WordsLayer(Words(text))
        window.replaceSublayer(layer, with: next)
        layer = next
    }
    private func move(to next: CGFloat) {
        offset = max(0, min(next, used - window.bounds.width))
        layer.position = CGPoint(x: pad - offset, y: pad)
    }
    override var used: CGFloat { (wraps ? layer.words.widest : layer.words.natural) + 2 * pad }
    override var leaves: [Leaf] { [Leaf(words: layer.words, at: CGPoint(x: pad - offset, y: pad), joint: "\n\n")] }
    override func mark(_ leaf: Int, _ range: Range<Int>?) { layer.mark(range) }
    override func look(at part: ClosedRange<CGFloat>) { layer.look(at: part) }
    override func slide(by way: CGFloat, at place: CGPoint) -> Bool {
        guard used > window.bounds.width else { return false }
        now { move(to: offset - way) }
        return true
    }
}

final class RuleBlock: Block {
    init() { super.init(); root.backgroundColor = Paint.line }
    override func measure(_ width: CGFloat) -> CGFloat { 1 }
}

/// A table whose columns are as wide as their words while there is room. Then those give way that have more than they
/// need, and their words go on in the next line.
final class TableBlock: Block {
    private static let gap: CGFloat = 16, lead: CGFloat = 7, pad: CGFloat = 10
    private let cells: [Words], count: Int, words: [CGFloat], ideal: [CGFloat], single: [CGFloat]
    private let window = PlainLayer(), page = PlainLayer(), rule = PlainLayer(), columns: [Column]
    private var widths: [CGFloat] = [], tops: [CGFloat] = [], heights: [CGFloat] = [], offset: CGFloat = 0
    private var marks: [Int: Range<Int>] = [:]
    private let light = CAShapeLayer()

    /// Drawn anew only when a line in it has changed, and otherwise only moved.
    @MainActor
    private final class Column: CALayer {
        var cells: [Words] = [], tops: [CGFloat] = [], ends: [[Int]] = []
        override func action(forKey event: String) -> (any CAAction)? { nil }
        override func draw(in context: CGContext) {
            MainActor.assumeIsolated {
                context.setAllowsFontSmoothing(true)
                context.setShouldSmoothFonts(false)
                if !contentsAreFlipped() { context.translateBy(x: 0, y: bounds.height); context.scaleBy(x: 1, y: -1) }
                context.translateBy(x: 2, y: 2)
                for (cell, top) in zip(cells, tops) { cell.draw(0..<cell.ends.count, in: context, top: top) }
            }
        }
        func set(_ next: [CGFloat], width: CGFloat, height: CGFloat) {
            let now = cells.map { $0.ends }, size = CGSize(width: width + 4, height: height + 4)
            // Wider, but with the same lines: nothing to draw.
            if now == ends, next == tops, size.width <= bounds.width, size.height == bounds.height { return }
            (ends, tops) = (now, next)
            contentsScale = height > 7500 ? 1 : WordsLayer.scale
            bounds.size = size
            setNeedsDisplay()
        }
    }

    init(_ rows: [[AttributedString]], least: [CGFloat], headed: Bool, _ ink: CGColor) {
        count = max(1, least.count)
        words = least.isEmpty ? [0] : least
        var cells: [Words] = []
        for (at, row) in rows.enumerated() {
            for column in 0..<count { cells.append(Words(column < row.count ? Paint.words(row[column], size: 12, weight: at == 0 && headed ? .semibold : .regular, ink) : Paint.words(" ", .systemFont(ofSize: 12), ink))) }
        }
        self.cells = cells
        var ideal = [CGFloat](repeating: 0, count: count), single = ideal
        for (at, cell) in cells.enumerated() {
            ideal[at % count] = max(ideal[at % count], cell.natural)
            if at >= count || !headed { single[at % count] = max(single[at % count], cell.natural) }
        }
        (self.ideal, self.single) = (ideal, single.map { $0 <= 140 ? $0 : 0 })
        columns = (0..<count).map { column in
            let layer = Column()
            layer.contentsFormat = .RGBA8Uint
            layer.anchorPoint = .zero
            layer.cells = stride(from: column, to: cells.count, by: least.isEmpty ? 1 : least.count).map { cells[$0] }
            return layer
        }
        super.init()
        root.backgroundColor = Paint.fill
        root.cornerRadius = 9
        root.cornerCurve = .continuous
        window.masksToBounds = true
        window.cornerRadius = 9
        light.fillColor = Paint.white(0.2)
        light.actions = ["path": NSNull()]
        page.addSublayer(light)
        columns.forEach(page.addSublayer)
        rule.backgroundColor = Paint.line
        rule.isHidden = !headed
        page.addSublayer(rule)
        window.addSublayer(page)
        root.addSublayer(window)
    }

    override func measure(_ width: CGFloat) -> CGFloat {
        // Whole sentences need more than their longest word, or they would be read from top to bottom.
        var widths = ideal.indices.map { min(ideal[$0], max(words[$0], min(ideal[$0] / 4, 150))) }
        var left = max(0, width - 2 * Self.pad - widths.reduce(Self.gap * CGFloat(count - 1), +))
        // First numbers and names get their one line, then the rest is for the others.
        for wish in [single, ideal] {
            let need = widths.indices.map { max(0, wish[$0] - widths[$0]) }
            // Those that need the least get it, the others share what is left.
            for (served, column) in need.indices.sorted(by: { need[$0] < need[$1] }).enumerated() {
                let more = min(need[column], (left / CGFloat(count - served)).rounded(.down))
                widths[column] += more
                left -= more
            }
        }
        if widths != self.widths {
            self.widths = widths
            (tops, heights) = ([], [])
            var y: CGFloat = 0
            for row in 0..<cells.count / count {
                var height: CGFloat = 0
                for column in 0..<count {
                    let cell = cells[row * count + column]
                    cell.wrap(widths[column])
                    height = max(height, cell.height)
                }
                tops.append(y)
                heights.append(height)
                y += height + Self.lead
                if row == 0, !rule.isHidden { y += Self.lead }
            }
            var x: CGFloat = 0
            for (at, column) in columns.enumerated() {
                column.set(tops, width: widths[at], height: (tops.last ?? 0) + (heights.last ?? 0))
                column.position = CGPoint(x: x - 2, y: -2)
                x += widths[at] + Self.gap
            }
            rule.frame = CGRect(x: 0, y: (heights.first ?? 0) + Self.lead - 1, width: plan, height: 1)
            if !marks.isEmpty { paint() }
        }
        let height = tops.last.map { $0 + heights.last! } ?? 0, whole = height + 2 * Self.pad
        page.frame = CGRect(x: 0, y: 0, width: plan, height: height)
        window.frame = CGRect(x: 0, y: 0, width: width, height: whole)
        move(to: offset)
        return whole
    }
    private var plan: CGFloat { widths.reduce(Self.gap * CGFloat(count - 1), +) }
    private func move(to next: CGFloat) {
        offset = max(0, min(next, used - window.bounds.width))
        page.position = CGPoint(x: Self.pad - offset, y: Self.pad)
    }
    override var used: CGFloat { plan + 2 * Self.pad }
    override func slide(by way: CGFloat, at place: CGPoint) -> Bool {
        guard used > window.bounds.width + 0.5 else { return false }
        now { move(to: offset - way) }
        return true
    }
    private func origin(_ at: Int) -> CGPoint {
        CGPoint(x: widths[..<(at % count)].reduce(0) { $0 + $1 + Self.gap }, y: tops[at / count])
    }
    override var leaves: [Leaf] {
        cells.enumerated().map { at, cell in
            let origin = origin(at)
            return Leaf(words: cell, at: CGPoint(x: origin.x + Self.pad - offset, y: origin.y + Self.pad), joint: at == 0 ? "\n\n" : at % count == 0 ? "\n" : "\t")
        }
    }
    override func mark(_ leaf: Int, _ range: Range<Int>?) {
        guard marks[leaf] != range else { return }
        marks[leaf] = range
        paint()
    }
    private func paint() {
        let path = CGMutablePath()
        for (at, range) in marks {
            let origin = origin(at)
            for area in cells[at].areas(of: range) { path.addRect(area.offsetBy(dx: origin.x, dy: origin.y)) }
        }
        light.path = path
    }
}

/// Blocks one below the other that belong together: a quote, what somebody has sent, a card.
final class StackBlock: Block {
    struct Look {
        var gap: CGFloat = 8, side: CGFloat = 0, edge: CGFloat = 0, lead: CGFloat = 0
        /// Never wider than this.
        var most = CGFloat.infinity
        /// No wider than what is in it.
        var hugs = false
        var right = false
        var fill: CGColor?, corner: CGFloat = 0
        /// A line at the left.
        var bar = false
        /// No taller than this. What is below it fades away.
        var cut: CGFloat?
    }
    private(set) var children: [Block]
    var look: Look
    private let ground = PlainLayer(), window = PlainLayer(), bar = PlainLayer()
    private var shade: CAGradientLayer?, edge: PlainLayer?
    /// There is more than is seen.
    private(set) var hidden = false
    private var frames: [CGRect] = []

    init(_ children: [Block], _ look: Look) {
        (self.children, self.look) = (children, look)
        super.init()
        if let fill = look.fill {
            ground.backgroundColor = fill
            ground.cornerRadius = look.corner
            ground.cornerCurve = .continuous
        }
        root.addSublayer(ground)
        ground.addSublayer(window)
        for child in children { window.addSublayer(child.root) }
        if look.bar {
            bar.backgroundColor = Paint.faint
            bar.cornerRadius = 1.25
            ground.addSublayer(bar)
        }
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        let room = min(width, look.most), inside = max(20, room - look.lead - 2 * look.side)
        for child in children { child.fit(inside) }
        let share = look.hugs ? min(inside, children.map(\.used).max() ?? 0) : inside
        var y: CGFloat = 0
        frames = children.enumerated().map { at, child in
            if at > 0 { y += look.gap }
            // What has a ground of its own is as wide as the others. Tables measure what they are given once more.
            child.fit(share)
            defer { y += child.height }
            return CGRect(x: 0, y: y, width: share, height: child.height)
        }
        for (child, frame) in zip(children, frames) { child.root.frame = frame }
        hidden = look.cut.map { y > $0 + 24 } ?? false
        let shown = hidden ? look.cut! : y, wide = share + look.lead + 2 * look.side
        window.frame = CGRect(x: look.lead + look.side, y: look.edge, width: share, height: shown)
        window.masksToBounds = hidden
        if hidden {
            let shade = shade ?? CAGradientLayer()
            if self.shade == nil {
                self.shade = shade
                shade.colors = [Paint.white(1), Paint.white(1), Paint.white(0)]
                shade.actions = ["bounds": NSNull(), "position": NSNull(), "locations": NSNull()]
            }
            shade.frame = window.bounds
            shade.locations = [0, NSNumber(value: Double(max(0, (shown - 34) / shown))), 1]
            window.mask = shade
            look(at: 0...look.edge + shown)
        } else { window.mask = nil }
        ground.frame = CGRect(x: look.right ? width - wide : 0, y: 0, width: wide, height: shown + 2 * look.edge)
        edge?.frame = ground.bounds
        if look.bar { bar.frame = CGRect(x: 0, y: 0, width: 2.5, height: shown) }
        return shown + 2 * look.edge
    }
    override var extent: CGRect { ground.frame }
    override func rim(_ on: Bool, _ time: Double) {
        guard on || edge != nil else { return }
        let edge = edge ?? PlainLayer()
        if self.edge == nil {
            self.edge = edge
            (edge.cornerRadius, edge.cornerCurve, edge.borderWidth, edge.borderColor, edge.opacity) = (look.corner, .continuous, 1, Paint.white(0.5), 0)
            edge.frame = ground.bounds
            ground.addSublayer(edge)
        }
        if edge.opacity != (on ? 1 : 0) { edge.fade(to: on ? 1 : 0, time) }
    }
    override var used: CGFloat { ground.bounds.width }
    private var origin: CGPoint { CGPoint(x: ground.frame.minX + window.frame.minX, y: window.frame.minY) }
    /// The child there, and the place counted from its corner.
    private func child(at place: CGPoint) -> (Block, CGPoint)? {
        let inside = CGPoint(x: place.x - origin.x, y: place.y - origin.y)
        guard inside.y < window.bounds.height, let at = frames.firstIndex(where: { $0.minY <= inside.y && inside.y < $0.maxY }) else { return nil }
        return (children[at], CGPoint(x: inside.x, y: inside.y - frames[at].minY))
    }
    override var leaves: [Leaf] {
        zip(children, frames).flatMap { child, frame in
            child.leaves.map { Leaf(words: $0.words, at: CGPoint(x: $0.at.x + origin.x, y: $0.at.y + origin.y + frame.minY), joint: $0.joint) }
        }
    }
    override func mark(_ leaf: Int, _ range: Range<Int>?) {
        var at = leaf
        for child in children {
            let count = child.leaves.count
            if at < count { return child.mark(at, range) }
            at -= count
        }
    }
    private weak var pointed: Block?
    override func point(at place: CGPoint?) {
        let found = place.flatMap(child(at:))
        if let pointed, pointed !== found?.0 { pointed.point(at: nil) }
        pointed = found?.0
        found?.0.point(at: found?.1)
    }
    override func press(at place: CGPoint) -> (() -> Void)? { child(at: place).flatMap { $0.press(at: $1) } }
    override func hint(at place: CGPoint) -> String? { child(at: place).flatMap { $0.hint(at: $1) } }
    override func slide(by way: CGFloat, at place: CGPoint) -> Bool { child(at: place).map { $0.slide(by: way, at: $1) } ?? false }
    override func look(at part: ClosedRange<CGFloat>) {
        for (child, frame) in zip(children, frames) where frame.height > WordsLayer.long {
            let top = origin.y + frame.minY
            child.look(at: part.lowerBound - top...part.upperBound - top)
        }
    }
    override func turn(near: Bool) { super.turn(near: near); children.forEach { $0.turn(near: near) } }
}

// MARK: Steps

/// A light runs over words while something is being done. The system moves it.
@MainActor
final class SweepLayer: CALayer {
    private let light = CAGradientLayer()
    override init() {
        super.init()
        light.colors = [Paint.white(0), Paint.white(1), Paint.white(0)]
        (light.startPoint, light.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
        light.anchorPoint = .zero
        mask = light
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }
    override func action(forKey event: String) -> (any CAAction)? { nil }
    func run(over size: CGSize) {
        guard bounds.size != size || light.animation(forKey: "run") == nil else { return }
        bounds.size = size
        let wide = max(36, size.width * 0.55)
        light.bounds.size = CGSize(width: wide, height: size.height)
        light.position = CGPoint(x: -wide, y: 0)
        light.removeAnimation(forKey: "run")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let run = CABasicAnimation(keyPath: "position.x")
        (run.fromValue, run.toValue, run.duration, run.repeatCount) = (-wide, size.width, 1.15, .infinity)
        run.isRemovedOnCompletion = false
        light.add(run, forKey: "run")
    }
}

/// A quiet line that says what was done. It lights up under the pointer when there is something behind it.
final class LineBlock: Block {
    struct Line: Equatable {
        var key = "", icon = "", verb = "", subject = "", note = ""
        /// The name of a group of steps.
        var group = false
        var pending = false, opens = false, open = false
    }
    private var line = Line()
    private let icon = GlyphLayer(), verb = LabelLayer(), subject = LabelLayer(), note = LabelLayer(), arrow = GlyphLayer()
    private var glow: LabelLayer?, sweep: SweepLayer?
    private var lit = false
    private weak var shelf: Shelf?

    init(_ line: Line, on shelf: Shelf) {
        self.shelf = shelf
        super.init()
        [icon, verb, subject, note, arrow].forEach(root.addSublayer)
        icon.opacity = 0.48
        arrow.opacity = 0
        arrow.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        arrow.show("chevron.right", 8, .bold)
        take(line)
    }
    func take(_ next: Line) {
        guard next != line else { return }
        let turned = next.open != line.open && line.key == next.key
        line = next
        if let symbol = Self.symbol(next.icon) { icon.show(symbol, 11) }
        icon.isHidden = next.icon.isEmpty
        verb.write(Paint.words(next.verb, .systemFont(ofSize: 12.5), Paint.white(1)))
        subject.write(Paint.words(next.subject, .systemFont(ofSize: 12.5, weight: .medium), Paint.white(1)))
        note.write(Paint.words(next.note, next.group ? .monospacedSystemFont(ofSize: 11, weight: .regular) : .monospacedDigitSystemFont(ofSize: 12.5, weight: .regular), Paint.white(1)))
        if next.pending {
            let glow = glow ?? LabelLayer(), sweep = sweep ?? SweepLayer()
            if self.glow == nil { sweep.addSublayer(glow); root.addSublayer(sweep); (self.glow, self.sweep) = (glow, sweep) }
            glow.write(verb.text!)
        } else { sweep?.removeFromSuperlayer(); (glow, sweep) = (nil, nil) }
        paint()
        if turned {
            let turn = CATransform3DMakeRotation(next.open ? .pi / 2 : 0, 0, 0, 1), spin = CABasicAnimation(keyPath: "transform")
            (spin.fromValue, spin.duration, spin.timingFunction) = (arrow.transform, 0.2, CAMediaTimingFunction(name: .easeOut))
            arrow.transform = turn
            arrow.add(spin, forKey: "turn")
        } else { arrow.transform = CATransform3DMakeRotation(next.open ? .pi / 2 : 0, 0, 0, 1) }
    }
    private func paint() {
        let lit = line.opens && (lit || line.open), dim: Float = line.pending ? 0.6 : 1
        verb.opacity = (line.group ? lit ? 0.70 : 0.48 : lit ? 0.94 : 0.70) * dim
        sweep?.opacity = line.group ? 0.48 : 0.70
        subject.opacity = lit ? 0.70 : 0.48
        note.opacity = line.group ? 0.48 : 0.70
        arrow.opacity = lit ? 0.48 : 0
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        let height: CGFloat = 15, noted = !line.note.isEmpty, subjects = !line.subject.isEmpty
        var x: CGFloat = 0
        if !line.icon.isEmpty {
            icon.position = CGPoint(x: 0, y: ((height - icon.bounds.height) / 2 * 2).rounded() / 2)
            icon.anchorPoint = .zero
            x = 22
        }
        // The note and the arrow keep their room. What the step was about gives way first.
        let after = (noted ? note.width + 5 + (line.group ? 2 : 0) : 0) + (line.opens ? 12 : 0)
        let first = min(verb.width, max(0, width - x - after))
        verb.place(CGPoint(x: x, y: 0), room: first)
        if let sweep, let glow {
            sweep.position = CGPoint(x: x, y: 0)
            sweep.anchorPoint = .zero
            sweep.run(over: CGSize(width: max(1, first), height: height))
            glow.place(.zero, room: first)
        }
        x += first
        if subjects {
            let room = min(subject.width, max(0, width - x - 5 - after))
            subject.place(CGPoint(x: x + 5, y: 0), room: room)
            x += 5 + room
        }
        if noted { note.place(CGPoint(x: x + (line.group ? 7 : 5), y: line.group ? 1 : 0)); x += note.width + (line.group ? 7 : 5) }
        arrow.position = CGPoint(x: x + 5 + 3.5, y: height / 2)
        end = x + (line.opens ? 12 : 0)
        return height
    }
    private var end: CGFloat = 0
    override var used: CGFloat { end }
    override func point(at place: CGPoint?) {
        let next = place.map { $0.x < end + 4 } ?? false
        guard next != lit else { return }
        lit = next
        paint()
    }
    override func press(at place: CGPoint) -> (() -> Void)? {
        guard line.opens, place.x < end + 4 else { return nil }
        return { [weak shelf, line] in shelf?.flip(line.key) }
    }
    var spoken: String { [line.verb, line.subject, line.note].filter { !$0.isEmpty }.joined(separator: " ") }

    /// bb names its icons; these are the closest ones the Mac has.
    private static func symbol(_ icon: String) -> String? {
        switch icon {
        case "": nil
        case "Terminal": "apple.terminal"
        case "Eye": "eye"
        case "FileText": "doc.text"
        case "EditFile": "square.and.pencil"
        case "Folder": "folder"
        case "Search": "magnifyingglass"
        case "Globe", "Browser": "globe"
        case "Palette": "paintpalette"
        case "ListTodo": "checklist"
        case "AiBrain01": "brain"
        case "CircleArrowShrink": "arrow.down.right.and.arrow.up.left.circle"
        case "Clean": "eraser"
        case "UserRound", "UserRoundPlus": "person"
        case "Puzzle": "puzzlepiece.extension"
        case "Toolbox": "wrench.and.screwdriver"
        case "Zap": "bolt"
        case "Lock": "lock"
        case "Info": "info.circle"
        case "CircleQuestion": "questionmark.circle"
        case "AlertCircle", "AlertTriangle": "exclamationmark.circle"
        default: "gearshape"
        }
    }
}

// MARK: Messages from elsewhere

/// Who has written into this thread, or what has happened to one of its helpers. A click leads there.
final class SenderBlock: Block {
    private let dot = PlainLayer(), sign = SignDrawing(size: Signs.box), name = LabelLayer(), word = LabelLayer()
    private var watch: Watch?
    private let sender: Sender
    private weak var shelf: Shelf?
    private var end: CGFloat = 0
    init(_ sender: Sender, on shelf: Shelf) {
        (self.sender, self.shelf) = (sender, shelf)
        super.init()
        [dot, sign.root, name, word].forEach(root.addSublayer)
        let status: ThreadStatus = switch sender.event {
        case .done: .done
        case .failed: .failed
        case .message, .stopped, .note: .idle
        case .needs: .needs
        }
        dot.cornerRadius = 3.5
        dot.backgroundColor = Paint.status(status)
        sign.show(status, background: false, moves: false)
        watch = Watch { [weak self, weak shelf] in
            guard let self, let shelf else { return }
            (dot.isHidden, sign.root.isHidden) = (shelf.model.monochrome, !shelf.model.monochrome)
        }
        name.write(Paint.words(sender.title, .systemFont(ofSize: 12, weight: .semibold), sender.threadId == nil ? Paint.soft : Paint.text))
        word.write(Paint.words(sender.word, .systemFont(ofSize: 12), Paint.faint))
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        dot.frame = CGRect(x: 0, y: 4, width: 7, height: 7)
        sign.root.position = CGPoint(x: 3.5 - Signs.box / 2, y: 7.5 - Signs.box / 2)
        let after = sender.word.isEmpty ? 0 : word.width + 6, room = min(name.width, max(0, width - 14 - after))
        name.place(CGPoint(x: 14, y: 0), room: room)
        word.place(CGPoint(x: 14 + room + 6, y: 0))
        end = 14 + room + after
        return 15
    }
    override var used: CGFloat { end }
    override func point(at place: CGPoint?) { name.opacity = sender.threadId != nil && place.map { $0.x < end } == true ? 1 : 0.85 }
    override func press(at place: CGPoint) -> (() -> Void)? {
        guard let id = sender.threadId, place.x < end + 4 else { return nil }
        return { [weak shelf] in shelf?.model.openChat(id) }
    }
    override func hint(at place: CGPoint) -> String? { sender.threadId != nil && place.x < end ? "Open the thread" : nil }
}

/// Unfolds what was too long.
final class MoreBlock: Block {
    private let label = LabelLayer(), key: String
    private weak var shelf: Shelf?
    init(_ title: String, _ key: String, on shelf: Shelf) {
        (self.key, self.shelf) = (key, shelf)
        super.init()
        label.write(Paint.words(title, .systemFont(ofSize: 12, weight: .medium), Paint.white(1)))
        label.opacity = 0.48
        root.addSublayer(label)
    }
    override func measure(_ width: CGFloat) -> CGFloat { label.place(.zero); return 15 }
    override var used: CGFloat { label.width }
    override func point(at place: CGPoint?) { label.opacity = place.map { $0.x < used + 4 } == true ? 0.70 : 0.48 }
    override func press(at place: CGPoint) -> (() -> Void)? { place.x < used + 4 ? { [weak shelf, key] in shelf?.flip(key) } : nil }
}

// MARK: Pictures

@MainActor
final class SpinLayer: CALayer {
    init(_ size: CGFloat) {
        super.init()
        let ring = CAGradientLayer(), shape = CAShapeLayer(), wide = size * 0.14
        bounds.size = CGSize(width: size + wide, height: size + wide)
        ring.type = .conic
        (ring.startPoint, ring.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 0.5))
        ring.colors = [Paint.white(0), Paint.white(1), Paint.white(1)]
        ring.locations = [0, 0.7, 1]
        ring.frame = bounds
        shape.path = CGPath(ellipseIn: bounds.insetBy(dx: wide / 2, dy: wide / 2), transform: nil)
        (shape.fillColor, shape.strokeColor, shape.lineWidth, shape.lineCap, shape.strokeEnd) = (nil, Paint.white(1), wide, .round, 0.7)
        ring.mask = shape
        addSublayer(ring)
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        (turn.fromValue, turn.toValue, turn.duration, turn.repeatCount, turn.isRemovedOnCompletion) = (0, 2 * Double.pi, 0.8, .infinity, false)
        ring.add(turn, forKey: "turn")
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }
    override func action(forKey event: String) -> (any CAAction)? { nil }
}

final class PictureBlock: Block {
    private let part: ChatPart, most: CGFloat, layer = PlainLayer(), failure = LabelLayer()
    private var image: NSImage?, spinner: SpinLayer?, task: Task<Void, Never>?, failed = false
    private weak var shelf: Shelf?
    init(_ part: ChatPart, most: CGFloat, on shelf: Shelf) {
        (self.part, self.most, self.shelf) = (part, most, shelf)
        super.init()
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.contentsGravity = .resizeAspectFill
        layer.minificationFilter = .trilinear
        root.addSublayer(layer)
        root.addSublayer(failure)
        if let ready = shelf.model.media.ready(part, in: shelf.thread) { show(ready) } else {
            layer.backgroundColor = Paint.fill
            let spinner = SpinLayer(13)
            layer.addSublayer(spinner)
            self.spinner = spinner
        }
    }
    private func show(_ next: NSImage) {
        image = next
        spinner?.removeFromSuperlayer()
        spinner = nil
        layer.backgroundColor = nil
        (layer.borderColor, layer.borderWidth) = (Paint.line, 1)
        layer.contents = next.layerContents(forContentsScale: WordsLayer.scale)
    }
    override func turn(near: Bool) {
        super.turn(near: near)
        guard near, image == nil, !failed, task == nil, let shelf else { return }
        task = Task { [weak self, part, thread = shelf.thread, media = shelf.model.media] in
            do {
                let image = try await media.image(part, in: thread)
                guard let self else { return }
                now { self.show(image) }
            } catch {
                guard let self else { return }
                failed = true
                layer.isHidden = true
                failure.write(Paint.words("\((part.path as NSString?)?.lastPathComponent ?? "Picture"): \(error.localizedDescription)", .systemFont(ofSize: 12), Paint.faint))
            }
            if let self { self.shelf?.resized(self) }
        }
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        if failed { failure.place(.zero, room: width); return failure.height }
        guard let image, image.size.width > 0, image.size.height > 0 else {
            layer.frame = CGRect(x: 0, y: 0, width: width, height: 150)
            spinner?.position = CGPoint(x: width / 2, y: 75)
            return 150
        }
        let scale = min(1, width / image.size.width, most / image.size.height)
        layer.frame = CGRect(x: 0, y: 0, width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        return layer.bounds.height
    }
    override var used: CGFloat { image == nil ? width : layer.bounds.width }
    override func press(at place: CGPoint) -> (() -> Void)? {
        guard image != nil, layer.frame.contains(place) else { return nil }
        return { [weak shelf, part, layer] in
            guard let shelf else { return }
            if let link = part.link.flatMap(URL.init) { shelf.follow(link) } else { shelf.enlarge(part, from: layer) }
        }
    }
    override func hint(at place: CGPoint) -> String? { image != nil && layer.frame.contains(place) ? part.link ?? "Enlarge" : nil }
}

/// Pictures and files the user has sent. They know them already, so small ones will do, and a click opens the original.
final class SentBlock: Block {
    @MainActor private final class Stamp {
        let part: ChatPart, layer = PlainLayer(), chip: Chip?
        var image: NSImage?, frame = CGRect.zero, failed = false
        init(_ part: ChatPart) { (self.part, chip) = (part, part.kind == .file ? Chip(part) : nil) }
        /// It can be opened.
        var ready: Bool { image != nil || chip != nil }
        var width: CGFloat { chip?.width ?? image.map(Thumb.width) ?? 80 }
    }
    /// The same as `FileChip`.
    @MainActor private final class Chip {
        let width: CGFloat, icon = PlainLayer(), name = LabelLayer(), note = LabelLayer()
        init(_ part: ChatPart) {
            let title = part.name ?? ""
            width = FileChip.width(title, part.size)
            icon.contents = FileChip.icon(of: title).layerContents(forContentsScale: WordsLayer.scale)
            icon.contentsGravity = .resizeAspect
            icon.frame = CGRect(x: FileChip.lead, y: (Thumb.height - FileChip.icon) / 2, width: FileChip.icon, height: FileChip.icon)
            name.write(FileChip.title(title))
            if let size = part.size { note.write(FileChip.note(size)) }
            let high = name.height + (part.size == nil ? 0 : 1 + note.height), top = ((Thumb.height - high) / 2).rounded(), room = width - FileChip.words - FileChip.tail
            name.place(CGPoint(x: FileChip.words, y: top), room: room)
            if part.size != nil { note.place(CGPoint(x: FileChip.words, y: top + name.height + 1), room: room) }
        }
        func stand(on layer: CALayer) { for part in [icon, name, note] { layer.addSublayer(part) } }
    }
    private let stamps: [Stamp]
    private var task: Task<Void, Never>?
    private weak var shelf: Shelf?
    init(_ parts: [ChatPart], on shelf: Shelf) {
        (stamps, self.shelf) = (parts.map(Stamp.init), shelf)
        super.init()
        for stamp in stamps {
            let layer = stamp.layer
            layer.cornerRadius = Thumb.corner
            layer.cornerCurve = .continuous
            layer.masksToBounds = true
            layer.backgroundColor = Paint.fill
            layer.contentsGravity = .resizeAspectFill
            layer.minificationFilter = .trilinear
            root.addSublayer(layer)
            if let chip = stamp.chip {
                chip.stand(on: layer)
                (layer.borderColor, layer.borderWidth) = (Paint.white(0.13), 0.8)
            } else if let ready = shelf.model.media.ready(stamp.part, in: shelf.thread) { show(ready, stamp) }
        }
    }
    private func show(_ image: NSImage, _ stamp: Stamp) {
        stamp.image = image
        stamp.layer.backgroundColor = nil
        stamp.layer.contents = image.layerContents(forContentsScale: WordsLayer.scale)
        (stamp.layer.borderColor, stamp.layer.borderWidth) = (Paint.white(0.18), 0.8)
    }
    override func turn(near: Bool) {
        super.turn(near: near)
        guard near, task == nil, stamps.contains(where: { !$0.ready && !$0.failed }), let shelf else { return }
        task = Task { [weak self, thread = shelf.thread, media = shelf.model.media] in
            for stamp in self?.stamps ?? [] where !stamp.ready {
                do { let image = try await media.image(stamp.part, in: thread); now { self?.show(image, stamp) } } catch { stamp.failed = true }
            }
            if let self { self.shelf?.resized(self) }
        }
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        let room = min(440, width), high = Thumb.height
        var rows: [[Stamp]] = [], wide: CGFloat = .infinity, y: CGFloat = 0
        for stamp in stamps {
            let next = stamp.width
            if wide + 8 + next > room { rows.append([stamp]); wide = next } else { rows[rows.count - 1].append(stamp); wide += 8 + next }
        }
        for row in rows {
            var x = width - row.reduce(CGFloat(row.count - 1) * 8) { $0 + $1.width }
            for stamp in row {
                stamp.frame = CGRect(x: x, y: y, width: stamp.width, height: high)
                stamp.layer.frame = stamp.frame
                x += stamp.frame.width + 8
            }
            y += high + 8
        }
        return max(0, y - 8)
    }
    override func press(at place: CGPoint) -> (() -> Void)? {
        guard let stamp = stamps.first(where: { $0.ready && $0.frame.contains(place) }) else { return nil }
        return { [weak shelf] in if let shelf { if stamp.part.kind == .file { shelf.model.open(stamp.part, in: shelf.thread) } else { shelf.enlarge(stamp.part, from: stamp.layer) } } }
    }
    override var extent: CGRect { stamps.reduce(.null) { $0.union($1.frame) } }
    override func hint(at place: CGPoint) -> String? { stamps.first { $0.ready && $0.frame.contains(place) }.map { $0.part.kind == .file ? "Open \($0.part.name ?? "")" : "Enlarge" } }
}

// MARK: SwiftUI

/// What has fields, buttons or a browser in it stays with SwiftUI. While something moves it keeps its width.
final class HostBlock: Block {
    private struct Sized<Content: View>: View {
        let tell: (CGFloat) -> Void
        let content: Content
        var body: some View { content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tell($0) } }
    }
    private final class Hosting: NSHostingController<AnyView> {}
    private let host: Hosting
    private let fixed: CGFloat?
    override var fills: Bool { filling }
    private let filling: Bool
    private weak var shelf: Shelf?
    override var view: NSView? { host.view }
    override var flows: Bool { fixed != nil }

    /// `fixed`: it needs this much height at any width, and nobody has to ask.
    init(_ content: some View, fixed: CGFloat? = nil, fills: Bool = false, on shelf: Shelf) {
        (self.fixed, filling, self.shelf) = (fixed, fills, shelf)
        host = Hosting(rootView: AnyView(EmptyView()))
        host.sizingOptions = []
        host.view.wantsLayer = true
        host.safeAreaRegions = []
        super.init(host.view.layer!)
        host.rootView = wrap(content)
    }
    private func wrap(_ content: some View) -> AnyView {
        guard let shelf else { return AnyView(content) }
        return AnyView(Hung(fills: fills) { Sized(tell: { [weak self] in self?.told($0) }, content: content) }
            .environment(shelf.model).environment(shelf.geometry).environment(\.colorScheme, .dark).tint(.white)
            .environment(\.openURL, OpenURLAction { [weak shelf] in shelf?.follow($0); return .handled }))
    }
    func take(_ content: some View) { host.rootView = wrap(content) }
    private var known: CGFloat?
    private func told(_ next: CGFloat) {
        guard fixed == nil, !fills, next != known, width > 0 else { return }
        known = next
        if next != height { shelf?.resized(self) }
    }
    override func measure(_ width: CGFloat) -> CGFloat {
        if let fixed { return fixed }
        if fills { return shelf?.pane ?? 100 }
        let height = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
        known = height
        return height
    }
}
