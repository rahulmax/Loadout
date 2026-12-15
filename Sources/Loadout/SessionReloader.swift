import Foundation

/// Carries changes into open sessions. A burst of switches goes out as one request per
/// session, a moment after the last one.
@MainActor
final class SessionReloader {
    typealias Status = SessionReload.Status

    private let paths: Paths
    private let currentState: () -> AppState
    private let update: (Status) -> Void
    /// What each open session had loaded before the change it hasn't picked up yet.
    private var baseline: [OpenSession: LoadedSet] = [:]
    /// The requests this panel sent, so its note counts them down.
    private var mine: Set<String> = []
    private var status = Status()
    private var flushTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?

    static let quietTime: UInt64 = 1_500_000_000

    init(paths: Paths, state: @escaping () -> AppState, update: @escaping (Status) -> Void) {
        self.paths = paths
        self.currentState = state
        self.update = update
    }

    private var sender: SessionReload { SessionReload(paths: paths, state: currentState()) }

    /// Call before writing anything.
    func willChange() {
        sender.addBaseline(to: &baseline)
    }

    func didChange() {
        flushTask?.cancel()
        flushTask = Task {
            try? await Task.sleep(nanoseconds: Self.quietTime)
            if !Task.isCancelled { self.flush() }
        }
    }

    /// Tidies up after requests the `loadout` command sent and couldn't wait for.
    func watch() {
        guard watchTask == nil else { return }
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                if self.pollTask == nil, !PendingReloads(paths: self.paths).load().isEmpty { _ = self.sender.collect() }
            }
        }
    }

    private func flush() {
        let sent = sender.send(from: baseline)
        baseline = [:]
        status = sent.status
        mine.formUnion(sent.requests)
        update(status)
        if status.waiting > 0 { poll() }
    }

    private func poll() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, self.status.waiting > 0 else { break }
                self.collect()
            }
            self?.pollTask = nil
        }
    }

    private func collect() {
        let finished = sender.collect()
        let before = status
        for (request, answered) in finished where mine.remove(request) != nil {
            status.waiting = max(0, status.waiting - 1)
            if answered { status.reloaded += 1 }
        }
        if status != before { update(status) }
    }
}
