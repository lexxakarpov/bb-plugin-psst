import SwiftUI

// What is still drawn by SwiftUI in a chat: things with buttons, fields and lights in them.

/// Stands where the messages will be while they load.
struct Skeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            bar(210).frame(maxWidth: .infinity, alignment: .trailing)
            bar(430); bar(480); bar(290)
        }
        .shimmer(true)
        .accessibilityLabel("Loading the chat")
    }
    private func bar(_ width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Ink.hover).frame(maxWidth: width).frame(height: 13)
    }
}

struct Thinking: View {
    @Environment(\.asleep) private var asleep
    var body: some View {
        HStack(spacing: 8) {
            Eyes(mood: .thinking, size: 11, alive: !asleep)
            Text("Thinking").font(.system(size: 12.5)).foregroundStyle(Ink.soft).shimmer(true)
        }
    }
}

/// A command and what it printed, or a change to a file.
struct Printout: View {
    let detail: StepDetail
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !detail.command.isEmpty { Text("$ " + detail.command).foregroundStyle(Ink.text) }
                if !detail.input.isEmpty { Text(detail.input).foregroundStyle(Ink.text) }
                if !detail.output.isEmpty { Text(output).foregroundStyle(Ink.soft) }
            }
            .font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
        .frame(maxHeight: 260).fixedSize(horizontal: false, vertical: true)
        .background(Ink.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    private var output: AttributedString {
        guard detail.diff else { return AttributedString(detail.output) }
        return detail.output.split(separator: "\n", omittingEmptySubsequences: false).reduce(into: AttributedString()) { all, line in
            var text = AttributedString(line + "\n")
            if line.hasPrefix("+") { text.foregroundColor = Ink.status(.done) } else if line.hasPrefix("-") { text.foregroundColor = Ink.status(.failed) }
            all += text
        }
    }
}
