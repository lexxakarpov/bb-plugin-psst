import AppKit
import PsstCore
import SwiftUI

/// The island: a black strip at the notch that turns into a window of glass and back.
///
/// Nothing in here is laid out by SwiftUI while it moves. What opens is there at its final size, and the system slides the
/// shape it is seen through over it. That runs outside of the app, so it stays smooth even if the app has no time at all.
/// Only where words must find new lines, beside a sidebar or in a wider window, every frame is made here.
@MainActor
final class StageView: NSView {
    static let ear: CGFloat = 36, shoulder: CGFloat = 8, swell = CGSize(width: 26, height: 8)
    /// Kept between the folded island and what is beside it. Icons and menus have empty edges of their own.
    static let clear = shoulder + 2
    private static let dissolve: CGFloat = 30
    /// The gap between the sidebar and the edge while it is away.
    private static let away: CGFloat = 8

    private let model: IslandModel, geometry: Geometry
    /// Counts from the middle of the top edge, so that a window of another size changes nothing.
    private let axis = FlatView()
    private let clip = FlatView(), rim = FlatView(), veil = FlatView(), shoulders = [PlainLayer(), PlainLayer()]
    private let ground = GroundView()
    private let wave = VoiceWaveView(), glow: NSHostingView<AnyView>
    private let toast: Islet, live: Islet, composer: Islet, settings: Islet, sidebar: Islet
    private var holders: [Layer: FlatView] = [:]
    private let beside = FlatView(), drawer = FlatView()
    let board: BoardView
    private let eyes: NSView, caption: NSView, folded: NSView, gauge: NSView, buttons: NSView
    private let overlay: Overlay
    let viewer: Viewer
    private let mist = CAGradientLayer()

    /// How wide the window is, also for a new task, and how much the sidebar takes of it, and how tall it is while one of them changes.
    private var wide: Swing, slim: Swing, aside: Swing, high = Pull.slide.spring(at: 0)
    private var slides: Bool { Clock.shared.runs(for: self) }
    /// What it is, or is turning into.
    private var layerNow: Layer { geometry.layer }
    private var open: Bool { layerNow.isWindow }
    private var watch: Watch?
    /// Something began to move, or nothing does any more.
    var onMove: ((Bool) -> Void)?

    init(model: IslandModel, geometry: Geometry) {
        (self.model, self.geometry) = (model, geometry)
        wide = Pull.slide.spring(at: geometry.chatWidth)
        slim = Pull.slide.spring(at: geometry.chatWidth)
        aside = Pull.slide.spring(at: model.aside)
        board = BoardView(model: model, geometry: geometry)
        viewer = Viewer(model: model, geometry: geometry)
        func dressed(_ view: some View) -> AnyView { AnyView(view.environment(model).environment(geometry).environment(\.colorScheme, .dark).tint(.white)) }
        toast = Islet(dressed(ToastView()))
        live = Islet(dressed(LiveView()))
        composer = Islet(dressed(Sleeper { NewTask() }))
        settings = Islet(dressed(Sleeper { SettingsPage() }))
        sidebar = Islet(dressed(Sidebar()))
        func strip(_ view: some View) -> NSView {
            Slip(dressed(view))
        }
        eyes = strip(EyesView(geometry: geometry))
        caption = strip(CaptionView(geometry: geometry))
        folded = strip(FoldedView())
        gauge = strip(LiveGauge())
        buttons = strip(BandButtons(geometry: geometry))
        glow = NSHostingView(rootView: AnyView(EmptyView()))
        overlay = Overlay(rootView: AnyView(ZStack { CarryLayer(); MenuLayer() }.environment(model).environment(geometry).environment(\.colorScheme, .dark).tint(.white)))
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        addSubview(axis)
        addSubview(overlay)
        (overlay.sizingOptions, overlay.safeAreaRegions) = ([], [])
        overlay.place = { geometry.card }

        for shoulder in shoulders { axis.layer?.addSublayer(shoulder) }
        axis.addSubview(clip)
        clip.layer?.masksToBounds = true
        clip.addSubview(ground)
        clip.addSubview(wave)
        clip.addSubview(glow)
        clip.addSubview(veil)
        axis.addSubview(rim)
        rim.passes = true
        for view in [clip, rim] {
            view.layer?.cornerCurve = .continuous
            // Upwards is down here.
            view.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        rim.layer?.borderWidth = 1
        rim.layer?.borderColor = Paint.white(0.13)
        let fade = CAGradientLayer()
        (fade.colors, fade.locations) = ([Paint.white(0), Paint.white(1), Paint.white(1)], [0, 0.1, 1])
        fade.frame = CGRect(x: -1000, y: 0, width: 2000, height: 1500)
        rim.layer?.mask = fade
        mist.colors = [Paint.white(1), Paint.white(1), Paint.white(0)]
        mist.locations = [0, NSNumber(value: Double(1 - Self.dissolve / 1500)), 1]
        mist.bounds.size = CGSize(width: 2000, height: 1500)
        mist.actions = ["position": NSNull(), "bounds": NSNull()]
        // The corners of the wing shapes pour out of the edge of the screen.
        for (at, shoulder) in shoulders.enumerated() {
            let shape = CAShapeLayer(), path = CGMutablePath(), s = Self.shoulder
            path.move(to: .zero)
            path.addQuadCurve(to: CGPoint(x: s, y: s), control: CGPoint(x: s, y: 0))
            path.addLine(to: CGPoint(x: s, y: 0))
            path.closeSubpath()
            shape.path = path
            shape.fillColor = CGColor(gray: 0, alpha: 1)
            shoulder.bounds.size = CGSize(width: s, height: s)
            if at == 1 { shoulder.sublayerTransform = CATransform3DConcat(CATransform3DMakeScale(-1, 1, 1), CATransform3DMakeTranslation(s, 0, 0)) }
            shoulder.addSublayer(shape)
        }

        for kind in [Layer.toast, .live, .composer, .chat, .settings] {
            let holder = FlatView()
            holder.layer?.opacity = 0
            veil.addSubview(holder)
            holders[kind] = holder
        }
        holders[.toast]!.addSubview(toast.view)
        holders[.live]!.addSubview(live.view)
        holders[.composer]!.addSubview(composer.view)
        holders[.chat]!.addSubview(board)
        holders[.settings]!.addSubview(settings.view)
        beside.layer?.opacity = 0
        beside.addSubview(drawer)
        drawer.addSubview(sidebar.view)
        veil.addSubview(beside)
        for view in [eyes, caption, folded, gauge, buttons, viewer] { clip.addSubview(view) }
        model.onView = { [weak self] in self?.view($0) }
        viewer.onSize = { [weak self] in
            guard let self, open else { return }
            now { self.place(.small); self.strip(0.16) }
        }
        // It starts folded.
        for view in [caption, gauge, buttons, rim] { view.layer?.opacity = 0 }
        for islet in [toast, live, composer, settings] { islet.onHeight = { [weak self] in self?.fit() } }
        board.onHeight = { [weak self] in self?.fit() }
        // The width of the window may still be on its way, too.
        board.onMove = { [weak self] in if let self, $0 || !slides { onMove?($0) } }
        board.onTurn = { [weak self] in if let self, layerNow == .chat, takeWidth() { slide() } }
        geometry.board = { [weak self] in self?.boardPlace ?? .zero }
        geometry.boards = { [weak self] in self?.boards ?? .none }
        registerForDraggedTypes(Attachment.dragged)
        watch = Watch { [weak self] in
            guard let self else { return }
            let next = model.aside, room = model.makesRoom, listening = model.dictating, meter = model.meter, looks = model.opening && model.desk == .composer, needs = model.needsWidth
            if looks != looking { looking = looks; model.settleSidebar() }
            wave.speak(listening && geometry.layer != .collapsed ? meter.level : nil)
            shine(listening)
            dim(to: Float(model.darkness) * 0.08)
            // The setting has been changed.
            if needs != geometry.stretched, layerNow == .chat, model.layer == .chat, takeWidth() { slide() } else if next != aside.target || room != roomy { slide() }
        }
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var roomy = false
    /// How much black lies on the glass. More than 0.8, and it would not be glass any more.
    private var dark: Float = 0.4
    /// The shoulders have the same shade beside the glass, together with the one under the buttons.
    private var shoulder: Float { layerNow == .collapsed ? 1 : 1 - (1 - dark) * 0.66 }
    private func dim(to next: Float) {
        guard next != dark else { return }
        dark = next
        now {
            ground.dim(to: next)
            shoulders.forEach { $0.fade(to: shoulder, 0.16) }
        }
    }
    /// The words ask for a thread, and the rows of the sidebar have the numbers to choose from.
    private var looking = false
    /// Where the middle of the notch is in the window; nil: in the middle of it. It counts from the next size on: the window
    /// and what is in it must move in the same moment.
    var notch: CGFloat?
    private var middle: CGFloat { notch ?? (bounds.width / 2).rounded(.down) }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        now {
            axis.frame = bounds
            axis.setBoundsOrigin(CGPoint(x: -middle, y: 0))
            overlay.frame = bounds
            geometry.island = seen
        }
    }

    // MARK: Sizes

    /// The folded island, counted from the middle of the notch: the bb mark on the left of it, and the thread on the right. Both
    /// sides are equally wide, also when icons cut the name short. Only menus make the left one shorter than the right, and a
    /// side with no room at all ends behind the notch.
    static func rest(_ model: IslandModel, _ geometry: Geometry) -> CGRect {
        let words = FoldedView.width(model, geometry), notch = geometry.notchWidth / 2, height = geometry.bandHeight
        guard geometry.hasNotch else {
            // It takes the place of a notch.
            let width = ear + words + 2 * shoulder
            return CGRect(x: -width / 2, y: 0, width: width, height: height)
        }
        let free = geometry.free, beside = free.right ?? 0, side = max(ear, words), behind: CGFloat = -2
        // Not knowing about the menus, it takes no more than the mark needs.
        let left = marks(geometry) ? max(ear, min(side, (free.left ?? 0) - clear)) + shoulder : behind
        let right = words > 0 || model.pinned == nil && beside >= ear + clear ? max(words, min(side, beside - clear)) + shoulder : behind
        return CGRect(x: -notch - left, y: 0, width: left + 2 * notch + right, height: height)
    }
    /// The last menu ends with some empty space.
    static func marks(_ geometry: Geometry) -> Bool { !geometry.hasNotch || (geometry.free.left ?? .infinity) >= ear + shoulder - 6 }
    /// Without a sidebar a new task takes less than a chat. With one it takes as much, so that nothing has to widen when it comes and goes.
    private var least: CGFloat { model.makesRoom || geometry.isWide ? geometry.chatWidth : max(680, geometry.notchWidth + 340) }
    private func takeItsWidth() {
        wide.jump(to: geometry.chatWidth)
        slim.jump(to: least)
    }
    private func width(_ layer: Layer) -> CGFloat {
        switch layer {
        case .collapsed: geometry.rest.width
        case .toast: max(400, geometry.notchWidth + 190)
        case .live: max(430, geometry.notchWidth + 230)
        case .composer: slim.value
        case .chat: wide.value
        // As wide as what it covers.
        case .settings: width(model.desk == .chat ? .chat : .composer)
        }
    }
    /// How tall it is below its strip.
    private func height(_ layer: Layer) -> CGFloat {
        switch layer {
        case .collapsed: 0
        case .toast: toast.height
        case .live: live.height
        case .composer: aside.target > 0 ? geometry.full : composer.height
        case .chat: board.wanted
        case .settings: aside.target > 0 ? geometry.full : settings.height
        }
    }
    private var size: CGSize {
        let own = own, more = open ? viewer.wants : .zero
        return more == .zero ? own : CGSize(width: max(own.width, more.width + 2 * Self.shoulder), height: max(own.height, more.height))
    }
    /// What is in it needs so much. A picture may lie over that and need more.
    private var own: CGSize {
        if layerNow == .collapsed {
            guard geometry.hovering, geometry.rest.width > 0 else { return geometry.rest.size }
            return CGSize(width: geometry.rest.width + Self.swell.width, height: geometry.rest.height + Self.swell.height)
        }
        return CGSize(width: width(layerNow), height: geometry.bandHeight + (slides ? high.value : height(layerNow)))
    }
    private var corner: CGFloat { open ? 28 : layerNow == .collapsed ? geometry.hovering ? 14 : 10 : 22 }
    /// Without the shoulders.
    private var shape: CGRect {
        let size = size
        return CGRect(x: (layerNow == .collapsed ? geometry.rest.midX : 0) - size.width / 2 + Self.shoulder, y: 0, width: max(0, size.width - 2 * Self.shoulder), height: size.height)
    }
    /// The island in the window, which counts from its top left corner.
    private var seen: CGRect { shape.insetBy(dx: -Self.shoulder, dy: 0).offsetBy(dx: middle, dy: 0) }
    private var boardPlace: CGRect {
        let shape = shape, left = shape.minX + aside.value + middle
        return CGRect(x: left, y: geometry.bandHeight, width: max(0, shape.width - aside.value), height: max(0, geometry.full - board.bar.height))
    }

    private var boards: Boards {
        func board(_ width: CGFloat) -> CGRect {
            let left = -width / 2 + Self.shoulder + model.aside + middle
            return CGRect(x: left, y: geometry.bandHeight, width: max(0, width - 2 * Self.shoulder - model.aside), height: max(0, geometry.full - self.board.bar.height))
        }
        let narrow = geometry.width(wide: false), wide = geometry.width(wide: true)
        return Boards(now: board(geometry.chatWidth), narrow: board(narrow), wide: geometry.broad || wide - narrow < 120 ? nil : board(wide))
    }

    // MARK: Places

    /// Everything goes to where it belongs now. `pull`: it is seen on its way there.
    private func place(_ pull: Pull?) {
        let size = size, shape = shape, band = geometry.bandHeight, layer = layerNow
        for view in [clip, rim] {
            let ground = view.layer!, old = (ground.position, ground.bounds, ground.cornerRadius)
            view.frame = shape
            view.setBoundsOrigin(shape.origin)
            // On a low strip there is no room for a wide bend.
            ground.cornerRadius = min(corner, shape.height / 2)
            guard let pull else { continue }
            ground.glide(from: old.0, pull)
            ground.glide(fromBounds: old.1, pull)
            ground.glide("cornerRadius", from: old.2, to: ground.cornerRadius, pull)
        }
        move(shoulders[0], CGPoint(x: shape.minX - Self.shoulder, y: 0), pull)
        move(shoulders[1], CGPoint(x: shape.maxX, y: 0), pull)
        shoulders.forEach { $0.isHidden = size.width < 1 }
        move(mist, CGPoint(x: 0, y: shape.maxY + (open ? Self.dissolve - 10 : 0) - 750), pull)
        move(wave, shape, pull)

        // The strip. Each thing keeps its distance to the edge it belongs to.
        let edge: CGFloat = open ? 10 : layer == .collapsed && geometry.hovering ? Self.swell.width / 2 : 0, left = shape.minX + edge, right = shape.maxX - edge
        let side = geometry.hasNotch ? max(0, (shape.width - geometry.notchWidth) / 2 - edge - Self.ear) : max(0, shape.width - 2 * edge - Self.ear)
        move(eyes, CGRect(x: left, y: 0, width: Self.ear, height: band), pull)
        move(caption, CGRect(x: left + Self.ear, y: 0, width: max(side, open ? 260 : 0), height: band), pull)
        move(folded, CGRect(x: right - 200, y: 0, width: 200, height: band), pull)
        move(gauge, CGRect(x: right - Self.ear, y: 0, width: Self.ear, height: band), pull)
        move(buttons, CGRect(x: right - 160, y: 0, width: 160, height: band), pull)

        // What is below it lies still, and is scaled to the width of the shape as one picture.
        for (kind, holder) in holders { scale(holder, by: kind == layer ? 1 : max(0.3, size.width / max(1, width(kind))), pull) }
        scale(beside, by: open ? 1 : max(0.3, size.width / max(1, width(.chat))), pull)
        let chat = CGRect(x: -width(.chat) / 2 + Self.shoulder, y: band, width: width(.chat) - 2 * Self.shoulder, height: geometry.full)
        put(toast, width(.toast)); put(live, width(.live))
        // What is not seen waits until nothing moves.
        for (islet, kind) in [(composer, Layer.composer), (settings, .settings)] where layer == kind || !slides {
            let whole = width(kind) - 2 * Self.shoulder, room = max(100, whole - aside.value)
            islet.fit(aside.target > 0 ? CGSize(width: room, height: geometry.full) : CGSize(width: room, height: 0))
            islet.view.frame = CGRect(x: -whole / 2 + aside.value, y: band, width: room, height: aside.target > 0 ? geometry.full : islet.height)
        }
        let out = Sidebar.width + Self.away
        // It leaves through the edge of the window, which may be on its way, too.
        let brink = -width(open ? layer : .chat) / 2 + Self.shoulder
        drawer.put(CGRect(x: brink - out * (1 - aside.value / Sidebar.width), y: band, width: Sidebar.width, height: geometry.full), moves: slides)
        sidebar.fit(drawer.bounds.size)
        if sidebar.view.frame != drawer.bounds { sidebar.view.frame = drawer.bounds }
        drawer.isHidden = !model.makesRoom && !slides
        let place = CGRect(x: chat.minX + aside.value, y: band, width: chat.width - aside.value, height: geometry.full)
        if layer == .chat || !slides {
            board.put(slides ? CGRect(origin: place.origin, size: board.frame.size) : place, moves: slides)
            board.set(room: place.width, moves: slides)
        }
        // The field stands on the lower edge of the window.
        let foot = (layer == .chat ? own.height - band : board.wanted) - ReplyHost.most
        if board.bar.frame.minY != foot {
            let old = board.bar.layer!.position
            board.bar.setFrameOrigin(CGPoint(x: 0, y: foot))
            if let pull, layer == .chat, shown == .chat { board.bar.layer!.glide(from: old, pull) }
        }
        if !glow.isHidden { glow.frame = shape }
        if viewer.isOpen || !viewer.isHidden { viewer.put(shape, viewer.isOpen ? pull : nil) }
        shown = layer
        geometry.island = seen
    }
    /// What the last placing was for.
    private var shown = Layer.collapsed
    private func put(_ islet: Islet, _ width: CGFloat) {
        let room = width - 2 * Self.shoulder
        islet.fit(CGSize(width: room, height: 0))
        islet.view.frame = CGRect(x: -room / 2, y: geometry.bandHeight, width: room, height: islet.height)
    }
    private func move(_ layer: CALayer, _ point: CGPoint, _ pull: Pull?) {
        let old = layer.position
        layer.position = point
        if let pull { layer.glide(from: old, pull) }
    }
    private func move(_ view: NSView, _ frame: CGRect, _ pull: Pull?) {
        guard let layer = view.layer else { return }
        let old = layer.position
        if let view = view as? FlatView { view.put(frame, moves: slides) } else if view.frame != frame { view.frame = frame }
        if let pull { layer.glide(from: old, pull) }
    }
    /// Around the middle of the strip.
    private func scale(_ holder: NSView, by share: CGFloat, _ pull: Pull?) {
        guard let layer = holder.layer else { return }
        let old = layer.sublayerTransform, top = geometry.bandHeight
        layer.sublayerTransform = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(0, top, 0), share, share, 1), 0, -top, 0)
        if let pull { layer.glide(fromInside: old, pull) }
    }

    /// The screen, or the notch in it, is another one.
    func measure() {
        now {
            ground.fit(notch: CGSize(width: geometry.notchWidth, height: geometry.bandHeight))
            // The setting of the sidebar may just have changed. Then it goes to its new width, and does not jump there.
            if !slides, roomy == model.makesRoom { takeItsWidth() }
            if geometry.asleep { place(nil) }
        }
    }

    // MARK: Turning into something else

    /// Lays out what will be seen next, so that it is there the moment it is asked for.
    func prepare(_ next: Layer) {
        now {
            if next == .chat { board.sync() }
            for islet in [toast, live] where next == .toast || next == .live { islet.fit(anew: true) }
            // Seen already, it takes its new width before the user's eyes.
            if !open { takeWidth() }
            if !slides { takeItsWidth() }
            place(nil)
            // Drawn already, too faint to be seen, so that its pictures are where they are needed.
            if holders[next]?.layer?.opacity == 0 { holders[next]?.layer?.opacity = 0.002 }
            if beside.layer?.opacity == 0, next.isWindow { beside.layer?.opacity = 0.002 }
            layoutSubtreeIfNeeded()
        }
    }
    func turn(into next: Layer, _ pull: Pull) {
        viewer.close(quick: true)
        let last = layerNow, stretches = open && next.isWindow && takeWidth()
        if !stretches { finishSliding() }
        now {
            geometry.layer = next
            geometry.hovering = false
            geometry.rest = Self.rest(model, geometry)
            board.shown = next == .chat
            veil.layer?.mask = mist
            place(pull)
            for (kind, holder) in holders { fade(holder, on: kind == next, in: last) }
            fade(beside, on: open, in: last)
            ground.turn(open: next != .collapsed)
            shoulders.forEach { $0.fade(to: shoulder, 0.25) }
            rim.layer?.fade(to: next == .collapsed ? 0 : 1, 0.25)
            strip(0.22)
        }
        if stretches { slide() }
        board.bar.window?.invalidateCursorRects(for: board.bar)
    }
    /// It fades out a little sooner than the shape comes to rest.
    private func fade(_ holder: NSView, on: Bool, in last: Layer) {
        guard let layer = holder.layer else { return }
        let was = layer.opacity > 0.01
        // Two texts at once are a mess, so what gives way to something else to read is gone first.
        if on { layer.fade(to: 1, 0.24, after: was ? 0 : 0.07) } else if was { layer.fade(to: geometry.asleep ? 0 : 0.002, open ? 0.12 : 0.27, open ? .easeOut : .easeInEaseOut) }
    }
    private func strip(_ time: Double) {
        let rests = layerNow == .collapsed, covered = viewer.isOpen
        for (view, on) in [(eyes, !covered), (caption, !rests && layerNow != .toast && !covered), (folded, rests), (gauge, layerNow == .live), (buttons, open && !covered)] { view.layer?.fade(to: on ? 1 : 0, time) }
    }
    /// Nothing moves any more. `asleep`: nor is anything seen.
    func rest(asleep: Bool) {
        now {
            veil.layer?.mask = nil
            for (kind, holder) in holders where kind != layerNow { holder.layer?.opacity = 0 }
            if !open { beside.layer?.opacity = 0 }
            board.rest()
        }
        board.sleep(asleep)
    }
    func hover(_ on: Bool) {
        geometry.hovering = on
        now { place(.small) }
    }
    /// The folded island has other words beside it.
    func refit(_ rest: CGRect, _ pull: Pull?) {
        geometry.rest = rest
        now { place(pull) }
    }
    /// Its contents have become taller or shorter.
    private func fit() {
        guard !fitting else { return }
        fitting = true
        DispatchQueue.main.async { [self] in
            fitting = false
            fit(.small)
        }
    }
    private func fit(_ pull: Pull) {
        let next = height(layerNow)
        if slides { return high.target = next }
        guard shape.height != clip.frame.height || open else { return }
        now { place(geometry.asleep ? nil : pull) }
    }
    private var fitting = false

    // MARK: Another width

    /// The wide window and back. The sidebar and the chats go with its edges.
    func broaden() {
        viewer.close()
        // With several columns that is about them, and what the user had set before stays as it was.
        if geometry.stretched { geometry.declined.toggle() } else { geometry.broad.toggle() }
        slide()
    }
    /// Sees whether there has to be room for another column. Returns whether the window gets another width by that.
    @discardableResult
    private func takeWidth() -> Bool {
        let old = geometry.chatWidth
        if geometry.stretched != model.needsWidth { geometry.stretched.toggle() }
        // Narrowed by hand, it stays that way without them.
        if !geometry.stretched, geometry.declined { (geometry.broad, geometry.declined) = (false, false) }
        return old != geometry.chatWidth
    }
    private func slide() {
        roomy = model.makesRoom
        guard open else {
            takeItsWidth()
            aside.jump(to: model.aside)
            return now { place(nil) }
        }
        // From what is seen now: what is in it may already be as tall as it will be.
        if !slides { high.jump(to: clip.frame.height - geometry.bandHeight) }
        (wide.target, slim.target, aside.target) = (geometry.chatWidth, least, model.aside)
        board.aim(at: wide.target - 2 * Self.shoulder - aside.target)
        high.target = height(layerNow)
        guard !slides else { return }
        onMove?(true)
        Clock.shared.run(for: self, on: window?.screen) { [weak self] time in
            guard let self else { return false }
            wide.advance(time); slim.advance(time); aside.advance(time); high.advance(time)
            place(nil)
            // Laid out for the new width, its contents may want another height.
            if layerNow != .chat { high.target = height(layerNow) }
            let there = [wide.settles(within: 0.3), slim.settles(within: 0.3), aside.settles(within: 0.3), high.settles(within: 0.3)].allSatisfy(\.self)
            guard there else { return true }
            DispatchQueue.main.async { self.finishSliding(); if !Clock.shared.runs(for: self.board) { self.onMove?(false) } }
            return false
        }
    }
    private func finishSliding() {
        Clock.shared.stop(for: self)
        takeItsWidth()
        aside.jump(to: model.aside)
        now { place(nil) }
        if !Clock.shared.runs(for: board) { board.rest() }
    }

    // MARK: Light

    /// While the island listens, its lower edge is brighter.
    private func shine(_ on: Bool) {
        guard on != shining else { return }
        shining = on
        if on { glow.isHidden = false; glow.frame = shape }
        glow.rootView = AnyView(Glow(on: on, corner: corner))
        if !on { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in if let self, !shining { glow.isHidden = true } } }
    }
    private var shining = false
    private struct Glow: View {
        let on: Bool, corner: CGFloat
        var body: some View {
            let shape = UnevenRoundedRectangle(bottomLeadingRadius: corner, bottomTrailingRadius: corner, style: .continuous)
            ZStack { if on { shape.stroke(.white.opacity(0.22), lineWidth: 14).blur(radius: 14).transition(.opacity) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .mask { LinearGradient(colors: [.clear, .black], startPoint: UnitPoint(x: 0.5, y: 0.25), endPoint: .bottom) }
                .animation(.easeOut(duration: 0.45), value: on)
        }
    }

    // MARK: The pointer

    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(next)
        area = next
    }
    private func holds(_ event: NSEvent) -> Bool { seen.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { if event.trackingArea === area, holds(event) { onHover?(true) } }
    override func mouseMoved(with event: NSEvent) { if layerNow == .collapsed { onHover?(holds(event)) } }
    override func mouseExited(with event: NSEvent) { if event.trackingArea === area { onHover?(false) } }

    /// Folded, it is one button. So is a notice, and what is heard while the window is away.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let inside = convert(point, from: superview)
        if let hit = overlay.hitTest(inside) { return hit }
        guard seen.contains(inside) else { return nil }
        return open ? axis.hitTest(inside) ?? self : self
    }
    private var pressed = false
    override func mouseDown(with event: NSEvent) { pressed = !open }
    override func mouseUp(with event: NSEvent) {
        guard pressed, holds(event) else { return }
        pressed = false
        unfold()
    }
    private func unfold() {
        switch layerNow {
        case .toast: if let toast = model.toast { model.openChat(toast.threadId) }
        case .collapsed: model.toggle()
        case .live: model.unfold()
        default: break
        }
    }

    // MARK: Pictures

    private func view(_ next: Viewing?) {
        guard let next, open, geometry.still else { return viewer.close() }
        model.menu = nil
        viewer.show(next)
    }

    // MARK: Files from elsewhere

    /// Files have been let go, and what is written next belongs to them.
    var onFiles: (() -> Void)?
    /// They are held over the folded island, and it is about to open for them.
    private var opening: Task<Void, Never>?
    /// It is open only because of them. Once they are gone it folds again.
    private var lent = false, leaving: Task<Void, Never>?

    override func draggingEntered(_ drag: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(drag) }
    override func draggingUpdated(_ drag: any NSDraggingInfo) -> NSDragOperation {
        let point = convert(drag.draggingLocation, from: nil)
        guard seen.contains(point) else { away(); return [] }
        leaving?.cancel()
        leaving = nil
        if open {
            opening = nil
            // Before that there would be nothing around it yet.
            if geometry.still { model.offer(target(at: point).place) }
        } else if opening == nil {
            onHover?(true)
            opening = Task { [weak self] in
                // Not everything that passes the notch is meant for it.
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let self, !open else { return }
                lent = true
                model.openForFiles()
            }
        }
        return .copy
    }
    override func draggingExited(_ drag: (any NSDraggingInfo)?) { away() }
    override func draggingEnded(_ drag: any NSDraggingInfo) { away() }
    private func away() {
        opening?.cancel()
        opening = nil
        model.offer(nil)
        onHover?(false)
        guard lent, leaving == nil else { return }
        leaving = Task { [weak self] in
            // They may only have slipped off its edge.
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            guard let self else { return }
            (lent, leaving) = (false, nil)
            model.collapse()
        }
    }
    override func performDragOperation(_ drag: any NSDraggingInfo) -> Bool {
        let files = Attachment.found(on: drag.draggingPasteboard, dragged: true), thread = open ? target(at: convert(drag.draggingLocation, from: nil)).thread : nil
        lent = false
        away()
        guard !files.isEmpty else { return false }
        if !open { unfold() }
        model.take(files, for: thread)
        onFiles?()
        return true
    }
    /// Whose the files would be that are let go here: of the chat below them, or else of the one in front. A new task has all of the window.
    private func target(at point: CGPoint) -> (place: IslandModel.Landing, thread: String?) {
        let board = boardPlace, whole = CGRect(x: board.minX, y: board.minY, width: board.width, height: seen.maxY - board.minY)
        guard layerNow == .chat, let tiles = model.tiles, tiles.ids.count > 1 else { return (.init(frame: whole, spot: nil, whole: true), nil) }
        let unit = CGPoint(x: (point.x - board.minX) / max(1, board.width), y: (point.y - board.minY) / max(1, board.height)), frames = tiles.frames
        let below = frames.first { $0.value.contains(unit) }?.key, thread = below.map { Tiles.owner(of: $0) ?? $0 } ?? model.front ?? tiles.chats[0]
        let share = frames[thread] ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        return (.init(frame: CGRect(x: board.minX + share.minX * board.width, y: board.minY + share.minY * board.height, width: share.width * board.width, height: share.height * board.height), spot: nil), thread)
    }
}

/// Holds others, counts from the top, and draws nothing.
class FlatView: NSView {
    var passes = false
    private var home: CGPoint?
    /// `moves`: the next frame brings another place. Until it is over only the picture goes there. The view follows at the
    /// end: every view in it would hear of every step otherwise, and SwiftUI lays out all it has each time.
    func put(_ next: CGRect, moves: Bool) {
        guard let layer else { return }
        if moves, abs(next.width - frame.width) < 0.01, abs(next.height - frame.height) < 0.01 {
            let home = home ?? layer.position
            self.home = home
            layer.position = CGPoint(x: home.x + next.minX - frame.minX, y: home.y + next.minY - frame.minY)
            return
        }
        if let home { layer.position = home; self.home = nil }
        if frame != next { frame = next }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !passes, !isHidden, (layer?.opacity ?? 1) > 0.01 else { return nil }
        // What lies in it may reach past it.
        let inside = convert(point, from: superview)
        for view in subviews.reversed() { if let hit = view.hitTest(inside) { return hit } }
        return nil
    }
}

/// What the words stand on: black at the notch, glass once open. Only a shade is left around the notch and under the
/// buttons, so the notch melts into the window instead of sitting on a black bar. It is as large as it ever gets, and
/// never changes.
private final class GroundView: FlatView {
    private let glass: NSView, black = PlainLayer(), shade = CAGradientLayer(), notch = CALayer(), cover = FlatView()
    private static let room = CGRect(x: -720, y: -60, width: 1440, height: 1100)
    private let solid = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

    init() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            glass = FlatView()
            glass.layer?.backgroundColor = CGColor(gray: 0.07, alpha: 1)
        } else {
            let real = NSGlassEffectView()
            real.style = .regular
            real.cornerRadius = 0
            glass = real
        }
        super.init(frame: .zero)
        passes = true
        glass.frame = Self.room
        addSubview(glass)
        glass.wantsLayer = true
        glass.layer?.opacity = 0
        addSubview(cover)
        black.backgroundColor = CGColor(gray: 0, alpha: 1)
        black.frame = Self.room
        shade.colors = [CGColor(gray: 0, alpha: 0.30), CGColor(gray: 0, alpha: 0)]
        shade.frame = CGRect(x: -720, y: 0, width: 1440, height: 90)
        shade.opacity = 0
        notch.opacity = 0
        (notch.shadowColor, notch.shadowOpacity, notch.shadowRadius, notch.shadowOffset) = (CGColor(gray: 0, alpha: 1), 0.75, 9, .zero)
        for layer in [black, shade, notch] { cover.layer?.addSublayer(layer) }
    }
    required init?(coder: NSCoder) { nil }

    func fit(notch size: CGSize) {
        guard size.width > 0 else { return notch.isHidden = true }
        notch.isHidden = false
        notch.shadowPath = CGPath(roundedRect: CGRect(x: -(size.width + 6) / 2, y: -20, width: size.width + 6, height: size.height + 23), cornerWidth: 14, cornerHeight: 14, transform: nil)
    }
    private var dark: Float = 0.4, open = false
    func dim(to next: Float) {
        dark = next
        if open { black.fade(to: next, 0.16) }
    }
    func turn(open: Bool) {
        self.open = open
        // The glass stays whole while the island moves and hides only behind solid black: half-faded glass does not blur,
        // and the text underneath would flash through it.
        glass.layer?.fade(to: open ? 1 : 0, open ? 0.03 : 0.12, after: open ? 0 : 0.36, .linear)
        black.fade(to: open ? dark : 1, open ? 0.26 : 0.3, open ? .easeOut : .easeInEaseOut)
        shade.fade(to: open && !solid ? 1 : 0, 0.26)
        notch.fade(to: open && !solid ? 1 : 0, 0.26)
    }
}

/// Stands at the top of the room it gets. Asked for its size without a limit, it is as tall as what is in it.
struct Hung: Layout {
    /// It takes all of the room.
    var fills = false
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: proposal.width ?? size.width, height: proposal.height.flatMap { $0 < 100_000 ? $0 : nil } ?? size.height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: fills ? bounds.height : nil))
    }
}

/// SwiftUI content that says how tall it is with a given width.
@MainActor
final class Islet {
    @MainActor @Observable final class Way { var fills = false }
    private struct Sized: View {
        let content: AnyView, way: Way, tell: (CGFloat) -> Void
        var body: some View { Hung(fills: way.fills) { content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tell($0) } } }
    }
    private let way = Way()
    private let controller: NSHostingController<AnyView>
    var view: NSView { controller.view }
    private(set) var height: CGFloat = 0
    private var size = CGSize(width: -1, height: -1)
    var onHeight: (() -> Void)?

    init(_ content: AnyView) {
        controller = NSHostingController(rootView: AnyView(EmptyView()))
        (controller.sizingOptions, controller.safeAreaRegions) = ([], [])
        controller.view.wantsLayer = true
        controller.rootView = AnyView(Sized(content: content, way: way) { [weak self] in self?.told($0) })
    }
    /// No height: as tall as it wants to be.
    func fit(_ next: CGSize) {
        guard next != size else { return }
        size = next
        if way.fills != (next.height > 0) { way.fills.toggle() }
        if next.height == 0 { fit(anew: true) }
    }
    func fit(anew: Bool) {
        guard size.width > 0, size.height == 0 else { return }
        height = controller.sizeThatFits(in: CGSize(width: size.width, height: .greatestFiniteMagnitude)).height
    }
    private func told(_ next: CGFloat) {
        guard size.height == 0, abs(next - height) > 0.4 else { return }
        height = next
        onHeight?()
    }
}

/// SwiftUI content as large as its place. It is laid out only for another size: moved by itself, a hosting view would
/// lay out all it has for every step of the way.
final class Slip: FlatView {
    private final class Host: NSHostingView<AnyView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
    private let host = Host(rootView: AnyView(EmptyView()))
    init(_ content: AnyView = AnyView(EmptyView())) {
        super.init(frame: .zero)
        (host.sizingOptions, host.safeAreaRegions) = ([], [])
        addSubview(host)
        host.rootView = content
    }
    required init?(coder: NSCoder) { nil }
    var content: AnyView { get { host.rootView } set { host.rootView = newValue } }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        if host.frame.size != size { host.frame = CGRect(origin: .zero, size: size) }
    }
}
/// The open picker and what is being dragged.
private final class Overlay: NSHostingView<AnyView> {
    var place: () -> CGRect = { .zero }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { place().contains(CGPoint(x: point.x, y: point.y)) ? super.hitTest(point) : nil }
}
