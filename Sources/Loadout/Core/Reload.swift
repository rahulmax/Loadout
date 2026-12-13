import Foundation

/// A small Claude Code plugin that carries changes into sessions that are already open.
///
/// Claude Code connects a newly allowed MCP and picks up skill changes by itself. It
/// needs `/reload-plugins` for plugins, and it keeps an MCP that was turned off until
/// `/mcp disable` runs. The add-on runs those two commands when Loadout asks, and
/// nothing else.
enum ReloadAddon {
    static let marketplace = "loadout"
    static let pluginID = "loadout-reload@loadout"
    static let version = "1.0.0"

    static func folder(_ paths: Paths) -> URL { paths.appSupport.appendingPathComponent("claude-addon") }
    /// One file per session: `<id>.json` is the request, `<id>.done` the answer and
    /// `<id>.ready` says the add-on is running there.
    static func inbox(_ paths: Paths) -> URL { paths.appSupport.appendingPathComponent("reload") }

    static func isInstalled(_ paths: Paths) -> Bool {
        guard let installed = try? readJSONObject(paths.installedPlugins),
              (installed["plugins"] as? [String: Any])?[pluginID] != nil,
              let settings = try? readJSONObject(paths.claudeSettings) else { return false }
        return (settings["enabledPlugins"] as? [String: Any])?[pluginID] as? Bool == true
    }

    static func files(_ paths: Paths) throws -> [(String, String)] {
        func json(_ value: [String: Any]) throws -> String { String(decoding: try encodeJSONObject(value), as: UTF8.self) }
        let inboxLiteral = String(decoding: try JSONEncoder().encode(inbox(paths).path), as: UTF8.self)
        let about = "Applies changes made in Loadout to sessions that are already open."
        return [
            (".claude-plugin/marketplace.json", try json([
                "name": marketplace,
                "owner": ["name": "Loadout"],
                "plugins": [["name": "loadout-reload", "source": "./reload", "description": about]],
            ])),
            ("reload/.claude-plugin/plugin.json", try json([
                "name": "loadout-reload", "version": version, "description": about, "author": ["name": "Loadout"],
            ])),
            ("reload/hooks/hooks.json", try json(["modules": ["./register.ts"]])),
            ("reload/hooks/register.ts", module(inbox: inboxLiteral)),
        ]
    }

    private static func module(inbox: String) -> String {
        """
        import type { Register } from 'claude-code'

        // Written by Loadout. It only ever runs the two commands below.
        const INBOX = \(inbox)
        const ALLOWED = ['reload-plugins', 'mcp']

        type Request = { id: string; run: { command: string; args: string }[] }

        export const register: Register = (on) => {
          on('session.start', async ($, e, next) => {
            const handled: Record<string, string> = {}
            let ready = ''
            let busy = false
            $.clock.every(1000, async () => {
              if (busy) return
              busy = true
              try {
                const session = await $.session.id()
                if (ready !== session) {
                  await $.fs.write(`${INBOX}/${session}.ready`, '1')
                  ready = session
                }
                let text = ''
                try {
                  text = await $.fs.read(`${INBOX}/${session}.json`)
                } catch {
                  return
                }
                const request = JSON.parse(text) as Request
                if (handled[session] === request.id) return
                handled[session] = request.id
                for (const { command, args } of request.run) {
                  if (!ALLOWED.includes(command)) continue
                  if (command === 'mcp' && !args.startsWith('disable ')) continue
                  try {
                    await $.command.run({ command, args })
                  } catch (error) {
                    $.ui.log(`Loadout could not run /${command}: ${String(error)}`)
                  }
                }
                await $.fs.write(`${INBOX}/${session}.done`, request.id)
              } catch {
                // A half-written file parses on the next tick.
              } finally {
                busy = false
              }
            })
            return next(e)
          })
        }

        """
    }

    static func write(_ paths: Paths) throws {
        for (name, text) in try files(paths) {
            let url = folder(paths).appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
        }
        try FileManager.default.createDirectory(at: inbox(paths), withIntermediateDirectories: true)
    }

    /// Installs it the way any plugin is installed. Returns what went wrong, or nil.
    static func install(_ paths: Paths) -> String? {
        do { try write(paths) } catch { return error.localizedDescription }
        let claude = ClaudeCommand.prefix(paths)
        let added = runLoginShell("\(claude) plugin marketplace add \(shellQuote(folder(paths).path)) 2>&1", cwd: paths.appSupport)
        let result = runLoginShell("\(claude) plugin install \(pluginID) 2>&1", cwd: paths.appSupport)
        if isInstalled(paths) { return nil }
        let text = (result.output.isEmpty ? added.output : result.output).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "The claude command didn’t answer." : text
    }

    static func remove(_ paths: Paths) {
        let claude = ClaudeCommand.prefix(paths)
        _ = runLoginShell("\(claude) plugin uninstall \(pluginID); \(claude) plugin marketplace remove \(marketplace)", cwd: paths.appSupport)
        try? FileManager.default.removeItem(at: folder(paths))
        try? FileManager.default.removeItem(at: inbox(paths))
    }
}

/// What a session has loaded, as far as Loadout's switches go.
struct LoadedSet: Equatable {
    var servers: Set<String> = []
    var plugins: Set<String> = []
    var skills: [String: SkillOverride] = [:]

    init(_ inventory: Inventory) {
        for control in inventory.items[.claude, default: []].flatMap({ $0.controls + $0.companions }) {
            switch control.target {
            case .claudeServer: servers.formUnion(control.liveNames)
            case .claudePlugin(let id): if control.on { plugins.insert(id) }
            default: break
            }
        }
        for skill in inventory.skills { skills[skill.key] = skill.state }
    }

    init() {}
}

struct ReloadRequest: Codable, Equatable {
    struct Command: Codable, Equatable {
        let command: String
        let args: String
    }

    var id: String
    var run: [Command]

    /// The names `/mcp disable` gets. It records each one, and Loadout clears that after.
    var disabled: [String] {
        run.filter { $0.command == "mcp" }.map { String($0.args.dropFirst("disable ".count)) }
    }

    /// Nil when the change doesn't reach this session.
    static func between(_ old: LoadedSet, _ new: LoadedSet, id: String) -> ReloadRequest? {
        guard old != new else { return nil }
        var run: [Command] = []
        for name in old.servers.subtracting(new.servers).sorted() {
            // A plugin's own server leaves with the plugin.
            let owner = name.hasPrefix("plugin:") ? name.split(separator: ":").dropFirst().first.map(String.init) : nil
            if let owner, !new.plugins.contains(where: { $0.hasPrefix("\(owner)@") }) { continue }
            run.append(Command(command: "mcp", args: "disable \(name)"))
        }
        if old.plugins != new.plugins { run.append(Command(command: "reload-plugins", args: "")) }
        return ReloadRequest(id: id, run: run)
    }
}

/// Reads and writes the per-session files.
struct ReloadInbox {
    let folder: URL

    private func url(_ session: String, _ kind: String) -> URL { folder.appendingPathComponent("\(session).\(kind)") }

    func isListening(_ session: String) -> Bool { FileManager.default.fileExists(atPath: url(session, "ready").path) }

    func send(_ request: ReloadRequest, to session: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(request).write(to: url(session, "json"), options: .atomic)
    }

    func answer(_ session: String) -> String? {
        (try? String(contentsOf: url(session, "done"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Closed sessions leave their files behind.
    func prune(keeping open: Set<String>) {
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where ["json", "done", "ready"].contains(file.pathExtension) && !open.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
