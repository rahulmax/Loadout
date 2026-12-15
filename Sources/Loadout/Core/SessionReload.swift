import Foundation

/// Works out what each open Claude session has to do after a change, sends it, and
/// tidies up once the session has done it. The panel and the `loadout` command share it.
struct SessionReload {
    struct Status: Equatable {
        var reloaded = 0
        /// Sent, but the session is busy and gets to it when it's done.
        var waiting = 0
        /// Running without the add-on, or one too old for this change, so they keep
        /// what they started with.
        var unreachable = 0
        var isEmpty: Bool { reloaded + waiting + unreachable == 0 }
    }

    let paths: Paths
    let state: AppState

    private var inbox: ReloadInbox { ReloadInbox(folder: ReloadAddon.inbox(paths)) }

    func loaded(_ folder: String) -> LoadedSet? {
        (try? InventoryLoader(paths: paths, state: state).load(scope: .project(folder), counts: false)).map(LoadedSet.init)
    }

    /// Adds what every open session not already in `baseline` has loaded now.
    func addBaseline(to baseline: inout [OpenSession: LoadedSet]) {
        var byFolder: [String: LoadedSet] = [:]
        for session in OpenSessions.load(paths) where !baseline.keys.contains(where: { $0.id == session.id }) {
            let set = byFolder[session.folder] ?? loaded(session.folder)
            byFolder[session.folder] = set
            baseline[session] = set
        }
    }

    /// Sends each session what changed since `baseline`. Returns the request ids sent.
    func send(from baseline: [OpenSession: LoadedSet]) -> (status: Status, requests: Set<String>) {
        let open = Set(OpenSessions.load(paths).map(\.id))
        inbox.prune(keeping: open)
        var status = Status()
        var requests: Set<String> = []
        var pending = PendingReloads(paths: paths)
        var list = pending.load()
        let engine = Engine(paths: paths, state: state, writer: ConfigWriter())
        for (session, before) in baseline {
            let blocked = inbox.blocked(session.id)
            guard open.contains(session.id), let now = loaded(session.folder),
                  let request = ReloadRequest.between(before, now, id: UUID().uuidString, blocked: blocked) else { continue }
            // A server allowed again and a skill change arrive by themselves.
            if request.isEmpty {
                status.reloaded += 1
                continue
            }
            let version = inbox.version(session.id)
            let current = version.map { $0.compare(ReloadAddon.builtinsSince, options: .numeric) != .orderedAscending } ?? false
            guard version != nil else {
                status.unreachable += 1
                continue
            }
            if request.needsBuiltins && !current { status.unreachable += 1 }
            let choices = request.enablesComputerUse ? engine.computerUseChoices() : nil
            do {
                try inbox.setBlocked(blocked.union(request.block).subtracting(request.unblock), for: session.id)
                if request.run.isEmpty {
                    if !request.needsBuiltins || current { status.reloaded += 1 }
                    continue
                }
                try inbox.send(request, to: session.id)
            } catch {
                status.unreachable += 1
                continue
            }
            let earlier = list.firstIndex { $0.session == session.id }
            var item = PendingReload(
                session: session.id, folder: session.folder, request: request.id, disabled: request.disabled,
                choices: choices.map(PendingReload.encode)
            )
            if let earlier {
                item.disabled = Array(Set(item.disabled).union(list[earlier].disabled)).sorted()
                // The first snapshot is from before any of these sessions changed it.
                item.choices = list[earlier].choices ?? item.choices
                list.remove(at: earlier)
            }
            list.append(item)
            if !request.needsBuiltins || current {
                status.waiting += 1
                requests.insert(request.id)
            }
        }
        pending.save(list)
        return (status, requests)
    }

    /// Finishes the requests that were answered, or whose session closed. Returns each
    /// finished request id and whether its session answered.
    @discardableResult
    func collect() -> [String: Bool] {
        var pending = PendingReloads(paths: paths)
        let list = pending.load()
        guard !list.isEmpty else { return [:] }
        let open = Set(OpenSessions.load(paths).map(\.id))
        let engine = Engine(paths: paths, state: state, writer: ConfigWriter())
        var finished: [String: Bool] = [:]
        var left: [PendingReload] = []
        for item in list {
            let answered = inbox.answer(item.session) == item.request
            guard answered || !open.contains(item.session) else {
                left.append(item)
                continue
            }
            // `/mcp disable` also records the name for the project, which would keep the
            // server off after it's turned on again.
            if !item.disabled.isEmpty { try? engine.clearSlashDisable(Set(item.disabled), project: item.folder) }
            // `/mcp enable computer-use` turns it on for the whole account.
            if let choices = item.choices { try? engine.restoreComputerUseChoices(PendingReload.decode(choices)) }
            finished[item.request] = answered
        }
        // The panel and the command can both be collecting: keep what the other added since.
        let now = pending.load()
        pending.save(now.filter { item in left.contains(item) || !list.contains(item) })
        return finished
    }
}

/// A request sent to a session that Loadout still has to tidy up after. Kept in a file,
/// so a `loadout` command that can't wait leaves it for the panel or the next command.
struct PendingReload: Codable, Equatable {
    let session: String
    let folder: String
    let request: String
    var disabled: [String]
    /// The account-wide computer-use choices to put back, by Claude login file. A
    /// missing key is stored as nil.
    var choices: [String: [String: String]?]?

    static func encode(_ choices: [URL: [String: Any]?]) -> [String: [String: String]?] {
        Dictionary(uniqueKeysWithValues: choices.map { url, value in
            (url.path, value.map { $0.compactMapValues { $0 as? String } })
        })
    }

    static func decode(_ choices: [String: [String: String]?]) -> [URL: [String: Any]?] {
        Dictionary(uniqueKeysWithValues: choices.map { path, value in (URL(fileURLWithPath: path), value.map { $0 as [String: Any] }) })
    }
}

struct PendingReloads {
    let paths: Paths
    private var url: URL { ReloadAddon.inbox(paths).appendingPathComponent("pending.list") }

    init(paths: Paths) { self.paths = paths }

    func load() -> [PendingReload] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([PendingReload].self, from: data)) ?? []
    }

    mutating func save(_ list: [PendingReload]) {
        if list.isEmpty {
            try? FileManager.default.removeItem(at: url)
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(list).write(to: url, options: .atomic)
    }
}
