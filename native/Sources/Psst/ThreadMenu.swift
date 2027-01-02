import PsstCore
import SwiftUI

/// All that can be done with a thread, where the other button of the mouse was pressed on its row. At its foot are the places for
/// what stands on every row under the pointer: a line that is dragged there becomes a button.
struct ThreadMenu: View {
    @Environment(IslandModel.self) private var model
    let id: String
    static let width: CGFloat = 216
    private static let row: CGFloat = 28, line: CGFloat = 9, foot: CGFloat = 38, tile: CGFloat = 26, gap: CGFloat = 5, space = "deeds"

    private enum Act: Hashable {
        case deed(Deed), automation, delete
        var deed: Deed? { if case .deed(let deed) = self { deed } else { nil } }
    }
    @Kept private var cursor: Act?
    /// Delete was chosen, and has to be confirmed. `below`: how many threads go along. Nil: bb has not said yet.
    @Kept private var asks = false
    @Kept private var below: Int?
    /// What the pointer carries, whether it comes from a place, and where it is.
    private struct Carried { let deed: Deed, placed: Bool; var at: CGPoint }
    @Kept private var carried: Carried?
    /// The place the pointer is at. What has just landed there shows itself first, and only then how to remove it.
    @Kept private var pointed: Int?
    @Kept private var landed: Int?
    @FocusState private var here: Bool

    private static func groups(_ thread: ThreadInfo, _ model: IslandModel) -> [[Act]] {
        let runs = model.snapshot?.automations.contains { $0.threadId == thread.id } == true
        func offered(_ deeds: [Deed]) -> [Act] { deeds.filter { model.offers($0, thread) }.map(Act.deed) }
        return [offered([.beside, .side]) + (runs ? [.automation] : []) + offered([.link, .bb]), offered([.pin, .read]), offered([.rename, .title]), offered([.subthread]), offered([.archive]) + [.delete]].filter { !$0.isEmpty }
    }
    /// It is known before the menu is there, so it can open where there is room for it.
    static func height(of id: String, in model: IslandModel) -> CGFloat {
        guard let thread = known(id, model) else { return 0 }
        let groups = groups(thread, model)
        return CGFloat(groups.joined().count) * row + CGFloat(groups.count) * line + foot + 12
    }
    /// Also while the menu goes, and the thread with it.
    private static func known(_ id: String, _ model: IslandModel) -> ThreadInfo? { model.snapshot?.threads.first { $0.id == id } }

    var body: some View {
        if let thread = Self.known(id, model) {
            let groups = Self.groups(thread, model), acts = Array(groups.joined())
            VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.offset) { at, group in
                    if at > 0 { rule }
                    ForEach(group, id: \.self) { act in entry(act, thread) }
                }
                rule
                places
            }
            .coordinateSpace(name: Self.space)
            .overlay(alignment: .topLeading) { hand }
            .focusable().focusEffectDisabled().focused($here)
            .onAppear { here = true }
            .onKeyPress(.downArrow) { move(1, acts) }
            .onKeyPress(.upArrow) { move(-1, acts) }
            .onKeyPress(.return) { if let cursor { choose(cursor, thread) }; return .handled }
            .onKeyPress(.escape) { if carried != nil { carried = nil } else if asks { withAnimation(Motion.small) { asks = false } } else { model.closeMenu() }; return .handled }
            .onKeyPress(characters: .decimalDigits) { key in
                // The place for the line that is lit.
                guard let deed = cursor?.deed, let at = Int(key.characters), (1...Deed.most).contains(at) else { return .ignored }
                model.keep(buttons: Deed.place(deed, at: at - 1, in: model.buttons))
                return .handled
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Thread actions")
        }
    }
    private var rule: some View { Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 8).frame(height: Self.line) }

    // MARK: The lines

    private func entry(_ act: Act, _ thread: ThreadInfo) -> some View {
        let (symbol, name) = switch act {
        case .deed(let deed): (deed.symbol(thread), deed.name(thread))
        case .automation: ("clock", automations.count > 1 ? "Open automations" : "Open automation")
        case .delete: ("trash", "Delete")
        }
        let asking = act == .delete && asks, lit = cursor == act && carried == nil || carried.map { !$0.placed && .deed($0.deed) == act } == true || asking && cursor == nil
        return HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11.5)).foregroundStyle(lit ? Ink.text : Ink.soft).frame(width: 17)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 12.5)).foregroundStyle(Ink.text)
                if asking { Text(cost).font(.system(size: 11)).foregroundStyle(Ink.soft).transition(.opacity) }
            }
            .lineLimit(1).fixedSize()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).frame(height: asking ? Self.row + 18 : Self.row)
        .background(lit ? Ink.hover : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
        .onHover { on in if carried == nil { if on { cursor = act } else if cursor == act { cursor = nil } } }
        .gesture(press(act.deed, placed: false) { choose(act, thread) })
        .overlay(alignment: .trailing) { if asking { Confirm { model.closeMenu(); model.delete(id) }.padding(.trailing, 8).transition(.opacity) } }
        .help(act.deed?.about ?? "")
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { choose(act, thread) }
    }
    private var automations: [Automation] { model.snapshot?.automations.filter { $0.threadId == id } ?? [] }
    private var cost: String { below.map { $0 == 0 ? "For good" : $0 == 1 ? "With the one below it" : "With \($0) below it" } ?? "For good" }

    private struct Confirm: View {
        let action: () -> Void
        @Kept private var hovering = false
        var body: some View {
            Button("Delete", action: action).buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.black)
                .padding(.horizontal, 11).frame(height: 24).background(hovering ? .white : Ink.text, in: Capsule()).contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }

    private func move(_ by: Int, _ acts: [Act]) -> KeyPress.Result {
        let at = cursor.flatMap(acts.firstIndex)
        cursor = acts[min(max((at ?? (by > 0 ? -1 : acts.count)) + by, 0), acts.count - 1)]
        return .handled
    }
    private func choose(_ act: Act, _ thread: ThreadInfo) {
        switch act {
        case .delete:
            // The second time it is meant.
            if asks { model.closeMenu(); return model.delete(id) }
            withAnimation(Motion.small) { asks = true }
            Task { let count = await model.cascade(of: id); withAnimation(Motion.small) { below = count } }
        case .automation:
            model.closeMenu()
            model.open(automations)
        case .deed(let deed):
            model.closeMenu()
            model.perform(deed, on: thread)
        }
    }

    // MARK: The places

    /// As it would be if the pointer let go now.
    private var shown: [Deed] {
        guard let carried else { return model.buttons }
        let at = place(at: carried.at)
        return at == nil && !carried.placed ? model.buttons : Deed.place(carried.deed, at: at, in: model.buttons)
    }
    private var places: some View {
        let shown = shown, over = carried.flatMap { place(at: $0.at) }
        let says = carried.map { $0.placed && over == nil ? "Remove" : "Drop it here" } ?? pointed.map { shown.indices.contains($0) ? "Remove" : "Drag one here" } ?? "On hover"
        return HStack(spacing: Self.gap) {
            Text(says).font(.system(size: 11.5)).foregroundStyle(carried == nil ? Ink.faint : Ink.soft).lineLimit(1).contentTransition(.opacity).animation(.easeOut(duration: 0.12), value: says)
            Spacer(minLength: 0)
            ForEach(0..<Deed.most, id: \.self) { at in
                let deed = shown.indices.contains(at) ? shown[at] : nil, crossed = carried == nil && pointed == at && deed != nil
                tile(deed, crossed: crossed, over: over == at)
                    .onHover { on in
                        if on { if landed != at { pointed = at } } else { landed = nil; if pointed == at { pointed = nil } }
                    }
                    .gesture(press(deed, placed: true) { if let deed { model.keep(buttons: Deed.place(deed, at: nil, in: model.buttons)) } })
                    .accessibilityElement().accessibilityAddTraits(.isButton)
                    .accessibilityLabel(deed.map { "Remove the button \($0.name(nil))" } ?? "An empty place for a button")
            }
        }
        .padding(.leading, 10).padding(.trailing, 4).frame(height: Self.foot, alignment: .center)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { foot = $0 }
        .animation(Motion.small, value: shown)
    }
    @Kept private var foot = CGRect.zero
    private func tile(_ deed: Deed?, crossed: Bool, over: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return ZStack {
            if deed == nil || over { shape.strokeBorder(Color.white.opacity(over ? 0.5 : carried == nil ? 0.16 : 0.34), style: StrokeStyle(lineWidth: 1, dash: over ? [] : [3, 2.5])) } else { shape.fill(crossed ? Ink.hover : Ink.fill) }
            if let deed {
                Image(systemName: deed.symbol(nil)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.text).opacity(crossed ? 0 : 1)
                Image(systemName: "xmark").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Ink.text).opacity(crossed ? 1 : 0)
            }
        }
        .frame(width: Self.tile, height: Self.tile).contentShape(Rectangle())
        .animation(.easeOut(duration: 0.12), value: crossed)
    }
    /// The places stand at the right end of the last line. A pointer that is close is over one.
    private func place(at point: CGPoint) -> Int? {
        guard abs(point.y - foot.midY) < Self.tile / 2 + 9 else { return nil }
        let first = foot.maxX - 4 - CGFloat(Deed.most) * Self.tile - CGFloat(Deed.most - 1) * Self.gap, step = Self.tile + Self.gap
        let at = Int(((point.x - first + Self.gap / 2) / step).rounded(.down))
        return (0..<Deed.most).contains(at) ? at : nil
    }
    /// A click, or taken to a place, from there to another one, or away.
    private func press(_ deed: Deed?, placed: Bool, click: @escaping () -> Void) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { touch in
                guard let deed, carried != nil || hypot(touch.translation.width, touch.translation.height) > 4 else { return }
                if carried == nil { withAnimation(Motion.small) { carried = Carried(deed: deed, placed: placed, at: touch.location) } } else { carried?.at = touch.location }
            }
            .onEnded { touch in
                guard let now = carried else { return hypot(touch.translation.width, touch.translation.height) <= 12 ? click() : () }
                let at = place(at: touch.location)
                (landed, pointed) = (at, nil)
                if at != nil || now.placed { model.keep(buttons: Deed.place(now.deed, at: at, in: model.buttons)) }
                withAnimation(Motion.small) { carried = nil }
            }
    }
    /// What is carried goes with the pointer.
    @ViewBuilder private var hand: some View {
        if let carried {
            Image(systemName: carried.deed.symbol(nil)).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Ink.text)
                .frame(width: Self.tile, height: Self.tile)
                .background(Color(white: 0.2).opacity(0.94), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                // Over a place the button itself shows how it will be.
                .opacity(place(at: carried.at) == nil ? 1 : 0).animation(.easeOut(duration: 0.1), value: place(at: carried.at) == nil)
                .offset(x: carried.at.x - Self.tile / 2, y: carried.at.y - Self.tile / 2)
                .allowsHitTesting(false).transition(.opacity)
        }
    }
}
