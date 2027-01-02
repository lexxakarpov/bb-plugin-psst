import AppKit
import PsstCore
import SwiftUI

/// A round button with a symbol. It looks like `IconButton`, and works the same however much moves around it.
@MainActor
final class GlyphButton: NSView {
    private let ground = PlainLayer(), glyph = GlyphLayer()
    private var spinner: SpinLayer?, area: NSTrackingArea?, down = false
    private let symbol: String, action: () -> Void
    private(set) var hovering = false { didSet { if hovering != oldValue { paint() } } }
    /// It stands on a ground of its own, over a picture.
    var stands = false { didSet { ground.backgroundColor = stands ? CGColor(gray: 0.16, alpha: 0.82) : Paint.hover; paint() } }
    /// Says for a moment that it is done.
    func tick() {
        glyph.show("checkmark", 11.5, .semibold)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in if let self { glyph.show(symbol, 12.5, .medium) } }
    }
    var spins = false {
        didSet {
            guard spins != oldValue else { return }
            spinner?.removeFromSuperlayer()
            spinner = nil
            if spins {
                let next = SpinLayer(11)
                next.position = CGPoint(x: 13, y: 13)
                layer?.addSublayer(next)
                spinner = next
            }
            paint()
        }
    }

    /// What it does, and what else there is to say.
    func hint(_ help: String) {
        guard help != toolTip else { return }
        toolTip = help
        setAccessibilityLabel(help)
    }
    init(_ symbol: String, _ help: String, action: @escaping () -> Void) {
        (self.symbol, self.action) = (symbol, action)
        super.init(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        ground.frame = bounds
        ground.cornerRadius = 13
        ground.backgroundColor = Paint.hover
        ground.opacity = 0
        glyph.show(symbol, 12.5, .medium)
        glyph.position = CGPoint(x: 13, y: 13)
        layer?.addSublayer(ground)
        layer?.addSublayer(glyph)
        toolTip = help
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(help)
        paint()
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func paint() {
        now {
            glyph.opacity = spins ? 0 : hovering ? 0.94 : 0.70
            ground.opacity = stands || hovering && !spins ? down ? 1.6 : 1 : 0
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    /// It has been moved under the pointer, or away from it.
    func look() { hovering = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false && !isHiddenOrHasHiddenAncestor }
    override func mouseDown(with event: NSEvent) { down = true; hovering = true; paint() }
    override func mouseDragged(with event: NSEvent) { hovering = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        guard down else { return }
        down = false
        paint()
        if !spins, bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
    override func accessibilityPerformPress() -> Bool { if !spins { action() }; return !spins }
}

/// A word that can be clicked. It lights up while the pointer is on it.
@MainActor
final class WordButton: NSView {
    static let height: CGFloat = 20
    private let ground = PlainLayer(), label = LabelLayer(), action: () -> Void
    private var title = ""
    /// The pointer is on it. Whoever shows it knows that.
    var hovering = false { didSet { if hovering != oldValue { paint() } } }
    /// Otherwise it only says why there is nothing to press.
    private(set) var live = true
    init(_ title: String, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        ground.cornerRadius = Self.height / 2
        ground.backgroundColor = Paint.hover
        ground.opacity = 0
        layer?.addSublayer(ground)
        layer?.addSublayer(label)
        setAccessibilityElement(true)
        name(title)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func name(_ title: String) { write(title, live: true) }
    func tell(_ reason: String) { write(reason, live: false) }
    private func write(_ next: String, live: Bool) {
        guard next != title || live != self.live else { return }
        (title, self.live) = (next, live)
        setAccessibilityRole(live ? .button : .staticText)
        setAccessibilityLabel(title)
        paint()
        frame.size = CGSize(width: label.width + 16, height: Self.height)
        now {
            ground.frame = bounds
            label.place(CGPoint(x: 8, y: ((Self.height - label.height) / 2).rounded()))
        }
    }
    private func paint() {
        let lit = live && hovering
        now { label.write(Paint.words(title, .systemFont(ofSize: 11.5), lit ? Paint.white(1) : Paint.faint)) }
        if ground.opacity != (lit ? 1 : 0) { ground.fade(to: lit ? 1 : 0, 0.12) }
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if live, bounds.contains(convert(event.locationInWindow, from: nil)) { action() } }
    override func accessibilityPerformPress() -> Bool {
        if live { action() }
        return live
    }
}

/// A ring that fills as the context of an agent does.
final class RingLayer: CALayer {
    static let size: CGFloat = 11
    private let track = CAShapeLayer(), fill = CAShapeLayer()
    override init() {
        super.init()
        let wide: CGFloat = 2.5
        bounds.size = CGSize(width: Self.size, height: Self.size)
        let middle = CGPoint(x: Self.size / 2, y: Self.size / 2), path = CGMutablePath()
        // From the top, and round with the clock. The view it stands in counts from the top as well.
        path.addArc(center: middle, radius: (Self.size - wide) / 2, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: false)
        for shape in [track, fill] {
            (shape.path, shape.fillColor, shape.lineWidth, shape.lineCap) = (path, nil, wide, .round)
            shape.actions = ["strokeEnd": NSNull(), "strokeColor": NSNull()]
            addSublayer(shape)
        }
        track.strokeColor = Paint.white(0.18)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }
    override func action(forKey event: String) -> (any CAAction)? { nil }

    func show(_ context: ContextUse, lit: Bool, mono: Bool) {
        // The round end alone would already look like a few percent.
        (fill.strokeEnd, fill.isHidden) = (max(context.share, 0.01), context.percent == 0)
        fill.strokeColor = switch context.level {
        case .soft: lit ? Paint.white(0.94) : Paint.soft
        case _ where mono: Paint.white(0.94)
        case .risk: NSColor(Ink.risk).cgColor
        case .failed: NSColor(Ink.failed).cgColor
        }
    }
}

/// What works in a chat, and how full its head is. A click offers the others.
@MainActor
final class RunsButton: NSView {
    static let height: CGFloat = 22, margin: CGFloat = 7
    private let ground = PlainLayer(), name = LabelLayer(), effort = LabelLayer(), ring = RingLayer()
    private var area: NSTrackingArea?, down = false
    private let action: () -> Void
    private var hovering = false { didSet { if hovering != oldValue { paint() } } }
    /// Its menu is open.
    var held = false { didSet { if held != oldValue { paint() } } }
    /// Of what stands in it. It stands where it would stand without a button.
    var width: CGFloat { lead + name.width + (effort.width > 0 ? 5 + effort.width : 0) }
    private var lead: CGFloat { context == nil ? 0 : RingLayer.size + 6 }

    init(action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        ground.cornerRadius = Self.height / 2
        ground.backgroundColor = Paint.hover
        ground.opacity = 0
        for next in [ground, name, effort, ring] { layer?.addSublayer(next) }
        hint("")
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func hint(_ keys: String) { self.keys = keys; explain() }
    private var keys = ""
    private func explain() {
        let filled = context.map { "Context: \($0.percent)% used, \($0.words) tokens" }
        toolTip = ["Change the model" + keys, filled].compactMap { $0 }.joined(separator: "\n")
        setAccessibilityLabel(["Model: \(words.0) \(words.1)", filled].compactMap { $0 }.joined(separator: ". "))
    }
    private var words = ("", ""), context: ContextUse?, mono = false
    func show(_ model: String, _ level: String, _ context: ContextUse?, mono: Bool) {
        guard words != (model, level) || context != self.context || mono != self.mono else { return }
        (words, self.context, self.mono) = ((model, level), context, mono)
        explain()
        paint()
    }
    func put(right: CGFloat, middle: CGFloat) {
        frame = CGRect(x: right - width - Self.margin, y: middle - Self.height / 2, width: width + 2 * Self.margin, height: Self.height)
        ground.frame = bounds
        ring.position = CGPoint(x: Self.margin + RingLayer.size / 2, y: Self.height / 2)
        name.place(CGPoint(x: Self.margin + lead, y: Self.height / 2 - 7.5))
        effort.place(CGPoint(x: Self.margin + lead + name.width + 5, y: Self.height / 2 - 7.5))
    }
    private func paint() {
        let lit = hovering || held
        now {
            name.write(Paint.words(words.0, .systemFont(ofSize: 12), lit ? Paint.white(0.94) : Paint.soft))
            effort.write(Paint.words(words.1, .systemFont(ofSize: 12), lit ? Paint.soft : Paint.faint))
            ground.opacity = lit ? down ? 1.6 : 1 : 0
            ring.isHidden = context == nil
            if let context { ring.show(context, lit: lit, mono: mono) }
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    func look() { hovering = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false && !isHiddenOrHasHiddenAncestor }
    override func mouseDown(with event: NSEvent) { down = true; hovering = true; paint() }
    override func mouseDragged(with event: NSEvent) { hovering = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        guard down else { return }
        down = false
        paint()
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
    override func accessibilityPerformPress() -> Bool { action(); return true }
}

/// The thread that this one has come from, before its name. A click opens it.
@MainActor
private final class OriginButton: NSView {
    private static let height: CGFloat = 22, margin: CGFloat = 6
    /// For the sign that leads from it to the name.
    private static let way: CGFloat = 18
    private let ground = PlainLayer(), glyph = GlyphLayer(), title = LabelLayer(), arrow = LabelLayer()
    private var from: HeadView.Face.From?, area: NSTrackingArea?, down = false
    private let action: () -> Void
    private var hovering = false { didSet { if hovering != oldValue { paint() } } }
    init(action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        ground.cornerRadius = Self.height / 2
        ground.backgroundColor = Paint.hover
        ground.opacity = 0
        for next in [ground, glyph, title, arrow] { layer?.addSublayer(next) }
        arrow.write(Paint.words("›", .systemFont(ofSize: 13), Paint.faint))
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.link)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(_ next: HeadView.Face.From?) {
        from = next
        guard let next else { return }
        glyph.isHidden = next.origin.sign == nil
        if let sign = next.origin.sign { glyph.show(sign, 9.5, .semibold) }
        toolTip = "\(next.origin.words): \(next.title)"
        setAccessibilityLabel(toolTip)
        paint()
    }
    private var lead: CGFloat { from?.origin.sign == nil ? 0 : 15 }
    /// Its words begin at `left`. `name`: what the name beside it would like to have, which is cut only after this has become short.
    /// The answer is how much of the room it takes.
    func put(left: CGFloat, middle: CGFloat, room: CGFloat, name: CGFloat, wide: Bool) -> CGFloat {
        let full = lead + title.width + Self.way, least = min(full, wide ? 80 : 64), takes = min(full, max(least, room - name))
        isHidden = from == nil || room - takes < 70 || !wide && room - name < least
        guard !isHidden else { return 0 }
        let words = takes - Self.way
        frame = CGRect(x: left - Self.margin, y: middle - Self.height / 2, width: takes + Self.margin, height: Self.height)
        ground.frame = CGRect(x: 0, y: 0, width: words + 2 * Self.margin, height: Self.height)
        glyph.position = CGPoint(x: Self.margin + 5, y: Self.height / 2)
        title.place(CGPoint(x: Self.margin + lead, y: Self.height / 2 - 8), room: words - lead)
        arrow.place(CGPoint(x: Self.margin + words + 6, y: Self.height / 2 - 8.5))
        return takes
    }
    private func paint() {
        now {
            title.write(Paint.words(from?.title ?? "", .systemFont(ofSize: 13), hovering ? Paint.white(0.94) : Paint.soft))
            glyph.opacity = hovering ? 0.94 : 0.62
            ground.opacity = hovering ? down ? 1.6 : 1 : 0
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    func look() { hovering = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false && !isHiddenOrHasHiddenAncestor }
    override func mouseDown(with event: NSEvent) { down = true; hovering = true; paint() }
    override func mouseDragged(with event: NSEvent) { hovering = bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) {
        guard down else { return }
        down = false
        paint()
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
    override func accessibilityPerformPress() -> Bool { action(); return true }
}

/// The branch a thread works on, when it has a copy of the project for itself. It looks like the button of the same choice
/// below a new task, and is part of the head it stands in.
@MainActor
private final class BranchTag: NSView {
    private static let height: CGFloat = 20, lead: CGFloat = 23, tail: CGFloat = 9
    private let ground = PlainLayer(), glyph = GlyphLayer(), name = LabelLayer()
    private var branch = ""
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        ground.cornerRadius = Self.height / 2
        ground.backgroundColor = Paint.fill
        glyph.show(IslandModel.Files.way(.worktree).symbol(nil), 9.5, .semibold)
        glyph.opacity = 0.62
        glyph.position = CGPoint(x: 14, y: Self.height / 2)
        for next in [ground, glyph, name] { layer?.addSublayer(next) }
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    func show(_ next: String) {
        guard next != branch else { return }
        branch = next
        name.write(Paint.words(next, .systemFont(ofSize: 11.5, weight: .medium), Paint.soft))
        toolTip = "It works in a worktree, a copy of the project on the branch \(next)"
        setAccessibilityLabel(toolTip)
    }
    func put(left: CGFloat, middle: CGFloat, room: CGFloat) {
        // Of a name cut down to a few letters nothing can be read, but the sign alone says enough.
        let words = min(name.width, 170, room - Self.lead - Self.tail), shown = words >= min(name.width, 40)
        isHidden = branch.isEmpty || room < 28
        name.isHidden = !shown
        frame = CGRect(x: left, y: middle - Self.height / 2, width: shown ? Self.lead + words + Self.tail : 28, height: Self.height)
        ground.frame = bounds
        name.place(CGPoint(x: Self.lead, y: Self.height / 2 - 7), room: max(0, words))
    }
}

/// The name of a chat or of a file, and what can be done with it. All of it that is no button is there to take it by.
@MainActor
final class HeadView: NSView {
    static let height: CGFloat = 30
    private let model: IslandModel, geometry: Geometry, id: String
    private var back: GlyphButton!, outside: GlyphButton!, close: GlyphButton!
    private let buttons = NSView()
    private let name = LabelLayer(), project = LabelLayer(), icon = GlyphLayer(), branch = BranchTag(), spinner = SpinLayer(10)
    private var runs: RunsButton!, origin: OriginButton!
    private let dot: NSHostingView<AnyView>
    private var field: NSHostingView<AnyView>?
    private var area: NSTrackingArea?
    private var hovering = false { didSet { if hovering != oldValue { paint(0.12) } } }

    /// What it shows.
    struct Face: Equatable {
        /// `worktree`: the branch of the copy of the project it works in.
        var thread = "", title = ""
        /// The thread it has come from.
        struct From: Equatable { let origin: Origin, title: String }
        var from: From?
        var project = "", worktree = "", model = "", effort = ""
        var context: ContextUse?
        /// Nothing is told by a colour alone.
        var mono = false
        var status = ThreadStatus.idle, background = false, unread = false, forking = false
        /// The new name so far, while it is being changed.
        var typed: String?
        /// It is the one that is written to; there are others; it is the first of them; there is another place for it.
        var front = true, several = false, first = true, movable = false
        /// What its buttons say of their keys.
        var keys = Shortcuts()
        /// The list of models is open for it.
        var choosing = false
        /// `back`: it was opened from another file. `page`: it is a page out of a message.
        struct File: Equatable { let path: String, name: String, icon: String, here: Bool, attached: Bool, back: Bool, page: ChatPart? }
        /// It is a file. Its folder stands in the place of the project.
        var file: File?
    }
    private var face = Face()

    init(_ id: String, model: IslandModel, geometry: Geometry) {
        (self.id, self.model, self.geometry) = (id, model, geometry)
        dot = NSHostingView(rootView: AnyView(EmptyView()))
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let isFile = Tiles.owner(of: id) != nil
        back = GlyphButton("chevron.left", isFile ? "Back to the file before (Esc)" : "Back (Esc)") { [weak self] in
            guard let self else { return }
            if isFile { self.model.leaveFile(of: face.thread) } else { self.model.openComposer() }
        }
        outside = GlyphButton("arrow.up.right", "Open in \(isFile ? Link.browserName : "the browser")") { [weak self] in if let self, let page = face.file?.page { self.model.browse(page, in: face.thread) } }
        close = GlyphButton("xmark", "Close") { [weak self] in if let self { self.model.close(tile) } }
        runs = RunsButton { [weak self] in
            guard let self else { return }
            self.model.focus(face.thread, keyboard: false)
            self.model.toggleMenu(.runs)
        }
        origin = OriginButton { [weak self] in
            guard let self, let from = face.from else { return }
            self.model.focus(face.thread, keyboard: false)
            self.model.openChat(from.origin.id)
        }
        for label in [name, project, icon, spinner] { layer?.addSublayer(label) }
        icon.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        icon.opacity = 0.70
        dot.isHidden = isFile
        dot.sizingOptions = []
        dot.safeAreaRegions = []
        dot.frame.size = CGSize(width: 33, height: 33)
        addSubview(back)
        addSubview(dot)
        addSubview(runs)
        addSubview(origin)
        addSubview(branch)
        buttons.wantsLayer = true
        [outside, close].forEach { buttons.addSubview($0!) }
        addSubview(buttons)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(_ next: Face) {
        guard next != face || name.text == nil else { return }
        let old = face, first = name.text == nil
        face = next
        now {
            // Out of sight while the name is being changed, it still says how much room the new one takes.
            name.write(Paint.words(next.typed.map { $0.isEmpty ? NameField.empty : $0 } ?? next.title, .systemFont(ofSize: 13, weight: .semibold), Paint.white(1)))
            origin.show(next.from)
            project.write(Paint.words(next.project, .systemFont(ofSize: 12), Paint.faint))
            runs.show(next.model, next.effort, next.context, mono: next.mono)
            runs.held = next.choosing
            back.isHidden = !goesBack
            close.isHidden = !next.several && next.file == nil
            if let file = next.file { icon.show(file.icon, 12.5) }
            toolTip = next.file.flatMap { $0.path.isEmpty ? nil : $0.path }
            outside.isHidden = next.file?.page == nil
            (spinner.isHidden, dot.isHidden) = (!next.forking, next.forking || next.file != nil)
            branch.show(next.worktree)
            place()
        }
        if first || old.keys != next.keys {
            if next.file == nil {
                let steps = [Shortcuts.Action.nextThread, .previousThread].compactMap { next.keys[$0].first?.shown }
                back.hint("Back (Esc)" + (steps.count == 2 ? ". \(steps[0]) and \(steps[1]) go through the threads" : ""))
            }
            close.hint("Close" + model.hint(.close))
            runs.hint(model.hint(.model))
        }
        if next.file == nil, first || old.keys != next.keys || old.thread != next.thread || old.status != next.status || old.background != next.background || old.unread != next.unread {
            let thread = next.thread
            let hold = HoldDot(status: next.status, background: next.background, next: next.unread ? .done : nil, help: "Hold to mark unread" + model.hint(.unread)) { [weak self] in self?.model.setAside(thread) }
            dot.rootView = AnyView(Sleeper { hold }.frame(width: 33, height: 33).environment(model).environment(geometry).environment(\.colorScheme, .dark))
        }
        if next.typed != nil, field == nil {
            let next = NSHostingView(rootView: AnyView(NameField(bold: true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).environment(model).environment(geometry).environment(\.colorScheme, .dark).tint(.white)))
            next.sizingOptions = []
            next.safeAreaRegions = []
            addSubview(next)
            field = next
            now { place() }
        } else if next.typed == nil, let old = field { old.removeFromSuperview(); field = nil }
        name.isHidden = next.typed != nil
        setAccessibilityLabel(next.title)
        paint(first ? 0 : 0.15)
    }

    override func layout() { super.layout(); now { place() } }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        now { place() }
    }
    private var goesBack: Bool { face.file?.back ?? face.first }
    /// Its place in the window. While the next chat is being read, that is still named after the last one.
    private var tile: String { face.file == nil ? face.thread : id }
    private var wide: Bool { bounds.width > 430 }
    /// With many chats, only the one that is meant shows its buttons. Where there is room, nothing moves for them.
    private var armed: Bool { !face.several || hovering || face.front }
    private var roomy: Bool { bounds.width > 300 }
    private func place() {
        let middle: CGFloat = 17, row: [GlyphButton] = face.file == nil ? [close] : outside.isHidden ? [close] : [outside, close]
        let count = CGFloat(face.file == nil && !face.several ? 0 : row.count), right = bounds.width - 10
        var left: CGFloat = goesBack ? 10 : 18
        if goesBack { back.setFrameOrigin(CGPoint(x: left, y: middle - 13)); left += 34 }
        dot.setFrameOrigin(CGPoint(x: left + 3.5 - 16.5, y: middle - 16.5))
        icon.position = CGPoint(x: left + 5, y: middle)
        spinner.position = CGPoint(x: left + 3.5, y: middle)
        left += face.file == nil ? 15 : 19
        buttons.frame = CGRect(x: right - 26 * count, y: middle - 13, width: 26 * count, height: 26)
        for (at, button) in row.enumerated() { button.setFrameOrigin(CGPoint(x: CGFloat(at) * 26, y: 0)) }
        var end = count == 0 ? right - 4 : roomy || armed ? buttons.frame.minX - 8 : right
        project.isHidden = !wide
        runs.isHidden = !wide || face.model.isEmpty
        if !runs.isHidden {
            runs.put(right: end, middle: middle)
            end -= runs.width + 8
        }
        // The project goes before this one gets shorter, and this one before the name does.
        left += origin.put(left: left, middle: middle, room: max(0, end - left), name: name.width, wide: wide)
        let room = max(0, end - left)
        name.place(CGPoint(x: left, y: middle - 8), room: room)
        // Its caret stands up to 6 points behind it, and is to keep away from what comes next.
        field?.frame = CGRect(x: left, y: middle - 13, width: max(0, room - 6), height: 26)
        // It gives way to the name, also while that is being typed, and goes before only a letter or two are left of it.
        let rest = max(0, room - name.width - 8)
        project.place(CGPoint(x: left + min(room, name.width) + 8, y: middle - 7.5), room: rest)
        let named = rest >= min(project.width, 36)
        project.fade(to: named ? 1 : 0, face.typed == nil ? 0 : 0.12)
        branch.put(left: left + min(room, name.width) + 8 + (named && project.width > 0 ? project.width + 8 : 0), middle: middle, room: wide && named ? rest - project.width - 8 : 0)
    }
    /// Where the list of models hangs from, in the window: below the model, or without room for that below the name, where it
    /// begins.
    var choice: CGRect? {
        guard let window else { return nil }
        let place = runs.isHidden ? convert(CGRect(x: name.frame.minX + MenuKind.modelsWidth, y: 6, width: 0, height: 22), to: nil) : runs.convert(runs.bounds, to: nil)
        return CGRect(x: place.minX, y: window.frame.height - place.maxY, width: place.width, height: place.height)
    }
    private func paint(_ time: Double) {
        buttons.layer?.fade(to: armed ? 1 : 0, time)
        name.fade(to: face.front ? 0.94 : 0.70, time)
        if !roomy { now { place() } }
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    func look() {
        hovering = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        [back, outside, close].forEach { $0?.look() }
        runs.look()
        origin.look()
    }
    /// Buttons that are out of sight are not there to be hit.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit.isDescendant(of: buttons) && face.several && !face.front && !hovering ? self : hit
    }

    private enum Grip { case none, down(CGPoint, onName: Bool), held, carrying }
    private var grip = Grip.none, holding: Task<Void, Never>?
    private var onName: CGRect { CGRect(x: name.frame.minX - 4, y: 0, width: name.frame.width + 8, height: bounds.height) }

    override func mouseDown(with event: NSEvent) {
        // A file is not renamed here.
        let point = convert(event.locationInWindow, from: nil), on = face.file == nil && onName.contains(point)
        grip = .down(event.locationInWindow, onName: on)
        guard on else { return }
        holding = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard let self, case .down = grip else { return }
            grip = .held
            model.rename(face.thread)
        }
    }
    override func mouseDragged(with event: NSEvent) {
        let place = event.locationInWindow
        if case .down(let start, _) = grip, hypot(place.x - start.x, place.y - start.y) > 5 {
            holding?.cancel()
            grip = face.movable ? .carrying : .held
        }
        if case .carrying = grip { model.carry(tile, .to(inWindow(place)), on: geometry.boards()) }
    }
    override func mouseUp(with event: NSEvent) {
        holding?.cancel()
        defer { grip = .none }
        switch grip {
        case .carrying: model.carry(tile, .drop, on: geometry.boards())
        // The click that brings a chat to the front is no click on its name yet.
        case .down(_, onName: true) where !face.several || face.front && Voice.now - model.turned > 0.6: model.rename(face.thread)
        default: break
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let file = face.file, !file.path.isEmpty else { return nil }
        let menu = NSMenu(), url = file.attached && file.here ? Link.copy(file.path, named: file.name) : URL(filePath: file.path)
        if file.here {
            if let app = NSWorkspace.shared.urlForApplication(toOpen: url) {
                menu.addItem(withTitle: "Open in \(app.deletingPathExtension().lastPathComponent)", action: #selector(openFile), keyEquivalent: "")
            }
            menu.addItem(withTitle: "Show in Finder", action: #selector(showFile), keyEquivalent: "")
        }
        menu.addItem(withTitle: "Copy Path", action: #selector(copyPath), keyEquivalent: "")
        for item in menu.items { (item.target, item.representedObject) = (self, url) }
        return menu
    }
    @objc private func openFile(_ item: NSMenuItem) { if let url = item.representedObject as? URL { NSWorkspace.shared.open(url) } }
    @objc private func showFile(_ item: NSMenuItem) { if let url = item.representedObject as? URL { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
    @objc private func copyPath(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path(percentEncoded: false), forType: .string)
    }
    private func inWindow(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: (window?.contentView?.bounds.height ?? 0) - point.y) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, case .carrying = grip { model.carry(tile, .cancel, on: .none); grip = .none }
    }
}
