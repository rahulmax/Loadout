import Foundation

/// Applies a choice to whichever files a tool reads. Every method writes through
/// `writer`, so one user action undoes as one step.
final class Engine {
    let paths: Paths
    let writer: ConfigWriter
    var state: AppState

    init(paths: Paths, state: AppState, writer: ConfigWriter) {
        self.paths = paths
        self.state = state
        self.writer = writer
    }

    private var loader: InventoryLoader { InventoryLoader(paths: paths, state: state) }

    // MARK: Services

    func setService(_ service: Service, on: Bool, scope: Scope) throws {
        for control in service.switchable {
            try set(control, on: on, scope: scope)
        }
    }

    func resetService(_ service: Service, scope: Scope) throws {
        for control in service.controls where control.setHere {
            try reset(control, scope: scope)
        }
    }

    func set(_ control: Control, on: Bool, scope: Scope) throws {
        switch control.target {
        case .claudePlugin(let id):
            try setClaudePlugin(id, on: on, scope: scope)
        case .claudeServer(let ref):
            try setClaudeServer(ref, on: on, scope: scope)
        case .codexPlugin(let id):
            try setCodex(["plugins", id], on: on, scope: scope)
        case .codexApp(let id):
            try setCodex(["apps", id], on: on, scope: scope)
        case .codexServer(let name, let definition, let definedGlobally):
            try setCodexServer(name, definition: definition, definedGlobally: definedGlobally, on: on, scope: scope)
        case .antigravityServer(let name, let definition, _):
            try setAntigravity(name, definition: definition, on: on, scope: scope)
        case .claudeBuiltin(let builtin):
            try setBuiltin(builtin, on: on, scope: scope)
        case .cursorServer:
            break
        }
    }

    func reset(_ control: Control, scope: Scope) throws {
        guard let project = scope.projectPath else { return }
        switch control.target {
        case .claudePlugin(let id):
            try editLocal(project) { json in
                var map = json["enabledPlugins"] as? [String: Any] ?? [:]
                map.removeValue(forKey: id)
                Self.store(&json, "enabledPlugins", map.isEmpty ? nil : map)
            }
        case .claudeServer(let ref):
            let others = otherServers(than: ref, scope: scope)
            // On by default still means on with the right login.
            let onAbove = try loader.claudeSettings(scope: scope).allowedAbove(ref)
            let logins = onAbove ? otherLogins(ref, project: project) : []
            try editLocal(project) { json in
                Self.remove(&json, "allowedMcpServers", ref, forAllow: true, others: others)
                Self.remove(&json, "deniedMcpServers", ref, forAllow: false, others: others)
                Self.deny(&json, names: logins)
            }
            try clearSlashDisable(ref.names, project: project)
        case .codexPlugin(let id):
            try resetCodex(["plugins", id], project: project)
        case .codexApp(let id):
            try resetCodex(["apps", id], project: project)
        case .codexServer(let name, _, let definedGlobally):
            try editCodexProject(project) { doc in
                let path = ["mcp_servers", name]
                doc.remove(path, "enabled")
                if !definedGlobally || doc.isEmpty(path) { doc.removeSection(path) }
            }
        case .antigravityServer(let name, _, _):
            try editWorkspace(project) { servers in servers.removeValue(forKey: name) }
            state.antigravityOff[project]?.removeValue(forKey: name)
            if state.antigravityOff[project]?.isEmpty == true { state.antigravityOff.removeValue(forKey: project) }
            try state.save(paths)
        case .claudeBuiltin(let builtin):
            // Computer use starts off, and Chrome follows the global switch.
            try setBuiltin(builtin, on: builtin == .chrome, scope: scope)
        case .cursorServer:
            break
        }
    }

    // MARK: Claude Code

    private func editUser(_ mutate: (inout [String: Any]) -> Void) throws {
        try writer.editJSON(paths.claudeSettings, mutate)
    }

    private func editLocal(_ project: String, _ mutate: (inout [String: Any]) -> Void) throws {
        try writer.editJSON(paths.claudeLocal(project), removeIfEmpty: true, mutate)
        GitExclude.exclude(".claude/settings.local.json", in: paths.folder(project))
    }

    private static func store(_ json: inout [String: Any], _ key: String, _ value: Any?) {
        if let value { json[key] = value } else { json.removeValue(forKey: key) }
    }

    /// Takes out the rules that match `ref`. A URL rule can be broad, like `https://*/*`,
    /// and cover other services too: each of those gets a rule of its own in its place,
    /// so switching one service never switches another.
    private static func remove(
        _ json: inout [String: Any], _ key: String, _ ref: ClaudeServerRef, forAllow: Bool,
        others: () -> [ClaudeServerRef]
    ) {
        guard let list = json[key] as? [Any] else { return }
        var kept: [Any] = []
        var removed: [[String: Any]] = []
        for item in list {
            if let rule = item as? [String: Any], ClaudeRules.entry(rule, matches: ref, forAllow: forAllow) {
                removed.append(rule)
            } else {
                kept.append(item)
            }
        }
        guard !removed.isEmpty else { return }
        let broad = removed.filter { $0["serverUrl"] != nil }
        if !broad.isEmpty {
            for other in others() where ClaudeRules.anyMatch(broad, other, forAllow: forAllow) {
                guard !ClaudeRules.anyMatch(kept.compactMap { $0 as? [String: Any] }, other, forAllow: forAllow),
                      let rule = (forAllow ? other.allowRule : other.denyRule)?.json,
                      // A rule that also covers this service would undo the switch.
                      !ClaudeRules.entry(rule, matches: ref, forAllow: forAllow) else { continue }
                kept.append(rule)
            }
        }
        // Project lists go away when empty. The user allowlist stays: empty means default-off.
        store(&json, key, kept.isEmpty ? nil : kept)
    }

    /// Every other Claude Code server in the scope, read only when a broad rule needs it.
    private func otherServers(than ref: ClaudeServerRef, scope: Scope) -> () -> [ClaudeServerRef] {
        var cached: [ClaudeServerRef]?
        let loader = loader
        return {
            if let cached { return cached }
            var seen: Set<String> = [ref.key]
            var result: [ClaudeServerRef] = []
            let items = (try? loader.load(scope: scope, counts: false).items[.claude]) ?? []
            for control in items.flatMap({ $0.controls + $0.companions }) {
                if case .claudeServer(let other) = control.target, seen.insert(other.key).inserted { result.append(other) }
            }
            cached = result
            return result
        }
    }

    private static func rules(_ json: [String: Any], _ key: String) -> [[String: Any]] {
        (json[key] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }

    /// Adds to a rule list and leaves what's in it alone, even an entry Loadout can't read.
    private static func append(_ json: inout [String: Any], _ key: String, _ rules: [[String: Any]]) {
        json[key] = (json[key] as? [Any] ?? []) + rules
    }

    private func setClaudePlugin(_ id: String, on: Bool, scope: Scope) throws {
        let apply: (inout [String: Any]) -> Void = { json in
            var map = json["enabledPlugins"] as? [String: Any] ?? [:]
            map[id] = on
            json["enabledPlugins"] = map
        }
        if let project = scope.projectPath {
            try editLocal(project, apply)
        } else {
            try editUser(apply)
        }
    }

    private func setClaudeServer(_ ref: ClaudeServerRef, on: Bool, scope: Scope) throws {
        let settings = try loader.claudeSettings(scope: scope)
        guard let project = scope.projectPath else {
            try setClaudeServerDefault(ref, on: on, settings: settings)
            return
        }
        let logins = otherLogins(ref, project: project)
        let others = otherServers(than: ref, scope: scope)
        try editLocal(project) { json in
            if on {
                Self.remove(&json, "deniedMcpServers", ref, forAllow: false, others: others)
                Self.deny(&json, names: logins)
                if settings.allowlistActive && !settings.allowedAbove(ref),
                   !ClaudeRules.anyMatch(Self.rules(json, "allowedMcpServers"), ref, forAllow: true),
                   let rule = ref.allowRule {
                    Self.append(&json, "allowedMcpServers", [rule.json])
                }
            } else {
                Self.remove(&json, "allowedMcpServers", ref, forAllow: true, others: others)
                // One rule for the whole service replaces any that picked a login.
                Self.remove(&json, "deniedMcpServers", ref, forAllow: false, others: others)
                Self.append(&json, "deniedMcpServers", [ref.denyRule.json])
            }
        }
        if on { try clearSlashDisable(ref.names, project: project) }
    }

    private static func deny(_ json: inout [String: Any], names: Set<String>) {
        guard !names.isEmpty else { return }
        append(&json, "deniedMcpServers", names.sorted().map { ["serverName": $0] })
    }

    /// Every entry for this service except the one the project signs in with. Claude Code
    /// connects all of them otherwise, so the wrong client's account could answer.
    private func otherLogins(_ ref: ClaudeServerRef, project: String) -> Set<String> {
        guard let picked = state.login(ref.key, project: project) else { return [] }
        var names = ref.names
        if case .url(let pattern)? = ref.allowRule {
            for profile in paths.allProfilePaths {
                let servers = (try? readJSONObject(profile.claudeJson))?["mcpServers"] as? [String: [String: Any]] ?? [:]
                for (name, raw) in servers {
                    if let url = raw["url"] as? String, ClaudeRules.url(pattern, covers: url) { names.insert(name) }
                }
            }
        }
        names.remove(picked.name)
        return names
    }

    // MARK: Rows

    /// A plugin's own servers are allowed with it, or Claude Code would block them.
    func setItem(_ item: ToolItem, on: Bool, scope: Scope) throws {
        for control in item.controls where control.lock == nil { try set(control, on: on, scope: scope) }
        for control in item.companions where control.lock == nil { try set(control, on: on, scope: scope) }
    }

    func resetItem(_ item: ToolItem, scope: Scope) throws {
        for control in item.controls + item.companions where control.setHere { try reset(control, scope: scope) }
    }

    // MARK: Logins

    /// Nil goes back to the client's login.
    func pickLogin(_ name: String?, key: String, project: String) throws {
        state.projectLogins[project, default: [:]][key] = name
        // Picking what the client already uses isn't a choice of its own.
        if let name, state.client(of: project)?.logins[key] == name { state.projectLogins[project]?[key] = nil }
        if state.projectLogins[project]?.isEmpty == true { state.projectLogins[project] = nil }
        try state.save(paths)
        try applyLogins(project: project, keys: [key])
    }

    func setClientLogin(_ name: String?, key: String, client id: String) throws {
        guard let index = state.clients.firstIndex(where: { $0.id == id }) else { return }
        state.clients[index].logins[key] = name
        try state.save(paths)
        for project in projects(of: id) where state.projectLogins[project]?[key] == nil {
            try applyLogins(project: project, keys: [key])
        }
    }

    func projects(of client: String) -> [String] {
        state.projectClients.filter { $0.value == client }.map(\.key).sorted()
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    func assign(_ project: String, to client: String?) throws {
        let before = Set(state.client(of: project)?.logins.keys.map { $0 } ?? [])
        state.projectClients[project] = client
        try state.save(paths)
        let after = Set(state.client(of: project)?.logins.keys.map { $0 } ?? [])
        try applyLogins(project: project, keys: before.union(after))
    }

    /// Rewrites the rules of services that are on, so the right login connects.
    func applyLogins(project: String, keys: Set<String>) throws {
        guard !keys.isEmpty else { return }
        let scope = Scope.project(project)
        let settings = try loader.claudeSettings(scope: scope)
        let items = try loader.load(scope: scope, counts: false).items[.claude] ?? []
        for control in items.flatMap(\.controls) {
            guard case .claudeServer(let ref) = control.target, keys.contains(ref.key), control.lock == nil,
                  settings.isAllowed(ref), !settings.blockedHere(ref) else { continue }
            try setClaudeServer(ref, on: true, scope: scope)
        }
    }

    /// Adds an entry for one more login. The new entry copies how the existing one signs
    /// in, so a service with an app id of its own keeps working. Returns the projects
    /// where the new entry was blocked, for `removeLoginEntry` to unblock.
    @discardableResult
    func addLoginEntry(_ name: String, ref: ClaudeServerRef, in profile: Paths) throws -> [String] {
        var entry: [String: Any] = [:]
        for source in paths.allProfilePaths where entry.isEmpty {
            let servers = (try? readJSONObject(source.claudeJson))?["mcpServers"] as? [String: [String: Any]] ?? [:]
            for (_, raw) in servers.sorted(by: { $0.key < $1.key }) {
                guard let url = raw["url"] as? String, ref.urls.contains(url), ServerDefinition(json: raw).signsIn else { continue }
                entry = raw
                break
            }
        }
        if entry.isEmpty {
            guard let url = ref.urls.sorted().first else { return [] }
            entry = ["type": "http", "url": url]
        }
        try editServers(profile) { servers in if servers[name] == nil { servers[name] = entry } }
        // A project that picked a login blocks the others by name, and the new entry has a
        // name it doesn't know yet. Without this the project would connect both accounts.
        // Only the name is added: nothing else about the project changes.
        var blocked: [String] = []
        for project in projectsPickingLogin(ref.key) where state.login(ref.key, project: project)?.name != name {
            let local = try readJSONObject(paths.claudeLocal(project))
            guard !Self.rules(local, "deniedMcpServers").contains(where: { $0["serverName"] as? String == name }) else { continue }
            try editLocal(project) { Self.deny(&$0, names: [name]) }
            blocked.append(project)
        }
        return blocked
    }

    /// Projects with a login of their own for the service, or one from their client.
    private func projectsPickingLogin(_ key: String) -> [String] {
        let projects = Set(state.projectLogins.keys).union(state.projectClients.keys)
        return projects.sorted().filter { state.login(key, project: $0) != nil && FileManager.default.fileExists(atPath: $0) }
    }

    /// `unblock` takes back the blocks `addLoginEntry` added, once no Claude login has
    /// an entry by that name any more.
    func removeLoginEntry(_ name: String, in profile: Paths, unblock projects: [String] = []) throws {
        try editServers(profile) { $0.removeValue(forKey: name) }
        let stillThere = paths.allProfilePaths.contains { other in
            ((try? readJSONObject(other.claudeJson))?["mcpServers"] as? [String: Any])?[name] != nil
        }
        guard !stillThere else { return }
        for project in projects where FileManager.default.fileExists(atPath: project) {
            try editLocal(project) { json in
                guard let list = json["deniedMcpServers"] as? [Any] else { return }
                let kept = list.filter { ($0 as? [String: Any])?["serverName"] as? String != name }
                Self.store(&json, "deniedMcpServers", kept.isEmpty ? nil : kept)
            }
        }
    }

    private func editServers(_ profile: Paths, _ change: @escaping (inout [String: Any]) -> Void) throws {
        try writer.editJSONTargeted(profile.claudeJson, { json in
            var servers = json["mcpServers"] as? [String: Any] ?? [:]
            change(&servers)
            json["mcpServers"] = servers
        }, inverse: { _ in })
    }

    // MARK: Clients and projects

    /// Turns on a set of rows, such as a client's usual tools. The rest stay as they are.
    func turnOn(_ ids: Set<String>, project: String) throws {
        let scope = Scope.project(project)
        let inventory = try loader.load(scope: scope, counts: false)
        for item in inventory.items[.claude] ?? [] where ids.contains(item.id) && !item.on {
            try setItem(item, on: true, scope: scope)
        }
        let skills = inventory.skills.filter { ids.contains("skill.\($0.key)") && $0.state != .on && $0.lock == nil }
        if !skills.isEmpty { try setSkills(skills, to: .on, scope: scope) }
    }

    private func setClaudeServerDefault(_ ref: ClaudeServerRef, on: Bool, settings: ClaudeSettings) throws {
        let others = otherServers(than: ref, scope: .allProjects)
        try editUser { json in
            if settings.hasUserAllowlist {
                Self.remove(&json, "allowedMcpServers", ref, forAllow: true, others: others)
                if on { Self.remove(&json, "deniedMcpServers", ref, forAllow: false, others: others) }
                // Written even when it's empty. Without the key everything would be allowed.
                Self.append(&json, "allowedMcpServers", on ? [ref.allowRule?.json].compactMap { $0 } : [])
            } else if on {
                Self.remove(&json, "deniedMcpServers", ref, forAllow: false, others: others)
            } else {
                if !ClaudeRules.anyMatch(Self.rules(json, "deniedMcpServers"), ref, forAllow: false) {
                    Self.append(&json, "deniedMcpServers", [ref.denyRule.json])
                }
            }
        }
    }

    /// What each Claude login holds for computer use account-wide, nil where it holds nothing.
    func computerUseChoices() -> [URL: [String: Any]?] {
        var result: [URL: [String: Any]?] = [:]
        for profile in paths.allProfilePaths {
            guard let claude = try? readJSONObject(profile.claudeJson) else { continue }
            result[profile.claudeJson] = claude[ClaudeBuiltin.computerUseChoicesKey] as? [String: Any]
        }
        return result
    }

    /// Puts back what `computerUseChoices()` read, where a session's `/mcp enable` changed it.
    func restoreComputerUseChoices(_ saved: [URL: [String: Any]?]) throws {
        let key = ClaudeBuiltin.computerUseChoicesKey
        for (url, value) in saved {
            guard let claude = try? readJSONObject(url) else { continue }
            let now = claude[key] as? [String: Any]
            guard !NSDictionary(dictionary: now ?? [:]).isEqual(to: value ?? [:]) || (now == nil) != (value == nil) else { continue }
            try writer.editJSONTargeted(url, { json in
                json[key] = value
            }, inverse: { json in
                json[key] = now
            })
        }
    }

    /// Takes servers off `/mcp`'s per-project list, whichever Claude login wrote it.
    /// `~/.claude.json` is rewritten by running sessions all the time, so undo re-adds
    /// the names instead of restoring it.
    func clearSlashDisable(_ names: Set<String>, project: String) throws {
        for profile in paths.allProfilePaths {
            guard let claude = try? readJSONObject(profile.claudeJson) else { continue }
            let entry = (claude["projects"] as? [String: [String: Any]])?[project]
            let removed = names.intersection(entry?["disabledMcpServers"] as? [String] ?? [])
            guard !removed.isEmpty else { continue }
            try writer.editJSONTargeted(profile.claudeJson, { json in
                Self.updateSlashList(&json, project: project) { $0.removeAll { removed.contains($0) } }
            }, inverse: { json in
                Self.updateSlashList(&json, project: project) { $0.append(contentsOf: removed.sorted()) }
            })
        }
    }

    private static func updateSlashList(_ json: inout [String: Any], project: String, _ change: (inout [String]) -> Void) {
        updateProjectList(&json, project: project, key: "disabledMcpServers", change)
    }

    private static func updateProjectList(_ json: inout [String: Any], project: String, key: String, _ change: (inout [String]) -> Void) {
        var projects = json["projects"] as? [String: Any] ?? [:]
        var entry = projects[project] as? [String: Any] ?? [:]
        var list = entry[key] as? [String] ?? []
        change(&list)
        entry[key] = list
        projects[project] = entry
        json["projects"] = projects
    }

    // MARK: Built-in servers

    private func setBuiltin(_ builtin: ClaudeBuiltin, on: Bool, scope: Scope) throws {
        let name = builtin.rawValue
        let rule: [String: Any] = ["serverName": name]
        func matches(_ entry: Any) -> Bool { (entry as? [String: Any])?["serverName"] as? String == name }
        func drop(_ json: inout [String: Any], _ key: String) {
            guard var list = json[key] as? [Any] else { return }
            list.removeAll(where: matches)
            Self.store(&json, key, list.isEmpty ? nil : list)
        }
        switch (builtin, scope.projectPath) {
        case (.computerUse, nil):
            return
        case (.computerUse, let project?):
            let file = paths.forProject(project).claudeJson
            try setInProjectList(file, project: project, key: "enabledMcpServers", name: name, present: on)
            if on { try setInProjectList(file, project: project, key: "disabledMcpServers", name: name, present: false) }
            // Whether the allowlist covers built-in servers isn't documented, so an allowed
            // project says so too.
            let allowlist = try loader.claudeSettings(scope: scope).allowlistActive
            try editLocal(project) { json in
                drop(&json, "deniedMcpServers")
                drop(&json, "allowedMcpServers")
                if on && allowlist { Self.append(&json, "allowedMcpServers", [rule]) }
            }
        case (.chrome, nil):
            for profile in paths.allProfilePaths {
                guard let json = try? readJSONObject(profile.claudeJson) else { continue }
                let old = json[ClaudeBuiltin.chromeDefaultKey] as? Bool
                guard old != on else { continue }
                try writer.editJSONTargeted(profile.claudeJson, { $0[ClaudeBuiltin.chromeDefaultKey] = on }, inverse: { json in
                    Self.store(&json, ClaudeBuiltin.chromeDefaultKey, old)
                })
            }
        case (.chrome, let project?):
            try editLocal(project) { json in
                drop(&json, "deniedMcpServers")
                if !on { Self.append(&json, "deniedMcpServers", [rule]) }
            }
        }
    }

    /// `~/.claude.json` is rewritten by running sessions, so this changes one name in one
    /// list, and undo changes it back.
    private func setInProjectList(_ file: URL, project: String, key: String, name: String, present: Bool) throws {
        let entry = ((try? readJSONObject(file))?["projects"] as? [String: [String: Any]])?[project]
        guard (entry?[key] as? [String] ?? []).contains(name) != present else { return }
        func change(_ json: inout [String: Any], _ add: Bool) {
            Self.updateProjectList(&json, project: project, key: key) { list in
                list.removeAll { $0 == name }
                if add { list.append(name) }
            }
        }
        try writer.editJSONTargeted(file, { change(&$0, present) }, inverse: { change(&$0, !present) })
    }

    // MARK: Codex

    private func editToml(_ url: URL, removeIfBlank: Bool, _ mutate: (inout TOMLDocument) -> Void) throws {
        var doc = TOMLDocument(try readText(url))
        mutate(&doc)
        try writer.writeText(doc.text, to: url, removeIfBlank: removeIfBlank)
    }

    private func editCodexProject(_ project: String, _ mutate: (inout TOMLDocument) -> Void) throws {
        try editToml(paths.codexProject(project), removeIfBlank: true, mutate)
        GitExclude.exclude(".codex/config.toml", in: paths.folder(project))
    }

    private func setCodex(_ path: [String], on: Bool, scope: Scope) throws {
        if let project = scope.projectPath {
            try editCodexProject(project) { $0.set(path, "enabled", rawValue: on ? "true" : "false") }
        } else {
            try editToml(paths.codexConfig, removeIfBlank: false) { $0.set(path, "enabled", rawValue: on ? "true" : "false") }
        }
    }

    private func resetCodex(_ path: [String], project: String) throws {
        try editCodexProject(project) { doc in
            doc.remove(path, "enabled")
            if doc.isEmpty(path) { doc.removeSection(path) }
        }
    }

    private func setCodexServer(_ name: String, definition: ServerDefinition?, definedGlobally: Bool, on: Bool, scope: Scope) throws {
        let path = ["mcp_servers", name]
        let flag = on ? "true" : "false"
        guard let project = scope.projectPath else {
            try editToml(paths.codexConfig, removeIfBlank: false) { $0.set(path, "enabled", rawValue: flag) }
            return
        }
        try editCodexProject(project) { doc in
            if !definedGlobally, doc.section(path) == nil, let definition {
                if let args = definition.command != nil && !definition.args.isEmpty ? definition.args : nil {
                    doc.set(path, "args", rawValue: TOMLDocument.array(args))
                }
                if let command = definition.command { doc.set(path, "command", rawValue: TOMLDocument.quote(command)) }
                if let url = definition.url { doc.set(path, "url", rawValue: TOMLDocument.quote(url)) }
            }
            doc.set(path, "enabled", rawValue: flag)
        }
    }

    /// Adds the project to Codex's trusted list. Only ever called from an explicit action.
    func trustCodex(project: String) throws {
        try editToml(paths.codexConfig, removeIfBlank: false) { doc in
            doc.set(["projects", project], "trust_level", rawValue: TOMLDocument.quote("trusted"))
        }
    }

    // MARK: Antigravity

    private func editWorkspace(_ project: String, _ mutate: (inout [String: Any]) -> Void) throws {
        let url = paths.antigravityWorkspace(project)
        try writer.editJSON(url, removeIfEmpty: true) { json in
            var servers = json["mcpServers"] as? [String: Any] ?? [:]
            mutate(&servers)
            if servers.isEmpty {
                json.removeValue(forKey: "mcpServers")
            } else {
                json["mcpServers"] = servers
            }
        }
        GitExclude.exclude(".agents/mcp_config.json", in: paths.folder(project))
    }

    /// In a real session a workspace server marked `disabled: true` still started, so
    /// off means removing the entry. It's remembered so On can restore it.
    private func setAntigravity(_ name: String, definition: ServerDefinition?, on: Bool, scope: Scope) throws {
        guard let project = scope.projectPath else {
            try writer.editJSON(paths.antigravityConfig) { json in
                var servers = json["mcpServers"] as? [String: Any] ?? [:]
                var entry = servers[name] as? [String: Any] ?? [:]
                if on { entry.removeValue(forKey: "disabled") } else { entry["disabled"] = true }
                servers[name] = entry
                json["mcpServers"] = servers
            }
            return
        }
        guard let definition else { return }
        // The whole entry is kept, so settings Loadout doesn't know, like `includeTools`, come back too.
        let parked = state.antigravityOff[project]?[name]
        var removed: [String: Any]?
        try editWorkspace(project) { servers in
            if on {
                servers[name] = parked?.entry ?? definition.antigravityJSON
            } else {
                removed = servers.removeValue(forKey: name) as? [String: Any]
            }
        }
        if on {
            state.antigravityOff[project]?.removeValue(forKey: name)
            if state.antigravityOff[project]?.isEmpty == true { state.antigravityOff.removeValue(forKey: project) }
        } else if removed != nil || parked == nil {
            state.antigravityOff[project, default: [:]][name] = AppState.StoredDefinition(
                url: definition.url, command: definition.command, args: definition.args,
                json: removed.flatMap { try? encodeJSONObject($0) }.map { String(decoding: $0, as: UTF8.self) }
            )
        }
        try state.save(paths)
    }

    // MARK: Skills

    func setSkill(_ skill: SkillItem, to value: SkillOverride, scope: Scope) throws {
        try setSkills([skill], to: value, scope: scope)
    }

    func setSkills(_ skills: [SkillItem], to value: SkillOverride, scope: Scope) throws {
        let apply: (inout [String: Any]) -> Void = { json in
            var map = json["skillOverrides"] as? [String: Any] ?? [:]
            for skill in skills {
                // Under All projects "on" is the absence of a setting. In a project it
                // has to be written, or the default could still turn the skill off.
                if value == .on && scope == .allProjects {
                    map.removeValue(forKey: skill.key)
                } else {
                    map[skill.key] = value.rawValue
                }
            }
            Self.store(&json, "skillOverrides", map.isEmpty ? nil : map)
        }
        if let project = scope.projectPath {
            try editLocal(project, apply)
            try syncSkillLinks(project: project)
        } else {
            try editUser(apply)
            try syncLinkedProjects()
        }
    }

    func resetSkill(_ skill: SkillItem, project: String) throws {
        try editLocal(project) { json in
            var map = json["skillOverrides"] as? [String: Any] ?? [:]
            map.removeValue(forKey: skill.key)
            Self.store(&json, "skillOverrides", map.isEmpty ? nil : map)
        }
        try syncSkillLinks(project: project)
    }

    /// Removes the `plugin:skill` keys earlier versions wrote. They never had an effect.
    func removeDeadOverrides(_ keys: [String]) throws {
        let dead = Set(keys)
        try editUser { json in
            var map = json["skillOverrides"] as? [String: Any] ?? [:]
            map = map.filter { !dead.contains($0.key) }
            Self.store(&json, "skillOverrides", map.isEmpty ? nil : map)
        }
    }

    /// Versions before 0.1 hid servers under `_disabledMcpServers` in `~/.claude.json`.
    /// They go back to `mcpServers`, off.
    func restoreParkedServers() throws {
        let claude = try readJSONObject(paths.claudeJson)
        guard let parked = claude["_disabledMcpServers"] as? [String: Any] else { return }
        let backup = paths.home.appendingPathComponent(".claude.json.loadout-backup")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.copyItem(at: paths.claudeJson, to: backup)
        }
        let user = try readJSONObject(paths.claudeSettings)
        if user["allowedMcpServers"] == nil, !parked.isEmpty {
            try editUser { json in
                let denied = Set(Self.rules(json, "deniedMcpServers").compactMap { $0["serverName"] as? String })
                Self.deny(&json, names: Set(parked.keys).subtracting(denied))
            }
        }
        try writer.editJSON(paths.claudeJson) { json in
            var active = json["mcpServers"] as? [String: Any] ?? [:]
            for (name, config) in parked where active[name] == nil { active[name] = config }
            json["mcpServers"] = active
            json.removeValue(forKey: "_disabledMcpServers")
        }
    }

    /// Clears every choice a project made in the files Loadout writes.
    func resetProject(_ project: String, inventory: Inventory) throws {
        for service in inventory.services { try resetService(service, scope: .project(project)) }
        for skill in inventory.skills where skill.setHere { try resetSkill(skill, project: project) }
    }

    // MARK: Skill links for other tools

    private var linksSkills: Bool {
        [Harness.codex, .antigravity, .cursor].contains { state.manages($0, paths: paths) }
    }

    /// Codex, Antigravity and Cursor read `.agents/skills`, and none has a per-skill
    /// switch that works per project. So a skill reaches them by being linked there.
    /// Only links pointing at a skill Loadout knows are ever removed: real folders and
    /// other people's links are left alone.
    func syncSkillLinks(project: String) throws {
        guard linksSkills else { return }
        let scope = Scope.project(project)
        let skills = try loader.load(scope: scope).skills
        let dir = paths.agentSkills(project)
        let fm = FileManager.default
        // Compared by parent folder with symlinks resolved: /var and /private/var are one
        // place, and a skill folder may itself be a link into a dotfiles repo.
        let managedRoots = [paths.userSkills, paths.projectSkills(project)].map { $0.resolvingSymlinksInPath().path }
        // A project skill wins over a user skill with the same name, as it does in Claude Code.
        let desired = Dictionary(
            skills.filter { $0.state == .on }.map { ($0.key, $0) },
            uniquingKeysWith: { old, new in new.source == .project ? new : old }
        ).mapValues(\.folder)

        func target(_ destination: String) -> URL {
            let url = destination.hasPrefix("/")
                ? URL(fileURLWithPath: destination)
                : dir.appendingPathComponent(destination)
            return url.standardizedFileURL
        }
        func isManaged(_ destination: String) -> Bool {
            managedRoots.contains(target(destination).deletingLastPathComponent().resolvingSymlinksInPath().path)
        }

        var existing: [String: String] = [:]
        for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
            if let destination = try? fm.destinationOfSymbolicLink(atPath: dir.appendingPathComponent(name).path) {
                existing[name] = destination
            }
        }
        for (name, destination) in existing where desired[name] == nil && isManaged(destination) {
            try writer.removeSymlink(dir.appendingPathComponent(name))
        }
        for (name, folder) in desired {
            let link = dir.appendingPathComponent(name)
            if let destination = existing[name] {
                // Loadout's own link follows the skill to its new folder. Other people's stay.
                guard isManaged(destination),
                      target(destination).resolvingSymlinksInPath() != folder.resolvingSymlinksInPath() else { continue }
            } else if fm.fileExists(atPath: link.path) {
                // A real folder with this name belongs to the repo. Leave it.
                continue
            }
            try writer.symlink(link, to: folder)
            GitExclude.exclude(".agents/skills/\(name)", in: paths.folder(project))
        }
        if !state.linkedProjects.contains(project) {
            state.linkedProjects.append(project)
            try state.save(paths)
        }
    }

    func syncLinkedProjects() throws {
        let fm = FileManager.default
        for project in state.linkedProjects where fm.fileExists(atPath: project) {
            try syncSkillLinks(project: project)
        }
    }

    // MARK: Presets

    func snapshotPreset(name: String, inventory: Inventory) -> Preset {
        var services: [String: Bool] = [:]
        for service in inventory.services where !service.switchable.isEmpty {
            services[service.id] = service.isOn
        }
        var skills: [String: SkillOverride] = [:]
        for skill in inventory.skills { skills[skill.key] = skill.state }
        return Preset(name: name, services: services, skills: skills)
    }

    func apply(_ preset: Preset, scope: Scope, inventory: Inventory) throws {
        for service in inventory.services {
            guard let wanted = preset.services[service.id], wanted != service.isOn || service.mainState == .mixed else { continue }
            try setService(service, on: wanted, scope: scope)
        }
        for skill in inventory.skills {
            guard let wanted = preset.skills[skill.key], wanted != skill.state else { continue }
            let value = skill.lock == .author && wanted == .on ? SkillOverride.userInvocableOnly : wanted
            try setSkill(skill, to: value, scope: scope)
        }
    }
}

// MARK: - The one-time switch to default-off

enum Migration {
    struct Summary: Equatable {
        var allowed: [String]
        var removedBlocks: Int
        var keptBlocks: Int
    }

    /// Everything on today goes on the allowlist, so the day of the switch changes nothing.
    /// Servers defined only in a project are allowed by name: that permits them only
    /// where they already exist. Blocks that match a known server are dropped, since a
    /// project could never undo them. Other blocks stay.
    static func plan(paths: Paths, state: AppState) throws -> (allow: [[String: Any]], deny: [[String: Any]], summary: Summary) {
        let loader = InventoryLoader(paths: paths, state: state)
        let settings = try loader.claudeSettings(scope: .allProjects)
        let inventory = try loader.load(scope: .allProjects)
        let refs: [ClaudeServerRef] = inventory.services.flatMap(\.controls).compactMap {
            if case .claudeServer(let ref) = $0.target { return ref }
            return nil
        }

        var allow: [[String: Any]] = []
        var names: [String] = []
        func add(_ rule: ClaudeRule, _ label: String) {
            guard !allow.contains(where: { NSDictionary(dictionary: $0).isEqual(to: rule.json) }) else { return }
            allow.append(rule.json)
            names.append(label)
        }
        for ref in refs where !settings.deniedByUser(ref) {
            if let rule = ref.allowRule, let label = ref.names.sorted().first { add(rule, label) }
        }

        _ = try readJSONObject(paths.claudeJson)
        let known = paths.allProfilePaths.flatMap { profile -> [(String, [String: Any])] in
            let claude = (try? readJSONObject(profile.claudeJson)) ?? [:]
            return (claude["projects"] as? [String: [String: Any]] ?? [:]).map { ($0.key, $0.value) }
        }
        for (path, raw) in known {
            var projectServers = Set((raw["mcpServers"] as? [String: Any] ?? [:]).keys)
            if let json = try? readJSONObject(paths.projectMcp(path)) {
                projectServers.formUnion((json["mcpServers"] as? [String: Any] ?? [:]).keys)
            }
            for name in projectServers.sorted() {
                let ref = ClaudeServerRef(names: [name], urls: [], command: nil, allowableNames: [name], allowRule: .name(name), denyRule: .name(name))
                if !settings.deniedByUser(ref) { add(.name(name), name) }
            }
        }

        let deny = settings.user["deniedMcpServers"] as? [[String: Any]] ?? []
        let kept = deny.filter { entry in
            !refs.contains { ClaudeRules.entry(entry, matches: $0, forAllow: false) }
        }
        return (allow, kept, Summary(allowed: names, removedBlocks: deny.count - kept.count, keptBlocks: kept.count))
    }

    /// Backs up `settings.json` first and returns the backup's path.
    @discardableResult
    static func apply(paths: Paths, state: inout AppState, writer: ConfigWriter, now: Date = Date()) throws -> Summary {
        let result = try plan(paths: paths, state: state)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let backup = paths.backups.appendingPathComponent("settings-\(formatter.string(from: now)).json")
        if writer.readOnly { throw LoadoutError.readOnly("settings.json") }
        try FileManager.default.createDirectory(at: paths.backups, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: backup)
        try FileManager.default.copyItem(at: paths.claudeSettings, to: backup)

        try writer.editJSON(paths.claudeSettings) { json in
            json["allowedMcpServers"] = result.allow
            if result.deny.isEmpty {
                json.removeValue(forKey: "deniedMcpServers")
            } else {
                json["deniedMcpServers"] = result.deny
            }
        }
        state.migrationBackup = backup.path
        try state.save(paths)
        return result.summary
    }

    /// Puts only the two lists back from the backup, so any later change to other
    /// settings survives.
    static func restore(paths: Paths, state: inout AppState, writer: ConfigWriter) throws {
        guard let path = state.migrationBackup else { return }
        let backup = try readJSONObject(URL(fileURLWithPath: path))
        try writer.editJSON(paths.claudeSettings) { json in
            for key in ["allowedMcpServers", "deniedMcpServers"] {
                if let value = backup[key] {
                    json[key] = value
                } else {
                    json.removeValue(forKey: key)
                }
            }
        }
        state.migrationBackup = nil
        try state.save(paths)
    }
}
