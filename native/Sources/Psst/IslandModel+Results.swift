import Foundation

/// What has come of a chat in its project, and the buttons in the field that open a list.
extension IslandModel {
    /// What of it is wanted, by the settings.
    func shows(_ one: Outcome) -> Bool {
        switch one {
        case .changes: settings?.showChanges == true
        case .pull: settings?.showPullRequest == true
        }
    }
    var changes: Changes? { shows(.changes) ? pinnedId.flatMap { results[$0]?.changes } : nil }
    var pulls: [PullRequest] { shows(.pull) ? pinnedId.flatMap { results[$0]?.pulls } ?? [] : [] }

    /// The lists there are about the chat in front, in the order of their buttons. Where not all have room, the last button stands for
    /// the rest. The rule is `foldedAt` of Quiet Input.
    var lists: (seen: [MenuKind], rest: [MenuKind]) {
        let going = goings
        var all = Beside.allCases.filter { kind in going.contains { $0.kind == kind } }.map { MenuKind.goings($0) }
        if chat?.queue.isEmpty == false { all.append(.waits) }
        if changes != nil { all.append(.outcome(.changes)) }
        if !pulls.isEmpty { all.append(.outcome(.pull)) }
        let fold = all.count <= listRoom ? all.count : listRoom - 1
        return (Array(all[..<fold]), Array(all[fold...]))
    }

    /// Looks for it again after a while, and at once when the agent has ended its turn.
    func lookForResults(of id: String, running: Bool) {
        guard shows(.changes) || shows(.pull) else { return }
        let last = resultsLooked[id], ended = last?.running == true && !running
        guard ended || Voice.now - (last?.at ?? -.infinity) > (running ? 4 : 6) else { return }
        resultsLooked[id] = (Voice.now, running)
        readResults(of: id, fresh: ended)
    }
    /// `fresh`: GitHub is asked, too, and not only what it has said a moment ago.
    func readResults(of id: String, fresh: Bool) {
        Task {
            guard let next = try? await client.results(id, fresh: fresh) else { return }
            while moving { try? await Task.sleep(for: .milliseconds(30)) }
            if results[id] != next { results[id] = next }
        }
    }

    /// Does something with a pull request. GitHub may take its time.
    func act(_ act: PullAct, on pull: PullRequest, in id: String) async {
        failures[id] = nil
        do { try await client.post("pull", ["environmentId": pull.environmentId, "act": act.rawValue], patience: 100) } catch { fail(error.localizedDescription, in: id) }
        if let next = try? await client.results(id, fresh: true) { results[id] = next }
    }
}
