import AppKit
import ImageIO

/// A picture to look at closely: one of a chat, or one that has not been sent yet.
enum Picture {
    case sent(ChatPart, thread: String), draft(Attachment)
    var name: String {
        switch self {
        case .draft(let attachment): return attachment.name
        case .sent(let part, _):
            let file = part.source == "web" ? URL(string: part.path ?? "")?.lastPathComponent : ((part.path ?? "") as NSString).lastPathComponent
            return [part.name, file, part.alt].compactMap(\.self).first { !$0.isEmpty && $0 != "/" } ?? "Picture"
        }
    }
}
/// A picture that was clicked, the others it stands among, and where it stands: a layer, or a place in the window.
struct Viewing {
    let pictures: [Picture], at: Int
    weak var layer: CALayer?
    var place: CGRect?
}

/// Shows a picture over all of the window, which grows for it as far as that helps. It comes out of the place where it was
/// clicked and goes back there. Clicks, a pinch or scrolling enlarge it, and the others are a step to the side.
@MainActor
final class Viewer: FlatView {
    private static let margin: CGFloat = 16
    private let model: IslandModel, geometry: Geometry
    private let shade = PlainLayer(), dusk = CAGradientLayer(), name = LabelLayer(), count = LabelLayer(), spinner = SpinLayer(16), failure = LabelLayer()
    private var copy: GlyphButton!, outside: GlyphButton!, shut: GlyphButton!, before: GlyphButton!, after: GlyphButton!
    private var sheet = Viewer.blank()
    private var pictures: [Picture] = [], at = 0
    private var origin: Viewing?
    /// Of the picture, as it is.
    private var pixels = CGSize.zero, bytes: Data?
    /// Points for a pixel, and how far it has been pushed out of the middle.
    private var zoom: CGFloat = 1, pan = CGPoint.zero, fits = true
    private var loading: Task<Void, Never>?, turn = 0
    private var area: NSTrackingArea?, watch: Watch?
    private(set) var isOpen = false
    /// The island has to be larger for it, or no longer is.
    var onSize: (() -> Void)?
    var onShow: (() -> Void)?

    init(model: IslandModel, geometry: Geometry) {
        (self.model, self.geometry) = (model, geometry)
        super.init(frame: .zero)
        isHidden = true
        shade.backgroundColor = CGColor(gray: 0, alpha: 1)
        shade.opacity = 0
        dusk.colors = [CGColor(gray: 0, alpha: 0.75), CGColor(gray: 0, alpha: 0)]
        dusk.actions = ["bounds": NSNull(), "position": NSNull(), "opacity": NSNull()]
        dusk.opacity = 0
        copy = GlyphButton("doc.on.doc", "Copy (⌘C)") { [weak self] in self?.copyPicture() }
        outside = GlyphButton("arrow.up.right", "Open in Preview") { [weak self] in if let self { self.model.media.openInPreview(pictures[at]) } }
        shut = GlyphButton("xmark", "Close (Esc)") { [weak self] in self?.close() }
        before = GlyphButton("chevron.left", "Previous picture (←)") { [weak self] in self?.step(-1) }
        after = GlyphButton("chevron.right", "Next picture (→)") { [weak self] in self?.step(1) }
        for button in [before, after] { button!.stands = true }
        for part in [shade, sheet, dusk, name, count, spinner, failure] { layer?.addSublayer(part) }
        for button in [copy, outside, shut, before, after] { button!.layer?.zPosition = 1; addSubview(button!) }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        var last = (model.layer, model.front)
        // Whatever comes in the place of the chat, the picture belongs to what was there.
        watch = Watch { [weak self] in
            let next = (model.layer, model.front)
            if next != last { last = next; self?.close(quick: true) }
        }
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private static func blank() -> PlainLayer {
        let sheet = PlainLayer()
        sheet.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        sheet.contentsGravity = .resizeAspectFill
        (sheet.minificationFilter, sheet.masksToBounds, sheet.cornerCurve) = (.trilinear, true, .continuous)
        return sheet
    }

    // MARK: Coming and going

    func show(_ next: Viewing) {
        guard next.pictures.indices.contains(next.at) else { return }
        origin?.layer?.opacity = 1
        (pictures, origin, isOpen) = (next.pictures, next, true)
        turn += 1
        model.viewing = true
        now {
            isHidden = false
            sheet.removeAllAnimations()
            sheet.opacity = 1
            load(next.at)
        }
        largest = .zero
        grow()
        now {
            shade.fade(to: 0.8, 0.22)
            for part in controls { part.fade(to: 1, 0.2, after: 0.08) }
            if let start = home(partly: true), sheet.contents != nil {
                let end = (sheet.position, sheet.bounds)
                sheet.position = CGPoint(x: start.midX, y: start.midY)
                sheet.bounds = CGRect(origin: .zero, size: start.size)
                move(to: end.0, end.1.size, .small)
                sheet.glide("cornerRadius", from: next.layer?.cornerRadius ?? Thumb.corner, to: sheet.cornerRadius, .small)
                next.layer?.opacity = 0
            } else { sheet.opacity = 0; sheet.fade(to: 1, 0.18) }
        }
        window?.makeFirstResponder(self)
        onShow?()
        look()
    }
    func close(quick: Bool = false) {
        guard isOpen else { return }
        isOpen = false
        model.viewing = false
        loading?.cancel()
        turn += 1
        let mine = turn, home = quick ? nil : home(partly: false)
        now {
            shade.fade(to: 0, quick ? 0.14 : 0.26)
            for part in controls + [dusk, spinner, failure] { part.fade(to: 0, 0.1) }
            if let home, sheet.contents != nil {
                sheet.glide("cornerRadius", from: sheet.cornerRadius, to: origin?.layer?.cornerRadius ?? Thumb.corner, .small)
                sheet.cornerRadius = origin?.layer?.cornerRadius ?? Thumb.corner
                move(to: CGPoint(x: home.midX, y: home.midY), home.size, .small)
            } else {
                origin?.layer?.opacity = 1
                sheet.fade(to: 0, 0.14)
                if !quick { move(to: sheet.position, CGSize(width: sheet.bounds.width * 0.94, height: sheet.bounds.height * 0.94), .small) }
            }
        }
        onSize?()
        if !quick, window?.isKeyWindow == true { model.focus() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
            guard let self, turn == mine else { return }
            now {
                self.origin?.layer?.opacity = 1
                self.isHidden = true
                self.sheet.contents = nil
            }
            (origin, bytes) = (nil, nil)
        }
    }
    /// Where the picture stands below. Others than the one that was clicked just go. `partly`: also if some of it is out of sight.
    private func home(partly: Bool) -> CGRect? {
        guard let origin, at == origin.at, let layer else { return nil }
        if let source = origin.layer {
            guard source.superlayer != nil else { return nil }
            let place = layer.convert(source.bounds, from: source)
            let seen = convert(CGRect(x: geometry.board().minX, y: 0, width: geometry.board().width, height: 1), from: nil).insetBy(dx: -8, dy: 0)
            let room = CGRect(x: seen.minX, y: geometry.bandHeight, width: seen.width, height: geometry.board().height + 8)
            return partly ? place : room.contains(place) ? place : nil
        }
        return origin.place.flatMap { place in window.map { convert(CGRect(x: place.minX, y: $0.frame.height - place.maxY, width: place.width, height: place.height), from: nil) } }
    }
    private var controls: [CALayer] { [name, count] + [copy, outside, shut, before, after].compactMap { $0?.layer } }

    private func load(_ next: Int) {
        at = next
        (zoom, pan, fits, bytes) = (1, .zero, true, nil)
        loading?.cancel()
        let picture = pictures[next], glimpse = model.media.glimpse(of: picture)
        sheet.contents = glimpse
        pixels = glimpse.map { CGSize(width: $0.width, height: $0.height) } ?? .zero
        spinner.opacity = glimpse == nil ? 1 : 0
        failure.opacity = 0
        name.write(Paint.words(picture.name, .systemFont(ofSize: 12.5, weight: .medium), Paint.white(0.86)))
        count.write(Paint.words(pictures.count > 1 ? "\(next + 1) of \(pictures.count)" : "", .systemFont(ofSize: 12), Paint.faint))
        (before.isHidden, after.isHidden) = (next == 0, next == pictures.count - 1)
        setAccessibilityLabel(picture.name)
        arrange(nil)
        loading = Task { [weak self, media = model.media] in
            do {
                let (image, bytes) = try await media.whole(picture)
                guard !Task.isCancelled, let self, isOpen else { return }
                let first = pixels == .zero
                now {
                    self.sheet.contents = image
                    self.spinner.opacity = 0
                    // It is as large as before, with more in it.
                    if !first { self.zoom *= self.pixels.width / CGFloat(image.width) }
                    (self.pixels, self.bytes) = (CGSize(width: image.width, height: image.height), bytes)
                    self.arrange(nil)
                    if first { self.sheet.opacity = 0; self.sheet.fade(to: 1, 0.18) }
                }
                grow()
            } catch {
                guard !Task.isCancelled, let self, isOpen, pixels == .zero else { return }
                now {
                    self.spinner.opacity = 0
                    self.failure.write(Paint.words(error.localizedDescription, .systemFont(ofSize: 13), Paint.soft))
                    self.failure.opacity = 1
                    self.arrange(nil)
                }
            }
        }
    }
    private func step(_ way: Int) {
        guard pictures.indices.contains(at + way) else { return }
        let old = sheet
        now {
            old.fade(to: 0, 0.14)
            let end = CGPoint(x: old.position.x - 36 * CGFloat(way), y: old.position.y), start = old.position
            old.position = end
            old.glide(from: start, .small)
            sheet = Self.blank()
            layer?.insertSublayer(sheet, above: old)
            load(at + way)
        }
        // The one that was clicked is back in its place meanwhile.
        origin?.layer?.opacity = at == origin?.at ? 0 : 1
        grow()
        now {
            sheet.glide(by: CGPoint(x: 36 * CGFloat(way), y: 0), .small)
            sheet.opacity = 0
            sheet.fade(to: 1, 0.18)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { old.removeFromSuperlayer() }
    }

    // MARK: Places

    private var top: CGFloat { geometry.bandHeight + 4 }
    /// Where the picture is when all of it is seen.
    private var pane: CGRect { CGRect(x: bounds.minX + Self.margin, y: top, width: max(1, bounds.width - 2 * Self.margin), height: max(1, bounds.height - top - Self.margin)) }
    /// How large the island has to be. From one picture to the next it only grows.
    var wants: CGSize { isOpen ? largest : .zero }
    private var largest = CGSize.zero
    private func grow() {
        largest = CGSize(width: max(largest.width, ideal.width), height: max(largest.height, ideal.height))
        onSize?()
    }
    /// A picture is never shown with more points than it has pixels.
    private var ideal: CGSize {
        guard pixels.width > 0 else { return .zero }
        let widest = geometry.width(wide: true) - 2 * StageView.shoulder, tallest = geometry.bandHeight + geometry.full
        let fit = min(1, (widest - 2 * Self.margin) / pixels.width, (tallest - top - Self.margin) / pixels.height)
        return CGSize(width: (pixels.width * fit).rounded(.up) + 2 * Self.margin, height: (pixels.height * fit).rounded(.up) + top + Self.margin)
    }
    private var fit: CGFloat { pixels.width > 0 ? min(1, pane.width / pixels.width, pane.height / pixels.height) : 1 }
    private var most: CGFloat { max(4, 4 * fit) }
    private var enlarged: Bool { pixels.width * zoom > pane.width + 1 || pixels.height * zoom > pane.height + 1 }

    func put(_ frame: CGRect, _ pull: Pull?) {
        guard self.frame != frame || bounds.origin != frame.origin else { return }
        self.frame = frame
        setBoundsOrigin(frame.origin)
        // On its way back the picture has a place of its own to go to, whatever becomes of the window.
        if isOpen { arrange(pull) } else { shade.frame = bounds.insetBy(dx: -400, dy: -400) }
    }
    private func arrange(_ pull: Pull?) {
        shade.frame = bounds.insetBy(dx: -400, dy: -400)
        dusk.frame = CGRect(x: bounds.minX, y: 0, width: bounds.width, height: geometry.bandHeight + 26)
        let middle = geometry.bandHeight / 2, right = bounds.maxX - 10
        for (at, button) in [shut, outside, copy].enumerated() { button!.setFrameOrigin(CGPoint(x: right - 26 * CGFloat(at + 1), y: middle - 13)) }
        before.setFrameOrigin(CGPoint(x: bounds.minX + 14, y: pane.midY - 13))
        after.setFrameOrigin(CGPoint(x: bounds.maxX - 40, y: pane.midY - 13))
        let room = (geometry.hasNotch ? (bounds.width - geometry.notchWidth) / 2 : bounds.width - 120) - 18 - 14, counted = count.width > 0 ? count.width + 8 : 0
        name.place(CGPoint(x: bounds.minX + 18, y: middle - 8), room: room - counted)
        count.place(CGPoint(x: bounds.minX + 18 + min(name.width, room - counted) + 8, y: middle - 7.5))
        spinner.position = CGPoint(x: pane.midX, y: pane.midY)
        failure.place(CGPoint(x: pane.midX - min(failure.width, pane.width) / 2, y: pane.midY - 8), room: pane.width)
        if fits { (zoom, pan) = (fit, .zero) }
        stand(pull)
    }
    private func stand(_ pull: Pull?) {
        let size = CGSize(width: pixels.width * zoom, height: pixels.height * zoom), slack = CGPoint(x: max(0, size.width - pane.width) / 2, y: max(0, size.height - pane.height) / 2)
        pan = CGPoint(x: min(slack.x, max(-slack.x, pan.x)), y: min(slack.y, max(-slack.y, pan.y)))
        sheet.cornerRadius = 8
        move(to: CGPoint(x: pane.midX + pan.x, y: pane.midY + pan.y), size, pull)
        // Its buttons stay readable over a picture that reaches below them.
        dusk.fade(to: isOpen && sheet.frame.minY < top - 1 ? 1 : 0, 0.15)
        // Whoever looks at a detail does not want the next one.
        if isOpen { for button in [before, after] { button!.layer?.fade(to: enlarged ? 0 : 1, 0.15) } }
    }
    private func move(to place: CGPoint, _ size: CGSize, _ pull: Pull?) {
        let old = (sheet.position, sheet.bounds)
        (sheet.position, sheet.bounds) = (place, CGRect(origin: .zero, size: size))
        guard let pull, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        sheet.glide(from: old.0, pull)
        sheet.glide(fromBounds: old.1, pull)
    }
    /// What is at `point` stays there.
    private func enlarge(to next: CGFloat, at point: CGPoint, _ pull: Pull?) {
        guard pixels.width > 0 else { return }
        let share = next / zoom, middle = CGPoint(x: pane.midX, y: pane.midY)
        pan = CGPoint(x: point.x - (point.x - middle.x - pan.x) * share - middle.x, y: point.y - (point.y - middle.y - pan.y) * share - middle.y)
        (zoom, fits) = (next, abs(next - fit) < 0.0001)
        now { stand(pull) }
        look()
    }
    /// Every click brings it nearer. When it cannot come any nearer, the next one shows all of it again.
    private func approach(_ point: CGPoint) { enlarge(to: nearest ? fit : min(most, zoom * 2), at: point, .small) }
    private func retreat(_ point: CGPoint) { enlarge(to: max(fit, zoom / 2), at: point, .small) }
    /// Another step would hardly be one.
    private var nearest: Bool { zoom * 1.4 > most }

    // MARK: The pointer

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isOpen, !isHidden, superview != nil else { return nil }
        let inside = convert(point, from: superview)
        guard bounds.contains(inside) else { return nil }
        return [copy, outside, shut, before, after].first { !$0!.isHidden && $0!.frame.insetBy(dx: -3, dy: -3).contains(inside) } ?? self
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard area == nil else { return }
        let next = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(next)
        area = next
    }
    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    override func mouseMoved(with event: NSEvent) { look() }
    override func mouseExited(with event: NSEvent) { if isOpen { NSCursor.arrow.set() } }
    private func look() {
        guard isOpen, let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(point) else { return }
        (sheet.frame.contains(point) && hitTest(superview!.convert(point, from: self)) === self ? nearest || NSEvent.modifierFlags.contains(.option) ? NSCursor.zoomOut : .zoomIn : .arrow).set()
    }
    private var pressed: (point: CGPoint, pan: CGPoint, dragged: Bool)?
    override func mouseDown(with event: NSEvent) { pressed = (point(event), pan, false) }
    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed else { return }
        let point = point(event), way = CGPoint(x: point.x - start.point.x, y: point.y - start.point.y)
        guard start.dragged || hypot(way.x, way.y) > 4 else { return }
        pressed?.dragged = true
        guard enlarged else { return }
        NSCursor.closedHand.set()
        pan = CGPoint(x: start.pan.x + way.x, y: start.pan.y + way.y)
        now { stand(nil) }
    }
    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil; look() }
        guard let start = pressed, !start.dragged else { return }
        if !sheet.frame.contains(start.point) { close() } else if event.modifierFlags.contains(.option) { retreat(start.point) } else { approach(start.point) }
    }
    /// What two fingers do is settled by how they set out, and stays that until they leave.
    private enum Way { case nearer, aside }
    private var way: Way?, swept: CGFloat = 0, stepped = false
    /// Up and down bring it nearer and take it away, as on a map. Sideways moves what is enlarged, and leads from one whole picture to the next.
    override func scrollWheel(with event: NSEvent) {
        let (x, y) = (event.scrollingDeltaX, event.scrollingDeltaY)
        func turn(_ share: CGFloat) { if share != 1 { enlarge(to: min(most, max(fit, zoom * share)), at: point(event), nil) } }
        guard event.hasPreciseScrollingDeltas else { return turn(pow(1.12, y)) }
        if event.phase == .began || event.phase == .mayBegin { (way, swept, stepped) = (nil, 0, false) }
        if way == nil, event.momentumPhase == [], x != 0 || y != 0 { way = abs(x) > abs(y) ? .aside : .nearer }
        switch way {
        // Where the fingers stop, it stops.
        case .nearer: if event.momentumPhase == [] { turn(exp(y * 0.005)) }
        case .aside where enlarged:
            guard !stepped else { return }
            pan = CGPoint(x: pan.x + x, y: pan.y + y)
            now { stand(nil) }
        case .aside:
            guard event.momentumPhase == [], !stepped else { return }
            swept += x
            if abs(swept) > 45 { stepped = true; step(swept < 0 ? 1 : -1) }
        case nil: break
        }
    }
    override func magnify(with event: NSEvent) {
        let next = zoom * (1 + event.magnification)
        // Smaller than whole it goes only against a resistance.
        enlarge(to: next < fit ? max(fit * 0.6, zoom * (1 + event.magnification * 0.5)) : min(most, next), at: point(event), nil)
        guard [.ended, .cancelled].contains(event.phase) else { return }
        if zoom < fit * 0.8 { close() } else if zoom < fit * 1.03 { enlarge(to: fit, at: point(event), .small) }
    }
    override func smartMagnify(with event: NSEvent) { enlarge(to: zoom > fit * 1.05 ? fit : min(most, fit * 2), at: point(event), .small) }
    override func flagsChanged(with event: NSEvent) { look(); super.flagsChanged(with: event) }

    // MARK: The keyboard

    /// Returns whether the key was meant for it.
    func take(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.intersection([.command, .option, .control]) == .command, plain = event.modifierFlags.isDisjoint(with: [.command, .option, .control])
        let middle = CGPoint(x: pane.midX, y: pane.midY)
        switch (event.keyCode, event.charactersIgnoringModifiers) {
        case (53, _) where plain, (49, _) where plain, (_, "w") where command: close()
        case (123, _) where plain: step(-1)
        case (124, _) where plain: step(1)
        case (_, "c") where command: copyPicture()
        case (_, "="), (_, "+"): if !command { return false }; enlarge(to: min(most, zoom * 1.5), at: middle, .small)
        case (_, "-") where command: enlarge(to: max(fit, zoom / 1.5), at: middle, .small)
        case (_, "0") where command: enlarge(to: fit, at: middle, .small)
        default:
            // Whoever types means the message.
            if plain, let first = event.characters?.unicodeScalars.first, first.value >= 32, first.value != 127, !(0xF700...0xF8FF).contains(first.value) { close() }
            return false
        }
        return true
    }
    private func copyPicture() {
        guard let bytes, let image = NSImage(data: bytes) else { return }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.writeObjects([image]) else { return }
        copy.tick()
    }
}

extension MediaStore {
    /// What is known of it already.
    func glimpse(of picture: Picture) -> CGImage? {
        let image = switch picture {
        case .sent(let part, let thread): ready(part, in: thread)
        case .draft(let attachment): attachment.preview
        }
        return image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    /// All of it, and what it was made from.
    func whole(_ picture: Picture) async throws -> (CGImage, Data) {
        let bytes = try await bytes(of: picture)
        guard let image = await Task.detached(priority: .userInitiated, operation: { Self.sharp(bytes) }).value else { throw BBError(message: "The picture could not be read") }
        return (image, bytes)
    }
    private func bytes(of picture: Picture) async throws -> Data {
        switch picture {
        case .sent(let part, let thread): try await client.image(part, in: thread)
        case .draft(let attachment): switch attachment.content {
            case .data(let data): data
            case .copy(let copy): try Data(contentsOf: copy.url)
            case .kept: throw BBError(message: "The picture could not be read")
            }
        }
    }
    /// Larger ones say nothing more on a screen, and take hundreds of megabytes.
    private nonisolated static let sharpest: CGFloat = 4096
    private nonisolated static func sharp(_ data: Data) -> CGImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil), let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = facts[kCGImagePropertyPixelWidth] as? CGFloat, let height = facts[kCGImagePropertyPixelHeight] as? CGFloat {
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                   kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(sharpest, max(width, height))] as CFDictionary)
        }
        // A drawing has no pixels of its own.
        guard let drawing = NSImage(data: data), drawing.size.width > 0, drawing.size.height > 0 else { return nil }
        let scale = 2400 / max(drawing.size.width, drawing.size.height), size = CGSize(width: drawing.size.width * scale, height: drawing.size.height * scale)
        guard let canvas = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
        drawing.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return canvas.makeImage()
    }
    /// The Mac's own viewer has everything else there is to do with a picture.
    func openInPreview(_ picture: Picture) {
        Task {
            guard let data = try? await bytes(of: picture) else { return }
            let folder = FileManager.default.temporaryDirectory.appending(path: "Psst", directoryHint: .isDirectory), name = (picture.name as NSString).lastPathComponent
            let web = if case .sent(let part, _) = picture { part.source == "web" } else { false }
            let file = folder.appending(path: name.contains(".") && !name.hasPrefix(".") && !web ? name : "image.png")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard (try? data.write(to: file)) != nil, let viewer = URL(string: "file:///System/Applications/Preview.app") else { return }
            _ = try? await NSWorkspace.shared.open([file], withApplicationAt: viewer, configuration: .init())
        }
    }
}
