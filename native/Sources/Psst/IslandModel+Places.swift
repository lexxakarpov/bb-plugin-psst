import PsstCore
import SwiftUI

/// The thread that the next one is going to stand below.
struct Parent: Equatable { let id: String, title: String, projectId: String }
/// Another thread whose files the next one works in.
struct Joined: Equatable, Identifiable {
    /// Of the files, and not of the thread.
    let id: String, hostId: String, projectId: String
    /// The branch, unless somebody has called it something else.
    let name: String?
    /// A copy of the project, and not its folder.
    let isCopy: Bool
    /// The thread that works there.
    let title: String
    init?(_ thread: ThreadInfo) {
        guard let files = thread.files else { return nil }
        (id, hostId, projectId, name, isCopy, title) = (files.id, files.hostId, thread.projectId, files.name, files.isCopy, thread.title)
    }
}

/// Where the next thread works: below which one, on which machine and in whose files. The same rules as in core/task.ts and
/// app/first.ts of the plugin Quiet Input.
extension IslandModel {
    // MARK: Below another thread

    /// It opens the field for a new task, in the project and with the files of the thread it is for. bb names it after its first
    /// message, like any other.
    func beginSubthread(of thread: ThreadInfo) {
        beginNew()
        parent = Parent(id: thread.id, title: thread.title, projectId: thread.projectId)
        joined = Joined(thread)
        if project?.id != thread.projectId, let project = projects.first(where: { $0.id == thread.projectId }) { pick(project: project) }
    }
    /// The next one is a thread like any other.
    func standAlone() {
        if parent != nil { parent = nil }
        if joined != nil { joined = nil }
    }
    /// The thread above hears how it ends. Kept for the next ones.
    var reports: Bool {
        get { reportsKept }
        set { reportsKept = newValue; UserDefaults.standard.set(newValue, forKey: "subthreadReports") }
    }

    // MARK: On which machine

    var machines: [Machine] { snapshot?.machines ?? [] }
    /// With a single one there is nothing to choose, and nothing is said of it.
    var severalMachines: Bool { machines.count > 1 }
    /// Nil: nobody knows, and bb finds one.
    private var settledHost: String? {
        if let sharing { return sharing.hostId }
        guard let project, !wantsProject else { return nil }
        let wish = machinePicks[project.id], places = project.places ?? []
        if project.personal { return machines.first { $0.id == wish }?.id }
        return (places.first { $0.hostId == wish } ?? places.first)?.hostId ?? project.hostId
    }
    /// The models there are to choose from.
    var modelsThere: [Model] { models(on: settledHost) }
    func models(on host: String?) -> [Model] { host.map { host in models.filter { $0.hosts.contains(host) } } ?? models }
    /// The machine the next thread goes to. Where nothing but the agent is needed, it goes to one that has it.
    var home: String? {
        let free = sharing == nil && project?.personal != false, there = settledHost
        return (free && model.map { model in there.map(model.hosts.contains) == false } == true ? nil : there) ?? model?.hosts.first
    }
    var machine: Machine? { severalMachines && !wantsProject ? machines.first { $0.id == home } : nil }
    /// The project has a folder there, or needs none.
    func isReady(_ machine: Machine) -> Bool { project?.personal != false || project?.places?.contains { $0.hostId == machine.id } == true }
    func pick(machine: Machine) {
        guard let project, isReady(machine) else { return }
        leaveFiles()
        machinePicks[project.id] = machine.id
    }

    // MARK: In which files

    /// It counts only in its own project.
    var sharing: Joined? { joined.flatMap { $0.projectId == project?.id && !wantsProject ? $0 : nil } }
    /// All threads in the folder of a project share one place of bb. Whoever joins one of them just works in that folder.
    private func isFolder(_ one: Joined) -> Bool { !one.isCopy && project?.personal == false }
    enum Files: Equatable { case way(Workspace), with(Joined) }
    var place: Files {
        if let sharing { return isFolder(sharing) ? .way(.folder) : .with(sharing) }
        return .way(hasCopies ? workspace : .folder)
    }
    /// Only Git can make a copy of a project.
    var hasCopies: Bool { project?.personal == false && (project?.places?.first { $0.hostId == home }?.repo ?? project?.repo) == true }
    /// The ways to work in this project. The last thread that was joined stays among them.
    var ways: [Files] {
        guard let project else { return [] }
        let last = if case .with(let one) = place { one } else { joinable.flatMap { one in one.projectId == project.id && !isFolder(one) ? one : nil } }
        return (project.personal ? [] : hasCopies ? [.way(.folder), .way(.worktree)] : [.way(.folder)]) + (last.map { [.with($0)] } ?? [])
    }
    /// The copies of the project that other threads work in, those first where something has happened last.
    var copies: [Joined] {
        var all: [(Joined, Bool)] = []
        for thread in threads.sorted(by: { $0.updatedAt > $1.updatedAt }) where thread.projectId == project?.id {
            guard let one = Joined(thread), one.isCopy else { continue }
            // It is called after a thread that stands for itself, and not after one that helps it.
            let at = all.firstIndex { $0.0.id == one.id }, own = thread.parentId == nil
            if let at { if own, !all[at].1 { all[at] = (one, true) } } else { all.append((one, own)) }
        }
        return all.map(\.0)
    }
    func pick(files: Files) {
        switch files {
        case .way(let workspace):
            let host = sharing?.hostId
            leaveFiles()
            // It stays on the machine of the files it leaves.
            if let host, let project, !project.personal, project.places?.contains(where: { $0.hostId == host }) == true, project.places?.first?.hostId != host { machinePicks[project.id] = host }
            if workspace != self.workspace { pick(workspace: workspace) }
        case .with(let one): (joined, joinable) = (one, one)
        }
    }
    private func leaveFiles() {
        if let sharing, !isFolder(sharing) { joinable = sharing }
        joined = nil
    }
    /// What bb is told of all that.
    var whereabouts: [String: Any] {
        var told: [String: Any] = ["workspace": workspace.rawValue]
        if let sharing { told["environmentId"] = sharing.id } else if let project, !wantsProject, machinePicks[project.id] != nil, let home { told["hostId"] = home }
        if let parent { told["parent"] = ["threadId": parent.id, "reports": reports] as [String: Any] }
        return told
    }
}
