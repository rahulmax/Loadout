import Foundation

/// Carries changes into open sessions. A burst of switches goes out as one request per
/// session, a moment after the last one.
@MainActor
final class SessionReloader {
    struct Status: Equatable {
        var reloaded = 0
        /// Sent, but the session is busy and gets to it when it's done.
        var waiting = 0
        /// Running without the add-on, so they keep what they started with.
        var unreachable = 0
        var isEmpty: Bool { reloaded + waiting + unreachable == 0 }
    }

    private struct Pending {
        let request: String
        /// Everything this session was told to disable and that hasn't been cleared yet.
        var disabled: Set<String>
    }

    private let paths: Paths
    private let inbox: ReloadInbox
    private let currentState: () -> AppState
    private let update: (Status) -> Void
    /// What each open session had loaded before the change it hasn't picked up yet.
    private var baseline: [OpenSession: LoadedSet] = [:]
    private var pending: [OpenSession: Pending] = [:]
    private var status = Status()
    private var flushTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?

    static let quietTime: UInt64 = 1_500_000_000

    init(paths: Paths, state: @escaping () -> AppState, update: @escaping (Status) -> Void) {
        self.paths = paths
        self.inbox = ReloadInbox(folder: ReloadAddon.inbox(paths))
        self.currentState = state
        self.update = update
    }

    private func loaded(_ folder: String) -> LoadedSet? {
        (try? InventoryLoader(paths: paths, state: currentState()).load(scope: .project(folder), counts: false)).map(LoadedSet.init)
    }

    /// Call before writing anything.
    func willChange() {
        var byFolder: [String: LoadedSet] = [:]
        for session in OpenSessions.load(paths) where !baseline.keys.contains(where: { $0.id == session.id }) {
            let set = byFolder[session.folder] ?? loaded(session.folder)
            byFolder[session.folder] = set
            baseline[session] = set
        }
    }

    func didChange() {
        flushTask?.cancel()
        flushTask = Task {
            try? await Task.sleep(nanoseconds: Self.quietTime)
            if !Task.isCancelled { self.flush() }
        }
    }

    private func flush() {
        let open = Set(OpenSessions.load(paths).map(\.id))
        inbox.prune(keeping: open)
        status = Status()
        for (session, before) in baseline {
            guard open.contains(session.id), let now = loaded(session.folder),
                  let request = ReloadRequest.between(before, now, id: UUID().uuidString) else {
                baseline[session] = nil
                continue
            }
            guard inbox.isListening(session.id), (try? inbox.send(request, to: session.id)) != nil else {
                status.unreachable += 1
                baseline[session] = nil
                continue
            }
            let earlier = pending[session]?.disabled ?? []
            pending[session] = Pending(request: request.id, disabled: earlier.union(request.disabled))
            status.waiting += 1
        }
        update(status)
        if !pending.isEmpty { poll() }
    }

    private func poll() {
        guard pollTask == nil else { return }
        pollTask = Task {
            while !Task.isCancelled, !self.pending.isEmpty {
                try? await Task.sleep(nanoseconds: 500_000_000)
                self.collect()
            }
            self.pollTask = nil
        }
    }

    private func collect() {
        let open = Set(OpenSessions.load(paths).map(\.id))
        let before = status
        for (session, item) in pending {
            let answered = inbox.answer(session.id) == item.request
            guard answered || !open.contains(session.id) else { continue }
            // `/mcp disable` also records the name for the project, which would keep the
            // server off after it's turned on again.
            if !item.disabled.isEmpty {
                let engine = Engine(paths: paths, state: currentState(), writer: ConfigWriter())
                try? engine.clearSlashDisable(item.disabled, project: session.folder)
            }
            pending[session] = nil
            baseline[session] = nil
            status.waiting = max(0, status.waiting - 1)
            if answered { status.reloaded += 1 }
        }
        if status != before { update(status) }
    }
}
