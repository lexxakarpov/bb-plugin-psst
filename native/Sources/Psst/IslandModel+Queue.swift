import AppKit
import PsstCore

/// The messages that wait for an agent. bb keeps them and sends them; here they are only shown and handled.
extension IslandModel {
    private struct Told: Decodable { let leaseMs: Double?, gone: Bool? }
    @discardableResult
    private func tell(_ what: String, _ message: String, in id: String, _ more: [String: Any] = [:]) async throws -> Told {
        let body: [String: Any] = ["do": what, "threadId": id, "messageId": message]
        return try JSONDecoder().decode(Told.self, from: try await client.post("queue", body.merging(more) { $1 }))
    }
    /// It stands back until bb has done it.
    private func handle(_ message: Queued, in id: String, _ work: @escaping () async throws -> Void) {
        guard handled.insert(message.id).inserted else { return }
        perform(in: id) { [self] in
            defer { handled.remove(message.id) }
            try await work()
            await reloadChat(id)
        }
    }

    func sendNow(_ message: Queued, in id: String) {
        guard let way = message.sends else { return }
        handle(message, in: id) { [self] in
            try await tell("send", message.id, in: id, ["steer": way == .ready])
            if settings?.sounds == true { Sounds.play(.sent) }
            sent = Voice.now
        }
    }
    /// ⌘Enter in the empty field: the first one goes right into the work of the agent.
    func sendNext() {
        guard !busy, let chat, chat.id == pinnedId, chat.asks.isEmpty, let first = chat.queue.first, first.sends != nil, !handled.contains(first.id) else { return }
        handle(first, in: chat.id) { [self] in
            try await tell("send", first.id, in: chat.id, ["steer": true])
            if settings?.sounds == true { Sounds.play(.sent) }
            sent = Voice.now
        }
    }
    func delete(_ message: Queued, in id: String) {
        // Changed words of it are not wanted either.
        if edits[id]?.queued?.id == message.id { if id == pinnedId { leaveEdit() } else { endEdit(in: id) } }
        handle(message, in: id) { [self] in try await tell("delete", message.id, in: id) }
    }
    /// It is in its new place at once, without waiting for bb.
    func move(_ message: Queued, to place: Int, in id: String) {
        guard var chat = chat(of: id), let at = chat.queue.firstIndex(where: { $0.id == message.id }), at != place, chat.queue.indices.contains(place) else { return }
        let before = chat.queue.map(\.id), order = Rows.moved(before, from: at, to: place)
        ordering[id] = order
        chat.queue = Self.sorted(chat.queue, by: order)
        put(chat)
        perform(in: id) { [self] in
            defer { if ordering[id] == order { ordering[id] = nil } }
            do {
                try await tell("move", message.id, in: id, ["previous": place > 0 ? order[place - 1] : NSNull(), "next": place + 1 < order.count ? order[place + 1] : NSNull()])
            } catch {
                if ordering[id] == order { ordering[id] = nil }
                await reloadChat(id)
                throw error
            }
            if ordering[id] == order { ordering[id] = nil }
            await reloadChat(id)
        }
    }
    /// What has come meanwhile stands at the end. A group that is no longer one behind the other is none until bb says so.
    static func sorted(_ queue: [Queued], by order: [String]) -> [Queued] {
        let places = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return queue.enumerated().sorted { (places[$0.element.id] ?? order.count + $0.offset) < (places[$1.element.id] ?? order.count + $1.offset) }.map(\.element)
    }

    /// Returns whether bb still had it. If not, it has gone out as it was.
    func rewrite(_ message: Queued, _ text: String, _ files: [Attachment], in id: String, of project: String) async throws -> Bool {
        // Put into another place or a group meanwhile, it is still the same message.
        let now = chat(of: id)?.queue.first { $0.id == message.id }
        let mark = now?.text == message.text && now?.files == message.files ? now!.updatedAt : message.updatedAt
        return try await tell("change", message.id, in: id, ["updatedAt": mark, "text": text, "marks": Tags.picked(in: text), "attachments": try await upload(files, to: project)]).gone != true
    }

    // MARK: Holding

    /// bb sends no message that is being changed. After two minutes it does again, unless it is told once more. So one whose
    /// chat nobody has looked at for as long goes out in the end, and the changed words stay in the field.
    func hold() {
        let wanted = Dictionary(uniqueKeysWithValues: edits.compactMap { id, edit in edit.queued.map { ($0.id, id) } })
        for (message, task) in holds where wanted[message] == nil { task.cancel(); holds[message] = nil }
        for (message, id) in wanted where holds[message] == nil && isSeen(id) { holds[message] = holder(of: message, in: id) }
    }
    private func isSeen(_ id: String) -> Bool { layer == .chat && tiles?.contains(id) == true }
    private func holder(of message: String, in id: String) -> Task<Void, Never> {
        Task { [weak self] in
            var lease = 120.0, seen = ContinuousClock.now
            while !Task.isCancelled, let self {
                if isSeen(id) { seen = .now } else if ContinuousClock.now - seen > .seconds(lease) { holds[message] = nil; break }
                var pause = 5.0
                // Whatever has begun reaches bb before what follows, so that no hold comes after the release.
                switch await Task(operation: { try await self.tell("hold", message, in: id) }).result {
                case .success(let told):
                    if let ms = told.leaseMs { (lease, pause) = (ms / 1000, ms / 4000) } else if !Task.isCancelled {
                        holds[message] = nil
                        if edits[id]?.queued?.id == message, edits[id]?.sent != true { loseEdit(in: id) }
                        return
                    }
                case .failure: break
                }
                try? await Task.sleep(for: .seconds(pause))
            }
            if let self { _ = await Task(operation: { try await self.tell("release", message, in: id) }).result }
        }
    }
}
