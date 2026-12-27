import SwiftUI

/// A long text in a field folds down to its last line and leaves the room to the chat.
@MainActor @Observable
final class Fold {
    var folded = false
    fileprivate var width: CGFloat = 0

    /// It takes more than three lines.
    func isLong(_ text: String, size: CGFloat, titleOf: (String) -> String?) -> Bool {
        // Nothing to measure in most texts.
        guard width > 0, CGFloat(text.count) * size > width || text.contains(where: \.isNewline) else { return false }
        return PromptField.height(of: text, size: size, width: width, titleOf: titleOf) > size * 1.35 * 3
    }
    func flip() { withAnimation(Motion.small) { folded.toggle() } }
    /// A click on the last line unfolds the text, and then it is there to write in.
    func open() { if folded { flip() } }
}

struct FoldButton: View {
    let fold: Fold
    var body: some View {
        IconButton(symbol: fold.folded ? "chevron.up" : "chevron.down", help: fold.folded ? "Unfold the text" : "Fold the text", action: fold.flip)
    }
}

extension View {
    func measured(by fold: Fold) -> some View { onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fold.width = $0 } }
}
