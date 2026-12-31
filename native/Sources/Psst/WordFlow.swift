import Accelerate
import AppKit
import PsstCore

/// Lets words come, go and make room softly. The text view knows only where they are in the end; until they have arrived, layers
/// take their place, so that nothing has to be drawn frame by frame.
@MainActor
final class WordFlow: NSView {
    /// A word, a chip, or what stands behind a word. Two with the same key look the same.
    private struct Piece { let range: NSRange, key: String, tint: NSColor? }
    private final class Mover {
        var range: NSRange?, place: CGRect
        let layer = CALayer()
        var ends: CFTimeInterval
        init(_ range: NSRange?, _ place: CGRect, _ ends: CFTimeInterval) { (self.range, self.place, self.ends) = (range, place, ends) }
    }
    private static let coming = 0.34, going = 0.14, sliding = 0.42
    /// Words that are read together come one after another, as they were said, and are all there before the next ones.
    private static let step = 0.15, spread = 0.42
    /// More than that at once is another text.
    private static let most = 160

    private unowned let text: PromptTextView
    private var movers: [Mover] = [], lastStart: CFTimeInterval = 0, sweeping: Task<Void, Never>?
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(_ text: PromptTextView) {
        self.text = text
        super.init(frame: text.bounds)
        wantsLayer = true
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Everything is where it belongs, at once.
    func finish() {
        guard !movers.isEmpty else { return }
        movers.forEach { $0.layer.removeFromSuperlayer() }
        movers = []
        veil()
    }

    /// `change` makes `next` of the text. Before and after it the words are compared.
    func follow(_ next: NSAttributedString, tints old: [PromptField.Highlight], _ new: [PromptField.Highlight], change: () -> Void) {
        guard let layout = text.layoutManager, let container = text.textContainer, let storage = text.textStorage, window != nil else { return change() }
        let before = Self.pieces(storage, old), after = Self.pieces(next, new), origins = Self.origins(of: after.map(\.key), in: before.map(\.key))
        let kept = Set(origins.compactMap { $0 })
        guard before.count + after.count - 2 * kept.count < Self.most else { finish(); return change() }
        let now = CACurrentMediaTime(), seen = text.visibleRect.insetBy(dx: 0, dy: -40)
        let places = before.map { place(of: $0.range) }
        var known = [Int: Mover]()
        for (at, piece) in before.enumerated() { if let mover = movers.first(where: { $0.range == piece.range }) { known[at] = mover } }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        for (at, piece) in before.enumerated() where !kept.contains(at) {
            if let mover = known[at] { leave(mover, now) } else if places[at].intersects(seen), let mover = made(piece, at: places[at], ends: now + Self.going) {
                mover.range = nil
                leave(mover, now)
            }
        }
        change()
        layout.ensureLayout(for: container)
        let room = text.visibleRect.insetBy(dx: 0, dy: -40)

        var fresh: [Mover] = []
        for (piece, origin) in zip(after, origins) {
            let place = place(of: piece.range)
            guard let origin else {
                if place.intersects(room), let mover = made(piece, at: place, ends: 0) { fresh.append(mover) }
                continue
            }
            let was = places[origin], moved = abs(was.minX - place.minX) > 0.25 || abs(was.minY - place.minY) > 0.25
            if let mover = known[origin] {
                mover.range = piece.range
                if moved { move(mover, piece, from: was, to: place, now) }
            } else if moved, place.intersects(room), let mover = made(piece, at: place, ends: 0) { move(mover, nil, from: was, to: place, now) }
        }
        let gap = min(Self.step, Self.spread / Double(max(1, fresh.count)))
        let start = min(max(now, lastStart + gap), now + Self.spread / 2)
        for (at, mover) in fresh.enumerated() { come(mover, at: start + Double(at) * gap) }
        if !fresh.isEmpty { lastStart = start + Double(fresh.count - 1) * gap }
        movers.removeAll { $0.range == nil && $0.ends <= now }
        veil()
        sweep()
    }

    // MARK: Motion

    private func come(_ mover: Mover, at start: CFTimeInterval) {
        mover.ends = start + Self.coming
        let begin = layer?.convertTime(start, from: nil) ?? start
        func animate(_ layer: CALayer, _ key: String, _ values: [CGFloat], _ times: [NSNumber]) {
            let motion = CAKeyframeAnimation(keyPath: key)
            (motion.values, motion.keyTimes, motion.duration, motion.beginTime) = (values, times, Self.coming, begin)
            motion.timingFunctions = values.dropFirst().map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
            motion.fillMode = .both
            motion.isRemovedOnCompletion = false
            layer.add(motion, forKey: "come")
        }
        guard let sharp = mover.layer.sublayers?.first else { return }
        // Out of focus at first, as if it were coming nearer.
        if let blurred = Self.blurred(sharp), !still {
            mover.layer.addSublayer(blurred)
            animate(blurred, "opacity", [0, 0.85, 0], [0, 0.45, 1])
            blurred.opacity = 0
            animate(sharp, "opacity", [0, 0.25, 1], [0, 0.45, 1])
        } else { animate(sharp, "opacity", [0, 1], [0, 1]) }
    }
    private func leave(_ mover: Mover, _ now: CFTimeInterval) {
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue, fade.duration) = (mover.layer.presentation()?.opacity ?? 1, 0, Self.going)
        mover.layer.add(fade, forKey: "leave")
        mover.layer.opacity = 0
        (mover.range, mover.ends) = (nil, now + Self.going)
    }
    /// `piece`: it was on its way already, and is drawn anew for its new place.
    private func move(_ mover: Mover, _ piece: Piece?, from old: CGRect, to place: CGRect, _ now: CFTimeInterval) {
        if let piece, let sharp = mover.layer.sublayers?.first, let (image, frame) = picture(of: piece, at: place) {
            let shift = CGPoint(x: frame.minX - sharp.frame.minX, y: frame.minY - sharp.frame.minY)
            for one in mover.layer.sublayers ?? [] { one.position = CGPoint(x: one.position.x + shift.x, y: one.position.y + shift.y) }
            sharp.contents = image
        }
        mover.place = place
        if abs(old.minY - place.minY) > 1 || still {
            // Into another line: nobody can follow it there.
            let fade = CABasicAnimation(keyPath: "opacity")
            (fade.fromValue, fade.toValue, fade.duration) = (0, 1, still ? Self.going : Self.coming)
            mover.layer.add(fade, forKey: "line")
            mover.ends = max(mover.ends, now + fade.duration)
        } else {
            let slide = CASpringAnimation(keyPath: "transform.translation.x")
            (slide.mass, slide.stiffness, slide.damping) = (1, 500, 40)
            (slide.fromValue, slide.toValue, slide.isAdditive, slide.duration) = (old.minX - place.minX, 0, true, Self.sliding)
            // One upon the other, so that the way goes on where it was.
            mover.layer.add(slide, forKey: "slide \(now)")
            mover.ends = max(mover.ends, now + Self.sliding)
        }
    }
    /// Those that have arrived are left to the text.
    private func sweep() {
        sweeping?.cancel()
        guard let next = movers.map(\.ends).min() else { return }
        sweeping = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0.01, next - CACurrentMediaTime() + 0.01))) } catch { return }
            guard let self else { return }
            let now = CACurrentMediaTime()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for mover in movers where mover.ends <= now { mover.layer.removeFromSuperlayer() }
            movers.removeAll { $0.ends <= now }
            veil()
            CATransaction.commit()
            sweep()
        }
    }
    private func veil() {
        (text.layoutManager as? VeiledLayout)?.veiled = movers.compactMap(\.range).sorted { $0.location < $1.location }
        text.needsDisplay = true
    }

    // MARK: Pieces

    private static func pieces(_ text: NSAttributedString, _ highlights: [PromptField.Highlight]) -> [Piece] {
        let string = text.string, whole = string as NSString
        var cuts = Set([0, whole.length])
        for place in string.wordPlaces { cuts.formUnion([NSRange(place, in: string).location, NSMaxRange(NSRange(place, in: string))]) }
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: whole.length)) { piece, range, _ in
            if piece != nil { cuts.formUnion([range.location, NSMaxRange(range)]) }
        }
        let tints = PromptTextView.tinted(string, highlights), marks = cuts.sorted()
        return zip(marks, marks.dropFirst()).compactMap { start, end in
            var range = NSRange(location: start, length: end - start)
            func blank(_ at: Int) -> Bool { Unicode.Scalar(whole.character(at: at)).map(CharacterSet.whitespacesAndNewlines.contains) == true }
            while range.length > 0, blank(range.location) { range = NSRange(location: range.location + 1, length: range.length - 1) }
            while range.length > 0, blank(NSMaxRange(range) - 1) { range.length -= 1 }
            guard range.length > 0 else { return nil }
            let tint = tints.first { NSIntersectionRange($0.0, range).length > 0 }?.1
            return Piece(range: range, key: (Tags.name(of: text, at: range.location) ?? whole.substring(with: range)) + (tint.map { "\($0)" } ?? ""), tint: tint)
        }
    }
    /// Which of the old ones each of the new ones is.
    private static func origins(of new: [String], in old: [String]) -> [Int?] {
        let head = zip(old, new).prefix { $0 == $1 }.count
        let tail = zip(old.dropFirst(head).reversed(), new.dropFirst(head).reversed()).prefix { $0 == $1 }.count
        var origins = (0..<new.count).map { $0 < head ? $0 : $0 >= new.count - tail ? old.count - new.count + $0 : nil }
        let left = Array(old[head..<old.count - tail]), change = Array(new[head..<new.count - tail]).difference(from: left)
        var rest = Array(left.indices)
        for case .remove(let at, _, _) in change.removals.reversed() { rest.remove(at: at) }
        let added = Set(change.insertions.map { if case .insert(let at, _, _) = $0 { at } else { -1 } })
        var kept = rest.makeIterator()
        for at in 0..<(new.count - tail - head) where !added.contains(at) { origins[head + at] = kept.next().map { $0 + head } }
        return origins
    }
    private func place(of range: NSRange) -> CGRect {
        guard let layout = text.layoutManager, let container = text.textContainer else { return .null }
        let origin = text.textContainerOrigin
        return layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container).offsetBy(dx: origin.x, dy: origin.y)
    }
    private func made(_ piece: Piece, at place: CGRect, ends: CFTimeInterval) -> Mover? {
        guard let (image, frame) = picture(of: piece, at: place) else { return nil }
        let mover = Mover(piece.range, place, ends), sharp = CALayer()
        (sharp.contents, sharp.contentsScale, sharp.frame) = (image, scale, frame)
        mover.layer.addSublayer(sharp)
        layer?.addSublayer(mover.layer)
        movers.append(mover)
        return mover
    }
    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }
    /// Drawn by the text itself, so that nothing jumps when the word is left to it.
    private func picture(of piece: Piece, at place: CGRect) -> (CGImage, CGRect)? {
        guard let layout = text.layoutManager as? VeiledLayout, place.width > 0, place.width < 2_000, place.height < 200 else { return nil }
        let box = place.insetBy(dx: -Self.brim, dy: -Self.brim), scale = scale
        let frame = CGRect(x: (box.minX * scale).rounded(.down) / scale, y: (box.minY * scale).rounded(.down) / scale, width: (box.width * scale).rounded(.up) / scale, height: (box.height * scale).rounded(.up) / scale)
        guard let canvas = CGContext(data: nil, width: Int(frame.width * scale), height: Int(frame.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        canvas.scaleBy(x: scale, y: -scale)
        canvas.translateBy(x: -frame.minX, y: -frame.maxY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: true)
        layout.unveiled { layout.drawGlyphs(forGlyphRange: layout.glyphRange(forCharacterRange: piece.range, actualCharacterRange: nil), at: text.textContainerOrigin) }
        if let tint = piece.tint {
            canvas.setBlendMode(.sourceIn)
            canvas.setFillColor(tint.cgColor)
            canvas.fill(frame)
        }
        NSGraphicsContext.restoreGraphicsState()
        return canvas.makeImage().map { ($0, frame) }
    }
    /// Room for what the blur spreads.
    private static let brim: CGFloat = 8, blur: CGFloat = 3
    private static func blurred(_ sharp: CALayer) -> CALayer? {
        guard let contents = sharp.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        let image = contents as! CGImage, reach = UInt32(blur * sharp.contentsScale) * 2 + 1
        guard var format = vImage_CGImageFormat(cgImage: image), var from = try? vImage_Buffer(cgImage: image, format: format), var to = try? vImage_Buffer(width: image.width, height: image.height, bitsPerPixel: 32) else { return nil }
        defer { from.free(); to.free() }
        vImageTentConvolve_ARGB8888(&from, &to, nil, 0, 0, reach, reach, nil, vImage_Flags(kvImageEdgeExtend))
        guard let soft = vImageCreateCGImageFromBuffer(&to, &format, nil, nil, vImage_Flags(kvImageNoFlags), nil)?.takeRetainedValue() else { return nil }
        let layer = CALayer()
        (layer.contents, layer.contentsScale, layer.frame) = (soft, sharp.contentsScale, sharp.frame)
        return layer
    }
}

/// Leaves out the words that are still on their way.
final class VeiledLayout: NSLayoutManager {
    /// In their order.
    var veiled: [NSRange] = []
    func unveiled(_ draw: () -> Void) {
        let all = veiled
        veiled = []
        draw()
        veiled = all
    }
    override func drawGlyphs(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        var start = glyphs.location
        let end = NSMaxRange(glyphs)
        for range in veiled where NSMaxRange(range) <= numberOfCharacters {
            let hidden = NSIntersectionRange(glyphRange(forCharacterRange: range, actualCharacterRange: nil), glyphs)
            guard hidden.length > 0 else { continue }
            if hidden.location > start { super.drawGlyphs(forGlyphRange: NSRange(location: start, length: hidden.location - start), at: origin) }
            start = max(start, NSMaxRange(hidden))
        }
        if end > start { super.drawGlyphs(forGlyphRange: NSRange(location: start, length: end - start), at: origin) }
    }
    private var numberOfCharacters: Int { textStorage?.length ?? 0 }
}
