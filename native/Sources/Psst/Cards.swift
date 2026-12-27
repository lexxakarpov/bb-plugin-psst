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

/// A permission, plan or question the agent is waiting on.
struct InteractionCard: View {
    @Environment(IslandModel.self) private var model
    let interaction: Interaction
    let thread: String
    @State private var selected: [String: Set<String>] = [:]
    @State private var texts: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(interaction.toolName.isEmpty ? interaction.title : interaction.toolName, systemImage: "hand.raised.fill")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.status(.needs))
            if !interaction.message.isEmpty { words(interaction.message, Ink.text) }
            if !interaction.subtitle.isEmpty {
                ScrollView { Text(interaction.subtitle).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.soft).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 220).fixedSize(horizontal: false, vertical: true)
            }
            if !interaction.plan.isEmpty { Markdown(source: interaction.plan) }
            ForEach(interaction.questions) { question($0) }
            Flow(gap: 7) {
                ForEach(interaction.options) { option in
                    action(option.label, strong: option.id == leading) { model.respond(interaction, in: thread, ["action": "decision", "optionId": option.id]) }
                }
                if interaction.kind == .question, !answersAtOnce { action("Answer", strong: true, send).disabled(!complete).opacity(complete ? 1 : 0.45) }
                if interaction.kind == .question, interaction.canCancel { action("Dismiss", strong: false) { model.respond(interaction, in: thread, ["action": "cancel"]) } }
                if interaction.kind == .generic || interaction.previewTruncated { action("Open in bb", strong: false) { model.showInBB(thread) } }
            }
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.status(.needs).opacity(0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// What allows no more than is needed now.
    private var leading: String? { ["allow_once", "allow_for_session"].first { id in interaction.options.contains { $0.id == id } } }
    private func words(_ text: String, _ ink: Color) -> some View {
        Text(text).font(.system(size: 13)).lineSpacing(1.5).foregroundStyle(ink).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One question with one possible answer needs no extra button.
    private var answersAtOnce: Bool {
        guard interaction.questions.count == 1, let only = interaction.questions.first else { return false }
        return !only.multiSelect && !only.allowOther && !only.options.isEmpty
    }
    private var complete: Bool {
        interaction.questions.allSatisfy { !$0.required || !(selected[$0.id] ?? []).isEmpty || !typed($0).isEmpty }
    }
    private func typed(_ question: Question) -> String { (texts[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder private func question(_ question: Question) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            words(question.prompt, Ink.text)
            ForEach(question.options) { option in
                let on = selected[question.id]?.contains(option.id) == true
                Button { choose(option, for: question) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(option.label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(on ? Color.black : Ink.text)
                        if !option.description.isEmpty { Text(option.description).font(.system(size: 11.5)).foregroundStyle(on ? Color.black.opacity(0.65) : Ink.soft) }
                    }
                    .padding(.horizontal, 11).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
                    .background(on ? Color.white : Ink.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            if question.allowOther {
                TextField(question.options.isEmpty ? "Your answer" : "Your own answer", text: Binding(get: { texts[question.id] ?? "" }, set: {
                    texts[question.id] = $0
                    if !question.multiSelect, !$0.isEmpty { selected[question.id] = [] }
                }), axis: .vertical)
                .lineLimit(1...8).onSubmit { if complete { send() } }
                .textFieldStyle(.plain).font(.system(size: 12.5)).padding(.horizontal, 11).padding(.vertical, 8)
                .background(Ink.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func choose(_ option: Choice, for question: Question) {
        var set = question.multiSelect ? selected[question.id] ?? [] : []
        if selected[question.id]?.contains(option.id) == true { set.remove(option.id) } else { set.insert(option.id) }
        selected[question.id] = set
        if !question.multiSelect { texts[question.id] = "" }
        if answersAtOnce { send() }
    }

    private func send() {
        var answers: [String: Any] = [:]
        for question in interaction.questions {
            var answer: [String: Any] = ["selected": Array(selected[question.id] ?? [])]
            if !typed(question).isEmpty { answer["freeText"] = typed(question) }
            answers[question.id] = answer
        }
        model.respond(interaction, in: thread, ["action": "answers", "answers": answers])
    }

    private func action(_ title: String, strong: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(strong ? Color.black : Ink.text).lineLimit(1)
                .padding(.horizontal, 13).frame(height: 28).background(strong ? Color.white : Ink.hover, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A command and what it printed, or a change to a file.
struct Printout: View {
    let detail: StepDetail
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !detail.command.isEmpty { Text("$ " + detail.command).foregroundStyle(Ink.text) }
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
