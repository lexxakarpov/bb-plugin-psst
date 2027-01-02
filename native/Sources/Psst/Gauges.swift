import SwiftUI

/// The line on which the list of the sidebar ends tells how much of the limits is spent, by the
/// accounts in use. Each window is a stretch of it, and the light has come as far as the spending has. Numbers are there
/// for those who point at it, and where no colour can warn that there is little left.
struct Gauges: View {
    @Environment(IslandModel.self) private var model
    let limits: [Limits]
    /// The one under the pointer.
    @Kept private var looked: Stretch.ID?
    static let height = Look.foot

    private struct Stretch: Identifiable, Equatable {
        let provider: Limits.Provider, window: Limits.Window
        /// The first of its provider has the mark.
        let leads: Bool
        var id: String { provider.rawValue + window.label }
        var says: String {
            let spent = "\(Mark.name(provider)) \(Int((window.used * 100).rounded()))% of \(window.label)"
            guard let end = window.resetsAt.map({ Date(timeIntervalSince1970: $0 / 1000) }) else { return spent }
            let time = end.formatted(date: .omitted, time: .shortened)
            return spent + ", resets " + (end.timeIntervalSinceNow < 86_400 ? time : end.formatted(.dateTime.weekday(.abbreviated)) + " " + time)
        }
    }
    private var stretches: [Stretch] {
        limits.flatMap { one in one.windows.enumerated().map { Stretch(provider: one.provider, window: $1, leads: $0 == 0) } }
    }

    var body: some View {
        let stretches = stretches
        HStack(spacing: 5) {
            ForEach(stretches) { one in
                // Another provider keeps a little more distance.
                part(one).padding(.leading, one.leads && one.id != stretches.first?.id ? 9 : 0)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let one = stretches.first(where: { $0.id == looked }) {
                Text(one.says).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.8).frame(height: 12)
                    .padding(.bottom, 9).allowsHitTesting(false).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: looked)
        .padding(.horizontal, 17).padding(.bottom, 10)
        .frame(height: Self.height, alignment: .bottom)
    }

    private func part(_ one: Stretch) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Light(used: one.window.used, mono: model.monochrome).opacity(looked == nil || looked == one.id ? 1 : 0.45)
            HStack(spacing: 5) {
                if one.leads { Mark(provider: one.provider).frame(width: 10, height: 10) }
                Text(one.window.label).font(.system(size: 10.5))
                if model.monochrome, one.window.used >= Look.high { Text("\(Int((one.window.used * 100).rounded()))%").font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundStyle(Ink.text) }
            }
            // With a number in each there is just enough room for all of them, so none is cut.
            .fixedSize().foregroundStyle(Ink.faint).frame(height: 12).opacity(looked == nil ? 1 : 0)
        }
        .padding(.vertical, 9).contentShape(Rectangle())
        .onHover { if $0 { looked = one.id } else if looked == one.id { looked = nil } }
        .accessibilityElement().accessibilityLabel(one.says)
    }

    /// Brightest where it has come to. It is white until it is worth a look.
    private struct Light: View {
        let used: Double, mono: Bool
        private var ink: Color { mono ? .white : used >= Look.full ? Ink.status(.failed) : used >= Look.high ? Ink.status(.needs) : .white }
        var body: some View {
            Capsule().fill(Ink.line).frame(height: 2)
                .overlay {
                    GeometryReader { box in
                        Capsule().fill(LinearGradient(colors: [ink.opacity(0.12), ink.opacity(0.85)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: used > 0 ? max(4, box.size.width * used) : 0)
                    }
                }
                .animation(Motion.slide, value: used)
        }
    }
}

/// The marks of the providers, as bb shows them.
private struct Mark: View {
    let provider: Limits.Provider
    static func name(_ provider: Limits.Provider) -> String { Look.marks[provider]?.name ?? "" }
    var body: some View { Image(nsImage: Self.drawn[provider] ?? NSImage()).renderingMode(.template).resizable().aspectRatio(contentMode: .fit).accessibilityHidden(true) }

    private static let drawn = Look.marks.mapValues { one in
        NSImage(data: Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(one.box) \(one.box)\" fill-rule=\"evenodd\"><path d=\"\(one.mark)\"/></svg>".utf8)) ?? NSImage()
    }
}
