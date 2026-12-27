import Foundation

/// A chat read before it is on screen. What arrives while the window moves makes it stumble, so the messages, and
/// the pictures and pages at their end, are there before it starts to move.
@MainActor
final class Glance {
    let id: String
    private(set) var chat: Chat?
    /// Nothing more to wait for.
    private(set) var over = false
    private let began = ContinuousClock.now
    private var task: Task<Void, Never>?

    init(_ id: String, after pause: Duration, client: Client, media: MediaStore) {
        self.id = id
        task = Task {
            defer { over = true }
            do {
                if pause > .zero { try await Task.sleep(for: pause) }
                let chat = try await client.chat(id)
                try Task.checkCancellation()
                self.chat = chat
                await media.prepare(chat.items.suffix(10), in: id)
            } catch {}
        }
    }
    /// Fresh enough for the thread that is about to open.
    func serves(_ id: String) -> Bool { self.id == id && (!over || chat != nil) && ContinuousClock.now - began < .seconds(3) }
    func cancel() { task?.cancel() }
}
