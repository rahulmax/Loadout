import Darwin
import Foundation

/// Every running process, read once from `ps`.
struct ProcessList {
    struct Entry {
        let pid: pid_t
        let parent: pid_t
        let args: String
        var program: String { (args.split(separator: " ").first.map(String.init) ?? "").components(separatedBy: "/").last ?? "" }
    }

    let entries: [pid_t: Entry]

    static func current() -> ProcessList {
        let result = runProcess("/bin/ps", ["-axww", "-o", "pid=,ppid=,args="])
        var entries: [pid_t: Entry] = [:]
        for line in result.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = pid_t(parts[0]), let parent = pid_t(parts[1]) else { continue }
            entries[pid] = Entry(pid: pid, parent: parent, args: String(parts[2]))
        }
        return ProcessList(entries: entries)
    }

    /// `pid`, its parent, its parent's parent and so on.
    func ancestors(of pid: pid_t) -> [pid_t] {
        var chain: [pid_t] = []
        var next = pid
        while next > 1, !chain.contains(next) {
            chain.append(next)
            guard let parent = entries[next]?.parent else { break }
            next = parent
        }
        return chain
    }

    static func folder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        return path.isEmpty ? nil : path
    }

    private static func runProcess(_ path: String, _ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// Open sessions of the tools Loadout can't reload: Codex, Antigravity and the Cursor
/// command line. They keep what they started with. The Cursor editor reloads mcp.json
/// by itself, so it isn't one.
enum OtherSessions {
    struct Session: Equatable {
        let harness: Harness
        let pid: pid_t
        let folder: String
    }

    static func harness(of entry: ProcessList.Entry) -> Harness? {
        let program = entry.program
        let words = entry.args.split(separator: " ").map(String.init)
        // Background servers, helpers and one-off commands aren't sessions.
        let helper = ["app-server", "mcp-server", "exec", "proxy", "acp", "remote-control", "mcp", "login", "--version", "--help"]
        if words.dropFirst().first.map({ helper.contains($0) }) == true { return nil }
        switch program {
        case "codex": return .codex
        case "agy", "antigravity": return .antigravity
        case "cursor-agent": return .cursor
        default:
            if ["node", "bun"].contains(program), words.dropFirst().first?.hasSuffix("/cursor-agent") == true { return .cursor }
            return nil
        }
    }

    static func load(_ processes: ProcessList = .current()) -> [Session] {
        let found = processes.entries.values.compactMap { entry in harness(of: entry).map { (entry, $0) } }
        // A launcher and the program it starts are one session: keep the outermost.
        let pids = Set(found.map(\.0.pid))
        return found.compactMap { entry, harness in
            guard !processes.ancestors(of: entry.parent).contains(where: pids.contains),
                  let folder = ProcessList.folder(of: entry.pid) else { return nil }
            return Session(harness: harness, pid: entry.pid, folder: folder)
        }
    }

    /// The sessions of `harness` a change in `scope` reaches.
    static func affected(by harness: Harness, in scope: Scope, sessions: [Session] = load()) -> [Session] {
        sessions.filter { session in
            guard session.harness == harness else { return false }
            guard let project = scope.projectPath else { return true }
            return session.folder == project || session.folder.hasPrefix(project + "/")
        }
    }

    /// "Restart 2 open Codex sessions to pick this up.", or nil.
    static func note(_ sessions: [Session], harness: Harness) -> String? {
        guard !sessions.isEmpty else { return nil }
        let count = sessions.count == 1 ? "1 open \(harness.label) session" : "\(sessions.count) open \(harness.label) sessions"
        return "Restart \(count) to pick this up: \(harness.label) can’t reload a running session."
    }
}
