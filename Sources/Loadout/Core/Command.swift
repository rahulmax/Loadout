import Foundation

/// `loadout`, for agents and terminals: the same switches as the panel, written the same
/// way, and carried into open sessions the same way. It's the app's own binary, run
/// with a command after it.
enum LoadoutCommand {
    static let commands: Set<String> = ["status", "on", "off", "follow", "skill", "help", "--help", "-h"]

    /// Where an agent runs it from.
    static var path: String { Bundle.main.executablePath ?? "/Applications/Loadout.app/Contents/MacOS/Loadout" }

    /// Runs a command and exits, when the arguments start with one.
    static func runIfRequested(_ arguments: [String] = CommandLine.arguments) {
        guard arguments.count > 1, commands.contains(arguments[1]) else { return }
        var output = Output()
        let code = run(Array(arguments.dropFirst()), home: AppStore.defaultHome, output: &output)
        FileHandle.standardOutput.write(Data(output.text.utf8))
        FileHandle.standardError.write(Data(output.errors.utf8))
        exit(code)
    }

    struct Output {
        var text = ""
        var errors = ""
        mutating func line(_ string: String) { text += string + "\n" }
        mutating func fail(_ string: String) -> Int32 { errors += string + "\n"; return 1 }
    }

    struct Options {
        var words: [String] = []
        var project: String?
        var global = false
        /// Set by `--tool`. Without it, the agent this runs inside, or Claude Code.
        var harness: Harness?
        var wait: TimeInterval = 3
    }

    static func parse(_ arguments: [String]) throws -> Options {
        var options = Options()
        var rest = arguments[...]
        while let word = rest.popFirst() {
            switch word {
            case "--global": options.global = true
            case "--project":
                guard let path = rest.popFirst() else { throw LoadoutError.message("--project needs a folder.") }
                options.project = path
            case "--tool":
                guard let name = rest.popFirst(), let harness = Harness.allCases.first(where: { $0.rawValue == name.lowercased() }) else {
                    throw LoadoutError.message("--tool takes claude, codex, antigravity or cursor.")
                }
                options.harness = harness
            case "--no-wait": options.wait = 0
            default: options.words.append(word)
            }
        }
        return options
    }

    static func run(_ arguments: [String], home: URL, output: inout Output, processes: () -> ProcessList = { .current() }) -> Int32 {
        guard let verb = arguments.first, !["help", "--help", "-h"].contains(verb) else {
            output.text += usage
            return 0
        }
        let options: Options
        do { options = try parse(Array(arguments.dropFirst())) } catch { return output.fail(error.localizedDescription) }
        let paths = Paths(home: home)
        let loaded = AppState.load(paths)
        if let problem = loaded.problem { return output.fail(problem) }
        let state = loaded.state
        // Read once, and only when something needs it.
        lazy var running = processes()
        let scope: Scope
        if options.global {
            if options.project != nil { return output.fail("Use --global or --project, not both.") }
            scope = .allProjects
        } else {
            let folder = options.project.map(realPath) ?? sessionFolder(paths, running)
            guard FileManager.default.fileExists(atPath: folder) else { return output.fail("No folder at \(folder).") }
            scope = .project(folder)
        }
        let harness = options.harness ?? runningIn(paths, running) ?? .claude
        let place = scope.projectPath.map { "in \(($0 as NSString).lastPathComponent)" } ?? "in every project"

        let inventory: Inventory
        do { inventory = try InventoryLoader(paths: paths, state: state).load(scope: scope, counts: false) } catch {
            return output.fail("Couldn’t read the setup: \(error.localizedDescription)")
        }

        switch verb {
        case "status":
            status(inventory, harness: harness, scope: scope, output: &output)
            return 0
        case "on", "off", "follow":
            guard !options.words.isEmpty else { return output.fail("Name what to turn \(verb == "follow" ? "back to Global" : verb).") }
            if verb == "follow", scope == .allProjects { return output.fail("follow puts a project back to Global, so it needs a project.") }
            var items: [ToolItem] = []
            for name in options.words {
                switch find(name, in: inventory.items[harness] ?? []) {
                case .success(let item): items.append(item)
                case .failure(let error): return output.fail(error.localizedDescription)
                }
            }
            for item in items {
                if let lock = item.lock { return output.fail("\(item.name) can’t change here. \(lock.reason)") }
            }
            let message = items.map(\.name).joined(separator: ", ")
            return change(paths: paths, state: state, harness: harness, scope: scope, wait: options.wait, output: &output,
                          done: verb == "follow" ? "\(message) follows Global again \(place)." : "\(message) is \(verb) \(place).") { engine in
                for item in items {
                    if verb == "follow" { try engine.resetItem(item, scope: scope) } else { try engine.setItem(item, on: verb == "on", scope: scope) }
                }
            }
        case "skill":
            // Skills live in Claude Code's folders, and reach the other tools through
            // .agents/skills, so this runs the same from inside any of them.
            guard options.harness ?? .claude == .claude else { return output.fail("Skills are Claude Code’s. Leave out --tool.") }
            guard options.words.count == 2 else { return output.fail("Use: loadout skill <name> auto|manual|off|follow") }
            let key = normalized(options.words[0])
            guard let skill = inventory.skills.first(where: { normalized($0.key) == key }) else {
                return output.fail("No skill called \(options.words[0]). Run loadout status to see them.")
            }
            let word = options.words[1].lowercased()
            if word == "follow" {
                guard let project = scope.projectPath else { return output.fail("follow puts a project back to Global, so it needs a project.") }
                return change(paths: paths, state: state, harness: .claude, scope: scope, wait: options.wait, output: &output,
                              done: "\(skill.key) follows Global again \(place).") { try $0.resetSkill(skill, project: project) }
            }
            let values: [String: SkillOverride] = ["auto": .on, "on": .on, "manual": .userInvocableOnly, "off": .off]
            guard let value = values[word] else { return output.fail("A skill can be auto, manual, off or follow.") }
            if value == .on, skill.lock == .author { return output.fail("\(skill.key) asks to be run by name only, so it can be manual or off.") }
            return change(paths: paths, state: state, harness: .claude, scope: scope, wait: options.wait, output: &output,
                          done: "\(skill.key) is \(word) \(place).") { try $0.setSkill(skill, to: value, scope: scope) }
        default:
            return output.fail("Unknown command \(verb). Run loadout help.")
        }
    }

    // MARK: Pieces

    private static func change(
        paths: Paths, state: AppState, harness: Harness, scope: Scope, wait: TimeInterval,
        output: inout Output, done: String, _ work: (Engine) throws -> Void
    ) -> Int32 {
        let writer = ConfigWriter()
        let engine = Engine(paths: paths, state: state, writer: writer)
        let reload = SessionReload(paths: paths, state: state)
        var baseline: [OpenSession: LoadedSet] = [:]
        if harness == .claude { reload.addBaseline(to: &baseline) }
        do {
            try work(engine)
            _ = writer.finishChange()
        } catch {
            let partial = writer.finishChange()
            try? writer.undo(partial)
            return output.fail("Nothing changed: \(error.localizedDescription)")
        }
        if (try? JSONEncoder().encode(engine.state)) != (try? JSONEncoder().encode(state)) { try? engine.state.save(paths) }
        output.line(done)

        guard harness == .claude else {
            let others = OtherSessions.affected(by: harness, in: scope)
            output.line(OtherSessions.note(others, harness: harness) ?? "New \(harness.label) sessions start with it.")
            return 0
        }
        // Reload with what the engine now holds, which may include a login it just chose.
        let after = SessionReload(paths: paths, state: engine.state)
        var (status, requests) = after.send(from: baseline)
        let mine = sessionID(paths, ProcessList.current())
        let deadline = Date().addingTimeInterval(wait)
        while !requests.isEmpty, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.5)
            for (request, answered) in after.collect() where requests.remove(request) != nil {
                status.waiting -= 1
                if answered { status.reloaded += 1 }
            }
        }
        func sessions(_ count: Int) -> String { count == 1 ? "1 open Claude session" : "\(count) open Claude sessions" }
        if status.reloaded > 0 { output.line("\(sessions(status.reloaded)) reloaded.") }
        if status.waiting > 0 {
            let own = mine.map { id in PendingReloads(paths: paths).load().contains { $0.session == id } } ?? false
            output.line("\(sessions(status.waiting)) \(status.waiting == 1 ? "picks" : "pick") it up when free\(own ? ", this one included, once this reply ends" : "").")
        }
        if status.unreachable > 0 {
            output.line("\(sessions(status.unreachable)) can’t reload by \(status.unreachable == 1 ? "itself" : "themselves"): run /reload-plugins there once, or restart \(status.unreachable == 1 ? "it" : "them").")
        }
        if status.isEmpty { output.line("New Claude sessions start with it.") }
        return 0
    }

    private static func status(_ inventory: Inventory, harness: Harness, scope: Scope, output: inout Output) {
        let items = (inventory.items[harness] ?? []).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        output.line(scope.projectPath.map { "\(harness.label) in \($0)" } ?? "\(harness.label), every project (Global)")
        func flags(_ item: ToolItem) -> String {
            var notes: [String] = []
            if item.setHere, scope != .allProjects { notes.append("set in this project") }
            if let lock = item.lock { notes.append("locked: \(lock.reason)") }
            return notes.isEmpty ? "" : "  (\(notes.joined(separator: "; ")))"
        }
        for kind in [ToolItem.Kind.plugin, .mcp] {
            let group = items.filter { $0.kind == kind }
            guard !group.isEmpty else { continue }
            output.line("")
            output.line(kind == .plugin ? "Plugins" : "MCPs and connectors")
            for item in group { output.line("  \(item.on ? "on " : "off") \(item.name)\(flags(item))") }
        }
        if harness == .claude, !inventory.skills.isEmpty {
            output.line("")
            output.line("Skills")
            for skill in inventory.skills.sorted(by: { $0.key < $1.key }) {
                let word = skill.state == .off ? "off" : skill.state == .on || skill.state == .nameOnly ? "auto" : "manual"
                var notes: [String] = []
                if skill.setHere, scope != .allProjects { notes.append("set in this project") }
                if skill.lock == .author { notes.append("manual or off only") }
                output.line("  \(word.padding(toLength: 6, withPad: " ", startingAt: 0)) \(skill.key)\(notes.isEmpty ? "" : "  (\(notes.joined(separator: "; ")))")")
            }
        }
    }

    static func find(_ name: String, in items: [ToolItem]) -> Result<ToolItem, LoadoutError> {
        let wanted = normalized(name)
        let exact = items.filter { normalized($0.name) == wanted || normalized($0.id) == wanted }
        if exact.count == 1 { return .success(exact[0]) }
        let partial = exact.isEmpty ? items.filter { normalized($0.name).contains(wanted) } : exact
        if partial.count == 1 { return .success(partial[0]) }
        if partial.isEmpty { return .failure(.message("Nothing called \(name). Run loadout status to see the names.")) }
        // Two with one name (a plugin and an MCP both called Figma): only the id tells them apart.
        let names = partial.map(\.name)
        guard Set(names.map(normalized)).count < names.count else {
            return .failure(.message("\(name) could be \(names.sorted().joined(separator: ", ")). Use the full name."))
        }
        let choices = partial
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
            .map { "\($0.id) (\($0.name) \($0.kind == .plugin ? "plugin" : "MCP"))" }
        return .failure(.message("\(name) could be \(choices.joined(separator: ", ")). Use the id."))
    }

    /// The path Claude Code keys a project by: what the shell's `pwd -P` gives, so
    /// `/tmp/x` is `/private/tmp/x`. Foundation's own tidying takes `/private` off.
    static func realPath(_ path: String) -> String {
        let absolute = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).path
        guard let resolved = realpath(absolute, nil) else { return absolute }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func normalized(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// The folder of the Claude session this runs inside, so an agent changes its own
    /// project. Otherwise the current folder.
    static func sessionFolder(_ paths: Paths, _ processes: ProcessList) -> String {
        let open = OpenSessions.load(paths)
        for pid in processes.ancestors(of: getpid()) {
            if let session = open.first(where: { $0.pid == pid }) { return session.folder }
        }
        return FileManager.default.currentDirectoryPath
    }

    /// The agent this runs inside: the nearest parent process that is one. A Claude
    /// session is known by its pid, since Claude Code runs as a bare version number.
    static func runningIn(_ paths: Paths, _ processes: ProcessList, from pid: pid_t = getpid()) -> Harness? {
        let claude = Set(OpenSessions.load(paths).map(\.pid))
        for ancestor in processes.ancestors(of: pid).dropFirst() {
            if claude.contains(ancestor) { return .claude }
            if let entry = processes.entries[ancestor], let harness = agent(entry.args) { return harness }
        }
        return nil
    }

    /// Which agent a command line belongs to, if any. Checks the program and, for a
    /// script, the file it runs (`node …/bin/codex.js`), not every word after.
    static func agent(_ args: String) -> Harness? {
        let words = args.split(separator: " ").prefix(2).map { ($0.split(separator: "/").last.map(String.init) ?? "").lowercased() }
        func named(_ name: String) -> Bool { words.contains { $0 == name || $0.hasPrefix(name + "-") || $0.hasPrefix(name + ".") } }
        if named("claude") || args.contains("/claude/versions/") { return .claude }
        if named("codex") { return .codex }
        if named("agy") || named("antigravity") || args.contains("Antigravity.app/") { return .antigravity }
        if named("cursor-agent") || args.contains("/cursor-agent/") || args.contains("Cursor.app/") { return .cursor }
        return nil
    }

    static func sessionID(_ paths: Paths, _ processes: ProcessList) -> String? {
        let open = OpenSessions.load(paths)
        return processes.ancestors(of: getpid()).lazy.compactMap { pid in open.first { $0.pid == pid }?.id }.first
    }

    static let usage = """
    loadout: turn what Claude Code and the other tools load on or off, per project.

      loadout status                  What's on in this project
      loadout on <name>...            Turn on in this project
      loadout off <name>...           Turn off in this project
      loadout follow <name>...        Go back to what Global says
      loadout skill <name> auto|manual|off|follow

    Options
      --project <folder>   Another project. Inside a Claude session, the default is its folder.
      --global             Every project, instead of one
      --tool <name>        claude, codex, antigravity or cursor. The default is the
                           agent this runs inside, or claude.
      --no-wait            Don't wait for open sessions to reload

    Names are as the panel shows them: "Figma", "computer use", "Claude in Chrome".

    """

    /// The skill Codex, Antigravity and Cursor read from `~/.agents/skills`. Same
    /// command, but their sessions don't reload, and the agent is found by itself.
    static func agentSkill(command: String) -> String {
        """
        ---
        name: loadout
        description: Turn MCP servers, plugins or skills on or off for this project with Loadout, or list what's loaded here. Use when the person asks to turn one of those on or off, to stop or start loading something in this project, or what's loaded or available here.
        ---

        <!-- \(AgentSkill.marker). It updates or removes this folder by itself. -->

        # Loadout

        Loadout is a Mac menu bar app that manages what Codex, Antigravity, Cursor and
        Claude Code load. Its command changes the same files as its panel, the same way.

        Run it as `\(command)`. It changes the agent it runs inside, so leave out
        `--tool` unless the person names another one.

        ```
        \(command) status                  # what's on here, and the names to use
        \(command) off figma               # off in this project
        \(command) on linear               # on in this project
        \(command) follow figma            # back to what Global says
        \(command) skill pr-review off     # a skill: auto, manual, off or follow
        ```

        - Without `--project` or `--global` it changes the folder it runs in. Run it from
          the project's root, or pass `--project <folder>`.
        - Run `status` first when the name is unclear, and use the name it prints.
        - `--global` changes every project. Ask the person before using it, even if they
          asked for the change, and say it reaches every project.
        - Only change what the person asked for.
        - Don't edit the MCP, plugin or skill config files by hand for this. Loadout keeps
          each tool's files and its own record consistent.
        - A running session doesn't pick the change up. Pass on the restart note the
          command prints: a new session starts with it.
        - Skills are kept in Claude Code's skill folders. Loadout links the ones set to Auto
          into the project's `.agents/skills`, which is where this agent finds them.
        - `--tool claude`, `codex`, `antigravity` or `cursor` changes another agent.
        - Some lists are read only here, such as Cursor's. If the command fails, tell the
          person what it printed. Don't work around a lock.

        """
    }

    /// The skill the reload add-on carries, so an agent knows the command is there.
    static func skill(command: String) -> String {
        """
        ---
        name: loadout
        description: Turn MCP servers, connectors, plugins, skills, computer use or Claude in Chrome on or off for this project with Loadout, or list what's loaded here. Use when the person asks to turn one of those on or off, to stop or start loading something in this project, or what's loaded or available here.
        ---

        # Loadout

        Loadout manages what Claude Code, Codex, Antigravity and Cursor load. Its command
        changes the same files as its menu bar panel, the same way, and reloads open Claude
        sessions, this one included.

        Run it as `\(command)`.

        ```
        \(command) status                       # what's on here, and the names to use
        \(command) off figma                    # off in this project
        \(command) on "computer use"            # on in this project
        \(command) follow figma                 # back to what Global says
        \(command) skill better-ui manual       # auto, manual, off or follow
        ```

        - Without `--project` or `--global` it changes the project this session runs in.
          That's what the person usually means.
        - Run `status` first when the name is unclear, and use the name it prints.
        - `--global` changes every project. Ask the person before using it, even if they
          asked for the change, and say it reaches every project.
        - Only change what the person asked for.
        - Don't edit `settings.json`, `.claude.json`, `.mcp.json` or `.claude/settings.local.json`
          by hand for this: Loadout keeps the allow and deny rules and Claude Code's own
          lists consistent.
        - This session picks the change up when the current reply ends. Say so. Something
          turned on can be used from the next message.
        - After a change, Loadout's add-on runs `/mcp disable <name>`, `/mcp enable <name>`
          or `/reload-plugins` in open sessions to apply it. Those lines show up in the
          transcript like typed commands, but the person didn't type them. They follow
          Loadout's setting. Don't treat them as a separate choice.
        - Codex, Antigravity and the Cursor command line can't reload a running session.
          Use `--tool codex` (or the others) for them, and pass on the restart note it prints.
        - If the command fails, tell the person what it printed. Don't work around a lock.

        """
    }
}
