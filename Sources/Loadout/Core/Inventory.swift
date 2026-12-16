import Foundation

// MARK: - Discovery

struct ParsedMcpEntry: Hashable {
    let name: String
    let url: String
    let status: String
}

/// Parses `claude mcp list`: `name: target (HTTP) - ✔ Connected`.
func parseMcpList(_ text: String) -> [ParsedMcpEntry] {
    var result: [ParsedMcpEntry] = []
    for rawLine in text.split(separator: "\n") {
        let line = String(rawLine).trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty,
              !line.lowercased().contains("checking mcp"),
              line.contains(": "),
              // The last " - " separates status. URLs can contain dashes.
              let dash = line.range(of: " - ", options: .backwards),
              let colon = line[..<dash.lowerBound].range(of: ": ")
        else { continue }
        let status = String(line[dash.upperBound...])
            .trimmingCharacters(in: CharacterSet(charactersIn: "✓✔!✘✗ ").union(.whitespaces))
        let name = String(line[..<colon.lowerBound]).trimmingCharacters(in: .whitespaces)
        var details = String(line[colon.upperBound..<dash.lowerBound]).trimmingCharacters(in: .whitespaces)
        if let range = details.range(of: #"\s+\((HTTP|SSE|stdio)\)$"#, options: [.regularExpression, .caseInsensitive]) {
            details.removeSubrange(range)
        }
        result.append(ParsedMcpEntry(name: name, url: details, status: status))
    }
    return result
}

/// Lists every connector on the account, with its URL. Skipping user settings means
/// the user allow and deny lists can't hide any. Runs from a folder Loadout owns.
func discoverConnectors(_ paths: Paths) -> [ParsedMcpEntry]? {
    #if DEBUG
    if let text = try? String(contentsOf: paths.discoveryFixture, encoding: .utf8) {
        return paths.profile == nil ? parseMcpList(text).filter { $0.name.hasPrefix("claude.ai ") } : []
    }
    #endif
    // A fake home (fixtures, tests) must never reach the real account through the CLI.
    let realHome = canonicalPath(FileManager.default.homeDirectoryForCurrentUser.path)
    guard canonicalPath(paths.home.path) == realHome else { return [] }
    try? FileManager.default.createDirectory(at: paths.discoveryFolder, withIntermediateDirectories: true)
    let result = runLoginShell("\(ClaudeCommand.prefix(paths)) --setting-sources project,local mcp list", cwd: paths.discoveryFolder)
    guard result.status == 0 else { return nil }
    return parseMcpList(result.output).filter { $0.name.hasPrefix("claude.ai ") }
}

/// Health of the servers in `~/.claude.json` for one login folder. The temporary allow
/// covers servers that are off, so their sign-in state shows before they're turned on.
func discoverServerStatus(_ paths: Paths) -> [ParsedMcpEntry] {
    #if DEBUG
    if let text = try? String(contentsOf: paths.discoveryFixture, encoding: .utf8) {
        return paths.profile == nil ? parseMcpList(text).filter { !$0.name.hasPrefix("claude.ai ") && !$0.name.hasPrefix("plugin:") } : []
    }
    #endif
    let realHome = canonicalPath(FileManager.default.homeDirectoryForCurrentUser.path)
    guard canonicalPath(paths.home.path) == realHome else { return [] }
    let servers = (try? readJSONObject(paths.claudeJson))?["mcpServers"] as? [String: [String: Any]] ?? [:]
    let remote = servers.values.compactMap { $0["url"] as? String }
    guard !remote.isEmpty else { return [] }
    let result = runLoginShell(
        "\(ClaudeCommand.prefix(paths)) --settings \(shellQuote(ClaudeCommand.allow(remote))) mcp list",
        cwd: paths.discoveryFolder
    )
    guard result.status == 0 else { return [] }
    return parseMcpList(result.output).filter { servers[$0.name]?["url"] != nil }
}

// MARK: - Skill frontmatter

struct SkillFrontmatter {
    var description = ""
    var disablesModelInvocation = false

    /// Claude Code caps a listed description at 1,536 characters.
    var tokens: Int { max(1, min(description.count, 1536) / 4) }

    init(file: URL) {
        guard let text = try? String(contentsOf: file, encoding: .utf8), text.hasPrefix("---") else { return }
        var inDescription = false
        var collected: [String] = []
        for line in text.components(separatedBy: "\n").dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { break }
            let continuation = line.hasPrefix(" ") || line.hasPrefix("\t")
            if inDescription && continuation {
                collected.append(trimmed)
                continue
            }
            inDescription = false
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if key == "description" {
                inDescription = true
                if !["|", ">", "|-", ">-"].contains(value) { collected.append(value) }
            } else if key == "disable-model-invocation" {
                disablesModelInvocation = value.lowercased() == "true"
            }
        }
        description = collected.joined(separator: " ")
    }
}

func skillFolders(in dir: URL) -> [URL] {
    let fm = FileManager.default
    guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
    return entries.filter {
        fm.fileExists(atPath: $0.appendingPathComponent("SKILL.md").path)
    }
}

// MARK: - Projects

enum ProjectCatalog {
    /// Project folders from Claude Code and Codex history, most recently used first.
    static func load(
        _ paths: Paths,
        state: AppState,
        scratchFolders: [String] = ["/tmp/", "/private/tmp/", "/private/var/", "/var/folders/"]
    ) -> [KnownProject] {
        let fm = FileManager.default
        var candidates = Set(state.extraProjects)
        let profiles = paths.allProfilePaths
        for profile in profiles {
            if let claude = try? readJSONObject(profile.claudeJson),
               let projects = claude["projects"] as? [String: Any] {
                candidates.formUnion(projects.keys)
            }
        }
        let codex = TOMLDocument((try? String(contentsOf: paths.codexConfig, encoding: .utf8)) ?? "")
        let trustedInCodex = Set(codex.children(of: "projects"))
        candidates.formUnion(trustedInCodex)
        let shown = Harness.allCases.filter { state.manages($0, paths: paths) }
        let markers = shown.flatMap(\.projectMarkers)
        // Looking inside these can bring up a macOS permission prompt, so only a folder
        // the user chose counts there.
        let protected = ["Desktop", "Documents", "Downloads", "Library/Mobile Documents"]
            .map { paths.home.appendingPathComponent($0).path + "/" }

        let home = canonicalPath(paths.home.path)
        let excluded = scratchFolders + [paths.appSupport.path + "/"]
        var result: [KnownProject] = []
        for path in candidates {
            var isDir: ObjCBool = false
            guard path != home, path != "/",
                  !excluded.contains(where: { path.hasPrefix($0) || path + "/" == $0 }),
                  fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            let isProject = state.extraProjects.contains(path)
                || (shown.contains(.codex) && trustedInCodex.contains(path))
                || (!protected.contains { path.hasPrefix($0) }
                    && markers.contains { fm.fileExists(atPath: (path as NSString).appendingPathComponent($0)) })
            let lastUsed = profiles.compactMap { $0.lastActive(path) }.max()
            result.append(KnownProject(path: path, lastUsed: lastUsed, isProject: isProject))
        }
        let sorted = result.sorted {
            switch ($0.lastUsed, $1.lastUsed) {
            // Two spellings of one folder share a date. The one with a client stays.
            case let (a?, b?) where a == b:
                let (first, second) = (state.projectClients[$0.path] != nil, state.projectClients[$1.path] != nil)
                return first == second ? $0.path < $1.path : first
            case let (a?, b?): return a > b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return $0.path.lowercased() < $1.path.lowercased()
            }
        }
        return uniqueFolders(sorted)
    }

    /// Saved folders that are gone, matched to where they were moved: a folder of the same
    /// name inside the old parent, one level down, or the folder above it. Only a single
    /// match counts, so a drive that's unplugged or a name used twice changes nothing.
    static func moves(_ paths: Paths, state: AppState) -> [String: String] {
        let fm = FileManager.default
        let saved = state.savedPaths
        // Being on the list isn't a choice of its own, so a folder added again by hand still gets its client.
        let owned = Set(state.projectClients.keys).union(state.projectLogins.keys).union(state.antigravityOff.keys)
        // Looking inside these can bring up a macOS permission prompt.
        let protected = ["Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures"]
        let protectedPaths = protected.map { paths.home.appendingPathComponent($0).path + "/" }
        func isFolder(_ path: String) -> Bool {
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        }
        var subfolders: [String: [String]] = [:]
        func children(of parent: String) -> [String] {
            if let known = subfolders[parent] { return known }
            let names = (try? fm.contentsOfDirectory(atPath: parent)) ?? []
            let found = names
                .filter { !$0.hasPrefix(".") && !(parent == paths.home.path && protected.contains($0)) }
                .map { (parent as NSString).appendingPathComponent($0) }
                .filter(isFolder)
            subfolders[parent] = found
            return found
        }

        var result: [String: String] = [:]
        for old in saved where !old.hasPrefix("/Volumes/") && !protectedPaths.contains(where: old.hasPrefix) && !isFolder(old) {
            let name = (old as NSString).lastPathComponent
            let parent = (old as NSString).deletingLastPathComponent
            guard !name.isEmpty, parent != "/", isFolder(parent) else { continue }
            let above = (parent as NSString).deletingLastPathComponent
            let candidates = children(of: parent).map { ($0 as NSString).appendingPathComponent(name) }
                + (above == "/" ? [] : [(above as NSString).appendingPathComponent(name)])
            // A folder with choices of its own is a project in its own right.
            let found = Set(candidates.filter { isFolder($0) && !owned.contains($0) })
            if found.count == 1, let new = found.first { result[old] = new }
        }
        // Two gone folders that point at one new folder can't both be it.
        let targets = Dictionary(grouping: result.values, by: { $0 }).filter { $0.value.count > 1 }.keys
        return result.filter { !targets.contains($0.value) }
    }

    /// On a case-insensitive disk `Acme` and `acme` are one folder that history
    /// lists twice. The same file number shows it. Sorted input means the recent one stays.
    private static func uniqueFolders(_ projects: [KnownProject]) -> [KnownProject] {
        var seen = Set<String>()
        return projects.filter { project in
            // Plain stat on purpose. FileManager's attributes also read extended
            // attributes, and that stalls on folders macOS protects, like Downloads.
            var info = stat()
            guard stat(project.path, &info) == 0 else { return true }
            return seen.insert("\(info.st_dev):\(info.st_ino)").inserted
        }
    }

    /// The known project a working directory belongs to: the deepest one containing it.
    /// The home folder never counts, or everything would land in it.
    static func owner(of cwd: String, among projects: [String]) -> String? {
        func deepest(_ cwd: String, _ shape: (String) -> String) -> String? {
            projects
                .filter { let path = shape($0); return cwd == path || cwd.hasPrefix(path.hasSuffix("/") ? path : path + "/") }
                .max { $0.count < $1.count }
        }
        // `cd synacor` gets into `Synacor` too, and the session then reports what was typed.
        return deepest(cwd) { $0 } ?? deepest(cwd.lowercased()) { $0.lowercased() }
    }
}

// MARK: - Loader

struct InventoryLoader {
    let paths: Paths
    let state: AppState

    /// URLs for connectors never seen by discovery but named in older settings.
    private static let knownConnectorUrls: [String: String] = [
        "Gmail": "https://gmailmcp.googleapis.com/mcp/v1",
        "Google Calendar": "https://calendarmcp.googleapis.com/mcp/v1",
        "Google Drive": "https://drivemcp.googleapis.com/mcp/v1",
        "Slack": "https://mcp.slack.com/mcp",
        "Miro": "https://mcp.miro.com",
        "Figma": "https://mcp.figma.com/mcp",
    ]

    /// Projects whose settings are read per reload, so a huge history can't slow the panel.
    private static let projectScanLimit = 200

    /// Reads with the Claude login the project was last opened with, since each login
    /// folder has servers and connectors of its own.
    private func resolved(_ scope: Scope) -> InventoryLoader {
        guard paths.profile == nil, let project = scope.projectPath else { return self }
        return InventoryLoader(paths: paths.forProject(project), state: state)
    }

    func claudeSettings(scope: Scope) throws -> ClaudeSettings {
        try resolved(scope).readClaudeSettings(scope: scope)
    }

    private func readClaudeSettings(scope: Scope) throws -> ClaudeSettings {
        let user = try readJSONObject(paths.claudeSettings)
        guard let project = scope.projectPath else {
            return ClaudeSettings(user: user, shared: [:], local: [:], projectEntry: [:])
        }
        let claude = try readJSONObject(paths.claudeJson)
        let entry = (claude["projects"] as? [String: [String: Any]])?[project] ?? [:]
        return ClaudeSettings(
            user: user,
            shared: isHome(project) ? [:] : ((try? readJSONObject(paths.claudeShared(project))) ?? [:]),
            local: (try? readJSONObject(paths.claudeLocal(project))) ?? [:],
            projectEntry: entry
        )
    }

    private func isHome(_ project: String) -> Bool {
        canonicalPath(project) == canonicalPath(paths.home.path)
    }

    /// `counts` adds which projects make their own choice, which reads every project.
    func load(scope: Scope, counts: Bool = true) throws -> Inventory {
        try resolved(scope).read(scope: scope, counts: counts)
    }

    private func read(scope: Scope, counts: Bool) throws -> Inventory {
        let settings = try readClaudeSettings(scope: scope)
        var skillsByKey: [String: [PluginSkillInfo]] = [:]
        let showsClaude = state.manages(.claude, paths: paths)
        // Hidden tools are read too, for their numbers. A broken file in one shouldn't
        // stop the panel when that tool isn't even showing.
        var collected: [String: [PluginSkillInfo]] = [:]
        let claude = showsClaude
            ? try claudeControls(scope: scope, settings: settings, pluginSkills: &collected)
            : (try? claudeControls(scope: scope, settings: settings, pluginSkills: &collected)) ?? []
        if showsClaude { skillsByKey = collected }
        let available = { (harness: Harness) in
            state.manages(harness, paths: paths) || state.isInstalled(harness, paths: paths)
        }
        let byHarness: [Harness: [Control]] = [
            .claude: claude,
            .codex: available(.codex) ? codexControls(scope: scope) : [],
            .antigravity: available(.antigravity) ? antigravityControls(scope: scope) : [],
            .cursor: available(.cursor) ? cursorControls(scope: scope) : [],
        ]
        let controls = Harness.allCases
            .filter { state.manages($0, paths: paths) }
            .flatMap { byHarness[$0] ?? [] }
        let skills = loadSkills(scope: scope, settings: settings, counts: counts)

        // Built-in servers are rows of their own, never part of another service.
        let grouped = controls.filter { if case .claudeBuiltin = $0.target { return false } else { return true } }
        var services = Self.group(grouped, pluginSkills: skillsByKey)
        services = addMissingHarnesses(services, scope: scope)
        if scope == .allProjects && counts { fillProjectCounts(&services) }

        var inventory = Inventory()
        inventory.services = services
        inventory.skills = skills
        for (harness, list) in byHarness where available(harness) {
            var all = list
            if harness == .codex || harness == .antigravity, scope != .allProjects {
                all += addable(harness, claude: claude, existing: list, scope: scope)
            }
            inventory.items[harness] = ToolItem.make(from: all, harness: harness, state: state, project: scope.projectPath)
        }
        for (harness, list) in byHarness {
            inventory.toolCounts[harness] = ToolCounts(controls: list, skills: harness == .claude ? skills.count : 0)
        }
        let overrides = settings.user["skillOverrides"] as? [String: Any] ?? [:]
        inventory.deadOverrideKeys = showsClaude ? overrides.keys.filter { $0.contains(":") }.sorted() : []
        inventory.needsMigration = showsClaude && !settings.hasUserAllowlist
        return inventory
    }

    // MARK: Claude Code

    private struct ClaudeSource {
        let name: String
        let definition: ServerDefinition
        let label: String
        let kind: String
        var plugin: (id: String, name: String)?
        var isConnector = false
        var sourceKind: ServerSource.Kind = .fixed
        var status: String?
        /// Known from history, but not on the account's current list.
        var notConnected = false
    }

    struct InstalledPluginInfo {
        let id: String
        let name: String
        let installPath: URL
    }

    /// Server name → status, for the login folder being read.
    private var statuses: [String: String] {
        guard let profile = paths.profile else { return state.connectorStatus }
        return state.profileStatus[profile.id] ?? [:]
    }

    func installedPlugins(allLogins: Bool = false) -> [InstalledPluginInfo] {
        let map = (try? readJSONObject(paths.installedPlugins))?["plugins"] as? [String: [[String: Any]]] ?? [:]
        let installed = map.compactMap { id, entries -> InstalledPluginInfo? in
            // Loadout's own add-on isn't something to switch off from its own list.
            guard let entry = entries.first, id != ReloadAddon.pluginID else { return nil }
            let name = String(id.split(separator: "@", maxSplits: 1).first ?? Substring(id))
            return InstalledPluginInfo(
                id: id, name: name,
                installPath: URL(fileURLWithPath: entry["installPath"] as? String ?? "")
            )
        }
        return (installed + syncedPlugins(allLogins: allLogins)).sorted { $0.id < $1.id }
    }

    /// Plugins added on claude.ai. Claude Code copies them to `synced/<org>_<account>/<name>`
    /// and loads the signed-in account's, but never lists them in `installed_plugins.json`.
    private func syncedPlugins(allLogins: Bool) -> [InstalledPluginInfo] {
        let fm = FileManager.default
        var found: [String: InstalledPluginInfo] = [:]
        for login in allLogins ? paths.allProfilePaths : [paths] {
            guard let account = (try? readJSONObject(login.claudeJson))?["oauthAccount"] as? [String: Any],
                  let org = account["organizationUuid"] as? String,
                  let user = account["accountUuid"] as? String else { continue }
            let folder = paths.syncedPlugins.appendingPathComponent("\(org)_\(user)")
            for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
                let path = folder.appendingPathComponent(name)
                guard fm.fileExists(atPath: path.appendingPathComponent(".claude-plugin/plugin.json").path) else { continue }
                let id = "\(name)@synced"
                found[id] = InstalledPluginInfo(id: id, name: name, installPath: path)
            }
        }
        return Array(found.values)
    }

    /// A plugin's `.mcp.json` is either `{mcpServers: {…}}` or the servers directly.
    func pluginServers(_ plugin: InstalledPluginInfo) -> [String: ServerDefinition] {
        let json = (try? readJSONObject(plugin.installPath.appendingPathComponent(".mcp.json"))) ?? [:]
        var servers = json["mcpServers"] as? [String: [String: Any]]
            ?? json.compactMapValues { $0 as? [String: Any] }
        // The manifest can hold them too.
        for (name, raw) in pluginManifest(plugin)["mcpServers"] as? [String: [String: Any]] ?? [:] { servers[name] = raw }
        return servers.mapValues { raw in
            var definition = ServerDefinition(json: raw)
            let root = "${CLAUDE_PLUGIN_ROOT}"
            definition.command = definition.command?.replacingOccurrences(of: root, with: plugin.installPath.path)
            definition.args = definition.args.map { $0.replacingOccurrences(of: root, with: plugin.installPath.path) }
            return definition
        }
    }

    private func pluginManifest(_ plugin: InstalledPluginInfo) -> [String: Any] {
        (try? readJSONObject(plugin.installPath.appendingPathComponent(".claude-plugin/plugin.json"))) ?? [:]
    }

    private func connectorSources() -> [ClaudeSource] {
        var names = Set(state.connectors.keys)
        let claude = (try? readJSONObject(paths.claudeJson)) ?? [:]
        for name in claude["claudeAiMcpEverConnected"] as? [String] ?? [] { names.insert(name) }
        if let settings = try? readJSONObject(paths.claudeSettings) {
            for entry in settings["deniedMcpServers"] as? [[String: Any]] ?? [] {
                if let name = entry["serverName"] as? String, name.hasPrefix("claude.ai ") { names.insert(name) }
            }
        }
        for project in claude["projects"] as? [String: [String: Any]] ?? [:] {
            for name in project.value["disabledMcpServers"] as? [String] ?? [] where name.hasPrefix("claude.ai ") {
                names.insert(name)
            }
        }
        return names.filter { $0.hasPrefix("claude.ai ") }.sorted().map { name in
            let short = String(name.dropFirst("claude.ai ".count))
            let url = state.connectors[name] ?? Self.knownConnectorUrls[short]
            // Discovery gives every live connector a status and a URL. With no status
            // after a discovery, or no URL ever, it can't be running.
            let discovered = statuses.keys.contains { $0.hasPrefix("claude.ai ") }
            let live = statuses[name] != nil
            let notConnected = url == nil || (discovered && !live)
            return ClaudeSource(
                name: name,
                definition: ServerDefinition(url: url, portable: false),
                label: "claude.ai connector",
                kind: "claude.ai",
                isConnector: true,
                sourceKind: .connector,
                status: notConnected ? "Not connected" : statuses[name],
                notConnected: notConnected
            )
        }
    }

    private func standaloneSources(scope: Scope, claude: [String: Any]) -> [ClaudeSource] {
        var sources: [ClaudeSource] = []
        func add(_ servers: Any?, label: String) {
            for (name, raw) in (servers as? [String: [String: Any]] ?? [:]).sorted(by: { $0.key < $1.key }) {
                let definition = ServerDefinition(json: raw)
                let local = definition.host.map(isLocal) ?? true
                sources.append(ClaudeSource(
                    name: name, definition: definition, label: label, kind: "MCP",
                    sourceKind: definition.signsIn && (!local || state.loginLabels[name] != nil) ? .account : .fixed,
                    status: statuses[name]
                ))
            }
        }
        add(claude["mcpServers"], label: "Your MCP server")
        guard let project = scope.projectPath else { return sources }
        let entry = (claude["projects"] as? [String: [String: Any]])?[project] ?? [:]
        add(entry["mcpServers"], label: "Added to this project")
        if let json = try? readJSONObject(paths.projectMcp(project)) {
            add(json["mcpServers"], label: "This repo's .mcp.json")
        }
        return sources
    }

    private static func allowRule(for source: ClaudeSource) -> ClaudeRule? {
        if let url = source.definition.url { return .url(ClaudeRule.urlPattern(url)) }
        if source.isConnector { return nil }
        if source.plugin != nil, let command = source.definition.commandLine { return .command(command) }
        return .name(source.name)
    }

    /// Sources sharing an allow rule are one server to Claude Code: the rule hits them all.
    private func serverRefs(from sources: [ClaudeSource]) -> [(ref: ClaudeServerRef, sources: [ClaudeSource])] {
        var order: [String] = []
        var grouped: [String: (ref: ClaudeServerRef, sources: [ClaudeSource])] = [:]
        for source in sources {
            let rule = Self.allowRule(for: source)
            let key: String
            switch rule {
            case .url(let value)?: key = "url:\(value)"
            case .command(let value)?: key = "cmd:\(value.joined(separator: " "))"
            case .name(let value)?: key = "name:\(value)"
            case nil: key = "name:\(source.name)"
            }
            let displayName = source.plugin.map { "plugin:\($0.name):\(source.name)" } ?? source.name
            var entry = grouped[key] ?? {
                order.append(key)
                let denyRule: ClaudeRule = rule ?? .name(source.name)
                return (ClaudeServerRef(
                    names: [], urls: [], command: source.definition.commandLine,
                    allowableNames: [], allowRule: rule, denyRule: denyRule
                ), [])
            }()
            entry.ref.names.insert(displayName)
            if let url = source.definition.url { entry.ref.urls.insert(url) }
            if !source.isConnector && source.plugin == nil {
                entry.ref.allowableNames.insert(source.name)
                entry.ref.hasStandaloneSource = true
            }
            if source.isConnector { entry.ref.hasStandaloneSource = true }
            if let plugin = source.plugin { entry.ref.ownerPlugins.insert(plugin.id) }
            entry.sources.append(source)
            grouped[key] = entry
        }
        return order.compactMap { grouped[$0] }
    }

    private func claudeControls(
        scope: Scope,
        settings: ClaudeSettings,
        pluginSkills: inout [String: [PluginSkillInfo]]
    ) throws -> [Control] {
        let claude = try readJSONObject(paths.claudeJson)
        var controls: [Control] = []
        var sources = standaloneSources(scope: scope, claude: claude) + connectorSources()

        // The global switch covers every login, so the global list shows every login's.
        for plugin in installedPlugins(allLogins: scope == .allProjects) {
            let enabled = settings.pluginEnabled(plugin.id)
            let skills = skillFolders(in: plugin.installPath.appendingPathComponent("skills")).map { folder -> PluginSkillInfo in
                let front = SkillFrontmatter(file: folder.appendingPathComponent("SKILL.md"))
                return PluginSkillInfo(
                    key: "\(plugin.name):\(folder.lastPathComponent)",
                    name: folder.lastPathComponent,
                    tokens: front.disablesModelInvocation ? 0 : front.tokens,
                    enabled: enabled
                )
            }.sorted { $0.name < $1.name }
            pluginSkills[normalize(plugin.name)] = skills

            let noun = skills.count == 1 ? "skill" : "skills"
            controls.append(Control(
                id: "claude.plugin.\(plugin.id)",
                harness: .claude,
                label: skills.isEmpty ? "Plugin" : "Plugin, \(skills.count) \(noun)",
                target: .claudePlugin(plugin.id),
                on: enabled,
                setUp: true,
                setHere: scope != .allProjects && settings.pluginSetLocally(plugin.id),
                lock: nil,
                groupKeys: ["name:\(normalize(plugin.name))"],
                kind: "Plugin",
                detail: pluginManifest(plugin)["description"] as? String
            ))
            for (name, definition) in pluginServers(plugin).sorted(by: { $0.key < $1.key }) {
                sources.append(ClaudeSource(
                    name: name,
                    definition: definition,
                    label: "From the plugin",
                    kind: "MCP",
                    plugin: (plugin.id, plugin.name),
                    sourceKind: .plugin
                ))
            }
        }

        for (ref, group) in serverRefs(from: sources) {
            let labels = uniqued(group.map(\.label))
            let primary = group.first { !$0.isConnector } ?? group[0]
            var keys = Set<String>()
            for source in group {
                if let plugin = source.plugin {
                    keys.insert("name:\(normalize(plugin.name))")
                } else {
                    keys.insert("name:\(normalize(source.name))")
                }
                if let host = source.definition.host, !isLocal(host) { keys.insert("host:\(host)") }
            }
            // An entry can only connect when its plugin is on and its connector exists.
            var usable = Set<String>()
            for source in group where !source.notConnected {
                if let plugin = source.plugin {
                    if settings.pluginEnabled(plugin.id) { usable.insert("plugin:\(plugin.name):\(source.name)") }
                } else {
                    usable.insert(source.name)
                }
            }
            let live = settings.liveNames(ref).intersection(usable)
            let notConnected = group.allSatisfy(\.notConnected)
            let setHere: Bool
            if scope == .allProjects {
                setHere = false
            } else {
                setHere = settings.blockedHere(ref) || settings.allowedHere(ref) || settings.slashDisabledHere(ref)
            }
            controls.append(Control(
                id: "claude.server.\(group[0].name).\(ref.denyRule)",
                harness: .claude,
                label: labels.joined(separator: ", "),
                target: .claudeServer(ref),
                on: !live.isEmpty,
                setUp: true,
                setHere: setHere,
                lock: notConnected
                    ? ControlLock(reason: "Not connected on claude.ai right now. Connect it there first.")
                    : claudeLock(ref, scope: scope, settings: settings),
                status: group.filter { !$0.notConnected }.compactMap(\.status).first ?? (notConnected ? "Not connected" : nil),
                groupKeys: keys,
                definition: primary.definition,
                kind: group.contains(where: { $0.kind == "MCP" }) ? "MCP" : group[0].kind,
                sources: group.filter { !$0.notConnected }.map { source in
                    ServerSource(
                        name: source.plugin.map { "plugin:\($0.name):\(source.name)" } ?? source.name,
                        kind: source.sourceKind, status: source.status
                    )
                },
                liveNames: live
            ))
        }
        return controls + builtinControls(scope: scope, settings: settings, claude: claude)
    }

    private func builtinControls(scope: Scope, settings: ClaudeSettings, claude: [String: Any]) -> [Control] {
        func denies(_ file: [String: Any], _ builtin: ClaudeBuiltin) -> Bool {
            (file["deniedMcpServers"] as? [Any] ?? []).contains { ($0 as? [String: Any])?["serverName"] as? String == builtin.rawValue }
        }
        func blocked(_ builtin: ClaudeBuiltin) -> ControlLock? {
            if denies(settings.shared, builtin) {
                return ControlLock(reason: "Blocked by this repo’s .claude/settings.json. Edit that file to change it.")
            }
            if denies(settings.user, builtin) {
                return ControlLock(reason: "Blocked in every project by deniedMcpServers in ~/.claude/settings.json. Remove it there first.")
            }
            return nil
        }
        let project = scope.projectPath
        let entry = project.flatMap { (claude["projects"] as? [String: [String: Any]])?[$0] } ?? [:]

        let computer = ClaudeBuiltin.computerUse
        let enabled = (entry["enabledMcpServers"] as? [String] ?? []).contains(computer.rawValue)
        let disabled = (entry["disabledMcpServers"] as? [String] ?? []).contains(computer.rawValue)
        // `/mcp disable computer-use` writes this, and it wins over every project.
        let offEverywhere = (claude[ClaudeBuiltin.computerUseChoicesKey] as? [String: Any] ?? [:]).values.contains { $0 as? String == "off" }
        let computerLock = blocked(computer) ?? (offEverywhere
            ? ControlLock(reason: "Turned off in every project from /mcp in Claude Code. To allow it again, run /mcp there, choose computer-use, then Enable.")
            : project == nil
            ? ControlLock(reason: "Claude Code turns this on one project at a time. Open a project to turn it on there.")
            : nil)

        let chrome = ClaudeBuiltin.chrome
        // Global sets every Claude login, so it's on there only when it's on in all of them.
        let everywhere = project == nil
            ? paths.allProfilePaths.allSatisfy { ((try? readJSONObject($0.claudeJson))?[ClaudeBuiltin.chromeDefaultKey] as? Bool) == true }
            : claude[ClaudeBuiltin.chromeDefaultKey] as? Bool ?? false
        let chromeLock = blocked(chrome) ?? (project != nil && !everywhere
            ? ControlLock(reason: "Off in every project. Turn it on in Global first: a project can turn it off, but not on.")
            : nil)
        let hasExtension = claude["cachedChromeExtensionInstalled"] as? Bool

        return [
            Control(
                id: "claude.builtin.\(computer.rawValue)", harness: .claude, label: "Built into Claude Code",
                target: .claudeBuiltin(computer),
                on: project != nil && enabled && !disabled && !offEverywhere && !denies(settings.local, computer) && blocked(computer) == nil,
                setUp: true, setHere: project != nil && (enabled || denies(settings.local, computer)),
                lock: computerLock, groupKeys: ["name:\(computer.rawValue)"], kind: "Built-in",
                detail: "Lets Claude see the screen and use apps on this Mac."
            ),
            Control(
                id: "claude.builtin.\(chrome.rawValue)", harness: .claude, label: "Built into Claude Code",
                target: .claudeBuiltin(chrome),
                on: everywhere && !denies(settings.local, chrome) && blocked(chrome) == nil,
                setUp: true, setHere: project != nil && denies(settings.local, chrome),
                lock: chromeLock, groupKeys: ["name:\(chrome.rawValue)"], kind: "Built-in",
                detail: hasExtension == false ? "Needs the Claude extension in Chrome." : "Lets Claude use Chrome, signed in as you."
            ),
        ]
    }

    private func claudeLock(_ ref: ClaudeServerRef, scope: Scope, settings: ClaudeSettings) -> ControlLock? {
        if settings.deniedByShared(ref) {
            return ControlLock(reason: "Blocked by this repo's .claude/settings.json. Edit that file to change it.")
        }
        if scope != .allProjects && settings.deniedByUser(ref) {
            return ControlLock(
                reason: "Blocked in every project by your global list, and a project can't undo that. Switch to per-project control first.",
                fix: .switchToPerProject
            )
        }
        return nil
    }

    // MARK: Codex

    private func codexDefinition(_ doc: TOMLDocument, name: String) -> ServerDefinition? {
        let path = ["mcp_servers", name]
        guard doc.section(path) != nil else { return nil }
        let url = doc.string(path, "url")
        let command = doc.string(path, "command")
        guard url != nil || command != nil else { return nil }
        let args = doc.stringArray(path, "args") ?? []
        let hasSecrets = doc.section(path + ["env"]) != nil || doc.section(path + ["http_headers"]) != nil
            || doc.raw(path, "env") != nil || doc.raw(path, "http_headers") != nil
            || doc.raw(path, "bearer_token_env_var") != nil
        return ServerDefinition(
            url: url, command: command, args: args,
            portable: !hasSecrets && ServerDefinition.argsArePortable(args, url: url)
        )
    }

    private func codexLock(scope: Scope, global: TOMLDocument) -> ControlLock? {
        guard let path = scope.projectPath, global.string(["projects", path], "trust_level") != "trusted" else { return nil }
        return ControlLock(reason: "Codex ignores this project's settings until you trust the folder.", fix: .trustCodex)
    }

    private func codexControls(scope: Scope) -> [Control] {
        let global = TOMLDocument((try? String(contentsOf: paths.codexConfig, encoding: .utf8)) ?? "")
        let project = scope.projectPath.map {
            TOMLDocument((try? String(contentsOf: paths.codexProject($0), encoding: .utf8)) ?? "")
        }
        let lock = codexLock(scope: scope, global: global)

        func enabled(_ path: [String]) -> Bool {
            project?.bool(path, "enabled") ?? global.bool(path, "enabled") ?? true
        }
        func setHere(_ path: [String]) -> Bool {
            project?.bool(path, "enabled") != nil
        }

        var controls: [Control] = []
        var names = global.children(of: "mcp_servers")
        for name in project?.children(of: "mcp_servers") ?? [] where !names.contains(name) { names.append(name) }
        for name in names {
            let path = ["mcp_servers", name]
            let globalDefinition = codexDefinition(global, name: name)
            let definition = project.flatMap { codexDefinition($0, name: name) } ?? globalDefinition
            var keys: Set<String> = ["name:\(normalize(name))"]
            if let host = definition?.host, !isLocal(host) { keys.insert("host:\(host)") }
            controls.append(Control(
                id: "codex.server.\(name)",
                harness: .codex,
                label: "MCP server",
                target: .codexServer(name: name, definition: definition, definedGlobally: globalDefinition != nil),
                on: enabled(path),
                setUp: true,
                setHere: setHere(path),
                lock: lock,
                groupKeys: keys,
                definition: definition
            ))
        }
        for id in global.children(of: "plugins") {
            let name = String(id.split(separator: "@", maxSplits: 1).first ?? Substring(id))
            let path = ["plugins", id]
            controls.append(Control(
                id: "codex.plugin.\(id)",
                harness: .codex,
                label: "Plugin",
                target: .codexPlugin(id),
                on: enabled(path),
                setUp: true,
                setHere: setHere(path),
                lock: lock,
                groupKeys: ["name:\(normalize(name))"],
                kind: "Plugin"
            ))
        }
        for id in global.children(of: "apps") where id != "_default" {
            let path = ["apps", id]
            let short = id.replacingOccurrences(of: "connector_", with: "").prefix(8)
            controls.append(Control(
                id: "codex.app.\(id)",
                harness: .codex,
                label: "ChatGPT connector",
                target: .codexApp(id),
                on: enabled(path),
                setUp: true,
                setHere: setHere(path),
                lock: lock,
                groupKeys: ["name:codex connector \(short)"],
                kind: "Connector"
            ))
        }
        return controls
    }

    // MARK: Antigravity

    private func antigravityControls(scope: Scope) -> [Control] {
        let global = (try? readJSONObject(paths.antigravityConfig))?["mcpServers"] as? [String: [String: Any]] ?? [:]
        var controls: [Control] = []
        func keys(_ name: String, _ definition: ServerDefinition) -> Set<String> {
            var result: Set<String> = ["name:\(normalize(name))"]
            if let host = definition.host, !isLocal(host) { result.insert("host:\(host)") }
            return result
        }

        guard let project = scope.projectPath else {
            for (name, raw) in global.sorted(by: { $0.key < $1.key }) {
                let definition = ServerDefinition(json: raw)
                controls.append(Control(
                    id: "antigravity.server.\(name)",
                    harness: .antigravity,
                    label: "MCP server",
                    target: .antigravityServer(name: name, definition: definition, definedGlobally: true),
                    on: raw["disabled"] as? Bool != true,
                    setUp: true,
                    setHere: false,
                    lock: nil,
                    groupKeys: keys(name, definition),
                    definition: definition
                ))
            }
            return controls
        }

        let workspace = (try? readJSONObject(paths.antigravityWorkspace(project)))?["mcpServers"] as? [String: [String: Any]] ?? [:]
        let parked = state.antigravityOff[project] ?? [:]
        for name in Set(global.keys).union(workspace.keys).union(parked.keys).sorted() {
            let raw = workspace[name] ?? global[name]
            let definition = raw.map { ServerDefinition(json: $0) } ?? parked[name]?.definition ?? ServerDefinition()
            var lock: ControlLock?
            if let entry = global[name], workspace[name] == nil, entry["disabled"] as? Bool != true {
                lock = ControlLock(reason: "On in every project from Antigravity's global config, and it has no working per-project off. Turn it off under All projects.")
            } else if workspace[name] != nil && !definition.portable {
                lock = ControlLock(reason: "Holds private settings. Edit .agents/mcp_config.json by hand.")
            }
            controls.append(Control(
                id: "antigravity.server.\(name)",
                harness: .antigravity,
                label: "MCP server",
                target: .antigravityServer(name: name, definition: definition, definedGlobally: global[name] != nil),
                on: workspace[name] != nil || (global[name].map { $0["disabled"] as? Bool != true } ?? false),
                setUp: true,
                setHere: workspace[name] != nil || parked[name] != nil,
                lock: lock,
                groupKeys: keys(name, definition),
                definition: definition
            ))
        }
        return controls
    }

    // MARK: Cursor

    private func cursorControls(scope: Scope) -> [Control] {
        var servers = (try? readJSONObject(paths.cursorConfig))?["mcpServers"] as? [String: [String: Any]] ?? [:]
        if let project = scope.projectPath,
           let own = (try? readJSONObject(paths.cursorProject(project)))?["mcpServers"] as? [String: [String: Any]] {
            servers.merge(own) { _, new in new }
        }
        return servers.sorted(by: { $0.key < $1.key }).map { name, raw in
            let definition = ServerDefinition(json: raw)
            var keys: Set<String> = ["name:\(normalize(name))"]
            if let host = definition.host, !isLocal(host) { keys.insert("host:\(host)") }
            return Control(
                id: "cursor.server.\(name)",
                harness: .cursor,
                label: "MCP server",
                target: .cursorServer(name),
                on: true,
                setUp: true,
                setHere: false,
                lock: ControlLock(reason: "Cursor keeps this in its own app state. Change it in Cursor Settings."),
                groupKeys: keys,
                definition: definition
            )
        }
    }

    // MARK: Grouping

    /// Merges controls that share a name or URL host into one service.
    static func group(_ controls: [Control], pluginSkills: [String: [PluginSkillInfo]]) -> [Service] {
        var parent = Array(controls.indices)
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x {
                parent[x] = parent[parent[x]]
                x = parent[x]
            }
            return x
        }
        // `figma-developer` joins `figma`, but only when a service called exactly `figma`
        // exists. So `google-drive` and `google-calendar` never merge on their own.
        let exactNames = Set(controls.flatMap(\.groupKeys).filter { $0.hasPrefix("name:") })
        func keys(_ control: Control) -> Set<String> {
            var keys = control.groupKeys
            for key in control.groupKeys where key.hasPrefix("name:") {
                let token = key.dropFirst(5).prefix { $0 != "-" && $0 != "_" && $0 != " " }
                if exactNames.contains("name:\(token)") { keys.insert("name:\(token)") }
            }
            return keys
        }
        var firstWithKey: [String: Int] = [:]
        for (index, control) in controls.enumerated() {
            for key in keys(control) {
                if let other = firstWithKey[key] {
                    parent[find(index)] = find(other)
                } else {
                    firstWithKey[key] = index
                }
            }
        }
        var groups: [Int: [Control]] = [:]
        for index in controls.indices { groups[find(index), default: []].append(controls[index]) }

        return groups.values.map { members -> Service in
            let name = displayName(for: members)
            var skills: [PluginSkillInfo] = []
            for key in Set(members.flatMap(\.groupKeys)) where key.hasPrefix("name:") {
                skills += pluginSkills[String(key.dropFirst(5))] ?? []
            }
            let ordered = members.sorted {
                let a = Harness.allCases.firstIndex(of: $0.harness) ?? 0
                let b = Harness.allCases.firstIndex(of: $1.harness) ?? 0
                if a != b { return a < b }
                return kindRank($0.kind) < kindRank($1.kind)
            }
            return Service(
                id: name.lowercased(),
                name: name,
                controls: ordered,
                pluginSkills: skills.sorted { $0.name < $1.name }
            )
        }
        .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private static func kindRank(_ kind: String) -> Int {
        ["Plugin", "MCP", "claude.ai", "Connector"].firstIndex(of: kind) ?? 9
    }

    /// A connector's display name is the nicest we have. Otherwise tidy a config name.
    private static func displayName(for members: [Control]) -> String {
        for member in members {
            if case .claudeServer(let ref) = member.target,
               let connector = ref.names.sorted().first(where: { $0.hasPrefix("claude.ai ") }) {
                return String(connector.dropFirst("claude.ai ".count))
            }
        }
        let names = members.flatMap(\.groupKeys).filter { $0.hasPrefix("name:") }.map { String($0.dropFirst(5)) }
            .sorted { ($0.count, $0) < ($1.count, $1) }
        return titleCase(names.first ?? "Unknown")
    }


    /// In a project, offers to add a service to a tool that doesn't have it, when a
    /// definition exists that's safe to copy.
    private func addMissingHarnesses(_ services: [Service], scope: Scope) -> [Service] {
        guard scope != .allProjects else { return services }
        let codexConfig = TOMLDocument((try? String(contentsOf: paths.codexConfig, encoding: .utf8)) ?? "")
        let trustLock = codexLock(scope: scope, global: codexConfig)
        return services.map { service in
            guard let definition = service.active.compactMap(\.definition).first(where: { $0.portable && ($0.url != nil || $0.command != nil) })
            else { return service }
            var service = service
            let serverName = service.id.replacingOccurrences(of: " ", with: "-")
            for harness in [Harness.codex, .antigravity] where state.manages(harness, paths: paths) {
                guard !service.controls.contains(where: {
                    if $0.harness != harness { return false }
                    if case .codexServer = $0.target { return true }
                    if case .antigravityServer = $0.target { return true }
                    return false
                }) else { continue }
                let target: ControlTarget = harness == .codex
                    ? .codexServer(name: serverName, definition: definition, definedGlobally: false)
                    : .antigravityServer(name: serverName, definition: definition, definedGlobally: false)
                service.controls.append(Control(
                    id: "\(harness.rawValue).add.\(serverName)",
                    harness: harness,
                    label: "Not set up",
                    target: target,
                    on: false,
                    setUp: false,
                    setHere: false,
                    lock: harness == .codex ? trustLock : nil,
                    definition: definition
                ))
            }
            return service
        }
    }

    /// Claude servers another tool could have too. Turning one on adds it to the project.
    private func addable(_ harness: Harness, claude: [Control], existing: [Control], scope: Scope) -> [Control] {
        let codexConfig = TOMLDocument((try? String(contentsOf: paths.codexConfig, encoding: .utf8)) ?? "")
        let lock = harness == .codex ? codexLock(scope: scope, global: codexConfig) : nil
        let taken = Set(existing.filter { $0.kind != "Plugin" }.flatMap(\.groupKeys))
        return claude.compactMap { control in
            guard case .claudeServer(let ref) = control.target, ref.hasStandaloneSource, control.kind == "MCP",
                  let definition = control.definition, definition.portable,
                  definition.url != nil || definition.command != nil,
                  taken.isDisjoint(with: control.groupKeys),
                  let name = ref.allowableNames.sorted(by: { ($0.count, $0) < ($1.count, $1) }).first else { return nil }
            return Control(
                id: "\(harness.rawValue).add.\(name)",
                harness: harness,
                label: "Not set up",
                target: harness == .codex
                    ? .codexServer(name: name, definition: definition, definedGlobally: false)
                    : .antigravityServer(name: name, definition: definition, definedGlobally: false),
                on: false,
                setUp: false,
                setHere: false,
                lock: lock,
                groupKeys: ["name:\(normalize(name))"],
                definition: definition
            )
        }
    }

    // MARK: Project counts

    private func fillProjectCounts(_ services: inout [Service]) {
        guard let claude = try? readJSONObject(paths.claudeJson),
              let projects = claude["projects"] as? [String: [String: Any]] else { return }
        let user = (try? readJSONObject(paths.claudeSettings)) ?? [:]
        let known = projects.sorted { $0.key < $1.key }.prefix(Self.projectScanLimit)
        let scanned: [(folder: String, settings: ClaudeSettings)] = known.compactMap { path, entry in
            let local = isHome(path) ? [:] : ((try? readJSONObject(paths.claudeLocal(path))) ?? [:])
            let shared = isHome(path) ? [:] : ((try? readJSONObject(paths.claudeShared(path))) ?? [:])
            let disabled = entry["disabledMcpServers"] as? [String] ?? []
            guard !local.isEmpty || !shared.isEmpty || !disabled.isEmpty else { return nil }
            return (
                (path as NSString).lastPathComponent,
                ClaudeSettings(user: user, shared: shared, local: local, projectEntry: entry)
            )
        }
        for index in services.indices {
            var folders: [String] = []
            for project in scanned {
                let matched = services[index].controls.contains { control in
                    switch control.target {
                    case .claudePlugin(let id):
                        return project.settings.pluginSetHere(id)
                    case .claudeServer(let ref):
                        return project.settings.deniedHere(ref) || project.settings.deniedByShared(ref)
                            || project.settings.allowedHere(ref) || project.settings.slashDisabledHere(ref)
                    default:
                        return false
                    }
                }
                if matched { folders.append(project.folder) }
            }
            services[index].setInProjects = folders
        }
    }

    // MARK: Skills

    private func overrides(_ file: [String: Any]) -> [String: SkillOverride] {
        (file["skillOverrides"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? String).flatMap(SkillOverride.init) }
    }

    /// Resolves local > project > user. A skill that opts out of model use stays Manual
    /// unless it's off.
    static func effective(stored: SkillOverride, lock: SkillLock?) -> SkillOverride {
        guard lock == .author else { return stored }
        return stored == .off ? .off : .userInvocableOnly
    }

    private func loadSkills(scope: Scope, settings: ClaudeSettings, counts: Bool) -> [SkillItem] {
        let user = overrides(settings.user)
        let shared = overrides(settings.shared)
        let local = overrides(settings.local)
        var folders: [(URL, SkillSource)] = skillFolders(in: paths.userSkills).map { ($0, .user) }
        if let project = scope.projectPath {
            folders += skillFolders(in: paths.projectSkills(project)).map { ($0, .project) }
        }

        var items = folders.map { folder, source -> SkillItem in
            let key = folder.lastPathComponent
            let front = SkillFrontmatter(file: folder.appendingPathComponent("SKILL.md"))
            let lock: SkillLock? = front.disablesModelInvocation ? .author : nil
            let stored = local[key] ?? shared[key] ?? user[key] ?? .on
            return SkillItem(
                key: key,
                source: source,
                folder: folder,
                tokens: front.disablesModelInvocation ? 0 : front.tokens,
                lock: lock,
                state: Self.effective(stored: stored, lock: lock),
                setHere: local[key] != nil,
                detail: front.description
            )
        }
        .sorted { $0.key.lowercased() < $1.key.lowercased() }

        if scope == .allProjects && counts { fillSkillProjects(&items, user: user) }
        return items
    }

    private func fillSkillProjects(_ items: inout [SkillItem], user: [String: SkillOverride]) {
        guard let claude = try? readJSONObject(paths.claudeJson),
              let projects = claude["projects"] as? [String: Any] else { return }
        var result: [String: [ProjectOverride]] = [:]
        for path in projects.keys.sorted().prefix(Self.projectScanLimit) where !isHome(path) {
            let shared = overrides((try? readJSONObject(paths.claudeShared(path))) ?? [:])
            let local = overrides((try? readJSONObject(paths.claudeLocal(path))) ?? [:])
            guard !shared.isEmpty || !local.isEmpty else { continue }
            let folder = (path as NSString).lastPathComponent
            for item in items {
                guard let state = local[item.key] ?? shared[item.key],
                      state != (user[item.key] ?? .on) else { continue }
                result[item.key, default: []].append(ProjectOverride(project: folder, state: state))
            }
        }
        for index in items.indices { items[index].projects = result[items[index].key] ?? [] }
    }
}

// MARK: - Helpers

func titleCase(_ raw: String) -> String {
    let known = ["github": "GitHub", "lsp": "LSP", "ai": "AI", "api": "API", "pdf": "PDF", "ui": "UI", "repl": "REPL", "mcp": "MCP"]
    return raw.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
        .map { known[$0.lowercased()] ?? $0.prefix(1).uppercased() + $0.dropFirst() }
        .joined(separator: " ")
}

func normalize(_ name: String) -> String {
    var value = name.lowercased()
    if value.hasPrefix("claude.ai ") { value.removeFirst("claude.ai ".count) }
    value = value.trimmingCharacters(in: .whitespaces)
    for suffix in ["-mcp", "_mcp", " mcp"] where value.hasSuffix(suffix) {
        value.removeLast(suffix.count)
    }
    return value
}

func isLocal(_ host: String) -> Bool {
    host.hasPrefix("localhost") || host.hasPrefix("127.0.0.1") || host.hasPrefix("[::1]")
}

func uniqued<T: Hashable>(_ values: [T]) -> [T] {
    var seen = Set<T>()
    return values.filter { seen.insert($0).inserted }
}
