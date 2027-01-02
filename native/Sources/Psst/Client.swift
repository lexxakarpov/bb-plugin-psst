import Foundation
import PsstCore

struct LaunchConfig: Decodable {
    let endpoint: URL, token: String, pidFile: String, serverPid: Int32
}

struct BBError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Talks to the plugin's loopback routes. The token travels in a header and never in a URL.
@MainActor
final class Client {
    var onSnapshot: ((Snapshot) -> Void)?
    /// How the list stands that is on screen. Nil: nobody is looking at it.
    var order: () -> [String]? = { nil }
    var onCommand: ((HelperCommand) -> Void)?
    var onConnection: ((Bool) -> Void)?

    private let endpoint: URL, token: String, serverPid: Int32
    private let session: URLSession
    private var worker: Task<Void, Never>?

    init?(_ config: LaunchConfig) {
        guard config.endpoint.scheme == "http", config.endpoint.host == "127.0.0.1", !config.token.isEmpty else { return nil }
        endpoint = config.endpoint; token = config.token; serverPid = config.serverPid
        let setup = URLSessionConfiguration.ephemeral
        setup.connectionProxyDictionary = [:]
        setup.urlCache = nil
        setup.httpCookieStorage = nil
        setup.timeoutIntervalForRequest = 45
        session = URLSession(configuration: setup, delegate: NoRedirects(), delegateQueue: nil)
    }

    func start() {
        worker = Task { [weak self] in
            var pause = 0.3
            while !Task.isCancelled, let self {
                do {
                    try await self.follow { pause = 0.3 }
                } catch {}
                self.onConnection?(false)
                // bb is gone, not merely reloading the plugin: nothing is left to serve.
                if kill(self.serverPid, 0) != 0 && errno == ESRCH { exit(0) }
                try? await Task.sleep(for: .seconds(pause))
                pause = min(pause * 2, 5)
            }
        }
    }
    func stop() { worker?.cancel(); session.invalidateAndCancel() }

    private func follow(connected: () -> Void) async throws {
        struct Message: Decodable { let revision: Int?, command: HelperCommand? }
        let (bytes, response) = try await session.bytes(for: request("events"))
        try check(response, Data())
        connected()
        onConnection?(true)
        for try await line in bytes.lines where line.hasPrefix("data: ") {
            guard let message = try? JSONDecoder().decode(Message.self, from: Data(line.dropFirst(6).utf8)) else { continue }
            if let command = message.command { onCommand?(command) }
            if message.revision != nil { onSnapshot?(try await state()) }
        }
    }

    private func state() async throws -> Snapshot {
        while true {
            let order = order(), body: [String: Any] = ["order": order ?? NSNull()]
            let state = try JSONDecoder().decode(Snapshot.self, from: try await post("state", body))
            // Opened in the meantime, the window must not get a list in another order.
            if order != nil || self.order() == nil { return state }
        }
    }

    func chat(_ id: String) async throws -> Chat {
        try await get("chat", query: [URLQueryItem(name: "id", value: id)])
    }

    /// What has come of it in its project. `fresh`: GitHub is asked anew.
    func results(_ id: String, fresh: Bool) async throws -> Results {
        try await get("results", query: [URLQueryItem(name: "id", value: id)] + (fresh ? [URLQueryItem(name: "fresh", value: "1")] : []))
    }

    /// The messages before those the island has.
    func history(_ id: String, before: PageBefore) async throws -> Page {
        try await get("history", query: [URLQueryItem(name: "id", value: id), URLQueryItem(name: "anchorSeq", value: String(before.anchorSeq)), URLQueryItem(name: "anchorId", value: before.anchorId)])
    }

    /// `link`: as it is written in a message, or in the file `from`. `known`: the mark of what the island shows already.
    /// `attached`: what a file is called that was sent with a message, and `link` is where bb keeps it. `changed`: only what is new in it.
    func file(_ link: String, in thread: String, from: String? = nil, known: String? = nil, attached: String? = nil, changed: Bool = false) async throws -> LinkedFile {
        try await get("file", query: [URLQueryItem(name: "threadId", value: thread), URLQueryItem(name: "link", value: link)]
            + [("from", from), ("known", known), ("attached", attached), ("changed", changed ? "1" : nil)].compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } })
    }

    /// A file that is not on this Mac, by its full path there.
    func bytes(_ path: String, in thread: String) async throws -> Data {
        try await data("bytes", query: [URLQueryItem(name: "threadId", value: thread), URLQueryItem(name: "path", value: path)])
    }

    /// What came out of a step; `more` is what the step itself carries.
    func step(_ more: String, in thread: String) async throws -> StepDetail {
        try await get("step", query: [URLQueryItem(name: "threadId", value: thread), URLQueryItem(name: "more", value: more)])
    }

    /// `inside`: the words are said in a thread where this works.
    /// `asked`: a name in the words, and the threads the user is asked to choose from.
    func route(_ text: String, inside: Chat.Runs?, asked: (name: String, shown: [String])?) async throws -> Answer<Route> {
        var body: [String: Any] = ["text": text]
        if let inside { body["inside"] = ["providerId": inside.providerId, "model": inside.model, "effort": inside.effort ?? NSNull()] as [String: Any] }
        if let asked { body["asked"] = ["name": asked.name, "shown": asked.shown] as [String: Any] }
        return try JSONDecoder().decode(Answer<Route>.self, from: try await post("route", body))
    }
    /// `shown`: the threads the user is choosing from right now.
    func find(_ text: String, named name: String?, in projectId: String?, shown: [String] = []) async throws -> Answer<[String]> {
        let body: [String: Any] = ["text": text, "threadWords": name ?? NSNull(), "projectId": projectId ?? NSNull(), "shown": shown]
        return try JSONDecoder().decode(Answer<[String]>.self, from: try await post("find", body))
    }

    /// `place`: the thread the message goes to, or the project, the provider and the model of a new one.
    func commands(_ place: [String: Any]) async throws -> [Command] {
        struct Found: Decodable { let commands: [Command] }
        return try JSONDecoder().decode(Found.self, from: try await post("commands", place.filter { $0.key != "environmentId" })).commands
    }
    func paths(_ query: String, _ place: [String: Any]) async throws -> [FoundPath] {
        struct Found: Decodable { let paths: [FoundPath] }
        let asked = place.filter { $0.key != "providerId" && $0.key != "model" }.merging(["query": query]) { $1 }
        return try JSONDecoder().decode(Found.self, from: try await post("paths", asked)).paths
    }

    /// Hands a file to bb and returns what a message refers to it by.
    func attach(_ attachment: Attachment, to project: String) async throws -> Any {
        let request = bringing(attachment.mimeType, to: "attach", query: [URLQueryItem(name: "projectId", value: project), URLQueryItem(name: "name", value: attachment.name)])
        let (data, response): (Data, URLResponse)
        switch attachment.content {
        case .data(let content): (data, response) = try await session.upload(for: request, from: content)
        case .copy(let copy): (data, response) = try await session.upload(for: request, fromFile: copy.url)
        case .kept(let part): return Self.reference(part)
        }
        try check(response, data)
        return try JSONSerialization.jsonObject(with: data)
    }
    private static func reference(_ part: ChatPart) -> [String: Any] {
        var kept: [String: Any] = ["type": part.kind == .image ? "localImage" : "localFile", "path": part.path ?? ""]
        if let name = part.name { kept["name"] = name }
        if let size = part.size { kept["sizeBytes"] = size }
        return kept
    }

    /// Has the voice service of bb read a recording.
    func transcribe(_ m4a: Data) async throws -> String {
        struct Reading: Decodable { let text: String }
        let (data, response) = try await session.upload(for: bringing("audio/mp4", to: "transcribe"), from: m4a)
        try check(response, data)
        return try JSONDecoder().decode(Reading.self, from: data).text
    }

    func image(_ part: ChatPart, in thread: String) async throws -> Data {
        guard part.source == "web" else { return try await data("image", query: Self.media(part, thread)) }
        guard let url = URL(string: part.path ?? "") else { throw BBError(message: "Invalid picture address") }
        // Someone else's server gets no token and no cookies.
        return try await URLSession(configuration: .ephemeral).data(from: url).0
    }
    func page(_ part: ChatPart, in thread: String) async throws -> PageContent { try await get("page", query: Self.media(part, thread)) }
    private static func media(_ part: ChatPart, _ thread: String) -> [URLQueryItem] {
        [URLQueryItem(name: "threadId", value: thread), URLQueryItem(name: "source", value: part.source), URLQueryItem(name: "path", value: part.path)]
            + (part.seq.map { [URLQueryItem(name: "seq", value: String($0))] } ?? [])
    }

    /// `patience`: in seconds, for what bb may take longer to do.
    @discardableResult
    func post(_ path: String, _ body: [String: Any], patience: TimeInterval? = nil) async throws -> Data {
        var asked = bringing("application/json", to: path)
        if let patience { asked.timeoutInterval = patience }
        let (answer, response) = try await session.upload(for: asked, from: JSONSerialization.data(withJSONObject: body))
        try check(response, answer)
        return answer
    }
    /// A request that has something of this type with it.
    private func bringing(_ type: String, to path: String, query: [URLQueryItem] = []) -> URLRequest {
        var made = request(path, query: query)
        made.httpMethod = "POST"
        made.setValue(type, forHTTPHeaderField: "content-type")
        return made
    }

    private func data(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        let (data, response) = try await session.data(for: request(path, query: query))
        try check(response, data)
        return data
    }
    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        let data = try await data(path, query: query)
        // A long chat takes longer to decode than a frame lasts.
        return try await Task.detached(priority: .userInitiated) { try JSONDecoder().decode(T.self, from: data) }.value
    }

    private func request(_ path: String, query: [URLQueryItem] = []) -> URLRequest {
        var url = URLComponents(url: endpoint.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            url.queryItems = query
            // It is left as it is there, and read as a space.
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: url.url!)
        request.setValue(token, forHTTPHeaderField: "x-bb-plugin-token")
        return request
    }

    private func check(_ response: URLResponse, _ data: Data) throws {
        struct Failure: Decodable { let error: String }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard !(200..<300).contains(status) else { return }
        throw BBError(message: (try? JSONDecoder().decode(Failure.self, from: data))?.error ?? "bb did not answer (\(status))")
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
