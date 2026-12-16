import Foundation

/// The `loadout` skill for Codex, Antigravity and Cursor. All three read user skills
/// from `~/.agents/skills`, and Claude Code doesn't, so one copy there reaches them and
/// Claude keeps the one in its add-on. It's there while one of them is shown in Loadout.
/// A `loadout` folder Loadout didn't write is never touched.
enum AgentSkill {
    static let marker = "Written by Loadout"

    static func folder(_ paths: Paths) -> URL { paths.home.appendingPathComponent(".agents/skills/loadout") }

    static func wanted(_ state: AppState, _ paths: Paths) -> Bool {
        [Harness.codex, .antigravity, .cursor].contains { state.manages($0, paths: paths) }
    }

    static func sync(_ paths: Paths, state: AppState, command: String = LoadoutCommand.path) throws {
        let fm = FileManager.default
        let folder = folder(paths)
        let file = folder.appendingPathComponent("SKILL.md")
        let existing = try? String(contentsOf: file, encoding: .utf8)
        var isFolder: ObjCBool = false
        let present = fm.fileExists(atPath: folder.path, isDirectory: &isFolder)
        if present, !isFolder.boolValue || existing?.contains(marker) != true { return }

        if wanted(state, paths) {
            let text = LoadoutCommand.agentSkill(command: command)
            guard existing != text else { return }
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file, options: .atomic)
        } else if existing != nil {
            try fm.removeItem(at: file)
            if (try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try fm.removeItem(at: folder) }
        }
    }
}
