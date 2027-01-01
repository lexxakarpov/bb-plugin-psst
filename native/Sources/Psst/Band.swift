import AppKit
import SwiftUI

// What stands on the strip level with the notch, and what the folded island unrolls below it. Each thing is laid out once.
// The stage moves it and has it fade.

struct EyesView: View {
    @Environment(IslandModel.self) private var model
    let geometry: Geometry
    var body: some View {
        Eyes(mood: mood, alive: geometry.layer != .collapsed || model.settings?.liveEyes != false).frame(width: StageView.ear, height: geometry.bandHeight)
            .opacity(geometry.layer == .collapsed && !StageView.marks(geometry) ? 0 : 1).animation(.easeOut(duration: 0.12), value: geometry.free)
            .accessibilityLabel("Psst")
    }
    private var mood: Eyes.Mood {
        if model.dictating { return .listening }
        if model.activity != nil || (geometry.layer == .chat && model.chat?.status == .running) { return .thinking }
        if model.attention > 0 || model.error != nil { return .worried }
        if geometry.layer == .toast, model.toast?.kind == .done { return .happy }
        return model.runningCount > 0 ? .thinking : .calm
    }
}

/// What the island is doing, or has just done, and the switches for the sidebar and the width of the window.
struct CaptionView: View {
    @Environment(IslandModel.self) private var model
    let geometry: Geometry
    private var open: Bool { geometry.layer == .composer || geometry.layer == .chat }
    var body: some View {
        HStack(spacing: 0) {
            if open {
                HStack(spacing: 2) {
                    if model.hasSidebar { IconButton(symbol: "sidebar.left", help: "Sidebar" + model.hint(.sidebar), action: model.toggleSidebar) }
                    IconButton(symbol: geometry.isWide ? "arrow.right.and.line.vertical.and.arrow.left" : "arrow.left.and.line.vertical.and.arrow.right",
                               help: (geometry.isWide ? "Narrow window" : "Wide window") + model.hint(.wide)) { geometry.onBroad?() }
                }
                .padding(.trailing, 8)
            }
            Text(caption).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.soft).lineLimit(1).fixedSize()
                .shimmer(model.activity != nil).contentTransition(.opacity)
            if remark?.undo.isEmpty == false { UndoButton(action: model.unarchive).allowsHitTesting(open).padding(.leading, 2) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipped()
        .animation(.easeOut(duration: 0.2), value: caption)
    }
    private var remark: (text: String, undo: [String])? { model.connected && model.activity == nil && !model.dictating ? model.remark : nil }
    private var caption: String {
        if !model.connected { return "No connection to bb" }
        switch model.activity {
        case .capturing: return "Capturing the screen"
        case .reading: return "Reading the file"
        case .makingProject: return "Creating the project"
        case .creating: return "Creating the thread"
        case .sending: return "Sending"
        case .finding: return "Looking for the thread"
        case .understanding where !model.dictating: return "Understanding"
        default: return model.dictating ? "Listening" : remark?.text ?? ""
        }
    }
}

/// Right of the folded notch: the thread that was open last, as far as there is room for its name.
struct FoldedView: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    private static let gap: CGFloat = 8, near: CGFloat = 9, margin: CGFloat = 13, font = NSFont.systemFont(ofSize: 12, weight: .medium)
    /// A longer name ends in dots, and one that would have less room is left out.
    private static let most: CGFloat = 240, least: CGFloat = 34

    var body: some View {
        let words = Self.words(model, geometry)
        ZStack(alignment: .trailing) {
            if let pinned = model.pinned, let words {
                HStack(spacing: words > 0 ? Self.gap : 0) {
                    Text(pinned.title).font(Font(Self.font)).foregroundStyle(Ink.text).lineLimit(1).frame(width: words, alignment: .trailing).opacity(words > 0 ? 1 : 0)
                    StatusDot(status: pinned.status, background: pinned.background)
                }
                .padding(.trailing, Self.margin)
                .animation(Motion.small, value: pinned.status)
                // Two names at once are a mess, so the first is gone before the second comes.
                .id(pinned.id).transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.1)), removal: .opacity.animation(.easeOut(duration: 0.09))))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .animation(.easeOut(duration: 0.2), value: words == nil ? nil : model.pinned?.id)
    }

    /// So much of the island it takes.
    static func width(_ model: IslandModel, _ geometry: Geometry) -> CGFloat {
        guard let words = words(model, geometry) else { return 0 }
        return near + words + (words > 0 ? gap : 0) + Look.dot + margin
    }
    /// The width of the name. 0: there is room for the dot only, nil: not even for that.
    private static func words(_ model: IslandModel, _ geometry: Geometry) -> CGFloat? {
        guard let title = model.pinned?.title else { return nil }
        let clear = StageView.clear, sides = geometry.free
        // Not knowing about the icons, it takes no more than the dot needs.
        if geometry.hasNotch, sides.right == nil { return 0 }
        // Without a notch it stands in the middle, and grows to both sides.
        let left = sides.left ?? .infinity, right = sides.right ?? .infinity
        let room = (geometry.hasNotch ? right - clear : 2 * (min(left, right) - clear) - StageView.ear) - near - Look.dot - margin
        guard room >= 0 else { return nil }
        let wanted = min(most, NSAttributedString(string: title, attributes: [.font: font]).size().width.rounded(.up)), free = (room - gap).rounded(.down)
        return wanted <= free ? wanted : free >= least ? free : 0
    }
}

/// Beside what has just been said.
private struct UndoButton: View {
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Text("Undo").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.text).fixedSize()
                .padding(.horizontal, 7).frame(height: 22)
                .background(hovering ? Ink.hover : .clear, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct BandButtons: View {
    @Environment(IslandModel.self) private var model
    let geometry: Geometry
    var body: some View {
        HStack(spacing: 2) {
            if model.desk == .chat {
                IconButton(symbol: "square.and.pencil", help: "New thread" + model.hint(.new), action: model.openComposer)
            }
            IconButton(symbol: "gearshape", help: (model.update.map { "Psst \($0.version) is there. " } ?? "") + "Settings" + model.hint(.settings), held: model.menu == .settings, news: model.update != nil) { model.toggleMenu(.settings) }.opensMenu(.settings)
            IconButton(symbol: "arrow.up.forward.app", help: "Open in bb" + model.hint(.openInBB)) {
                model.showInBB(model.desk == .chat ? model.pinnedId : nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct ToastView: View {
    @Environment(IslandModel.self) private var model
    var body: some View { if let alert = model.toast { row(alert) } }
    private func row(_ alert: Alert) -> some View {
        HStack(spacing: 11) {
            Image(systemName: alert.kind == .done ? "checkmark.circle.fill" : alert.kind == .failed ? "xmark.circle.fill" : "questionmark.circle.fill")
                .font(.system(size: 19))
                .foregroundStyle(Ink.status(alert.kind == .done ? .done : alert.kind == .failed ? .failed : .needs))
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                if !alert.summary.isEmpty { Text(alert.summary).font(.system(size: 12)).foregroundStyle(Ink.soft).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 15)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

// MARK: Listening while folded

/// Under the notch while the window is away: the latest words and what was understood from them.
struct LiveView: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    /// It was there a moment ago and is still fading.
    @State private var lingers = false
    private var seen: Bool { model.layer == .live || lingers }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Subtitles(text: words, faint: model.words.isEmpty, seen: seen)
            HStack(spacing: 12) {
                ForEach(tags, id: \.text) { tag in
                    Label(tag.text, systemImage: tag.symbol).foregroundStyle(tag.color).transition(.blurReplace)
                }
                Spacer(minLength: 0)
                if !model.files.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(model.files.suffix(3)) { file in
                            Image(nsImage: file.preview ?? FileChip.icon(of: file.name)).resizable().aspectRatio(contentMode: .fill).frame(width: file.preview == nil ? 17 : 26, height: 17)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous)).transition(.scale.combined(with: .opacity))
                        }
                    }
                }
            }
            .font(.system(size: 11.5, weight: .medium)).lineLimit(1).labelStyle(TagStyle())
            .animation(Motion.small, value: tags.map(\.text)).animation(Motion.small, value: model.files)
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 14)
        .overlay(alignment: .bottom) { Comet(on: model.activity != nil).frame(height: 2).padding(.horizontal, 22) }
        .onChange(of: model.layer) { if model.layer == .live { lingers = true } }
        .onChange(of: geometry.still) { if geometry.still, model.layer != .live { lingers = false } }
    }

    private var words: String {
        if !model.words.isEmpty { return Tags.plain(model.words, titleOf: model.name(of:)) }
        return model.dictating ? "Speak, then say “send it”" : model.files.isEmpty ? "" : model.files.contains { $0.preview == nil } ? "Just a file" : "Just a picture"
    }

    private var tags: [(text: String, symbol: String, color: Color)] {
        let which = model.asking.map { ("Which “\($0.name)”?", "questionmark.bubble.fill", Ink.thread) }
        if model.desk == .chat { return [(model.pinned?.title ?? "Reply", "text.bubble.fill", Ink.thread)] + (which.map { [$0] } ?? []) }
        if model.opening { return [(model.question ?? "Open a thread", "text.bubble.fill", Ink.thread)] }
        if let which { return [which] }
        if let question = model.question { return [(question, model.delivers ? "text.bubble.fill" : "folder.badge.plus", model.delivers ? Ink.thread : Ink.project)] }
        if model.delivers { return model.recipients.map { (model.thread(for: $0)?.title ?? $0.name, "arrow.turn.down.right", Ink.thread) } }
        let project = (model.projectTitle, model.projectIsTagged ? "at" : model.wantsProject ? "folder.badge.plus" : model.projectIsHeard ? "sparkles" : "folder", model.projectIsHeard || model.projectIsTagged ? Ink.project : Ink.faint)
        guard let name = model.model?.name else { return [project] }
        let chosen = model.modelIsHeard || model.effortIsHeard
        let title = [name, Effort.words(model.effort, model.speed)].filter { !$0.isEmpty }.joined(separator: " ")
        return [project, (title, chosen ? "sparkles" : "cpu", chosen ? Ink.model : Ink.faint)]
    }

    /// The last two lines. Earlier ones slide up and out as more is said. Unseen, the words are measured and not drawn:
    /// all of them would be drawn anew, frame by frame, for every letter typed in the window.
    private struct Subtitles: View {
        let text: String, faint: Bool, seen: Bool
        @State private var full: CGFloat = 17
        /// So many letters have come, and those before `known` were there already.
        @State private var come = 0.0
        @State private var known = 0
        private static let visible: CGFloat = 36
        var body: some View {
            Color.clear.frame(height: min(full, Self.visible))
                .overlay(alignment: .bottomLeading) {
                    Text(text).font(.system(size: 14)).foregroundStyle(faint ? Ink.faint : Ink.text)
                        .textRenderer(Coming(come: come, known: known, all: text.count))
                        .fixedSize(horizontal: false, vertical: true)
                        .id(faint).transition(.opacity.animation(.easeOut(duration: 0.18)))
                        .opacity(seen ? 1 : 0)
                        .onChange(of: text, initial: true) { old, new in
                            // Words that were put right are there at once: only what follows is new.
                            known = new.hasPrefix(old) && new != old ? old.count : new.count
                            withAnimation(seen && known < new.count ? .easeOut(duration: 0.55) : nil) { come = Double(new.count) + Coming.edge }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in withAnimation(seen ? Motion.small : nil) { full = height } }
                }
                .mask(LinearGradient(stops: [.init(color: .black.opacity(full > Self.visible ? 0 : 1), location: 0), .init(color: .black, location: 0.35)],
                                     startPoint: .top, endPoint: .bottom))
        }
    }

    /// The next words come out of the blur, from the first letter to the last.
    private struct Coming: TextRenderer {
        /// So many letters are on their way at the same time.
        static let edge = 8.0
        var come: Double
        let known: Int, all: Int
        var animatableData: Double { get { come } set { come = newValue } }
        func draw(layout: Text.Layout, in context: inout GraphicsContext) {
            guard known < all, come < Double(all) + Self.edge else { return layout.forEach { context.draw($0) } }
            let letters = layout.flatMap { $0.flatMap { $0 } }
            for (at, letter) in letters.enumerated() {
                let place = Double(at) / Double(letters.count) * Double(all), share = place < Double(known) ? 1 : (come - place) / Self.edge
                guard share > 0 else { break }
                var here = context
                if share < 1 {
                    here.opacity = share
                    here.addFilter(.blur(radius: (1 - share) * 2.5))
                }
                here.draw(letter)
            }
        }
    }

    private struct TagStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) { configuration.icon.font(.system(size: 9.5, weight: .semibold)); configuration.title }
        }
    }
}

/// On the right of the notch while listening: the voice, then the pause that sends the words.
struct LiveGauge: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        ZStack {
            if model.busy { Spinner() } else if model.countdown > 0 {
                Circle().stroke(Ink.line, lineWidth: 2).overlay {
                    Circle().trim(from: 0, to: model.countdown).stroke(Ink.text, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                .frame(width: 14, height: 14)
            } else { VoiceBars(meter: model.meter) }
        }
        .animation(.easeOut(duration: 0.15), value: model.countdown > 0)
    }
}
