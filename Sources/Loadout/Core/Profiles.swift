import Foundation

/// A Claude login folder. Claude Code reads another one when `CLAUDE_CONFIG_DIR` points
/// at it, and each keeps its own servers, sign-ins and project history.
struct ClaudeProfile: Hashable, Identifiable {
    /// The folder's name, like `.claude-work`.
    let id: String
    let configDir: URL
    var json: URL { configDir.appendingPathComponent(".claude.json") }
    var displayPath: String { "~/\(id)" }
}

extension Paths {
    /// Folders beside `~/.claude` that share its settings. One with settings of its own
    /// would need its own switches, so Loadout leaves it alone.
    var otherProfiles: [ClaudeProfile] {
        let fm = FileManager.default
        let names = ((try? fm.contentsOfDirectory(atPath: home.path)) ?? []).filter { $0.hasPrefix(".claude-") }
        let shared = canonicalPath(claudeSettings.path)
        return names.sorted().compactMap { name in
            let dir = home.appendingPathComponent(name)
            guard fm.fileExists(atPath: dir.appendingPathComponent(".claude.json").path),
                  canonicalPath(dir.appendingPathComponent("settings.json").path) == shared else { return nil }
            return ClaudeProfile(id: name, configDir: dir)
        }
    }

    /// The standard login first, then the others.
    var allProfilePaths: [Paths] { [using(nil)] + otherProfiles.map(using) }

    func using(_ profile: ClaudeProfile?) -> Paths {
        var copy = self
        copy.profile = profile
        return copy
    }

    /// The login this project was last opened with.
    func forProject(_ project: String) -> Paths {
        let others = otherProfiles
        guard !others.isEmpty else { return using(nil) }
        let used = allProfilePaths.compactMap { paths in paths.lastUsed(project).map { (paths, $0) } }
        return used.max { $0.1 < $1.1 }?.0 ?? using(nil)
    }

    /// Claude Code keeps sessions in a folder named after the path, with everything
    /// but letters and digits turned into dashes. Its last change is the last use.
    func lastUsed(_ project: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: sessions(project).path))?[.modificationDate] as? Date
    }

    /// The folder only changes when a session starts. Its files change with every message,
    /// so this is the date to sort by.
    func lastActive(_ project: String) -> Date? {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: sessions(project), includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let written = files.filter { $0.pathExtension == "jsonl" }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        return (written + [lastUsed(project)].compactMap { $0 }).max()
    }

    private func sessions(_ project: String) -> URL {
        let encoded = String(project.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII ? Character(scalar) : "-"
        })
        return claudeSessions.appendingPathComponent(encoded)
    }
}

// MARK: - Open sessions

/// A Claude Code session that's running now, from the record each one keeps.
struct OpenSession: Hashable, Identifiable {
    let id: String
    let pid: pid_t
    let folder: String
    let updated: Date
    let interactive: Bool

    /// Scratch folders hold throwaway runs, not work worth following.
    var isScratch: Bool { ["/tmp/", "/private/tmp/", "/private/var/", "/var/folders/"].contains { folder.hasPrefix($0) } }
}

enum OpenSessions {
    static func load(_ paths: Paths, isAlive: (pid_t) -> Bool = { kill($0, 0) == 0 || errno == EPERM }) -> [OpenSession] {
        var result: [OpenSession] = []
        for profile in paths.allProfilePaths {
            let files = (try? FileManager.default.contentsOfDirectory(at: profile.openSessions, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "json" {
                guard let json = try? readJSONObject(file),
                      let id = json["sessionId"] as? String,
                      let pid = (json["pid"] as? NSNumber)?.int32Value,
                      let folder = json["cwd"] as? String, isAlive(pid) else { continue }
                let stamp = (json["updatedAt"] as? NSNumber ?? json["startedAt"] as? NSNumber)?.doubleValue ?? 0
                result.append(OpenSession(
                    id: id, pid: pid, folder: folder,
                    updated: Date(timeIntervalSince1970: stamp / 1000),
                    interactive: (json["kind"] as? String ?? "interactive") == "interactive"
                ))
            }
        }
        return result.sorted { $0.updated > $1.updated }
    }
}
