import AppKit
import PsstCore
import SwiftUI

/// The open chats, each with its name on top, and below them the one field to answer in.
@MainActor
final class BoardView: FlatView {
    private let model: IslandModel, geometry: Geometry
    private var tiles: [String: TileView] = [:]
    /// Those on their way out, seen or fading.
    private var leaving: [TileView] = []
    private var shared: Tiles?
    /// Chats that were open a moment ago, as they were.
    private var kept: [PageView] = []
    let bar: ReplyHost
    /// It is on screen, so that changes are seen.
    var shown = false
    var onHeight: (() -> Void)?
    var onMove: ((Bool) -> Void)?
    /// The chats are about to share the window in another way, and it may get another width for that.
    var onTurn: (() -> Void)?
    private var watch: Watch?
    /// The width for the chats.
    private(set) var room: CGFloat = 0
    /// The width there will be when nothing moves any more.
    private var goal: CGFloat = 0
    /// What the places of the chats count from while they are on their way: the room there will be. If the window gets
    /// another width at the same time, all edges still go straight to where they belong, and no line breaks twice.
    private var span: CGFloat?
    private var answer = BoardView.answer
    /// The field with one line in it, and the margin below.
    static let answer: CGFloat = 48

    init(model: IslandModel, geometry: Geometry) {
        (self.model, self.geometry) = (model, geometry)
        bar = ReplyHost(model, geometry)
        super.init(frame: .zero)
        addSubview(bar)
        bar.onHeight = { [weak self] in self?.answered() }
        model.onTiles = { [weak self] in self?.turn($0) }
        geometry.anchors[.runs] = { [weak self] in self.flatMap { $0.tiles[model.front ?? ""]?.head.choice } }
        watch = Watch { [weak self] in self?.sync() }
    }
    required init?(coder: NSCoder) { nil }

    // MARK: What is in them

    /// While it runs, lines and waiting messages that take more or less room are noted, and the chats laid out once at its end.
    private var syncing = false, tasked: Bool?

    /// Shows what the model knows by now.
    func sync() {
        // Without tiles it is on its way out, just as it was.
        guard let shares = model.tiles else { return }
        syncing = true
        defer { syncing = false; if let seen = tasked { tasked = nil; unfolded(seen) } }
        let front = model.front, keys = model.shortcuts, several = shares.chats.count > 1, movable = model.several, first = shares.chats.first
        let pull: Pull? = shown && geometry.still ? .small : nil
        for (id, tile) in tiles {
            if let owner = Tiles.owner(of: id) {
                guard let sheet = model.sheets[owner] else { continue }
                tile.head.show(.init(
                    thread: owner, title: sheet.name, project: sheet.place, front: owner == front, several: several, first: false, movable: movable, keys: keys,
                    file: .init(path: sheet.plan ? "" : sheet.path, name: sheet.name, icon: sheet.plan ? "checklist" : sheet.isPicture ? "photo" : sheet.page != nil ? "doc.richtext" : "doc.text", here: sheet.here, attached: sheet.attached, back: !sheet.trail.isEmpty, page: sheet.page)))
                tile.stand(front: !several || owner == front, waits: owner == front && model.pinnedId != front, taken: model.carriedId == id, shown)
                tile.page.show(sheet, pull)
                continue
            }
            // The name is there before the messages are.
            let thread = id == front ? model.pinnedId ?? id : id, chat = model.chat(of: thread), info = model.info(thread), runs = model.runs(of: thread)
            let project = chat?.projectName ?? info?.projectName ?? ""
            tile.head.show(.init(
                thread: thread, title: chat?.title ?? model.name(of: thread) ?? "", project: project == "Personal" ? "" : project, worktree: info?.worktree ?? "",
                model: runs?.model ?? "", effort: Effort.words(runs?.effort, runs?.speed), context: chat?.context, status: chat?.status ?? info?.status ?? .idle, background: chat.map { !$0.background.isEmpty } ?? info?.background ?? false, unread: chat?.status.unread != nil,
                forking: model.forking == thread, typed: model.renaming.flatMap { $0.id == thread ? $0.name : nil },
                front: id == front, several: several, first: id == first, movable: movable, keys: keys, choosing: model.menu == .runs && thread == model.pinnedId))
            tile.stand(front: !several || id == front, waits: thread != id, taken: model.carriedId == thread, shown)
            tile.tasks.show(model.chat(of: id)?.background.map { SideLine($0) })
            tile.kids.show(model.chat(of: id).map { _ in model.atWork(below: id).map { SideLine($0) } })
            tile.queue.show(model.chat(of: id)?.queue)
            tile.page.show(model.chat(of: id), pull)
            tile.page.edit(model.edits[id]?.seq)
        }
        bar.name(several ? model.pinnedId.flatMap(model.name(of:)) : nil)
    }

    // MARK: Where they are

    private func make(_ id: String) -> TileView {
        let page: PageView
        if let at = kept.firstIndex(where: { $0.id == id }) { page = kept.remove(at: at); page.rewind() } else { page = PageView(id, model: model, geometry: geometry) }
        func strip(_ name: String) -> SideStrip { SideStrip(name, in: id, model: model, geometry: geometry) }
        let tile = TileView(page, HeadView(id, model: model, geometry: geometry), strip("Child threads"), strip(HoldDot.behind), QueueStrip(id, model: model, geometry: geometry))
        let told: (Bool) -> Void = { [weak self] seen in if let self { if syncing { tasked = (tasked ?? false) || seen } else { unfolded(seen) } } }
        (tile.kids.onHeight, tile.tasks.onHeight, tile.queue.onHeight) = (told, told, told)
        for strip in [tile.kids.view, tile.tasks.view, tile.queue.view] { strip.wheel = { [weak page] in page?.wheel($0) } }
        page.onHeight = { [weak self] in self?.onHeight?() }
        addSubview(tile, positioned: .below, relativeTo: bar)
        tiles[id] = tile
        return tile
    }
    private func drop(_ tile: TileView) {
        tile.removeFromSuperview()
        tile.page.onHeight = nil
        tile.page.sleep()
        kept.removeAll { $0.id == tile.page.id }
        // A file that has been closed is not coming back.
        if !tile.page.isFile || model.sheets[tile.page.thread] != nil { kept = Array(([tile.page] + kept).prefix(5)) }
    }

    /// The chats share the window in another way.
    private func turn(_ how: IslandModel.Turn) {
        let old = shared, frames = model.places, before = span ?? room
        shared = model.tiles
        onTurn?()
        guard shown else {
            for (id, tile) in tiles where frames[id] == nil { drop(tile); tiles[id] = nil }
            for (id, frame) in frames { (tiles[id] ?? make(id)).jump(to: frame) }
            // They know their width before they are filled.
            now { layOut(moves: false) }
            sync()
            return now { layOut(moves: false) }
        }
        switch how {
        case .now:
            // One turns into the other. That is over before anyone could try to read two texts at once.
            for (id, tile) in tiles where frames[id] == nil {
                tiles[id] = nil
                leaving.append(tile)
                tile.head.isHidden = true
                tile.vanish(0.14)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.leaving.removeAll { $0 === tile }; self?.drop(tile) }
            }
            let fresh = frames.keys.filter { tiles[$0] == nil }
            for (id, frame) in frames { seat(tiles[id] ?? make(id), at: frame) }
            now { layOut(moves: false) }
            sync()
            now { layOut(moves: false) }
            for id in fresh { tiles[id]?.appear(0.14) }
        case .shift(let fresh):
            let coming = model.tiles?.slits(of: fresh) ?? [:], going = old?.slits(of: Set(tiles.keys.filter { frames[$0] == nil })) ?? [:]
            if span == nil { measure(from: room, to: goal) }
            for (id, tile) in tiles where frames[id] == nil {
                tiles[id] = nil
                leaving.append(tile)
                tile.whole = CGSize(width: tile.target.width * before / max(1, goal), height: tile.target.height)
                tile.go(to: going[id] ?? tile.target)
            }
            for (id, frame) in frames {
                if let tile = tiles[id], !fresh.contains(id) { tile.go(to: frame); continue }
                let tile = tiles[id] ?? make(id)
                tile.jump(to: coming[id] ?? frame)
                tile.whole = frame.size
                tile.go(to: frame)
            }
            now { layOut(moves: false) }
            sync()
            now { layOut(moves: false) }
            run()
        case .swap(let one, let other):
            let pair = [one, other].compactMap { tiles[$0] }
            for tile in pair { tile.layer?.fade(to: 0, 0.11) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self else { return }
                for (id, frame) in model.places { if let tile = tiles[id] { seat(tile, at: frame) } }
                now { self.layOut(moves: false) }
                for tile in pair { tile.layer?.fade(to: 1, 0.14) }
                look()
            }
            sync()
        }
    }
    /// From now on the places count from another width. Nothing moves by that.
    private func measure(from old: CGFloat, to next: CGFloat) {
        span = next
        guard old != next, old > 0, next > 0 else { return }
        for tile in Array(tiles.values) + leaving { tile.rescale(by: old / next) }
    }
    /// The window is on its way to this width.
    func aim(at next: CGFloat) {
        goal = next
        if let span { measure(from: span, to: next) }
    }
    private func seat(_ tile: TileView, at frame: CGRect) {
        tile.jump(to: frame)
        guard let span, span > 0 else { return }
        tile.rescale(by: room / span)
        tile.go(to: frame)
    }
    private func run() {
        onMove?(true)
        Clock.shared.run(for: self, on: window?.screen) { [weak self] time in
            guard let self else { return false }
            let all = Array(tiles.values) + leaving
            var goes = false
            for tile in all where !tile.advance(time, in: CGSize(width: span ?? room, height: geometry.full)) { goes = true }
            layOut(moves: goes)
            guard !goes else { return true }
            for tile in tiles.values { tile.whole = nil }
            for tile in leaving where tile.whole != nil { drop(tile) }
            leaving.removeAll { $0.whole != nil }
            span = nil
            layOut(moves: false)
            rest()
            onMove?(false)
            return false
        }
    }

    /// Gives every chat its place. `moves`: the next frame brings another one.
    func layOut(moves: Bool, _ pull: Pull? = nil) {
        let size = CGSize(width: span ?? room, height: geometry.full - answer)
        for tile in tiles.values { tile.place(in: size, ground: ground, moves: moves, pull) }
        for tile in leaving { tile.place(in: size, ground: ground, moves: moves, pull) }
    }
    /// The lower edge of the window. While a chat is short, that is far above the lower edge of the board.
    private var floor: CGFloat = 0
    /// What the chats stand on: the field.
    private var ground: CGFloat { floor - answer }
    func stand(on next: CGFloat, _ pull: Pull?) {
        guard next != floor else { return }
        floor = next
        for tile in Array(tiles.values) + leaving { tile.stand(on: ground, pull) }
    }
    func set(room next: CGFloat, moves: Bool) {
        if !moves { goal = next }
        guard next != room else { return }
        room = next
        // Those on their way do that by themselves.
        if span == nil { layOut(moves: moves) }
        bar.stretch(to: next, moves: moves)
    }
    /// Nothing moves any more.
    func rest() {
        now {
            for tile in tiles.values { tile.page.rest() }
            bar.rest()
        }
        look()
    }
    /// Something else may be under the pointer now.
    func look() { for tile in tiles.values { tile.head.look(); tile.page.look(); tile.look() } }

    /// The field has become taller or shorter. A longer answer takes its room from the messages.
    private func answered() {
        guard bar.height != answer else { return }
        answer = bar.height
        layOut(moves: Clock.shared.runs(for: self), shown && geometry.still ? .small : nil)
        onHeight?()
    }
    /// More or fewer lines above the field. The messages, the lines, the field and the window go in one move, and so at once.
    /// `seen`: that is news, and not how the chat was found.
    private func unfolded(_ seen: Bool) {
        let pull: Pull? = seen && shown && geometry.still ? .slide : nil
        now { layOut(moves: Clock.shared.runs(for: self), pull) }
        if let pull { onUnfold?(pull) } else { onHeight?() }
    }
    var onUnfold: ((Pull) -> Void)?

    /// How tall the window is with the chats in it. With one chat it is only as tall as its messages, up to a limit.
    var wanted: CGFloat {
        guard !model.several, model.berth == nil, model.aside == 0, let only = tiles.values.first else { return geometry.full }
        return min(geometry.full, HeadView.height + only.page.total + answer)
    }
    func sleep(_ asleep: Bool) { for tile in tiles.values { asleep ? tile.page.sleep() : tile.page.wake() } }

    // MARK: Copying

    var copied: String? { tiles.values.lazy.compactMap(\.page.copied).first }
    /// What is selected in the chats is forgotten, except in the one that has just been clicked.
    func forget(except point: CGPoint?) {
        for tile in tiles.values where point.map({ tile.frame.contains(convert($0, from: nil)) }) != true { tile.page.forget() }
    }
}

/// One chat in its place.
@MainActor
final class TileView: NSView {
    let page: PageView, head: HeadView, kids: SideStrip, tasks: SideStrip, queue: QueueStrip
    private let inside = TileRoom(), across = PlainLayer(), down = PlainLayer()
    /// Its place counts the room for the chats as 1 wide and 1 high.
    private var x = Pull.slide.spring(at: 0), y = Pull.slide.spring(at: 0), w = Pull.slide.spring(at: 1), h = Pull.slide.spring(at: 1)
    /// How big it will be, or was. Set while a chat comes or goes: its lines are not broken anew then, it is only
    /// uncovered or covered.
    var whole: CGSize?
    private var area: NSTrackingArea?
    private var pointed = false { didSet { if pointed != oldValue { paint(0.16) } } }
    private var front = true, waits = false, taken = false

    init(_ page: PageView, _ head: HeadView, _ kids: SideStrip, _ tasks: SideStrip, _ queue: QueueStrip) {
        (self.page, self.head, self.kids, self.tasks, self.queue) = (page, head, kids, tasks, queue)
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true
        inside.addSubview(page)
        inside.addSubview(head)
        inside.addSubview(kids.view)
        inside.addSubview(tasks.view)
        inside.addSubview(queue.view)
        addSubview(inside)
        for line in [across, down] {
            line.backgroundColor = Paint.line
            layer?.addSublayer(line)
        }
        page.layer?.opacity = 1
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    var target: CGRect { CGRect(x: x.target, y: y.target, width: w.target, height: h.target) }
    func jump(to frame: CGRect) { x.jump(to: frame.minX); y.jump(to: frame.minY); w.jump(to: frame.width); h.jump(to: frame.height); whole = nil }
    func go(to frame: CGRect) { (x.target, y.target, w.target, h.target) = (frame.minX, frame.minY, frame.width, frame.height) }
    /// Its place counts from another width. Where it goes is told in that already.
    func rescale(by share: CGFloat) { x.rescale(by: share); w.rescale(by: share); whole?.width *= share }
    /// Returns whether it is there.
    func advance(_ time: TimeInterval, in size: CGSize) -> Bool {
        x.advance(time); y.advance(time); w.advance(time); h.advance(time)
        let (a, b) = (0.25 / max(1, size.width), 0.25 / max(1, size.height))
        return [x.settles(within: a), y.settles(within: b), w.settles(within: a), h.settles(within: b)].allSatisfy(\.self)
    }

    func place(in room: CGSize, ground: CGFloat, moves: Bool, _ pull: Pull?) {
        /// Edges lie between pixels nowhere.
        func half(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }
        let left = half(x.value * room.width), top = half(y.value * room.height)
        let next = CGRect(x: left, y: top, width: max(0, half((x.value + w.value) * room.width) - left), height: max(0, half((y.value + h.value) * room.height) - top))
        if frame != next { frame = next }
        let size = whole.map { CGSize(width: half($0.width * room.width), height: half($0.height * room.height)) } ?? next.size
        if inside.frame.size != size { inside.frame = CGRect(origin: .zero, size: size) }
        let strip = CGRect(x: 0, y: 0, width: size.width, height: HeadView.height)
        if head.frame != strip { head.frame = strip }
        if page.frame.origin.y != HeadView.height { page.setFrameOrigin(CGPoint(x: 0, y: HeadView.height)) }
        page.resize(to: CGSize(width: size.width, height: max(1, size.height - HeadView.height)), moves: moves && whole == nil, pull)
        queue.fit(in: size.height)
        page.give(queue.height + lift + kids.height, pull)
        stand(on: ground, pull)
        across.frame = CGRect(x: 0, y: 12, width: 1, height: max(0, next.height - 24))
        down.frame = CGRect(x: 12, y: 0, width: max(0, next.width - 24), height: 1)
        (across.isHidden, down.isHidden) = (x.value < 0.001, y.value < 0.001)
    }

    /// The waiting messages stand on the field, or on the lower edge of the chat if there is another one below it. The tasks
    /// stand on them, and the threads below this one on those.
    func stand(on ground: CGFloat, _ pull: Pull?) {
        let foot = min(inside.frame.height, ground - frame.minY), width = inside.frame.width
        queue.place(on: foot, width: width, pull)
        tasks.place(on: foot - queue.height + near, width: width, pull)
        kids.place(on: foot - queue.height - lift, width: width, pull)
    }
    /// How far they reach into the waiting messages.
    private var near: CGFloat { kids.height + tasks.height > 0 && queue.height > 0 ? QueueStrip.nearer : 0 }
    /// How much the tasks lift what stands on them.
    private var lift: CGFloat { (tasks.height > 0 ? tasks.height - (kids.height > 0 ? SideStrip.shared : 0) : 0) - near }

    /// `waits`: another chat is being read and will take the place of this one.
    func stand(front: Bool, waits: Bool, taken: Bool, _ seen: Bool) {
        guard (front, waits, taken) != (self.front, self.waits, self.taken) else { return }
        // It dims so slowly that it is hardly seen if the next one comes soon.
        let slow = waits && !self.waits
        (self.front, self.waits, self.taken) = (front, waits, taken)
        paint(!seen ? 0 : slow ? 0.5 : 0.18)
    }
    private func paint(_ time: Double) {
        // The one that is written to is there at full strength. The others stand back until somebody turns to them.
        for part in parts { part.fade(to: waits ? 0.4 : front || pointed ? 1 : TileView.aside, time, waits ? .easeIn : .easeOut) }
        head.layer?.fade(to: taken ? 0.4 : 1, time)
    }
    static let aside: Float = 0.72
    func appear(_ time: Double) {
        for part in parts {
            let next = part.opacity
            part.removeAnimation(forKey: "fade")
            part.opacity = 0
            part.fade(to: next, time)
        }
    }
    func vanish(_ time: Double) { for part in parts { part.fade(to: 0, time) } }
    /// What is read in it.
    private var parts: [CALayer] { [page.layer, kids.view.layer, tasks.view.layer, queue.view.layer].compactMap(\.self) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(next)
        area = next
    }
    override func mouseEntered(with event: NSEvent) { pointed = true }
    override func mouseExited(with event: NSEvent) { pointed = false }
    func look() { pointed = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false }
}
private final class TileRoom: NSView {
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layerContentsRedrawPolicy = .never }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
}

/// The field below the chats. It belongs to the one in front. Its lower edge is that of the window, and it grows upwards.
/// The ground and the buttons go with the edges of the window. The text is laid out anew only if its lines change.
@MainActor
final class ReplyHost: NSView {
    @MainActor @Observable final class State {
        /// Which of several chats it is for.
        var name: String?
        var tail = ReplyHost.narrow
        let fold = Fold()
    }
    private static let narrow: CGFloat = 98, roomy: CGFloat = 260, margin: CGFloat = 12, line: CGFloat = 36
    private let model: IslandModel, state = State(), ground = PlainLayer()
    private let field = Slip(), tail = Slip()
    private(set) var height = BoardView.answer
    private var low = ReplyHost.line
    var onHeight: (() -> Void)?
    /// More than it ever takes.
    static let most: CGFloat = 420

    init(_ model: IslandModel, _ geometry: Geometry) {
        self.model = model
        super.init(frame: CGRect(x: 0, y: 0, width: 100, height: Self.most))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        ground.backgroundColor = Paint.white(0.08)
        ground.cornerRadius = Self.line / 2
        layer?.addSublayer(ground)
        func dressed(_ view: some View) -> AnyView { AnyView(Sleeper { view }.environment(model).environment(geometry).environment(\.colorScheme, .dark).tint(.white)) }
        addSubview(field)
        addSubview(tail)
        field.content = dressed(ReplyField(state: state, told: { [weak self] in self?.told($0) }, lowered: { [weak self] in self?.lowered($0) })
            .frame(maxHeight: .infinity, alignment: .bottom))
        tail.content = dressed(ReplyTail(state: state) { [weak self] in self?.tailed($0) })
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    func name(_ next: String?) { if state.name != next { state.name = next } }

    private func told(_ next: CGFloat) {
        guard next != height else { return }
        height = next
        onHeight?()
    }
    /// The part with the text in it, without what stands above.
    private func lowered(_ next: CGFloat) {
        guard next != low else { return }
        let old = (ground.position, ground.bounds)
        low = next
        now {
            place()
            ground.glide(from: old.0, .small)
            ground.glide(fromBounds: old.1, .small)
        }
    }
    private func tailed(_ next: CGFloat) {
        guard next != state.tail else { return }
        state.tail = next
        now { place() }
    }
    private var width: CGFloat = 100
    private func place(moves: Bool = false) {
        let foot = Self.most - Self.margin
        ground.frame = CGRect(x: Self.margin, y: foot - low, width: max(0, width - 2 * Self.margin), height: low)
        // Its frame stays the same whatever it holds: SwiftUI draws in a new one a frame later, and until then all of it would
        // stand as far to the side as the width has changed.
        let room = max(Self.roomy, state.tail)
        tail.put(CGRect(x: width - Self.margin - 1 - room, y: foot - Self.line, width: room, height: Self.line), moves: moves)
    }

    /// `moves`: the next frame brings another width.
    func stretch(to width: CGFloat, moves: Bool) {
        self.width = width
        place(moves: moves)
        // One line stays as it is, however much room there is beside it.
        if !moves || height != BoardView.answer || length > width - state.tail - 2 * Self.margin - 24 { settle() }
    }
    func rest() { place(); settle() }
    private func settle() {
        guard frame.width != width else { return }
        setFrameSize(CGSize(width: width, height: Self.most))
        field.frame = bounds
    }
    /// Of the text without line breaks, or of what is said in its place.
    private var length: CGFloat {
        let text = model.reply
        if measured?.0 != text || measured?.1 != state.name {
            let shown = text.isEmpty ? ReplyField.placeholder(model, state.name) : text
            // A long one needs more than a line in any case.
            measured = (text, state.name, text.count > 400 || text.contains(where: \.isNewline) ? .infinity : Tags.drawn(shown, Tags.look(14), titleOf: model.name(of:)).size().width)
        }
        return measured!.2
    }
    private var measured: (String, String?, CGFloat)?
    override func hitTest(_ point: NSPoint) -> NSView? {
        let inside = convert(point, from: superview)
        guard inside.y > bounds.height - height else { return nil }
        // Beside its buttons the tail is empty, and the field is meant.
        return inside.x < width - Self.margin - 1 - state.tail ? field.hitTest(inside) : super.hitTest(point)
    }
}

private struct ReplyField: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    let state: ReplyHost.State
    let told: (CGFloat) -> Void, lowered: (CGFloat) -> Void
    private var fold: Fold { state.fold }
    static func placeholder(_ model: IslandModel, _ name: String?) -> String {
        if model.dictating { return "Speak, then say “send it”" }
        if model.editing != nil { return "Edit the message…" }
        return name.map { "Reply to “\($0)”" } ?? "Reply…"
    }
    var body: some View {
        let long = fold.isLong(model.reply, size: 14, titleOf: model.name(of:))
        VStack(alignment: .leading, spacing: 0) {
            Notice().padding(.horizontal, 20).padding(.bottom, 8)
            if model.editing != nil { EditLine().padding(.horizontal, 20).padding(.top, 2).padding(.bottom, 9).transition(.opacity) }
            AttachmentStrip(attachments: model.replyFiles).padding(.horizontal, 18)
            PromptField(text: model.reply, spoken: model.isSpoken(on: .chat), dictating: model.dictating, placeholder: Self.placeholder(model, state.name), highlights: model.marks(on: .chat),
                        focusRequest: model.desk == .chat ? model.focusRequest : 0, fontSize: 14, maxHeight: fold.folded ? 0 : 200,
                        onType: model.type, onSubmit: { model.submit() }, onEscape: model.escape, onPaste: model.pasteFiles,
                        titleOf: model.name(of:), onSearch: model.search, onSteer: model.steer, onUnfold: { fold.open(); model.focus() }, onPlaces: { geometry.letters[.chat] = $0 })
                .listsThreads()
                .measured(by: fold)
                .padding(.leading, 14).padding(.top, 9.5).padding(.bottom, 7.5)
                .padding(.trailing, state.tail + 7)
                .frame(minHeight: 36)
                .overlay(alignment: .topTrailing) { if long, !fold.folded { FoldButton(fold: fold).padding(5).transition(.opacity) } }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { lowered($0) }
                .padding(.horizontal, 12).padding(.bottom, 12)
        }
        .animation(Motion.small, value: model.replyFiles)
        .animation(Motion.small, value: model.reply)
        .animation(Motion.small, value: model.editing?.id)
        .onChange(of: long) { if !long { fold.folded = false } }
        .onChange(of: model.pinnedId) { fold.folded = false }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { told($0) }
    }
}
/// Stands above a message that is being changed, and says what will come of it.
private struct EditLine: View {
    @Environment(IslandModel.self) private var model
    @State private var hovering = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(words).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: model.leaveEdit) {
                Text("Cancel").foregroundStyle(hovering ? Ink.text : Ink.faint)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(hovering ? Ink.hover : .clear, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain).onHover { hovering = $0 }.fixedSize().padding(.horizontal, -6).padding(.vertical, -2)
            .opacity(model.editing?.sent == false ? 1 : 0).help("Leave the message as it was (Esc)")
        }
        .font(.system(size: 12.5))
    }
    private var words: String {
        if model.editing?.queued != nil { return "This message waits until you are done" }
        let tasks = model.chat?.background.count ?? 0
        return "The agent will start over from here." + (tasks == 0 ? "" : tasks == 1 ? " Its background task will stop." : " Its \(tasks) background tasks will stop.") + " Changed files stay"
    }
}
private struct ReplyTail: View {
    let state: ReplyHost.State
    let told: (CGFloat) -> Void
    var body: some View {
        HStack(spacing: 6) {
            if state.fold.folded { FoldButton(fold: state.fold) }
            // The round button is 28 high inside its ring: 4 points are left above, below and beside it.
            AttachButton(desk: .chat)
            SendCluster(desk: .chat)
        }
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { told($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }
}
