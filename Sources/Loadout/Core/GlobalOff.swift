import Foundation

/// Turns nearly everything off for every project at once, while the projects in use
/// keep exactly what they have now.
enum GlobalOff {
    struct Summary: Equatable {
        var turnedOff = 0
        var projects = 0
    }

    static func isManifest(_ paths: Paths, _ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("files.json").path)
    }

    /// `keep` holds the row ids that stay on everywhere.
    static func apply(_ engine: Engine, keep: Set<String>, projects: [String], now: Date = Date()) throws -> Summary {
        let paths = engine.paths
        if engine.writer.readOnly { throw LoadoutError.readOnly("settings.json") }
        let loader = InventoryLoader(paths: paths, state: engine.state)
        // Read every project before anything changes: what's on there partly comes from
        // the global settings this is about to empty.
        let kept = try projects.map { project -> (String, Inventory) in
            (project, try loader.load(scope: .project(project), counts: false))
        }
        let global = try loader.load(scope: .allProjects, counts: false)
        let backup = try saveBackup(paths, projects: projects, now: now)

        var summary = Summary(turnedOff: 0, projects: projects.count)
        try engine.writer.editJSON(paths.claudeSettings) { json in
            var plugins = json["enabledPlugins"] as? [String: Any] ?? [:]
            var skills = json["skillOverrides"] as? [String: Any] ?? [:]
            var allow: [[String: Any]] = []
            // Built-in servers aren't in settings.json. Computer use is never on everywhere,
            // and Chrome keeps its own switch.
            for item in global.items[.claude] ?? [] where !item.isBuiltin {
                let stays = keep.contains(item.id)
                if item.on && !stays { summary.turnedOff += 1 }
                for control in item.controls + item.companions {
                    switch control.target {
                    case .claudePlugin(let id): plugins[id] = stays
                    case .claudeServer(let ref):
                        if stays, let rule = ref.allowRule { allow.append(rule.json) }
                    default: break
                    }
                }
            }
            for skill in global.skills where skill.source == .user {
                if keep.contains("skill.\(skill.key)") { continue }
                if skill.state != .off { summary.turnedOff += 1 }
                skills[skill.key] = SkillOverride.off.rawValue
            }
            json["allowedMcpServers"] = allow
            json["enabledPlugins"] = plugins
            json["skillOverrides"] = skills
            // The allowlist does this job now, and a global deny would beat every project.
            json.removeValue(forKey: "deniedMcpServers")
        }

        for (project, inventory) in kept {
            let scope = Scope.project(project)
            for item in inventory.items[.claude] ?? [] where item.on && !item.isBuiltin && !keep.contains(item.id) {
                try engine.setItem(item, on: true, scope: scope)
            }
            let skills = inventory.skills.filter { $0.source == .user && $0.state != .off && !keep.contains("skill.\($0.key)") }
            for (state, group) in Dictionary(grouping: skills, by: \.state) {
                try engine.setSkills(group, to: state, scope: scope)
            }
        }
        // Every project linked before gets its links matched to the new defaults, not only the kept ones.
        try engine.syncLinkedProjects()
        engine.state.globalOffBackup = backup.path
        try engine.state.save(paths)
        return summary
    }

    /// Copies every file this touches into one folder, with a list of where each goes.
    private static func saveBackup(_ paths: Paths, projects: [String], now: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let folder = paths.backups.appendingPathComponent("before-global-off-\(formatter.string(from: now))")
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var manifest: [String: String] = [:]
        for (index, url) in ([paths.claudeSettings] + projects.map(paths.claudeLocal)).enumerated() {
            // An empty name means there was no file, so restoring removes it.
            guard fm.fileExists(atPath: url.path) else {
                manifest[url.path] = ""
                continue
            }
            let name = "\(index)-\(url.lastPathComponent)"
            try? fm.removeItem(at: folder.appendingPathComponent(name))
            try fm.copyItem(at: url.resolvingSymlinksInPath(), to: folder.appendingPathComponent(name))
            manifest[url.path] = name
        }
        try encodeJSONObject(manifest).write(to: folder.appendingPathComponent("files.json"), options: .atomic)
        return folder
    }

    /// Puts the switches back as they were. Other settings changed since then stay.
    static func restore(_ engine: Engine) throws {
        guard let path = engine.state.globalOffBackup else { return }
        let folder = URL(fileURLWithPath: path)
        let manifest = try readJSONObject(folder.appendingPathComponent("files.json")) as? [String: String] ?? [:]
        let keys = ["allowedMcpServers", "deniedMcpServers", "enabledPlugins", "skillOverrides"]
        for (path, name) in manifest {
            let url = URL(fileURLWithPath: path)
            let isGlobal = path == engine.paths.claudeSettings.path
            guard isGlobal || FileManager.default.fileExists(atPath: url.deletingLastPathComponent().deletingLastPathComponent().path) else { continue }
            let before = name.isEmpty ? [:] : try readJSONObject(folder.appendingPathComponent(name))
            try engine.writer.editJSON(url, removeIfEmpty: !isGlobal) { json in
                let addon = (json["enabledPlugins"] as? [String: Any])?[ReloadAddon.pluginID]
                for key in keys {
                    if let value = before[key] { json[key] = value } else { json.removeValue(forKey: key) }
                }
                if isGlobal, let addon {
                    var plugins = json["enabledPlugins"] as? [String: Any] ?? [:]
                    plugins[ReloadAddon.pluginID] = addon
                    json["enabledPlugins"] = plugins
                }
            }
        }
        try engine.syncLinkedProjects()
        engine.state.globalOffBackup = nil
        try engine.state.save(engine.paths)
    }
}
