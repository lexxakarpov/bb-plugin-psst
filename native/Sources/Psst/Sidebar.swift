import SwiftUI

/// The threads at the left of the open window, beside a new task as well as beside a chat. The window stays as wide as
/// it is, and slides them out from its edge and back.
struct Sidebar: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    static let width: CGFloat = 232

    var body: some View {
        // Words that ask for a thread narrow the list down, but only where they are written.
        let looking = model.desk == .composer && model.opening, threads = looking ? model.listed : model.threads
        let limits = model.limits, foot = limits.isEmpty ? 0 : Gauges.height
        VStack(spacing: 0) {
            ThreadList(threads: threads, numbered: looking && threads.count > 1, grouped: model.settings?.groupByProject == true && !looking, height: geometry.full - foot)
                .opacity(looking && model.finding ? 0.45 : 1).animation(.easeOut(duration: 0.2), value: model.finding)
                .overlay(alignment: .top) {
                    if threads.isEmpty { Text("No threads yet").font(.system(size: 12)).foregroundStyle(Ink.faint).padding(.top, 9) }
                }
            if !limits.isEmpty { Gauges(limits: limits) }
        }
            .frame(width: Self.width)
            .background(alignment: .trailing) {
                Rectangle().fill(Ink.line).frame(width: 1)
                    .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08), .init(color: .black, location: 0.92), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            }
            .environment(\.asleep, geometry.asleep || !model.sidebarOut)
            .accessibilityElement(children: .contain).accessibilityLabel("Threads").accessibilityHidden(!model.sidebarOut)
    }
}
