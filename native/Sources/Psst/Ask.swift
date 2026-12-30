import SwiftUI

/// What an agent waits for: a permission, a plan, questions or secrets. It takes as little room as it can: one line says
/// what it is about, one question is seen at a time, and one click answers it.
struct InteractionCard: View {
    @Environment(IslandModel.self) private var model
    let interaction: Interaction
    let thread: String
    /// The question that is seen now.
    @State private var at = 0
    @State private var selected: [String: Set<String>] = [:]
    @State private var texts: [String: String] = [:]
    /// The answer is on its way.
    @State private var sent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            switch interaction.kind {
            case .approval: approval
            case .plan: plan
            case .question: question
            case .secrets: SecretsForm(interaction: interaction, thread: thread, send: respond, cancel: cancel)
            case .generic: AskHead(title: interaction.title) { AskButton("Open in bb") { model.showInBB(thread) } }
            }
        }
        .padding(.leading, 12).padding(.trailing, 9).padding(.vertical, 9)
        .frame(maxWidth: interaction.kind == .plan ? .infinity : 520, alignment: .leading)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .disabled(sent).opacity(sent ? 0.55 : 1)
        .animation(.easeOut(duration: 0.14), value: sent)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func respond(_ answer: [String: Any]) {
        sent = true
        Task {
            // Whoever goes on typing means the agent again.
            if await model.respond(interaction, in: thread, answer) { if model.front == thread { model.focus() } } else { sent = false }
        }
    }
    private func cancel() { respond(["action": "cancel"]) }

    // MARK: Permissions and plans

    /// What allows no more than is needed now.
    private var leading: String? { ["allow_once", "allow_for_session"].first { id in interaction.options.contains { $0.id == id } } }
    /// Refusing first, and at the end what is meant most often, as on every Mac.
    private var decisions: [Choice] {
        func rank(_ option: Choice) -> Int { option.id == "deny" ? 0 : option.id == leading ? 2 : 1 }
        return interaction.options.sorted { rank($0) < rank($1) }
    }
    @ViewBuilder private var buttons: some View {
        if interaction.previewTruncated { AskButton("Open in bb") { model.showInBB(thread) } }
        ForEach(decisions) { option in
            AskButton(option.label, strong: option.id == leading) { respond(["action": "decision", "optionId": option.id]) }
        }
    }
    private var subject: String { interaction.toolName.isEmpty ? interaction.title : interaction.toolName }
    private var approval: some View {
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 4) {
                AskHead(title: subject, wraps: false) { HStack(spacing: 5) { buttons } }
                details
            }
            VStack(alignment: .leading, spacing: 7) {
                AskHead(title: subject)
                details
                Flow(gap: 5, trailing: true) { buttons }.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
    private var details: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !interaction.message.isEmpty { AskWords(interaction.message, Ink.soft) }
            if !interaction.subtitle.isEmpty { AskCode(interaction.subtitle) }
        }
        .padding(.leading, AskHead<EmptyView>.inset)
        // However long they are, they say nothing about the room for the buttons.
        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var plan: some View {
        AskHead(title: interaction.title)
        Markdown(source: interaction.plan).padding(.leading, AskHead<EmptyView>.inset)
        Flow(gap: 5, trailing: true) { buttons }.frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: Questions

    @ViewBuilder private var question: some View {
        let count = interaction.questions.count
        if let now = interaction.questions.indices.contains(at) ? interaction.questions[at] : nil {
            if interaction.title != "Question", !interaction.title.isEmpty, interaction.title != now.prompt, at == 0 { AskWords(interaction.title, Ink.faint).padding(.leading, AskHead<EmptyView>.inset) }
            AskHead(title: now.prompt) {
                HStack(spacing: 2) {
                    if count > 1 {
                        if at > 0 { AskGlyph("chevron.left", "Previous question") { go(to: at - 1) } }
                        Text("\(at + 1) of \(count)").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Ink.faint).padding(.horizontal, 3)
                    }
                    if interaction.canCancel { AskGlyph("xmark", "Dismiss", action: cancel) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                options(of: now)
                if now.allowOther || !direct(now) { foot(of: now) }
            }
            .padding(.leading, AskHead<EmptyView>.inset - 8)
            .id(now.id)
            .transition(.opacity)
        }
    }
    /// One click says it all.
    private func direct(_ question: Question) -> Bool { !question.multiSelect && question.required && !question.options.isEmpty }
    private func typed(_ question: Question) -> String { (texts[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private func answered(_ question: Question) -> Bool { !(selected[question.id] ?? []).isEmpty || !typed(question).isEmpty }

    @ViewBuilder private func options(of question: Question) -> some View {
        // Short ones without a word of explanation stand in a line.
        if question.options.allSatisfy({ $0.description.isEmpty && $0.label.count <= 26 }) {
            Flow(gap: 4) { ForEach(question.options) { option($0, of: question, wide: false) } }
        } else {
            VStack(spacing: 3) { ForEach(question.options) { option($0, of: question, wide: true) } }
        }
    }
    private func option(_ option: Choice, of question: Question, wide: Bool) -> some View {
        AskOption(option: option, on: selected[question.id]?.contains(option.id) == true, box: question.multiSelect, wide: wide) {
            var set = question.multiSelect ? selected[question.id] ?? [] : []
            if question.multiSelect, set.contains(option.id) { set.remove(option.id) } else { set.insert(option.id) }
            selected[question.id] = set
            if !question.multiSelect { texts[question.id] = "" }
            if direct(question) { next() }
        }
    }
    private func foot(of question: Question) -> some View {
        HStack(spacing: 5) {
            if question.allowOther {
                TextField(question.options.isEmpty ? "Your answer" : "Your own answer", text: Binding(get: { texts[question.id] ?? "" }, set: {
                    texts[question.id] = $0
                    if !question.multiSelect, !$0.isEmpty { selected[question.id] = [] }
                }), axis: .vertical)
                .lineLimit(1...6).onSubmit { if answered(question) { next() } }
                .askField()
            } else { Spacer(minLength: 0) }
            if !direct(question) || !typed(question).isEmpty {
                let last = at == interaction.questions.count - 1, empty = !answered(question)
                AskButton(empty && !question.required ? "Skip" : last ? "Answer" : "Next", strong: !empty) { next() }.disabled(empty && question.required).opacity(empty && question.required ? 0.45 : 1)
            }
        }
    }
    private func go(to next: Int) { withAnimation(.easeOut(duration: 0.14)) { at = next } }
    private func next() {
        guard at == interaction.questions.count - 1 else { return go(to: at + 1) }
        var answers: [String: Any] = [:]
        for question in interaction.questions {
            var answer: [String: Any] = ["selected": Array(selected[question.id] ?? [])]
            if !typed(question).isEmpty { answer["freeText"] = typed(question) }
            answers[question.id] = answer
        }
        respond(["action": "answers", "answers": answers])
    }
}

/// Keys and passwords an agent asks for. They go to bb, which writes them into the file; neither the agent nor Psst keeps them.
private struct SecretsForm: View {
    @Environment(IslandModel.self) private var model
    let interaction: Interaction, thread: String
    let send: ([String: Any]) -> Void, cancel: () -> Void
    @State private var values: [String: String] = [:]
    @State private var shown: Set<String> = []
    @FocusState private var typing: String?
    private var complete: Bool { interaction.questions.allSatisfy { !(values[$0.id] ?? "").isEmpty } }

    var body: some View {
        AskHead(title: interaction.title, symbol: "lock.fill") { AskGlyph("xmark", "Dismiss", action: cancel) }
        VStack(alignment: .leading, spacing: 4) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) { ForEach(interaction.questions) { field($0) } }
            HStack(spacing: 6) {
                (Text("Goes only into ") + Text(interaction.subtitle).font(.system(size: 11, design: .monospaced)))
                    .font(.system(size: 11.5)).foregroundStyle(Ink.faint).lineLimit(1).truncationMode(.middle).help(interaction.subtitle)
                Spacer(minLength: 6)
                AskButton("Add", strong: complete, action: add).disabled(!complete).opacity(complete ? 1 : 0.45)
            }
            .padding(.leading, 8)
        }
        .padding(.leading, AskHead<EmptyView>.inset - 8)
        // A key typed or pasted without a look belongs here, and never into a message to the agent.
        .task(id: model.focusRequest) {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, model.front == thread, model.reply.isEmpty else { return }
            typing = interaction.questions.first { (values[$0.id] ?? "").isEmpty }?.id
        }
    }
    private func field(_ wanted: Question) -> some View {
        let value = Binding(get: { values[wanted.id] ?? "" }, set: { values[wanted.id] = $0.components(separatedBy: .newlines).joined() }), open = shown.contains(wanted.id)
        return GridRow {
            Text(wanted.id).font(.system(size: 11.5, weight: .medium, design: .monospaced)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: min(200, CGFloat(interaction.questions.map(\.id.count).max() ?? 0) * 7 + 2), alignment: .leading).padding(.leading, 8).help([wanted.id, wanted.prompt].filter { !$0.isEmpty }.joined(separator: ": "))
            HStack(spacing: 0) {
                Group { if open { TextField(wanted.prompt, text: value) } else { SecureField(wanted.prompt, text: value) } }
                    .focused($typing, equals: wanted.id)
                    .onSubmit { if let empty = interaction.questions.first(where: { (values[$0.id] ?? "").isEmpty }) { typing = empty.id } else { add() } }
                    .textFieldStyle(.plain).font(.system(size: 12, design: open ? .monospaced : .default)).accessibilityLabel(wanted.id)
                AskGlyph(open ? "eye.slash" : "eye", open ? "Hide" : "Show") { if open { shown.remove(wanted.id) } else { shown.insert(wanted.id) }; typing = wanted.id }
            }
            .padding(.leading, 10).padding(.trailing, 2).frame(minWidth: 130, maxWidth: .infinity).frame(height: 26)
            .background(Ink.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
    private func add() {
        guard complete else { return }
        send(["action": "secrets", "values": values])
    }
}

// MARK: Parts

/// The line that says what it is about, and at its end what can be done at once.
private struct AskHead<Actions: View>: View {
    /// Where the words begin.
    static var inset: CGFloat { 16 }
    let title: String
    var symbol: String?
    var wraps = true
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Group {
                    if let symbol { Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Look.needs) } else {
                        Circle().fill(Look.needs).frame(width: Look.dot, height: Look.dot).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                    }
                }
                .frame(width: Self.inset, alignment: .leading)
                Text(title).font(.system(size: 13, weight: .medium)).lineSpacing(1.5).foregroundStyle(Ink.text).lineLimit(wraps ? nil : 1).textSelection(.enabled)
                    .fixedSize(horizontal: !wraps, vertical: true)
            }
            .padding(.vertical, 4)
            Spacer(minLength: 4)
            actions
        }
    }
}
extension AskHead where Actions == EmptyView { init(title: String) { self.init(title: title) { EmptyView() } } }

private struct AskWords: View {
    let text: String, ink: Color
    init(_ text: String, _ ink: Color) { (self.text, self.ink) = (text, ink) }
    var body: some View {
        Text(text).font(.system(size: 12)).lineSpacing(1.5).foregroundStyle(ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}
/// A command or paths. A long one scrolls.
private struct AskCode: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        ScrollView { Text(text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Ink.soft).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 104).fixedSize(horizontal: false, vertical: true)
    }
}
private struct AskButton: View {
    let title: String, strong: Bool, action: () -> Void
    init(_ title: String, strong: Bool = false, action: @escaping () -> Void) { (self.title, self.strong, self.action) = (title, strong, action) }
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(strong ? Color.black : Ink.text).lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(height: 24)
                .background(strong ? Color.white.opacity(hovering ? 1 : 0.92) : hovering ? Ink.hover : Ink.fill, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
    }
}
private struct AskGlyph: View {
    let symbol: String, help: String, action: () -> Void
    init(_ symbol: String, _ help: String, action: @escaping () -> Void) { (self.symbol, self.help, self.action) = (symbol, help, action) }
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(hovering ? Ink.text : Ink.faint).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(help).accessibilityLabel(help)
    }
}
/// An answer to choose. What explains it goes on in the same line.
private struct AskOption: View {
    let option: Choice, on: Bool, box: Bool, wide: Bool, action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if box { Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 11.5)).foregroundStyle(on ? Ink.text : Ink.faint) }
                (Text(option.label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.text)
                    + Text(option.description.isEmpty ? "" : "   " + option.description).font(.system(size: 12)).foregroundStyle(Ink.soft))
                    .lineSpacing(1).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if wide { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(hovering || on ? Color.white.opacity(0.17) : Ink.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityAddTraits(on ? .isSelected : [])
    }
}
private extension View {
    func askField() -> some View {
        textFieldStyle(.plain).font(.system(size: 12.5)).padding(.horizontal, 10).padding(.vertical, 5.5).background(Ink.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
