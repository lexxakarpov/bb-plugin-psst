import AppKit
import PsstCore
import SwiftUI
import WebKit

/// Where the island sits on the current screen and what is drawn there.
@MainActor @Observable
final class Geometry {
    /// What the island is, or is turning into.
    var layer = Layer.collapsed
    @ObservationIgnored var hovering = false
    /// Nothing is moving, so there is time for heavier work.
    var still = true { didSet { if still != oldValue { onStill?(still) } } }
    @ObservationIgnored var onStill: ((Bool) -> Void)?
    /// The island is folded, and what stays laid out unseen has nothing to move.
    var asleep = true
    /// The folded island, counted from the middle of the notch: its sides need not be equally wide.
    @ObservationIgnored var rest = CGRect.zero
    var notchWidth: CGFloat = 0
    /// What the menus and the icons leave of the menu bar.
    var free = MenuBar.Free()
    var bandHeight: CGFloat = 28
    var maxHeight: CGFloat = 700
    var hasNotch: Bool { notchWidth > 0 }
    /// The wide window, as the user has left it.
    var broad = UserDefaults.standard.bool(forKey: "broad") { didSet { UserDefaults.standard.set(broad, forKey: "broad") } }
    /// It is wide only as long as there is more than one column in it.
    var stretched = false
    /// In spite of its columns the user has narrowed it.
    var declined = false
    var isWide: Bool { !declined && (broad || stretched) }
    @ObservationIgnored var onBroad: (() -> Void)?
    var screenWidth: CGFloat = 1512
    /// Charts are drawn for a wide column.
    private var narrow: CGFloat { max(740, notchWidth + 340) }
    var chatWidth: CGFloat { width(wide: isWide) }
    /// There is never more of it than the screen has room for.
    func width(wide: Bool) -> CGFloat { wide ? max(narrow, min(Self.widest, screenWidth - 120)) : narrow }
    /// The most a window is wide.
    nonisolated static let widest: CGFloat = 1184
    /// Where the chats are in the window, or where one would be.
    @ObservationIgnored var board: () -> CGRect = { .zero }
    /// Where they will be once nothing moves any more.
    @ObservationIgnored var boards: () -> Boards = { .none }
    /// How tall a window full of messages is below its strip. With the sidebar out it always is, whatever is open beside
    /// it, so nothing jumps on the way from thread to thread.
    var full: CGFloat { maxHeight - 92 }

    /// Where the buttons that open a picker are, in the window's coordinates.
    @ObservationIgnored var anchors: [MenuKind: @MainActor () -> CGRect?] = [:]
    /// Where a letter of the text of a desk is.
    @ObservationIgnored var letters: [Desk: @MainActor (Int) -> CGRect?] = [:]
    /// Counts the moves of the field an open list hangs from.
    var nudges = 0
    // The parts of the window that take the pointer. Everywhere else it belongs to the app underneath.
    @ObservationIgnored var island = CGRect.zero
    @ObservationIgnored var card = CGRect.zero
    /// Where a name is being typed.
    @ObservationIgnored var field: @MainActor () -> CGRect? = { nil }
}

/// A window without a frame, over the menu bar and on every desktop. The app in front stays in front.
private final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        (isFloatingPanel, hidesOnDeactivate, isReleasedWhenClosed) = (true, false, false)
        (isOpaque, hasShadow, backgroundColor) = (false, false, .clear)
        appearance = NSAppearance(named: .darkAqua)
        animationBehavior = .none
        // Last: a floating panel has a level of its own.
        level = NSWindow.Level(NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }
    var acceptsKey = false
    var onEscape: (() -> Void)?
    var onShortcut: ((NSEvent) -> Bool)?
    /// Gets every key while new ones are being chosen.
    var onRecord: ((NSEvent) -> Bool)?
    var onKey: (() -> Void)?
    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }
    override func becomeKey() { super.becomeKey(); onKey?() }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    /// Brings the keyboard back to the field. There is none on a page of the settings.
    var onStray: (() -> Void)?
    var hasField: () -> Bool = { true }
    private var strays: [NSEvent] = []
    /// Nothing has taken this key, for example because a page was clicked last. What is typed is meant for the field.
    override func keyDown(with event: NSEvent) {
        // Without a field macOS makes nothing of it.
        if Keys.chord(event) == .keys([], "escape") { return cancelOperation(nil) }
        guard !(firstResponder is NSText), hasField(), let onStray, event.modifierFlags.isDisjoint(with: [.command, .control]), let first = event.characters?.unicodeScalars.first,
              first.value >= 32, first.value != 127, !(0xF700...0xF8FF).contains(first.value) else { return super.keyDown(with: event) }
        strays.removeAll { event.timestamp - $0.timestamp > 1 }
        strays.append(event)
        if strays.count == 1 { onStray() }
    }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let done = super.makeFirstResponder(responder)
        if firstResponder is NSText, !strays.isEmpty {
            let typed = strays
            strays = []
            for key in typed { if key.modifierFlags.contains(.command) { _ = performKeyEquivalent(with: key) } else { sendEvent(key) } }
        }
        return done
    }
    /// Keys with ⌘ come through `performKeyEquivalent`, all others only here.
    override func sendEvent(_ event: NSEvent) {
        if [.keyDown, .keyUp, .flagsChanged].contains(event.type), onRecord?(event) == true { return }
        if event.type == .keyDown, onShortcut?(event) == true { return }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onRecord?(event) == true || onShortcut?(event) == true { return true }
        if super.performKeyEquivalent(with: event) { return true }
        if let page = firstResponder as? WKWebView {
            // Where nothing can be typed in it, what is pasted is meant for the field, like what is typed.
            if Keys.chord(event) == .keys(.command, "v"), page.inputContext == nil, let onStray { strays = [event]; onStray(); return true }
            return page.edits(event)
        }
        // One-line fields are typed in through an editor that belongs to the window.
        guard let editor = firstResponder as? NSTextView, editor.isFieldEditor else { return false }
        return editor.edits(event)
    }
}

/// Owns the one borderless window. The stage moves the shape inside it. The window grows before a motion and shrinks after
/// it, so the island always starts from where it was last drawn.
@MainActor
final class PanelController {
    private static let height: CGFloat = 800, margin: CGFloat = 140
    /// Longer than any of the springs in `Pull`.
    nonisolated private static let settled = Duration.milliseconds(620)

    private let panel: NotchPanel
    private let model: IslandModel
    private let keys: HotKeys
    private let recorder = KeyRecorder()
    private let geometry = Geometry()
    private let stage: StageView
    private let keeper = KeyKeeper()
    private let openings = Openings()
    private var monitors: [Any] = []
    private var tidying: Task<Void, Never>?
    /// Until then it is still turning into something else.
    private var turning = ContinuousClock.now
    private var expandedScreen: NSScreen?
    /// Folded, and the window is no bigger than the island.
    private var atRest = false
    private var place: (center: CGFloat, screen: NSScreen)?
    private let neighbours = Neighbours()
    private var looking = false
    private var shown = Layer.collapsed
    private var observers: [NSObjectProtocol] = []

    init(model: IslandModel, keys: HotKeys) {
        self.model = model
        self.keys = keys
        panel = NotchPanel()
        panel.acceptsMouseMovedEvents = true
        stage = StageView(model: model, geometry: geometry)
        panel.contentView = stage
        panel.onEscape = { [weak model] in model?.escape() }
        panel.onKey = { [weak model] in model?.tookKeyboard() }
        panel.onStray = { [weak model] in model?.focus() }
        panel.hasField = { [weak model] in model?.layer != .settings }
        panel.onRecord = { [weak self] in self?.record($0) == true }
        panel.onShortcut = { [weak self] in self?.shortcut($0) == true }
        model.onPress = { [weak self] in _ = self?.perform($0) }
        keys.onBeginning = { [weak model] in model?.keepOpen() }
        keys.onOthers = { [weak self] in self?.type($0) }
        model.onLayout = { [weak self] in self?.layout() }
        model.onPreview = { [weak self] in self?.preview($0) }
        stage.onMove = { [weak self] moves in
            guard let self else { return }
            // What comes and goes with the window may take longer than its new width.
            if moves { tidying?.cancel(); geometry.still = false } else { tidySoon(after: max(.milliseconds(20), ContinuousClock.now.duration(to: turning))) }
        }
        geometry.onBroad = { [weak self] in self?.broaden() }
        model.onHint = { [weak self] in self?.openings.hint() }
        model.onAsk = { [weak self] in self?.openings.ask() }
        stage.onHover = { [weak self] in self?.hover($0) }
        stage.onFiles = { [weak self] in self?.write() }
        stage.viewer.onShow = { [weak self] in self?.comeForward() }
        model.onLeave = { [weak self] in self?.leaves = true }
        model.onChoose = { [weak self] in self?.choose() }
        model.onChooseFolder = { [weak self] in self?.chooseFolder() }
        model.onAddFolder = { [weak self] in self?.addFolder() }
        geometry.onStill = { [weak model] in model?.moving = !$0 }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.expandedScreen = nil; self?.layout() } })
        // Switching apps from the keyboard is a click elsewhere, too.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                self?.left(for: app)
                // Now its menus are there, or a little later.
                for pause in [0.05, 0.5] { DispatchQueue.main.asyncAfter(deadline: .now() + pause) { self?.lookBeside() } }
            }
        })
        layout()
        settle()
        lookBeside()
        // A look at the picture of macOS 27 takes 9 ms of one core, all of the system together. Before, another app has to answer.
        let pause = if #available(macOS 27, *) { 1.0 } else { 3.0 }
        let timer = Timer(timeInterval: pause, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.lookBeside() } }
        timer.tolerance = pause / 3
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: The menu bar

    /// Nobody tells when something comes or goes there.
    private func lookBeside() {
        guard model.layer == .collapsed, !looking, let place, let primary = NSScreen.screens.first else { return }
        // It is counted from the top.
        let frame = place.screen.frame, screen = CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height), half = geometry.notchWidth / 2
        looking = true
        Task { [weak self, neighbours, height = geometry.bandHeight] in
            let free = await neighbours.free(around: place.center - half...place.center + half, on: screen, bar: height)
            guard let self else { return }
            looking = false
            guard let free, self.place?.screen.frame == frame, free != geometry.free else { return }
            geometry.free = free
            if model.layer == .collapsed, geometry.layer == .collapsed { rest() }
        }
    }

    /// Another app has come to the front. One without a window of its own, a menu bar tool or a helper that has just started,
    /// is nothing the user has gone to.
    private func left(for app: NSRunningApplication?) {
        guard model.wide, !choosing, app != .current else { return }
        if app == nil || app?.activationPolicy == .regular { leaves = true; return model.collapse() }
        if model.takesKeyboard, !panel.isKeyWindow { panel.makeKeyAndOrderFront(nil); model.focus() }
    }
    /// The keyboard is wanted here now.
    private func write() {
        panel.makeKeyAndOrderFront(nil)
        model.focus()
    }

    /// The Mac's own window for choosing files. Like this one, it takes the keyboard without making Psst the active app.
    private var choosing = false
    private func choose() {
        let thread = model.layer == .chat ? model.pinnedId : nil
        choose("Attach") { $0.allowsMultipleSelection = true } then: { [self] in model.take($0.map { .file($0) }, for: thread) }
    }
    private func chooseFolder() {
        choose("Choose", folder: "New projects get their folders in here.") { [self] in model.set("projectsFolder", ($0 as NSString).abbreviatingWithTildeInPath) }
    }
    private func addFolder() {
        choose("Choose", folder: "The folder becomes a project. Nothing in it changes.") { [self] in model.addProject(of: $0) }
    }
    private func choose(_ verb: String, folder message: String, then take: @escaping @MainActor (String) -> Void) {
        choose(verb) { picker in
            picker.canChooseFiles = false
            picker.canChooseDirectories = true
            picker.canCreateDirectories = true
            picker.message = message
            // One that is not there yet: it is made with the first project.
            let now = URL(filePath: ((model.settings?.projectsFolder ?? "~") as NSString).expandingTildeInPath, directoryHint: .isDirectory)
            picker.directoryURL = (try? now.checkResourceIsReachable()) == true ? now : .homeDirectory
        } then: {
            if let folder = $0.first { take(folder.path(percentEncoded: false)) }
        }
    }
    private func choose(_ verb: String, _ prepare: (NSOpenPanel) -> Void, then take: @escaping @MainActor ([URL]) -> Void) {
        guard !choosing, model.wide else { return }
        choosing = true
        let picker = NSOpenPanel()
        picker.canChooseDirectories = false
        picker.prompt = verb
        prepare(picker)
        picker.styleMask.insert(.nonactivatingPanel)
        picker.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        picker.begin { [self] answer in
            choosing = false
            if answer == .OK { take(picker.urls) }
            write()
        }
        picker.makeKeyAndOrderFront(nil)
    }
    /// Returns whether the keys are done with.
    private func shortcut(_ event: NSEvent) -> Bool {
        keys.giveBack()
        if model.viewing, stage.viewer.take(event) { return true }
        guard model.wide, let chord = Keys.chord(event) else { return false }
        // Something is selected in a chat. The field keeps the keyboard, so it does not know.
        if chord == .keys(.command, "c") { return copy() }
        // No field is in sight, so these keys are free.
        if model.layer == .settings, !(panel.firstResponder is NSText), let way = [Chord.keys([], "left"): -1, .keys([], "right"): 1][chord] { model.turnPage(by: way); return true }
        guard let action = model.shortcuts.action(for: chord) else { return false }
        // In a text these keys move the caret, as everywhere on a Mac.
        if model.shortcuts.verdict(on: chord, for: action) == .onlyWithoutText, let text = panel.firstResponder as? NSText, !text.string.isEmpty { return false }
        if event.isARepeat, !action.repeats { return true }
        return perform(action)
    }
    private func perform(_ action: Shortcuts.Action) -> Bool {
        // They are about the field or the chat, and those are out of sight.
        if model.layer == .settings, [.model, .stop, .unread, .sendAndOpen].contains(action) { return false }
        switch action {
        case .wide: broaden()
        case .openInBB: model.showInBB(model.layer == .chat ? model.pinnedId : nil)
        case .dictate: model.toggleDictation()
        case .new: model.beginNew()
        case .rename: if model.layer == .chat, let id = model.pinnedId { model.rename(id) }
        case .unread: model.setAside()
        case .sideChat: if model.layer == .chat, let id = model.pinnedId { model.sideChat(of: id) }
        case .close: if model.layer == .chat, let id = model.reading.map(Tiles.file(of:)) ?? model.pinnedId { model.close(id) } else { model.closeSettings() }
        case .model: model.toggleModels()
        case .settings: model.toggleSettings()
        case .stop: model.stopAgent()
        case .sidebar: guard model.hasSidebar else { return false }; model.toggleSidebar()
        case .sendAndOpen: model.submit(other: true)
        case .chat1: return model.focus(at: 0)
        case .chat2: return model.focus(at: 1)
        case .chat3: return model.focus(at: 2)
        case .chat4: return model.focus(at: 3)
        // Usually these come as hot keys.
        case .nextThread, .previousThread, .next, .previous, .open, .talk: model.press(action)
        }
        return true
    }
    private func record(_ event: NSEvent) -> Bool {
        guard model.recording != nil else { recorder.forget(); return false }
        if let heard = recorder.hear(event) { model.hear(heard) }
        return true
    }
    /// Those that open the window work everywhere and always. While new keys are being chosen, none does anything.
    private func holdKeys() {
        let steps: Set<Shortcuts.Action> = [.nextThread, .previousThread, .next, .previous]
        keys.held = model.recording != nil ? [] : Shortcuts.Action.allCases.flatMap { action in
            model.shortcuts[action].filter { chord in
                switch chord {
                case .twice: false
                case .keys: action.anywhere || steps.contains(action) && model.takesArrows
                // Only so the first key does not get into the text.
                case .with: model.takesArrows
                }
            }.map { HotKeys.Key(action: action, chord: $0) }
        }
        if model.refusedKeys != keys.refused { model.refusedKeys = keys.refused }
    }

    /// As if the window had got these keys itself.
    private func type(_ chord: Chord) {
        guard panel.isKeyWindow, let event = Keys.event(chord, in: panel) else { return }
        panel.sendEvent(event)
    }

    private func copy() -> Bool {
        guard let words = stage.board.copied else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(words, forType: .string)
    }

    private var home: NSScreen? { NSScreen.screens.first(where: Self.notched) ?? NSScreen.screens.first }
    private static func notched(_ screen: NSScreen) -> Bool {
        screen.safeAreaInsets.top > 0 && screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil
    }

    private func layout() {
        holdKeys()
        if model.wide {
            // Open where the user is looking; stay there until it closes.
            expandedScreen = expandedScreen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        } else { expandedScreen = nil }
        guard let screen = expandedScreen ?? home else { return }

        let left = screen.auxiliaryTopLeftArea, right = screen.auxiliaryTopRightArea
        let hasNotch = Self.notched(screen)
        let bar = screen.frame.maxY - screen.visibleFrame.maxY
        func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<Geometry, Value>, _ value: Value) {
            if geometry[keyPath: path] != value { geometry[keyPath: path] = value }
        }
        set(\.notchWidth, hasNotch ? (right?.minX ?? 0) - (left?.maxX ?? 0) : 0)
        set(\.bandHeight, hasNotch ? screen.safeAreaInsets.top : min(max(bar, 24), 40))
        set(\.maxHeight, min(Self.height, screen.frame.height - 80) - 50)
        set(\.screenWidth, screen.frame.width)
        stage.measure()
        place = (hasNotch ? ((right?.minX ?? 0) + (left?.maxX ?? 0)) / 2 : screen.frame.midX, screen)

        let next = model.layer
        if next != shown {
            shown = next
            // What is typed now is not meant for the field behind it.
            if next == .settings { panel.makeFirstResponder(nil) }
            turn(into: next, on: screen)
            if next == .collapsed { lookBeside() }
        } else if next == .collapsed, geometry.layer == .collapsed { rest() }
    }

    /// From one layer to another. What comes is laid out unseen first, so the island grows straight to its final size.
    private func turn(into next: Layer, on screen: NSScreen) {
        tidying?.cancel()
        Resident.letBe()
        geometry.still = false
        if geometry.asleep { geometry.asleep = false }
        if next != .collapsed { stage.prepare(next) }
        grow(to: canvas(on: screen))
        takeKeyboard(model.wide)
        turning = .now + Self.settled
        openings.move(to: next, on: screen)
        stage.turn(into: next, next == .collapsed ? .close : .open)
        tidySoon()
    }

    /// Has a layer laid out before it is needed, so that the island starts to move the moment it is asked to. The
    /// window grows, too: all of it outside the island is clear, and a new size costs more than anything else.
    private func preview(_ layer: Layer) {
        guard geometry.still, shown != layer else { return }
        if let place, place.screen.frame.contains(NSEvent.mouseLocation) { grow(to: canvas(on: place.screen)) }
        if geometry.asleep { geometry.asleep = false }
        stage.prepare(layer)
        tidySoon(after: .seconds(4))
    }

    /// The folded island grew or shrank: another name, a badge.
    private func rest() {
        let next = StageView.rest(model, geometry), now = geometry.rest
        guard next != now else { return }
        let room = Self.room(for: next.union(now), more: CGSize(width: 40, height: 12)), has = atRest ? .zero : panel.frame.size
        // It may still be on its way from a larger one.
        grow(to: CGSize(width: max(room.width, has.width), height: max(room.height, has.height)))
        stage.refit(next, .close)
        tidySoon()
    }

    /// Open, the window is as wide as it ever gets: another size would be the most expensive part of any motion.
    private func canvas(on screen: NSScreen) -> CGSize {
        CGSize(width: min(Geometry.widest, max(geometry.chatWidth, screen.frame.width - 120)) + Self.margin, height: min(Self.height, screen.frame.height - 40))
    }

    /// The wide window and back.
    private func broaden() {
        guard model.wide, geometry.layer == shown else { return }
        model.menu = nil
        stage.broaden()
    }

    /// Gives the window room.
    private func grow(to size: CGSize) {
        guard let place else { return }
        atRest = false
        let next = frame(size, place)
        stage.notch = nil
        set(next)
        panel.orderFrontRegardless()
        watchPointer(true)
    }

    private func tidySoon(after pause: Duration = PanelController.settled) {
        tidying?.cancel()
        tidying = Task { [weak self] in
            do { try await Task.sleep(for: pause) } catch { return }
            // The island may have been asked to turn into something else while this was waiting for its turn.
            guard let self, !Task.isCancelled, geometry.layer == shown else { return }
            let open = geometry.layer.isWindow
            if !geometry.still { geometry.still = true }
            if geometry.asleep == open { geometry.asleep.toggle() }
            stage.rest(asleep: !open)
            settle()
            if !open { Resident.holdSoon() }
        }
    }

    /// Hands the screen around the folded island back.
    private func settle() {
        guard let place, geometry.layer == .collapsed, !geometry.hovering else { return }
        let rest = StageView.rest(model, geometry)
        if geometry.rest != rest { stage.refit(rest, nil) }
        // No wider than it is, or it would lie over the menus beside it.
        let left = rest.minX.rounded(.down), small = NSRect(x: place.center.rounded() + left, y: place.screen.frame.maxY - rest.height, width: rest.maxX.rounded(.up) - left, height: rest.height)
        watchPointer(false)
        stage.notch = -left
        set(small)
        panel.ignoresMouseEvents = small.width < 1
        panel.orderFrontRegardless()
        atRest = true
        // The pointer may have been waiting here since before the island closed.
        if small.contains(NSEvent.mouseLocation) { hover(true) }
    }

    private func hover(_ inside: Bool) {
        guard geometry.layer == .collapsed, inside != geometry.hovering else { return }
        if inside {
            // A closing island is still large and passes under the pointer; that is not a visit to the notch.
            guard atRest else { return }
            tidying?.cancel()
            // Not before the notch has swollen.
            model.approach(after: .milliseconds(220))
            let more = StageView.swell
            grow(to: Self.room(for: geometry.rest, more: CGSize(width: more.width + 24, height: more.height + 12)))
            stage.hover(true)
        } else {
            stage.hover(false)
            tidySoon()
        }
    }

    private func set(_ frame: NSRect) {
        let same = panel.frame.size == frame.size
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if same { stage.setFrameSize(frame.size) }
    }
    /// A window with the notch in its middle that holds this.
    private static func room(for island: CGRect, more: CGSize) -> CGSize {
        CGSize(width: 2 * max(-island.minX, island.maxX) + more.width, height: island.height + more.height)
    }
    private func frame(_ size: CGSize, _ place: (center: CGFloat, screen: NSScreen)) -> NSRect {
        // The island hangs on the middle of the window. With an even width that is one place on the screen for all sizes.
        let half = (size.width / 2).rounded(.up)
        return NSRect(x: place.center.rounded() - half, y: place.screen.frame.maxY - size.height, width: 2 * half, height: size.height)
    }

    // MARK: Keyboard and pointer

    /// macOS sends a pinch only to the app in front. From the first picture that is opened until the island closes, Psst is that app.
    private var behind: NSRunningApplication?
    /// `NSApp.isActive` is no help: it is true as soon as the panel has the keyboard, while another app is still in front.
    private static var isInFront: Bool { NSWorkspace.shared.frontmostApplication == .current }
    private func comeForward() {
        guard let front = NSWorkspace.shared.frontmostApplication, front != .current else { return }
        behind = front
        Self.activate { [weak self] in
            // It has been folded in the meantime.
            guard self?.model.wide == false, Self.isInFront else { return }
            NSApp.yieldActivation(to: front)
            front.activate()
        }
    }
    /// macOS lets no app come forward on its own, not even after a click in it: `NSApp.activate()` does nothing. What is opened
    /// does come, so Psst opens itself. That takes about 50 ms.
    private static func activate(then done: @escaping @MainActor @Sendable () -> Void) {
        let setup = NSWorkspace.OpenConfiguration()
        setup.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: setup) { _, _ in DispatchQueue.main.async { done() } }
    }
    /// Another app comes to the front by itself now.
    private var leaves = false
    private func goBack() {
        guard let app = behind else { return leaves = false }
        let pause = leaves ? 0.6 : 0
        (behind, leaves) = (nil, false)
        let go = { [weak self] in
            guard Self.isInFront, self?.model.wide == false, !app.isTerminated else { return }
            NSApp.yieldActivation(to: app)
            app.activate()
        }
        if pause == 0 { go() } else { DispatchQueue.main.asyncAfter(deadline: .now() + pause) { go() } }
    }

    /// Opening the panel does not activate Psst, so the app underneath gets its caret back as soon as the island closes.
    private func takeKeyboard(_ open: Bool) {
        if open {
            panel.acceptsKey = true
            if model.takesKeyboard { panel.makeKeyAndOrderFront(nil) }
        } else if panel.acceptsKey {
            let hadKey = panel.isKeyWindow
            panel.acceptsKey = false
            _ = panel.makeFirstResponder(nil)
            if hadKey { keeper.release() }
            goBack()
        }
    }

    /// While the window is larger than the island, the pointer is let through everywhere outside it: the window
    /// is transparent there, but it would still swallow the clicks.
    private func watchPointer(_ on: Bool) {
        guard on != !monitors.isEmpty else { return }
        guard on else {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
            return
        }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        // What is dragged out of another app has to be let in, too.
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: events.union(.leftMouseDragged)) { [weak self] event in
            MainActor.assumeIsolated { [.mouseMoved, .leftMouseDragged].contains(event.type) ? self?.aim() : self?.clickedOutside() }
        }
        let here = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            let dealtWith = MainActor.assumeIsolated {
                guard let self, event.window === self.panel else { return false }
                if event.type == .mouseMoved { self.aim() } else if !self.covers(NSEvent.mouseLocation) { self.clickedOutside() } else { return self.clickedInside(event) }
                return false
            }
            return dealtWith ? nil : event
        }
        monitors = [elsewhere, here].compactMap { $0 }
        aim()
    }
    private func clickedOutside() { if model.wide, !choosing { leaves = true; model.collapse() } }
    /// A click past an open picker closes it, one past a name keeps the name, and both still do what they were meant for. Only past the
    /// menu of a thread a click is nothing more, as with every menu of that kind. True: it has been dealt with.
    @discardableResult
    private func clickedInside(_ event: NSEvent?) -> Bool {
        // Nothing below a picture is meant.
        guard !model.viewing else { return false }
        let point = local(NSEvent.mouseLocation)
        if model.renaming != nil, geometry.field()?.contains(point) != true { model.keepName() }
        // What is selected in a page is a selection, too, and there is one at a time.
        let page = event.map { panel.contentView?.hitTest($0.locationInWindow) is WKWebView } ?? false
        stage.board.forget(except: page ? nil : event?.locationInWindow)
        chooseChat(at: point)
        let other = event.map { $0.type == .rightMouseDown || $0.type == .leftMouseDown && $0.modifierFlags.contains(.control) } ?? false
        let over = model.menu != nil && geometry.card.contains(point)
        if other, !over, let id = model.pointedThread {
            model.showDeeds(of: id, at: point)
            return true
        }
        guard model.menu != nil, !over, !geometry.anchors.values.contains(where: { $0()?.contains(point) == true }) else { return false }
        let past = model.menu?.ofThread == true
        model.closeMenu()
        return past
    }

    /// Whatever is clicked in a chat, the field below is for this one from then on. Its buttons work without that.
    private func chooseChat(at point: CGPoint) {
        let board = geometry.board()
        guard model.layer == .chat, model.several, !geometry.card.contains(point), board.contains(point), let tiles = model.tiles else { return }
        let unit = CGPoint(x: (point.x - board.minX) / board.width, y: (point.y - board.minY) / board.height)
        guard let (id, frame) = tiles.frames.first(where: { $0.value.contains(unit) }) else { return }
        if point.y < board.minY + frame.minY * board.height + HeadView.height, point.x > board.minX + frame.maxX * board.width - 40 { return }
        model.focus(id, keyboard: false)
    }

    private func aim() {
        let inside = covers(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        if !inside { hover(false) }
    }
    private func covers(_ point: NSPoint) -> Bool {
        geometry.island.contains(local(point)) || geometry.card.contains(local(point))
    }
    private func local(_ point: NSPoint) -> CGPoint { CGPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y) }
}

/// Gives the keyboard back without hiding the island. A panel lets go of it only by leaving the screen, so an
/// invisible one takes the keyboard over and leaves instead.
@MainActor
private final class KeyKeeper {
    private let panel = NotchPanel()
    init() {
        panel.alphaValue = 0
        panel.acceptsKey = true
        panel.ignoresMouseEvents = true
    }
    func release() {
        panel.makeKeyAndOrderFront(nil)
        panel.orderOut(nil)
    }
}
