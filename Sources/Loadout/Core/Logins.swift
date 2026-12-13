import Foundation

/// Someone the user works for. Its logins and usual tools apply to every project under it.
struct Client: Codable, Hashable, Identifiable {
    let id: String
    var name: String
    /// Service key → the entry its projects sign in with.
    var logins: [String: String] = [:]
    /// Row ids a new project starts with.
    var usual: [String] = []

    init(name: String) {
        id = UUID().uuidString
        self.name = name
    }
}

struct LoginLabel: Codable, Hashable {
    var label: String
    /// The service's display name, since the entry is called something like `figma-dbiz`.
    var service: String
}

extension AppState {
    func client(of project: String) -> Client? {
        projectClients[project].flatMap { id in clients.first { $0.id == id } }
    }

    /// The login a project uses for a service: its own pick, else its client's.
    func login(_ key: String, project: String) -> (name: String, fromProject: Bool)? {
        if let own = projectLogins[project]?[key] { return (own, true) }
        if let shared = client(of: project)?.logins[key] { return (shared, false) }
        return nil
    }

    func label(for source: ServerSource) -> String {
        switch source.kind {
        case .connector: return "Claude login"
        case .plugin: return "Plugin’s own"
        case .account, .fixed: return loginLabels[source.name]?.label ?? "Main"
        }
    }

    /// `figma-dbiz`, or `figma-dbiz-2` when that's taken.
    func entryName(service: String, label: String, taken: Set<String>) -> String {
        func slug(_ text: String) -> String {
            text.lowercased().unicodeScalars
                .map { CharacterSet.alphanumerics.contains($0) && $0.isASCII ? String($0) : "-" }.joined()
                .split(separator: "-").joined(separator: "-")
        }
        let base = [slug(service), slug(label)].filter { !$0.isEmpty }.joined(separator: "-")
        guard taken.contains(base) else { return base }
        return (2...).lazy.map { "\(base)-\($0)" }.first { !taken.contains($0) }!
    }
}

// MARK: - Running claude

enum ClaudeCommand {
    /// `claude`, pointed at the right login folder.
    static func prefix(_ paths: Paths) -> String {
        if let profile = paths.profile { return "CLAUDE_CONFIG_DIR=\(shellQuote(profile.configDir.path)) claude" }
        // A test home has to stay a test home. Without this the command would read and
        // change the real `~/.claude` while everything else looks at the fixture.
        guard paths.home.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL else {
            return "CLAUDE_CONFIG_DIR=\(shellQuote(paths.home.appendingPathComponent(".claude").path)) claude"
        }
        return "env -u CLAUDE_CONFIG_DIR claude"
    }

    /// Settings for one command that let it reach servers the user has switched off.
    static func allow(_ urls: [String]) -> String {
        let rules = uniqued(urls.map(ClaudeRule.urlPattern)).map { ["serverUrl": $0] }
        let data = (try? JSONSerialization.data(withJSONObject: ["allowedMcpServers": rules], options: [.withoutEscapingSlashes])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

/// One browser sign-in. The command prints the page's address and waits; the browser
/// hands the result straight back to it, so nothing needs pasting.
final class SignIn {
    private let process = Process()
    private let queue = DispatchQueue(label: "loadout.sign-in")
    private var output = ""
    private var sentURL = false
    private var cancelled = false

    /// `command` is exposed for tests. The terminal `script` makes is needed: without
    /// one the command refuses to wait.
    static func command(_ paths: Paths, name: String, url: String) -> String {
        "\(ClaudeCommand.prefix(paths)) --settings \(shellQuote(ClaudeCommand.allow([url]))) mcp login --no-browser \(shellQuote(name))"
    }

    /// Both callbacks come on the main queue. `finished` gets nil when it worked.
    func start(_ paths: Paths, name: String, url: String, open: @escaping (URL) -> Void, finished: @escaping (String?) -> Void) {
        try? FileManager.default.createDirectory(at: paths.discoveryFolder, withIntermediateDirectories: true)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", "/bin/zsh", "-lc", Self.command(paths, name: name, url: url)]
        process.currentDirectoryURL = paths.discoveryFolder
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            queue.async { [self] in
                output += String(decoding: data, as: UTF8.self)
                guard !sentURL, let link = Self.link(in: output) else { return }
                sentURL = true
                DispatchQueue.main.async { open(link) }
            }
        }
        process.terminationHandler = { [self] process in
            queue.asyncAfter(deadline: .now() + 0.2) { [self] in
                guard !cancelled else { return }
                let message = process.terminationStatus == 0 ? nil : Self.problem(in: output)
                DispatchQueue.main.async { finished(message) }
            }
        }
        do { try process.run() } catch {
            DispatchQueue.main.async { finished(error.localizedDescription) }
        }
    }

    func cancel() {
        queue.sync { cancelled = true }
        guard process.isRunning else { return }
        // `script` runs the command in a session of its own, which outlives a plain
        // terminate. Only the processes this sign-in started are stopped.
        let root = process.processIdentifier
        let listing = runLoginShell("ps -axo pid=,ppid=").output.split(separator: "\n").compactMap { line -> (pid_t, pid_t)? in
            let parts = line.split(separator: " ").compactMap { pid_t($0) }
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
        var family = [root]
        var index = 0
        while index < family.count {
            family += listing.filter { $0.1 == family[index] }.map(\.0)
            index += 1
        }
        for pid in family.reversed() { kill(pid, SIGTERM) }
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: #"\x1B\][^\x07]*\x07|\x1B\[[0-9;?]*[a-zA-Z]"#, with: "", options: .regularExpression)
    }

    /// Waits for the end of the line, so half an address is never opened.
    static func link(in output: String) -> URL? {
        let text = plain(output)
        guard let range = text.range(of: #"https?://\S+(?=\s)"#, options: .regularExpression) else { return nil }
        return URL(string: String(text[range]))
    }

    static func problem(in output: String) -> String {
        let lines = plain(output).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.last { $0.localizedCaseInsensitiveContains("couldn") || $0.localizedCaseInsensitiveContains("error") || $0.localizedCaseInsensitiveContains("no mcp server") }
            ?? "The sign-in stopped before it finished."
    }
}
