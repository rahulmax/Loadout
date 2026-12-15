import Foundation

/// One row in a tool's list: a plugin, or an MCP with every login it has.
struct ToolItem: Identifiable, Hashable {
    enum Kind: Hashable { case plugin, mcp }

    let id: String
    let kind: Kind
    let name: String
    var detail = ""
    /// What the switch changes.
    var controls: [Control]
    /// A plugin's own servers. Claude Code blocks them unless they're allowed as well,
    /// so they go on and off with the plugin.
    var companions: [Control] = []
    var login: LoginChoice?
    var alert: ItemAlert?
    /// A connector nobody has signed in to. Listed only on request or in a search.
    var dormant = false

    var on: Bool { controls.contains(where: \.on) }
    var partly: Bool { on && controls.contains { !$0.on } }
    var lock: ControlLock? { controls.allSatisfy { $0.lock != nil } ? controls.first?.lock : nil }
    var setHere: Bool { controls.contains(where: \.setHere) }
    var hosts: String { controls.compactMap { $0.definition?.summary }.joined(separator: " ") }
    /// Computer use or Claude in Chrome.
    var isBuiltin: Bool { controls.contains { if case .claudeBuiltin = $0.target { return true } else { return false } } }
}

/// Something about a row that needs the user.
enum ItemAlert: Hashable {
    case signIn(String)
    case expired(String)
    case failed(String)
    /// The plugin is on, but its server isn't allowed.
    case blocked

    var label: String {
        switch self {
        case .signIn: return "Sign in"
        case .expired: return "Login expired"
        case .failed(let reason): return reason.contains("Authorization") || reason.contains("401") ? "Token rejected" : "Can’t connect"
        case .blocked: return "MCP is off"
        }
    }
}

/// Which login a service uses here, and what else it could use.
struct LoginChoice: Hashable {
    struct Option: Hashable, Identifiable {
        var id: String { name }
        /// The entry in the Claude config, or a connector's name.
        let name: String
        let label: String
        let kind: ServerSource.Kind
        let status: String?
        var expired = false
        var signedIn: Bool { status?.lowercased().hasPrefix("connected") == true }
        var needsSignIn: Bool { status?.lowercased().contains("needs auth") == true }
    }

    let key: String
    var current: String?
    /// The project picked this itself, so its client's choice doesn't apply.
    var pickedHere = false
    var options: [Option]

    var chip: String {
        if let current, let option = options.first(where: { $0.name == current }) { return option.label }
        return options.count > 1 ? "\(options.count) logins" : options.first?.label ?? ""
    }

    /// Follows the Claude login, so there's nothing to pick.
    var isFixed: Bool { options.allSatisfy { $0.kind == .connector } && options.count < 2 }
}

extension ToolItem {
    static func make(from controls: [Control], harness: Harness, state: AppState, project: String?) -> [ToolItem] {
        var items: [ToolItem] = []
        var servers: [Control] = []
        var companions: [String: [Control]] = [:]

        for control in controls where control.kind != "Plugin" {
            if case .claudeServer(let ref) = control.target, !ref.hasStandaloneSource {
                for plugin in ref.ownerPlugins { companions[plugin, default: []].append(control) }
            } else {
                servers.append(control)
            }
        }
        for control in controls where control.kind == "Plugin" {
            var item = ToolItem(
                id: control.id, kind: .plugin,
                name: titleCase(pluginName(control)),
                detail: control.detail ?? "", controls: [control]
            )
            if case .claudePlugin(let id) = control.target { item.companions = companions[id] ?? [] }
            if item.on, item.companions.contains(where: { $0.lock == nil && $0.liveNames.isEmpty }) { item.alert = .blocked }
            items.append(item)
        }
        items += families(servers).map { make(server: $0, harness: harness, state: state, project: project) }
        return items.filter { !$0.controls.allSatisfy { $0.status == "Not connected" } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func pluginName(_ control: Control) -> String {
        switch control.target {
        case .claudePlugin(let id), .codexPlugin(let id): return String(id.split(separator: "@").first ?? Substring(id))
        default: return control.label
        }
    }

    /// `jnaara-excel`, `jnaara-library` and four more are one product, so one row.
    private static func families(_ servers: [Control]) -> [[Control]] {
        func family(_ control: Control) -> String? {
            guard control.kind == "MCP", let name = serverName(control), let dash = name.firstIndex(of: "-") else { return nil }
            return String(name[..<dash])
        }
        let sizes = Dictionary(grouping: servers.compactMap(family)) { $0 }.mapValues(\.count)
        var order: [String] = []
        var groups: [String: [Control]] = [:]
        for control in servers {
            let name = family(control).flatMap { sizes[$0, default: 0] >= 3 ? "family:\($0)" : nil } ?? control.id
            if groups[name] == nil { order.append(name) }
            groups[name, default: []].append(control)
        }
        return order.compactMap { groups[$0] }
    }

    private static func serverName(_ control: Control) -> String? {
        switch control.target {
        case .claudeServer(let ref):
            return ref.allowableNames.sorted { ($0.count, $0) < ($1.count, $1) }.first ?? ref.names.sorted().first
        case .codexServer(let name, _, _), .antigravityServer(let name, _, _), .cursorServer(let name): return name
        default: return nil
        }
    }

    private static func make(server group: [Control], harness: Harness, state: AppState, project: String?) -> ToolItem {
        let first = group[0]
        guard group.count == 1 else {
            let name = serverName(first).map { String($0.prefix { $0 != "-" }) } ?? ""
            return ToolItem(
                id: "\(harness.rawValue).family.\(name)", kind: .mcp,
                name: "\(titleCase(name)), \(group.count) servers",
                detail: group.compactMap(serverName).sorted().joined(separator: ", "), controls: group
            )
        }
        if case .claudeBuiltin(let builtin) = first.target {
            return ToolItem(id: first.id, kind: .mcp, name: builtin.title, detail: first.detail ?? "", controls: group)
        }
        guard case .claudeServer(let ref) = first.target else {
            return ToolItem(
                id: first.id, kind: .mcp, name: titleCase(normalize(serverName(first) ?? first.label)),
                detail: first.definition?.host ?? first.definition?.summary ?? first.label, controls: group
            )
        }

        let connector = ref.names.sorted().first { $0.hasPrefix("claude.ai ") }.map { String($0.dropFirst(10)) }
        let labelled = ref.names.sorted().compactMap { state.loginLabels[$0]?.service }.first
        let name = connector ?? labelled ?? titleCase(normalize(serverName(first) ?? first.label))
        var item = ToolItem(
            id: "mcp.\(ref.key)", kind: .mcp, name: name,
            detail: first.definition?.host ?? first.definition?.summary ?? "", controls: group
        )

        let usable = first.sources.filter { $0.kind != .plugin || $0.status != nil }
        let options = usable.map { source in
            LoginChoice.Option(
                name: source.name, label: state.label(for: source), kind: source.kind, status: source.status,
                expired: source.status?.lowercased().contains("needs auth") == true && state.connectedOnce.contains(source.name)
            )
        }
        let picked = project.flatMap { state.login(ref.key, project: $0) }
        if options.contains(where: { $0.kind == .account || $0.kind == .connector }) {
            item.login = LoginChoice(
                key: ref.key,
                current: picked?.name ?? (first.liveNames.count == 1 ? first.liveNames.first : nil),
                pickedHere: picked?.fromProject ?? false,
                options: options
            )
        }

        // The entry that matters: the picked login, else whatever would connect.
        if let picked, !ref.names.contains(picked.name) {
            item.alert = .signIn(picked.name)
        } else {
            let names = picked.map { [$0.name] } ?? Array(first.liveNames.isEmpty ? ref.names : first.liveNames)
            let relevant = options.filter { names.contains($0.name) }
            if !relevant.contains(where: \.signedIn), let problem = relevant.first(where: { $0.status != nil }) {
                if problem.expired {
                    item.alert = .expired(problem.name)
                } else if problem.needsSignIn {
                    item.alert = .signIn(problem.name)
                } else if let status = problem.status, status.lowercased().hasPrefix("failed") {
                    item.alert = .failed(status)
                }
            }
        }
        item.dormant = !item.setHere && options.allSatisfy { $0.kind == .connector && !$0.signedIn && !$0.expired }
        return item
    }
}

extension SkillOverride {
    /// True when its description is in front of the agent from the start.
    var loads: Bool { self == .on || self == .nameOnly }
    /// Auto first, then Manual, then off.
    var rank: Int {
        switch self {
        case .on: return 0
        case .nameOnly: return 1
        case .userInvocableOnly: return 2
        case .off: return 3
        }
    }
}

extension Inventory {
    /// Claude plugins, MCPs and skills that load. A skill that's both in the project and in
    /// the user's own folder is one thing.
    var onCount: Int { loadedIDs.count }

    /// The same things, as row ids.
    var loadedIDs: Set<String> {
        Set((items[.claude] ?? []).filter(\.on).map(\.id)).union(skills.filter { $0.state.loads }.map { "skill.\($0.key)" })
    }

    /// Everything that's on, as row ids.
    var onIDs: Set<String> {
        Set((items[.claude] ?? []).filter(\.on).map(\.id)).union(skills.filter { $0.state == .on }.map { "skill.\($0.key)" })
    }
}
