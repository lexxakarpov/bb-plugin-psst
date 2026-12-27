import SwiftUI

/// The name of a thread while it is being changed. It looks like the name itself, only selected and with a caret.
struct NameField: View {
    @Environment(IslandModel.self) private var model
    @Environment(Geometry.self) private var geometry
    var bold = false
    /// What stands there when all of it has been deleted.
    static let empty = "Name"
    @FocusState private var typing: Bool

    var body: some View {
        let name = Binding { model.renaming?.name ?? "" } set: { model.renaming?.name = $0 }
        let shown = name.wrappedValue.isEmpty ? Self.empty : name.wrappedValue
        Text(shown).lineLimit(1).hidden()
            .overlay {
                GeometryReader { box in
                    TextField(Self.empty, text: name).textFieldStyle(.plain).foregroundStyle(Ink.text)
                        .focused($typing).onSubmit(model.keepName).onKeyPress(.escape) { model.escape(); return .handled }
                        // AppKit starts a text that does not fit further to the left.
                        .padding(.leading, width(of: shown) > box.size.width + 1 ? 4.5 : 0)
                        // Room for the caret, without moving what stands next to the name.
                        .padding(.trailing, -6)
                }
            }
            .font(.system(size: 13, weight: bold ? .semibold : .regular))
            // A click that just misses the letters is still meant for them.
            .background { Spot { place in geometry.field = { place()?.insetBy(dx: -6, dy: -5) } } }
            .onAppear { typing = true }
    }

    private func width(of text: String) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: bold ? .semibold : .regular)]).size().width
    }
}
