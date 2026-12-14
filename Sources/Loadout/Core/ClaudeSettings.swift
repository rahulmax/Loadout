import Foundation

/// The settings files Claude Code reads, from the weakest to the strongest.
enum SettingsLayer: String, CaseIterable, Hashable {
    case user, shared, local

    func url(_ paths: Paths, project: String?) -> URL? {
        switch self {
        case .user: return paths.claudeSettings
        case .shared: return project.map(paths.claudeShared)
        case .local: return project.map(paths.claudeLocal)
        }
    }
}

enum SettingValue: Hashable {
    case bool(Bool)
    case number(Int)
    case text(String)

    init?(_ json: Any?) {
        guard let json else { return nil }
        if let number = json as? NSNumber {
            // JSON true and 1 are both NSNumber.
            self = CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number.intValue)
        } else if let text = json as? String {
            self = .text(text)
        } else {
            return nil
        }
    }

    var json: Any {
        switch self {
        case .bool(let value): return value
        case .number(let value): return value
        case .text(let value): return value
        }
    }
}

/// One setting with a control of its own. Names, choices and defaults follow Claude
/// Code's settings reference.
struct SettingField: Identifiable {
    enum Control {
        /// `inverted` is for keys named after what they turn off.
        case toggle(inverted: Bool = false)
        case choice([(SettingValue?, String)])
        case number(ClosedRange<Int>, unit: String)
        case text(placeholder: String)
    }

    enum Group: String, CaseIterable {
        case model = "Model and answers"
        case permissions = "Permissions"
        case context = "Context and history"
        case interface = "Terminal"
        case notifications = "Notifications and phone"
        case system = "Hooks and updates"

        var icon: String {
            switch self {
            case .model: return "lucide-sparkles"
            case .permissions: return "lucide-shield"
            case .context: return "lucide-layers"
            case .interface: return "lucide-terminal"
            case .notifications: return "lucide-bell"
            case .system: return "lucide-zap"
            }
        }
    }

    /// Dots go into an object: `permissions.defaultMode`.
    let key: String
    let group: Group
    let title: String
    let detail: String
    let control: Control
    /// What Claude Code does when no file sets it. Nil when that depends on the account.
    var standard: SettingValue?
    /// Claude Code ignores it in a project's files.
    var userOnly = false
    /// Values that only work in the user file.
    var userOnlyValues: Set<SettingValue> = []
    /// Older versions kept it in `~/.claude.json`, which still counts when no settings file has it.
    var legacy = false

    var id: String { key }
    var path: [String] { key.split(separator: ".").map(String.init) }

    private static func choices(_ list: (String?, String)...) -> Control {
        .choice(list.map { ($0.0.map(SettingValue.text), $0.1) })
    }

    private static let accountChoice = Control.choice([(nil, "Your account’s setting"), (.bool(true), "On"), (.bool(false), "Off")])

    static let all: [SettingField] = [
        .init(key: "model", group: .model, title: "Model", detail: "What new sessions start with.",
              control: choices((nil, "Your account’s default"), ("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku"),
                               ("fable", "Fable"), ("opusplan", "Opus to plan, Sonnet to build"))),
        .init(key: "effortLevel", group: .model, title: "Effort", detail: "A level picked with /effort wins over this.",
              control: choices((nil, "The model’s default"), ("low", "Low"), ("medium", "Medium"), ("high", "High"), ("xhigh", "Extra high"))),
        .init(key: "fastMode", group: .model, title: "Fast mode", detail: "Faster answers at a higher price.", control: .toggle(), standard: .bool(false)),
        .init(key: "outputStyle", group: .model, title: "Output style", detail: "How Claude writes its answers.",
              control: choices((nil, "Default"), ("Concise", "Concise"), ("Explanatory", "Explanatory"), ("Learning", "Learning"), ("Proactive", "Proactive"))),
        .init(key: "language", group: .model, title: "Language", detail: "Claude always answers in this language.", control: .text(placeholder: "English")),

        .init(key: "permissions.defaultMode", group: .permissions, title: "Start in", detail: "How much Claude does before it asks.",
              control: choices((nil, "Claude Code’s default"), ("default", "Ask first"), ("acceptEdits", "Accept edits"), ("plan", "Plan"),
                               ("auto", "Auto"), ("dontAsk", "Refuse instead of asking"), ("bypassPermissions", "Never ask")),
              userOnlyValues: [.text("auto"), .text("bypassPermissions")]),
        .init(key: "askUserQuestionTimeout", group: .permissions, title: "Unanswered questions", detail: "Go on with what’s picked so far after a while.",
              control: choices((nil, "Wait for me"), ("60s", "After 1 minute"), ("5m", "After 5 minutes"), ("10m", "After 10 minutes")), userOnly: true),

        .init(key: "autoMemoryEnabled", group: .context, title: "Auto memory", detail: "Claude keeps its own notes on each project.", control: .toggle(), standard: .bool(true)),
        .init(key: "autoCompactEnabled", group: .context, title: "Compact automatically", detail: "Sums up a long conversation before it fills up.", control: .toggle(), standard: .bool(true)),
        .init(key: "autoCompactWindow", group: .context, title: "Compact at", detail: "Empty follows the model.", control: .number(100_000...1_000_000, unit: "tokens")),
        .init(key: "includeGitInstructions", group: .context, title: "Git instructions", detail: "Built-in commit and PR steps, and the repo’s status.", control: .toggle(), standard: .bool(true)),
        .init(key: "disableBundledSkills", group: .context, title: "Built-in skills", detail: "The skills that come with Claude Code.", control: .toggle(inverted: true), standard: .bool(false)),
        .init(key: "fileCheckpointingEnabled", group: .context, title: "Rewind files", detail: "Keeps copies so /rewind can put files back.", control: .toggle(), standard: .bool(true)),
        .init(key: "cleanupPeriodDays", group: .context, title: "Keep old sessions", detail: "Older ones are deleted and can’t be resumed.", control: .number(1...3650, unit: "days"), standard: .number(30)),
        .init(key: "workflowSizeGuideline", group: .context, title: "Workflow size", detail: "How many agents Claude aims for.",
              control: choices((nil, "No limit"), ("small", "Under 5 agents"), ("medium", "Under 10 agents"), ("large", "Under 50 agents"))),

        .init(key: "theme", group: .interface, title: "Theme", detail: "Colors in the terminal.",
              control: choices((nil, "Default"), ("auto", "Match the terminal"), ("dark", "Dark"), ("light", "Light"),
                               ("dark-daltonized", "Dark, colorblind-friendly"), ("light-daltonized", "Light, colorblind-friendly"),
                               ("dark-ansi", "Dark, terminal colors"), ("light-ansi", "Light, terminal colors")), legacy: true),
        .init(key: "tui", group: .interface, title: "Screen", detail: "Fullscreen doesn’t flicker.",
              control: choices((nil, "Claude Code picks"), ("fullscreen", "Fullscreen"), ("default", "Classic"))),
        .init(key: "editorMode", group: .interface, title: "Prompt keys", detail: "Key bindings while you type.",
              control: choices((nil, "Normal"), ("vim", "Vim"))),
        .init(key: "spinnerTipsEnabled", group: .interface, title: "Tips", detail: "Shown while Claude works.", control: .toggle(), standard: .bool(true)),
        .init(key: "showTurnDuration", group: .interface, title: "Time taken", detail: "Shown after each answer.", control: .toggle(), standard: .bool(true), legacy: true),
        .init(key: "showThinkingSummaries", group: .interface, title: "Thinking summaries", detail: "See them with Ctrl+O.", control: .toggle(), standard: .bool(false)),
        .init(key: "awaySummaryEnabled", group: .interface, title: "Recap when you’re back", detail: "One line on where the session was.", control: .toggle(), standard: .bool(true)),
        .init(key: "verbose", group: .interface, title: "Full tool output", detail: "Instead of a short summary.", control: .toggle(), standard: .bool(false), legacy: true),
        .init(key: "prefersReducedMotion", group: .interface, title: "Less motion", detail: "Calms the spinner and flashes.", control: .toggle(), standard: .bool(false)),
        .init(key: "respectGitignore", group: .interface, title: "Hide ignored files", detail: "In the @ file picker.", control: .toggle(), standard: .bool(true), legacy: true),

        .init(key: "preferredNotifChannel", group: .notifications, title: "On this Mac", detail: "When Claude finishes or needs you.",
              control: choices((nil, "Automatic"), ("terminal_bell", "Terminal bell"), ("iterm2", "iTerm2"), ("iterm2_with_bell", "iTerm2 with bell"),
                               ("ghostty", "Ghostty"), ("kitty", "Kitty"), ("notifications_disabled", "None")), legacy: true),
        .init(key: "agentPushNotifEnabled", group: .notifications, title: "Phone, when Claude decides", detail: "Needs Remote Control.", control: accountChoice, legacy: true),
        .init(key: "inputNeededNotifEnabled", group: .notifications, title: "Phone, when it needs you", detail: "Needs Remote Control.", control: accountChoice, legacy: true),
        .init(key: "remoteControlAtStartup", group: .notifications, title: "Remote Control", detail: "Connect when a session starts.", control: accountChoice, legacy: true),

        .init(key: "disableAllHooks", group: .system, title: "Hooks and status line", detail: "Your own commands that run by themselves.", control: .toggle(inverted: true), standard: .bool(false)),
        .init(key: "autoUpdatesChannel", group: .system, title: "Updates", detail: "Stable is about a week behind.",
              control: choices((nil, "Latest"), ("stable", "Stable"))),
    ]
}

enum RuleList: String, CaseIterable, Hashable {
    case allow, ask, deny

    var title: String {
        switch self {
        case .allow: return "Allow"
        case .ask: return "Ask first"
        case .deny: return "Never"
        }
    }
    var detail: String {
        switch self {
        case .allow: return "Runs without asking"
        case .ask: return "Always asks, even if it’s allowed"
        case .deny: return "Blocked. Wins over the other two"
        }
    }

    /// `Tool` or `Tool(what)`. Claude Code skips a rule it can't read.
    static func isValid(_ rule: String) -> Bool {
        guard let first = rule.first, first.isLetter || first == "*" else { return false }
        guard let open = rule.firstIndex(of: "(") else { return !rule.contains(")") && !rule.contains(" ") }
        return rule.hasSuffix(")") && rule.index(after: open) < rule.index(before: rule.endIndex) && !rule[..<open].contains(" ")
    }
}

/// Every settings file for one place, as it is on disk.
struct SettingsFiles: Equatable {
    struct File: Equatable {
        var url: URL
        /// Nil when there's no file.
        var text: String?
        /// What's wrong with it, when it can't be read as JSON.
        var problem: String?
    }

    var files: [SettingsLayer: File] = [:]
    private var legacyText = ""
    private var parsed: [SettingsLayer: [String: Any]] = [:]
    private var legacy: [String: Any] = [:]

    static func == (a: Self, b: Self) -> Bool { a.files == b.files && a.legacyText == b.legacyText }

    static func load(_ paths: Paths, project: String?) -> SettingsFiles {
        var result = SettingsFiles()
        for layer in SettingsLayer.allCases {
            guard let url = layer.url(paths, project: project) else { continue }
            let text = try? String(contentsOf: url, encoding: .utf8)
            result.files[layer] = File(url: url, text: text, problem: text.flatMap(problem))
            result.parsed[layer] = (try? readJSONObject(url)) ?? [:]
        }
        // That file changes all the time, so only what the fields use is kept.
        let all = (try? readJSONObject(paths.claudeJson)) ?? [:]
        for field in SettingField.all where field.legacy { result.legacy[field.key] = all[field.key] }
        result.legacyText = SettingField.all.filter(\.legacy).map { "\($0.key)=\(String(describing: result.legacy[$0.key]))" }.joined()
        return result
    }

    /// Nil when the text is fine. An empty file is fine too.
    static func problem(_ text: String) -> String? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        do {
            let json = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
            return json is [String: Any] ? nil : "It has to start with { and end with }."
        } catch {
            let info = (error as NSError).userInfo
            guard let offset = info["NSJSONSerializationErrorIndex"] as? Int else { return "That isn’t valid JSON." }
            let line = text.utf8.prefix(offset).filter { $0 == 0x0A }.count + 1
            return "That isn’t valid JSON. Look at line \(line)."
        }
    }

    func json(_ layer: SettingsLayer) -> [String: Any] { parsed[layer] ?? [:] }

    private func raw(_ path: [String], in json: [String: Any]) -> Any? {
        path.count == 1 ? json[path[0]] : (json[path[0]] as? [String: Any]).flatMap { raw(Array(path.dropFirst()), in: $0) }
    }

    func value(_ field: SettingField, in layer: SettingsLayer) -> SettingValue? {
        let found = SettingValue(raw(field.path, in: json(layer)))
        // Claude Code skips it there too.
        if layer != .user, field.userOnly || found.map(field.userOnlyValues.contains) == true { return nil }
        return found
    }

    struct Resolved: Equatable {
        var value: SettingValue?
        /// The file it comes from. Nil is Claude Code's own default.
        var source: SettingsLayer?
        /// A stronger file that sets something else.
        var overriddenBy: SettingsLayer?
    }

    /// What a field is, seen from one file: its own value, or what it inherits.
    func resolve(_ field: SettingField, at layer: SettingsLayer) -> Resolved {
        let order = SettingsLayer.allCases
        let index = order.firstIndex(of: layer)!
        let source = order[...index].last { value(field, in: $0) != nil }
        let found = source.flatMap { value(field, in: $0) } ?? (field.legacy ? SettingValue(legacy[field.key]) : nil) ?? field.standard
        let stronger = order[(index + 1)...].last { value(field, in: $0) != nil && value(field, in: $0) != found }
        return Resolved(value: found, source: source, overriddenBy: stronger)
    }

    /// What a field would be if this file didn't set it.
    func inherited(_ field: SettingField, at layer: SettingsLayer) -> SettingValue? {
        var without = self
        without.parsed[layer] = nil
        return without.resolve(field, at: layer).value
    }

    func rules(_ list: RuleList, in layer: SettingsLayer) -> [String] {
        (json(layer)["permissions"] as? [String: Any])?[list.rawValue] as? [String] ?? []
    }

    func environment(_ layer: SettingsLayer) -> [(name: String, value: String)] {
        (json(layer)["env"] as? [String: Any] ?? [:]).map { ($0.key, "\($0.value)") }.sorted { $0.name < $1.name }
    }

    struct Hook: Identifiable, Equatable {
        let id: Int
        let event: String
        let matcher: String
        let command: String
    }

    func hooks(_ layer: SettingsLayer) -> [Hook] {
        var result: [Hook] = []
        for (event, groups) in (json(layer)["hooks"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            for group in groups as? [[String: Any]] ?? [] {
                for hook in group["hooks"] as? [[String: Any]] ?? [] {
                    let what = hook["command"] ?? hook["url"] ?? hook["prompt"] ?? hook["type"] ?? ""
                    result.append(Hook(id: result.count, event: event, matcher: group["matcher"] as? String ?? "", command: "\(what)"))
                }
            }
        }
        return result
    }

    static let toolKeys: Set<String> = ["enabledPlugins", "allowedMcpServers", "deniedMcpServers", "skillOverrides"]

    /// Keys in the file that this page has no control for.
    func otherKeys(_ layer: SettingsLayer) -> [String] {
        let shown = Set(SettingField.all.map { $0.path[0] }).union(Self.toolKeys).union(["env", "hooks", "$schema"])
        return json(layer).keys.filter { !shown.contains($0) }.sorted()
    }
}

// MARK: - Writing

extension Engine {
    /// The project's own file is kept out of git, like every file Loadout makes there.
    private func editSettings(_ layer: SettingsLayer, project: String?, _ mutate: (inout [String: Any]) -> Void) throws {
        guard let url = layer.url(paths, project: project) else { return }
        try writer.editJSON(url, removeIfEmpty: layer != .user, mutate)
        if layer == .local, let project { GitExclude.exclude(".claude/settings.local.json", in: paths.folder(project)) }
    }

    /// Nil takes the key out, along with an object that's left empty.
    private static func put(_ value: Any?, at path: [String], in json: inout [String: Any]) {
        guard path.count > 1 else {
            json[path[0]] = value
            return
        }
        var inner = json[path[0]] as? [String: Any] ?? [:]
        put(value, at: Array(path.dropFirst()), in: &inner)
        json[path[0]] = inner.isEmpty ? nil : inner
    }

    func setSetting(_ field: SettingField, to value: SettingValue?, layer: SettingsLayer, project: String?) throws {
        try editSettings(layer, project: project) { Self.put(value?.json, at: field.path, in: &$0) }
    }

    func setRules(_ list: RuleList, _ rules: [String], layer: SettingsLayer, project: String?) throws {
        try editSettings(layer, project: project) { Self.put(rules.isEmpty ? nil : rules, at: ["permissions", list.rawValue], in: &$0) }
    }

    func setEnvironment(_ name: String, to value: String?, layer: SettingsLayer, project: String?) throws {
        try editSettings(layer, project: project) { Self.put(value, at: ["env", name], in: &$0) }
    }

    /// Writes a whole file, unless it changed since `base` was read.
    func saveText(_ text: String, to url: URL, base: String?) throws {
        let now = try? String(contentsOf: url, encoding: .utf8)
        // A file that's there but isn't text reads as missing.
        guard now == base, base != nil || !FileManager.default.fileExists(atPath: url.path) else { throw LoadoutError.editedElsewhere(url.lastPathComponent) }
        try writer.writeText(text, to: url)
    }
}
