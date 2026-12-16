import Foundation

/// What a switch writes to: the default every project inherits, or one project.
enum Scope: Hashable {
    case allProjects
    case project(String)

    var projectPath: String? {
        if case .project(let path) = self { return path }
        return nil
    }
}

enum Harness: String, CaseIterable, Codable, Identifiable {
    case claude, codex, antigravity, cursor

    var id: String { rawValue }
    var label: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .cursor: return "Cursor"
        }
    }

    var shortLabel: String { self == .claude ? "Claude" : label }

    /// Files in a folder that say it's a project for this tool.
    var projectMarkers: [String] {
        switch self {
        case .claude: return [".claude", "CLAUDE.md", ".mcp.json"]
        case .codex: return [".codex", "AGENTS.md"]
        case .antigravity: return [".agents", "GEMINI.md"]
        case .cursor: return [".cursor", ".cursorrules"]
        }
    }
}

/// Every path Loadout reads or writes, rooted at a home folder so tests can use a fake one.
struct Paths {
    let home: URL
    /// The Claude login folder in use. Nil is the standard `~/.claude`.
    var profile: ClaudeProfile?

    private func at(_ relative: String) -> URL { home.appendingPathComponent(relative) }

    var claudeSettings: URL { at(".claude/settings.json") }
    var claudeJson: URL { profile?.json ?? at(".claude.json") }
    var installedPlugins: URL { at(".claude/plugins/installed_plugins.json") }
    var syncedPlugins: URL { at(".claude/plugins/synced") }
    var userSkills: URL { at(".claude/skills") }
    var claudeSessions: URL { profile?.configDir.appendingPathComponent("projects") ?? at(".claude/projects") }
    var openSessions: URL { profile?.configDir.appendingPathComponent("sessions") ?? at(".claude/sessions") }
    var codexDir: URL { at(".codex") }
    var codexConfig: URL { at(".codex/config.toml") }
    var antigravityDir: URL { at(".gemini/config") }
    var antigravityConfig: URL { at(".gemini/config/mcp_config.json") }
    var cursorDir: URL { at(".cursor") }
    var cursorConfig: URL { at(".cursor/mcp.json") }
    var appSupport: URL { at("Library/Application Support/Loadout") }
    var stateFile: URL { appSupport.appendingPathComponent("state.json") }
    var backups: URL { appSupport.appendingPathComponent("backups") }
    /// Discovery runs from here: in the home folder, `.claude/settings.json` would read
    /// as project settings too, and the user allow and deny lists would apply.
    var discoveryFolder: URL { appSupport.appendingPathComponent("discovery") }
    /// Debug fixtures can supply `claude mcp list` output instead of running the CLI.
    var discoveryFixture: URL { at("mcp-list.txt") }

    func folder(_ project: String) -> URL { URL(fileURLWithPath: project) }
    func claudeLocal(_ project: String) -> URL { folder(project).appendingPathComponent(".claude/settings.local.json") }
    func claudeShared(_ project: String) -> URL { folder(project).appendingPathComponent(".claude/settings.json") }
    func projectSkills(_ project: String) -> URL { folder(project).appendingPathComponent(".claude/skills") }
    func projectMcp(_ project: String) -> URL { folder(project).appendingPathComponent(".mcp.json") }
    func codexProject(_ project: String) -> URL { folder(project).appendingPathComponent(".codex/config.toml") }
    func antigravityWorkspace(_ project: String) -> URL { folder(project).appendingPathComponent(".agents/mcp_config.json") }
    func agentSkills(_ project: String) -> URL { folder(project).appendingPathComponent(".agents/skills") }
    func cursorProject(_ project: String) -> URL { folder(project).appendingPathComponent(".cursor/mcp.json") }
}

// MARK: - Server definitions

struct ServerDefinition: Hashable {
    var url: String?
    var command: String?
    var args: [String] = []
    /// False when copying it to another tool would spread a secret or break a path.
    var portable = true
    /// True when signing in happens in a browser, so there can be several logins.
    var signsIn = false

    var commandLine: [String]? { command.map { [$0] + args } }

    var summary: String {
        if let url { return url }
        return (commandLine ?? []).joined(separator: " ")
    }

    var host: String? {
        guard let url, let components = URLComponents(string: url), let host = components.host else { return nil }
        if let port = components.port { return "\(host):\(port)" }
        return host
    }

    /// Reads a server from any tool's JSON. Claude and Cursor use `url`, Antigravity `serverUrl`.
    init(json: [String: Any]) {
        url = json["url"] as? String ?? json["serverUrl"] as? String
        command = json["command"] as? String
        args = json["args"] as? [String] ?? []
        let hasEnv = !(json["env"] as? [String: Any] ?? [:]).isEmpty
        let hasHeaders = !(json["headers"] as? [String: Any] ?? [:]).isEmpty || json["headersHelper"] != nil
        portable = !hasEnv && !hasHeaders && Self.argsArePortable(args, url: url)
        signsIn = url != nil && !hasHeaders
    }

    init(url: String? = nil, command: String? = nil, args: [String] = [], portable: Bool = true) {
        self.url = url
        self.command = command
        self.args = args
        self.portable = portable
    }

    /// Plugin-relative paths break elsewhere, and a token in the arguments must not spread.
    static func argsArePortable(_ args: [String], url: String?) -> Bool {
        let joined = (args + [url ?? ""]).joined(separator: " ")
        if joined.contains("${") { return false }
        return joined.range(of: #"(?i)(token|secret|password|api[-_]?key)"#, options: .regularExpression) == nil
    }

    var antigravityJSON: [String: Any] {
        if let url { return ["serverUrl": url] }
        var json: [String: Any] = ["command": command ?? ""]
        if !args.isEmpty { json["args"] = args }
        return json
    }
}

// MARK: - Claude Code allow and deny rules

/// One entry in `allowedMcpServers` or `deniedMcpServers`.
enum ClaudeRule: Hashable {
    case url(String)
    case name(String)
    case command([String])

    var json: [String: Any] {
        switch self {
        case .url(let value): return ["serverUrl": value]
        case .name(let value): return ["serverName": value]
        case .command(let value): return ["serverCommand": value]
        }
    }

    /// `https://mcp.figma.com/*` covers every copy of a server, whichever source it came
    /// from, and also matches a URL with no path. The Anthropic host serves unrelated
    /// things, so it gets an exact match.
    static func urlPattern(_ url: String) -> String {
        guard let components = URLComponents(string: url),
              let scheme = components.scheme, let host = components.host,
              host != "api.anthropic.com" else { return url }
        let port = components.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)/*"
    }
}

/// One entry that can serve a server: each has its own login.
struct ServerSource: Hashable {
    enum Kind: Hashable {
        /// An MCP entry of the user's own that signs in through a browser.
        case account
        /// An entry that signs in with a token, a header or no login at all.
        case fixed
        /// Follows whichever Claude login the session was started with.
        case connector
        case plugin
    }

    let name: String
    let kind: Kind
    var status: String?
}

/// Everything known about one server as Claude Code sees it, across sources.
struct ClaudeServerRef: Hashable {
    /// Names as they appear in `/mcp` and in deny entries.
    var names: Set<String>
    var urls: Set<String>
    var command: [String]?
    /// True for sources a name-based allow entry works on. Testing showed it doesn't
    /// work for claude.ai connectors or plugin servers.
    var allowableNames: Set<String>
    var allowRule: ClaudeRule?
    var denyRule: ClaudeRule
    var ownerPlugins: Set<String> = []
    var hasStandaloneSource = false

    /// Stays the same whichever entries exist, so a client can point at a service.
    var key: String {
        switch denyRule {
        case .url(let value): return "url:\(value)"
        case .command(let value): return "cmd:\(value.joined(separator: " "))"
        case .name(let value): return "name:\(value)"
        }
    }
}

enum ClaudeRules {
    /// `*` is the only wildcard.
    static func glob(_ pattern: String, matches value: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
        return value.range(of: "^\(escaped)$", options: .regularExpression) != nil
    }

    /// `https://mcp.miro.com/*` also covers the bare `https://mcp.miro.com`.
    static func url(_ pattern: String, covers url: String) -> Bool {
        if glob(pattern, matches: url) { return true }
        return URLComponents(string: url)?.path.isEmpty == true && glob(pattern, matches: url + "/")
    }

    static func entry(_ entry: [String: Any], matches ref: ClaudeServerRef, forAllow: Bool) -> Bool {
        if let name = entry["serverName"] as? String {
            return (forAllow ? ref.allowableNames : ref.names).contains(name)
        }
        if let pattern = entry["serverUrl"] as? String {
            return ref.urls.contains { url(pattern, covers: $0) }
        }
        if let command = entry["serverCommand"] as? [String] {
            return ref.command == command
        }
        return false
    }

    static func anyMatch(_ entries: [[String: Any]], _ ref: ClaudeServerRef, forAllow: Bool) -> Bool {
        entries.contains { entry($0, matches: ref, forAllow: forAllow) }
    }

    /// The names a deny list blocks. A URL or command rule blocks them all, a name rule
    /// only its own, which is how one login out of several is picked.
    static func denied(_ entries: [[String: Any]], _ ref: ClaudeServerRef) -> Set<String> {
        var result = Set<String>()
        for item in entries where entry(item, matches: ref, forAllow: false) {
            guard let name = item["serverName"] as? String else { return ref.names }
            result.insert(name)
        }
        return result
    }
}

/// The Claude Code settings that apply to one scope.
struct ClaudeSettings {
    let user: [String: Any]
    let shared: [String: Any]
    let local: [String: Any]
    let projectEntry: [String: Any]

    private func list(_ file: [String: Any], _ key: String) -> [[String: Any]] {
        file[key] as? [[String: Any]] ?? []
    }

    var hasUserAllowlist: Bool { user["allowedMcpServers"] != nil }
    var allowlistActive: Bool {
        user["allowedMcpServers"] != nil || shared["allowedMcpServers"] != nil || local["allowedMcpServers"] != nil
    }

    var slashDisabled: Set<String> { Set(projectEntry["disabledMcpServers"] as? [String] ?? []) }

    private func deniesAll(_ file: [String: Any], _ ref: ClaudeServerRef) -> Bool {
        let denied = ClaudeRules.denied(list(file, "deniedMcpServers"), ref)
        return !denied.isEmpty && denied.isSuperset(of: ref.names)
    }

    func deniedByUser(_ ref: ClaudeServerRef) -> Bool { deniesAll(user, ref) }
    func deniedByShared(_ ref: ClaudeServerRef) -> Bool { deniesAll(shared, ref) }

    func deniedHere(_ ref: ClaudeServerRef) -> Bool {
        ClaudeRules.anyMatch(list(local, "deniedMcpServers"), ref, forAllow: false)
    }

    /// The project's own deny list blocks the server itself, not just some of its logins.
    func blockedHere(_ ref: ClaudeServerRef) -> Bool {
        list(local, "deniedMcpServers").contains {
            (ref.names.count == 1 || $0["serverName"] == nil) && ClaudeRules.entry($0, matches: ref, forAllow: false)
        }
    }

    func allowedAbove(_ ref: ClaudeServerRef) -> Bool {
        ClaudeRules.anyMatch(list(user, "allowedMcpServers"), ref, forAllow: true)
            || ClaudeRules.anyMatch(list(shared, "allowedMcpServers"), ref, forAllow: true)
    }

    func allowedHere(_ ref: ClaudeServerRef) -> Bool {
        ClaudeRules.anyMatch(list(local, "allowedMcpServers"), ref, forAllow: true)
    }

    func slashDisabledHere(_ ref: ClaudeServerRef) -> Bool {
        !slashDisabled.isDisjoint(with: ref.names)
    }

    func isAllowed(_ ref: ClaudeServerRef) -> Bool {
        !allowlistActive || allowedAbove(ref) || allowedHere(ref)
    }

    /// The entries that will connect. Deny always wins, and each entry can be denied alone.
    func liveNames(_ ref: ClaudeServerRef) -> Set<String> {
        guard isAllowed(ref) else { return [] }
        var live = ref.names.subtracting(slashDisabled)
        for file in [user, shared, local] {
            live.subtract(ClaudeRules.denied(list(file, "deniedMcpServers"), ref))
        }
        return live
    }

    /// With no allowlist anywhere, everything not denied is allowed.
    func isOn(_ ref: ClaudeServerRef) -> Bool { !liveNames(ref).isEmpty }

    func pluginEnabled(_ id: String) -> Bool {
        for file in [local, shared, user] {
            if let value = (file["enabledPlugins"] as? [String: Any])?[id] as? Bool { return value }
        }
        return true
    }

    func pluginSetLocally(_ id: String) -> Bool {
        (local["enabledPlugins"] as? [String: Any])?[id] != nil
    }

    func pluginSetHere(_ id: String) -> Bool {
        (local["enabledPlugins"] as? [String: Any])?[id] != nil
            || (shared["enabledPlugins"] as? [String: Any])?[id] != nil
    }
}

// MARK: - Controls and services

enum ControlTarget: Hashable {
    case claudePlugin(String)
    case claudeServer(ClaudeServerRef)
    case codexPlugin(String)
    case codexApp(String)
    case codexServer(name: String, definition: ServerDefinition?, definedGlobally: Bool)
    case antigravityServer(name: String, definition: ServerDefinition?, definedGlobally: Bool)
    /// Cursor keeps server on/off in its app state, so Loadout can only list these.
    case cursorServer(String)
    case claudeBuiltin(ClaudeBuiltin)
}

/// Servers that come with Claude Code. Neither is in a config file until it's switched.
enum ClaudeBuiltin: String, CaseIterable, Hashable {
    /// Off by default. `/mcp` turns it on one project at a time, in `~/.claude.json`.
    case computerUse = "computer-use"
    /// One switch for every project, which a project can only turn off, with a deny rule.
    case chrome = "claude-in-chrome"

    var title: String { self == .computerUse ? "Computer use" : "Claude in Chrome" }
    static let chromeDefaultKey = "claudeInChromeDefaultEnabled"
    /// Account id → "on" or "off". `/mcp enable` and `/mcp disable` write it for computer use.
    static let computerUseChoicesKey = "computerUseChoices"
}

/// Why a switch can't be used, and what would fix it.
struct ControlLock: Hashable {
    enum Fix: Hashable {
        case trustCodex
        case switchToPerProject
    }

    let reason: String
    var fix: Fix?
}

/// One independently switchable thing: a plugin, or a server in one tool.
struct Control: Identifiable, Hashable {
    let id: String
    let harness: Harness
    let label: String
    let target: ControlTarget
    let on: Bool
    /// False when this tool doesn't have the service yet. It can be added.
    let setUp: Bool
    /// True when this project has its own choice, so there's something to reset.
    let setHere: Bool
    let lock: ControlLock?
    var status: String?
    /// Grouping keys: same name, or same URL host, means same service.
    var groupKeys: Set<String> = []
    var definition: ServerDefinition?
    var kind: String = "MCP"
    /// Claude Code servers only: every entry behind this one, and the ones that connect.
    var sources: [ServerSource] = []
    var liveNames: Set<String> = []
    /// What a plugin says about itself.
    var detail: String?
}

struct PluginSkillInfo: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let name: String
    let tokens: Int
    let enabled: Bool
}

enum MainState: Hashable {
    case on, off, mixed
    /// Nothing here can be changed from Loadout. The row's control locks say why.
    case locked(on: Bool)
}

struct Service: Identifiable, Hashable {
    let id: String
    let name: String
    var controls: [Control]
    var pluginSkills: [PluginSkillInfo] = []
    /// Folder names of projects that set their own choice. Filled in All projects view.
    var setInProjects: [String] = []

    var active: [Control] { controls.filter(\.setUp) }
    var switchable: [Control] { active.filter { $0.lock == nil } }

    var mainState: MainState {
        let items = switchable
        guard !items.isEmpty else { return .locked(on: active.first?.on ?? false) }
        let onCount = items.filter(\.on).count
        if onCount == 0 { return .off }
        return onCount == items.count ? .on : .mixed
    }

    var isOn: Bool {
        switch mainState {
        case .on, .mixed: return true
        case .off: return false
        case .locked(let on): return on
        }
    }

    var setHere: Bool { controls.contains(where: \.setHere) }

    var tokens: Int { pluginSkills.reduce(0) { $0 + $1.tokens } }

    /// The harnesses the service exists in, in display order.
    var harnesses: [Harness] {
        Harness.allCases.filter { harness in active.contains { $0.harness == harness } }
    }

    /// "Plugin + MCP + claude.ai", with no repeats.
    var kindSummary: String {
        var kinds: [String] = []
        for control in active where !kinds.contains(control.kind) { kinds.append(control.kind) }
        return kinds.joined(separator: " + ")
    }

    var firstLockReason: String? { active.first(where: { $0.lock != nil })?.lock?.reason }
}

// MARK: - Skills

enum SkillOverride: String, CaseIterable, Identifiable, Codable {
    case on
    case nameOnly = "name-only"
    case userInvocableOnly = "user-invocable-only"
    case off

    var id: String { rawValue }

    /// Plain label. The stored value only ever shows in a tooltip.
    var label: String {
        switch self {
        case .on: return "Auto"
        case .nameOnly: return "Name only"
        case .userInvocableOnly: return "Manual"
        case .off: return "Off"
        }
    }

    var explanation: String {
        switch self {
        case .on: return "Auto: the agent sees its description and can pick it. Its instructions load only when used."
        case .nameOnly: return "Name only: the agent sees just the name, so it has little to go on. Costs almost nothing."
        case .userInvocableOnly: return "Manual: hidden from the agent. It runs only when you type /name."
        case .off: return "Off: hidden from the agent and from the / menu."
        }
    }
}

/// Why a skill's state can't be fully set.
enum SkillLock: Hashable {
    /// The skill sets `disable-model-invocation`, so it's Manual unless turned off.
    case author
}

enum SkillSource: Hashable {
    case user
    case project
}

/// A project whose own settings give a skill a different state than the default.
struct ProjectOverride: Hashable {
    let project: String
    let state: SkillOverride
}

struct SkillItem: Identifiable, Hashable {
    var id: String { key }
    let key: String
    let source: SkillSource
    let folder: URL
    /// Estimated tokens for the always-loaded description.
    let tokens: Int
    let lock: SkillLock?
    let state: SkillOverride
    let setHere: Bool
    var detail = ""
    var projects: [ProjectOverride] = []
}

// MARK: - Inventory

/// What one tool has, for the number on its chip.
struct ToolCounts: Equatable {
    var plugins = 0
    var servers = 0
    var connectors = 0
    var skills = 0

    var total: Int { plugins + servers + connectors + skills }

    /// "3 plugins, 1 MCP server". Empty kinds are left out.
    var summary: String {
        let parts = [
            (plugins, "plugin", "plugins"),
            (servers, "MCP server", "MCP servers"),
            (connectors, "connector", "connectors"),
            (skills, "skill", "skills"),
        ]
        let text = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
        return text.isEmpty ? "Nothing here" : text.joined(separator: ", ")
    }

    init(controls: [Control] = [], skills: Int = 0) {
        self.skills = skills
        for control in controls where control.status != "Not connected" {
            switch control.kind {
            case "Plugin": plugins += 1
            case "claude.ai", "Connector": connectors += 1
            case "Built-in": break
            default: servers += 1
            }
        }
    }
}

struct Inventory {
    var services: [Service] = []
    /// What each available tool lists: its plugins and MCPs, one row each.
    var items: [Harness: [ToolItem]] = [:]
    /// Every available tool, hidden ones too, so a hidden chip still has its number.
    var toolCounts: [Harness: ToolCounts] = [:]
    var skills: [SkillItem] = []
    /// `plugin:skill` keys in `skillOverrides`. Claude Code never reads them.
    var deadOverrideKeys: [String] = []
    /// True until the user switches Claude Code to default-off.
    var needsMigration = false

    /// Estimated always-on tokens from the user's and project's own skills.
    var ownSkillTokens: Int {
        skills.reduce(0) { total, skill in
            switch skill.state {
            case .on: return total + skill.tokens
            case .nameOnly: return total + max(1, skill.key.count / 4)
            case .userInvocableOnly, .off: return total
            }
        }
    }

    /// The same, plus the skills of plugins that are on in the chosen scope.
    var skillTokens: Int {
        let own = ownSkillTokens
        let plugins = services.flatMap(\.pluginSkills).filter(\.enabled).reduce(0) { $0 + $1.tokens }
        return own + plugins
    }
}

struct KnownProject: Identifiable, Hashable {
    var id: String { path }
    let path: String
    var name: String { (path as NSString).lastPathComponent }
    var displayPath: String { (path as NSString).abbreviatingWithTildeInPath }
    let lastUsed: Date?
    /// False for folders a tool was merely opened in. They stay out of the picker.
    var isProject = true
}

// MARK: - Saved state

struct Preset: Codable, Hashable, Identifiable {
    var id: String { name }
    var name: String
    var services: [String: Bool]
    var skills: [String: SkillOverride]
}

/// Only what no tool's own config can hold. On/off choices live in each tool's files.
struct AppState: Codable {
    var harnesses: [String: Bool] = [:]
    var presets: [Preset] = []
    /// Connector name → URL, remembered so a connector stays listed when it's offline.
    var connectors: [String: String] = [:]
    /// Server name → status, for the standard Claude login.
    var connectorStatus: [String: String] = [:]
    /// The same for every other Claude login folder, by its id.
    var profileStatus: [String: [String: String]] = [:]
    /// Entries that have connected before. One that then asks for a sign-in has expired.
    var connectedOnce: Set<String> = []
    /// Projects that have skills linked for other tools, kept in sync on default changes.
    var linkedProjects: [String] = []
    /// Project → Antigravity servers turned off there. Antigravity has no working
    /// per-project off, so the entry is removed and remembered here to restore on On.
    var antigravityOff: [String: [String: StoredDefinition]] = [:]
    var migrationBackup: String?
    /// Folder with every file as it was before everything went off globally.
    var globalOffBackup: String?
    var selectedProject: String?
    var extraProjects: [String] = []
    /// Projects taken off the list by hand.
    var hiddenProjects: [String] = []
    var clients: [Client] = []
    /// Project → client id.
    var projectClients: [String: String] = [:]
    /// Project → service key → the login it uses instead of its client's.
    var projectLogins: [String: [String: String]] = [:]
    /// Entry name → what the user calls that login.
    var loginLabels: [String: LoginLabel] = [:]
    var dismissedHints: Set<String> = []
    /// The file as this copy last read or wrote it. The app and the `loadout` command each
    /// hold a copy, so a save keeps what this copy changed since and takes the rest from disk.
    private var seen: Data?

    enum CodingKeys: String, CodingKey {
        case harnesses, presets, connectors, connectorStatus, profileStatus, connectedOnce, linkedProjects
        case antigravityOff, migrationBackup, globalOffBackup, selectedProject, extraProjects, hiddenProjects
        case clients, projectClients, projectLogins, loginLabels, dismissedHints
    }

    init() {}

    /// Every key is optional, so a file from an older version still loads.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let repairing = decoder.userInfo[Self.repairing] != nil
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            do { return try box.decodeIfPresent(T.self, forKey: key) ?? fallback } catch {
                if repairing { return fallback }
                throw error
            }
        }
        harnesses = try read(.harnesses, [:])
        presets = try read(.presets, [])
        connectors = try read(.connectors, [:])
        connectorStatus = try read(.connectorStatus, [:])
        profileStatus = try read(.profileStatus, [:])
        connectedOnce = try read(.connectedOnce, [])
        linkedProjects = try read(.linkedProjects, [])
        antigravityOff = try read(.antigravityOff, [:])
        migrationBackup = try read(.migrationBackup, nil)
        globalOffBackup = try read(.globalOffBackup, nil)
        selectedProject = try read(.selectedProject, nil)
        extraProjects = try read(.extraProjects, [])
        hiddenProjects = try read(.hiddenProjects, [])
        clients = try read(.clients, [])
        projectClients = try read(.projectClients, [:])
        projectLogins = try read(.projectLogins, [:])
        loginLabels = try read(.loginLabels, [:])
        dismissedHints = try read(.dismissedHints, [])
    }

    /// Takes back one change, and only what it touched. What has happened since, like
    /// another project being opened or a sign-in being read, stays.
    mutating func revert(from before: AppState, to after: AppState) {
        func dictionary<V: Equatable>(_ path: WritableKeyPath<AppState, [String: V]>) {
            let (old, new) = (before[keyPath: path], after[keyPath: path])
            for key in Set(old.keys).union(new.keys) where old[key] != new[key] { self[keyPath: path][key] = old[key] }
        }
        func value<V: Equatable>(_ path: WritableKeyPath<AppState, V>) {
            if before[keyPath: path] != after[keyPath: path] { self[keyPath: path] = before[keyPath: path] }
        }
        dictionary(\.harnesses)
        dictionary(\.antigravityOff)
        dictionary(\.projectClients)
        dictionary(\.projectLogins)
        dictionary(\.loginLabels)
        value(\.presets)
        value(\.clients)
        value(\.linkedProjects)
        value(\.migrationBackup)
        value(\.globalOffBackup)
        let added = Set(after.extraProjects).subtracting(before.extraProjects)
        extraProjects.removeAll(where: added.contains)
        extraProjects += before.extraProjects.filter { !after.extraProjects.contains($0) && !extraProjects.contains($0) }
    }

    /// True when the two differ in something `revert` can take back.
    func choicesDiffer(from other: AppState) -> Bool {
        harnesses != other.harnesses || antigravityOff != other.antigravityOff || projectClients != other.projectClients
            || projectLogins != other.projectLogins || loginLabels != other.loginLabels || presets != other.presets
            || clients != other.clients || linkedProjects != other.linkedProjects || extraProjects != other.extraProjects
            || migrationBackup != other.migrationBackup || globalOffBackup != other.globalOffBackup
    }

    struct StoredDefinition: Codable, Equatable {
        var url: String?
        var command: String?
        var args: [String]
        /// The whole entry as it was in `.agents/mcp_config.json`. Missing from older versions.
        var json: String?

        var definition: ServerDefinition { ServerDefinition(url: url, command: command, args: args) }

        var entry: [String: Any]? {
            guard let json else { return nil }
            return (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        }
    }

    private static let repairing = CodingUserInfoKey(rawValue: "repairing")!

    /// `problem` is set when the file was damaged. The next save writes over it, so it's
    /// copied first, and every part that still reads is kept.
    static func load(_ paths: Paths) -> (state: AppState, problem: String?) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.stateFile.path) else { return (AppState(), nil) }
        let data = try? Data(contentsOf: paths.stateFile)
        if let data, var state = try? JSONDecoder().decode(AppState.self, from: data) {
            state.seen = data
            return (state, nil)
        }
        let copy = paths.stateFile.appendingPathExtension("bad")
        try? fm.removeItem(at: copy)
        try? fm.copyItem(at: paths.stateFile, to: copy)
        let decoder = JSONDecoder()
        decoder.userInfo[repairing] = true
        let state = data.flatMap { try? decoder.decode(AppState.self, from: $0) } ?? AppState()
        return (state, "Loadout’s own settings were damaged, so some clients or logins may be missing. The old file is kept at \(copy.path).")
    }

    /// On a Mac `Synacor` and `synacor` are one folder, and which one the tools' history
    /// lists can change. Choices saved under the other spelling move to the listed one.
    mutating func matchSpelling(to listed: [String]) {
        let spelling = Dictionary(listed.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let exact = Set(listed)
        renamePaths { path in
            guard !exact.contains(path), let other = spelling[path.lowercased()], Self.sameFolder(path, other) else { return path }
            return other
        }
    }

    /// Old path → new, for folders that were moved. Choices go with the folder.
    mutating func follow(_ moves: [String: String]) {
        guard !moves.isEmpty else { return }
        renamePaths { moves[$0] ?? $0 }
    }

    /// Every saved path, whatever it is saved for.
    var savedPaths: Set<String> {
        Set(projectClients.keys).union(projectLogins.keys).union(antigravityOff.keys)
            .union(hiddenProjects).union(extraProjects).union(linkedProjects)
            .union([selectedProject].compactMap { $0 })
    }

    private mutating func renamePaths(_ fix: (String) -> String) {
        func keys<V>(_ map: [String: V]) -> [String: V] {
            // When both are there, the new path's own entry is the one in use.
            map.reduce(into: [:]) { result, pair in
                let path = fix(pair.key)
                if path == pair.key || map[path] == nil { result[path] = pair.value }
            }
        }
        projectClients = keys(projectClients)
        projectLogins = keys(projectLogins)
        antigravityOff = keys(antigravityOff)
        hiddenProjects = uniqued(hiddenProjects.map(fix))
        extraProjects = uniqued(extraProjects.map(fix))
        linkedProjects = uniqued(linkedProjects.map(fix))
        selectedProject = selectedProject.map(fix)
    }

    private static func sameFolder(_ a: String, _ b: String) -> Bool {
        var (first, second) = (stat(), stat())
        return stat(a, &first) == 0 && stat(b, &second) == 0 && first.st_dev == second.st_dev && first.st_ino == second.st_ino
    }

    mutating func save(_ paths: Paths) throws {
        try FileManager.default.createDirectory(at: paths.appSupport, withIntermediateDirectories: true)
        try Self.locked(paths) {
            var merged = self.merged(with: try? Data(contentsOf: paths.stateFile))
            let data = try Self.encode(merged)
            try data.write(to: paths.stateFile, options: .atomic)
            merged.seen = data
            self = merged
        }
    }

    /// Puts `other`'s values back as a change of this copy's own, so the next save writes
    /// them even over what this copy saved since.
    mutating func reset(to other: AppState) {
        let seen = seen
        self = other
        self.seen = seen
    }

    /// Takes in what another process saved since this copy last looked. Changes not yet
    /// saved here stay.
    mutating func refresh(_ paths: Paths) {
        guard let disk = try? Data(contentsOf: paths.stateFile), disk != seen else { return }
        var merged = merged(with: disk)
        merged.seen = disk
        self = merged
    }

    private static func encode(_ state: AppState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(state)
    }

    /// One save at a time across processes, so a read and its write can't straddle another's.
    private static func locked(_ paths: Paths, _ work: () throws -> Void) throws {
        let fd = open(paths.stateFile.appendingPathExtension("lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return try work() }
        defer { close(fd) }
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN) }
        try work()
    }

    /// Three-way merge: a field this copy changed since `seen` keeps its value here, any
    /// other comes from disk. Maps merge key by key and lists of names item by item, so
    /// two processes changing different projects both keep their change.
    private func merged(with disk: Data?) -> AppState {
        guard let disk, disk != seen,
              let theirs = (try? JSONSerialization.jsonObject(with: disk)) as? [String: Any],
              let mineData = try? Self.encode(self),
              let mine = (try? JSONSerialization.jsonObject(with: mineData)) as? [String: Any] else { return self }
        let baseData = seen ?? (try? Self.encode(AppState())) ?? Data()
        let base = (try? JSONSerialization.jsonObject(with: baseData)) as? [String: Any] ?? [:]
        guard let result = Self.merge(base, mine, theirs) as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: result),
              let decoded = try? JSONDecoder().decode(AppState.self, from: data) else { return self }
        return decoded
    }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return (a as? NSObject)?.isEqual(b) ?? false
    }

    private static func merge(_ base: Any?, _ mine: Any?, _ theirs: Any?) -> Any? {
        if same(mine, base) { return theirs }
        if same(theirs, base) || theirs == nil && base == nil { return mine }
        if let mine = mine as? [String: Any], let theirs = theirs as? [String: Any] {
            let base = base as? [String: Any] ?? [:]
            var result = theirs
            for key in Set(mine.keys).union(base.keys) {
                result[key] = merge(base[key], mine[key], theirs[key])
            }
            return result
        }
        if let mine = mine as? [String], let theirs = theirs as? [String] {
            let base = base as? [String] ?? []
            let removed = Set(base).subtracting(mine)
            let added = mine.filter { !base.contains($0) && !theirs.contains($0) }
            return theirs.filter { !removed.contains($0) } + added
        }
        return mine
    }

    func manages(_ harness: Harness, paths: Paths) -> Bool {
        harnesses[harness.rawValue] ?? isInstalled(harness, paths: paths)
    }

    func isInstalled(_ harness: Harness, paths: Paths) -> Bool {
        let fm = FileManager.default
        switch harness {
        case .claude: return true
        case .codex: return fm.fileExists(atPath: paths.codexDir.path)
        case .antigravity: return fm.fileExists(atPath: paths.antigravityDir.path)
        case .cursor: return fm.fileExists(atPath: paths.cursorDir.path)
        }
    }
}
