import AppKit
import SwiftUI

/// Which thread was meant. The numbers are there to be said, and the rows to be clicked.
struct WhichMenu: View {
    @Environment(IslandModel.self) private var model
    var body: some View {
        let all = model.choices, more = model.questions - 1
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Which “\(model.asking?.name ?? "")”?").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                if more > 0 { Text("then \(more) more").font(.system(size: 11.5)).foregroundStyle(Ink.faint).fixedSize() }
                Spacer(minLength: 8)
                Button("None of them") { model.choose(nil) }.buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Ink.soft).fixedSize().help("These are only words (Esc)")
            }
            .padding(.horizontal, 10).padding(.top, 5)
            OptionRows(options: all, key: \.id, chosen: nil, cursor: Binding { model.choiceRow } set: { if let id = $0 { model.choiceRow = id } }, pick: { model.choose($0.id) }) { thread in
                Text("\((all.firstIndex { $0.id == thread.id } ?? 0) + 1)").font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(Ink.thread).frame(minWidth: 10, alignment: .trailing)
                StatusDot(status: thread.status, background: thread.background).frame(width: 15)
                Text(thread.title).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(1).layoutPriority(1)
                if thread.projectName != "Personal" { Text(thread.projectName).font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1) }
            }
            if model.dictating { Text("Say a number, a project or “none”.").font(.system(size: 11.5)).foregroundStyle(Ink.faint).padding(.horizontal, 10).padding(.bottom, 5) }
        }
    }
}
