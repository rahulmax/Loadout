import Foundation

/// A small Claude Code plugin that carries changes into sessions that are already open.
///
/// Claude Code connects a newly allowed MCP and picks up skill changes by itself. It
/// needs `/reload-plugins` for plugins, and it keeps an MCP that was turned off until
/// `/mcp disable` runs. Computer use and Chrome come and go only through `/mcp enable`
/// and `/mcp disable`, except that `/mcp disable computer-use` turns it off in every
/// project, so a session that should lose it has its tools refused instead. The add-on
/// runs those commands when Loadout asks, refuses those tools, and does nothing else.
/// It also carries the skill that tells an agent how to use `loadout` itself.
enum ReloadAddon {
    static let marketplace = "loadout"
    static let pluginID = "loadout-reload@loadout"
    static let version = "1.1.1"
    /// What sessions running an older add-on can't do: enable a server, refuse its tools.
    static let builtinsSince = "1.1.0"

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

    static func installedVersion(_ paths: Paths) -> String? {
        let installed = try? readJSONObject(paths.installedPlugins)
        return ((installed?["plugins"] as? [String: Any])?[pluginID] as? [[String: Any]])?.first?["version"] as? String
    }

    static func files(_ paths: Paths, command: String = LoadoutCommand.path) throws -> [(String, String)] {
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
            ("reload/skills/loadout/SKILL.md", LoadoutCommand.skill(command: command)),
        ]
    }

    private static func module(inbox: String) -> String {
        """
        import type { Register } from 'claude-code'

        // Written by Loadout. It only ever runs the commands below, and refuses the
        // tools of a server Loadout turned off in this session.
        const INBOX = \(inbox)
        const VERSION = '\(version)'
        const BUILTINS = ['computer-use', 'claude-in-chrome']

        type Request = { id: string; run: { command: string; args: string }[] }

        function allowed(command: string, args: string): boolean {
          if (command === 'reload-plugins') return args === ''
          if (command !== 'mcp') return false
          if (args.startsWith('disable ')) return args !== 'disable computer-use'
          return BUILTINS.some((name) => args === `enable ${name}`)
        }

        export const register: Register = (on) => {
          let blocked: string[] = []

          on('tool.call', async ($, e, next) => {
            const tool = String(e.tool)
            const server = blocked.find((name) => tool.startsWith(`mcp__${name}__`))
            if (server) return { deny: `${server} was turned off for this project in Loadout. It leaves this session when it restarts.` }
            return next(e)
          })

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
                  await $.fs.write(`${INBOX}/${session}.ready`, VERSION)
                  ready = session
                }
                try {
                  blocked = JSON.parse(await $.fs.read(`${INBOX}/${session}.block`)) as string[]
                } catch {
                  blocked = []
                }
                let text = ''
                try {
                  text = await $.fs.read(`${INBOX}/${session}.json`)
                } catch {
                  return
                }
                const request = JSON.parse(text) as Request
                if (handled[session] === request.id) return
                // A reload starts this module over, so the answer file says what's done.
                let done = ''
                try {
                  done = (await $.fs.read(`${INBOX}/${session}.done`)).trim()
                } catch {}
                handled[session] = request.id
                if (done === request.id) return
                for (const { command, args } of request.run) {
                  if (!allowed(command, args)) continue
                  try {
                    // A server that's back in the settings comes back by itself once the
                    // session reads them, and isn't listed for /mcp enable until then.
                    if (command === 'mcp' && args.startsWith('enable ')) {
                      const name = args.slice('enable '.length)
                      let listed = false
                      for (let attempt = 0; attempt < 5 && !listed; attempt++) {
                        const result = await $.mcp.connect(name)
                        if (result.isConnected) break
                        listed = result.reason !== 'unlisted' && result.reason !== 'failed'
                        if (!listed) await $.clock.sleep(1000)
                      }
                      if ((await $.mcp.connect(name)).isConnected) continue
                    }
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

    /// Brings an add-on installed by an older Loadout up to date. Returns what went wrong.
    static func update(_ paths: Paths) -> String? {
        do { try write(paths) } catch { return error.localizedDescription }
        let claude = ClaudeCommand.prefix(paths)
        _ = runLoginShell("\(claude) plugin marketplace update \(marketplace) 2>&1", cwd: paths.appSupport)
        let result = runLoginShell("\(claude) plugin update \(pluginID) 2>&1", cwd: paths.appSupport)
        if installedVersion(paths) == version { return nil }
        let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "The claude command didn’t answer." : text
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
    /// Computer use and Chrome, when on.
    var builtins: Set<String> = []

    init(_ inventory: Inventory) {
        for control in inventory.items[.claude, default: []].flatMap({ $0.controls + $0.companions }) {
            switch control.target {
            case .claudeServer: servers.formUnion(control.liveNames)
            case .claudePlugin(let id): if control.on { plugins.insert(id) }
            case .claudeBuiltin(let builtin): if control.on { builtins.insert(builtin.rawValue) }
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

    /// Computer use leaves a session this way: `/mcp disable computer-use` would turn it
    /// off in every project.
    var block: [String] = []
    /// Computer use is back on, so its tools aren't refused any more.
    var unblock: [String] = []

    /// The names `/mcp disable` gets. It records each one, and Loadout clears that after.
    var disabled: [String] { names("disable ") }
    /// `/mcp enable computer-use` also turns it on for the whole account, which Loadout puts back after.
    var enablesComputerUse: Bool { names("enable ").contains(ClaudeBuiltin.computerUse.rawValue) }
    /// Needs the add-on that came with Loadout's built-in rows.
    var needsBuiltins: Bool { !block.isEmpty || !unblock.isEmpty || !names("enable ").isEmpty }
    var isEmpty: Bool { run.isEmpty && block.isEmpty && unblock.isEmpty }

    private func names(_ verb: String) -> [String] {
        run.filter { $0.command == "mcp" && $0.args.hasPrefix(verb) }.map { String($0.args.dropFirst(verb.count)) }
    }

    enum CodingKeys: String, CodingKey { case id, run }

    /// Nil when the change doesn't reach this session. `blocked` is what the session
    /// already refuses, which comes back without running anything.
    static func between(_ old: LoadedSet, _ new: LoadedSet, id: String, blocked: Set<String> = []) -> ReloadRequest? {
        guard old != new else { return nil }
        var run: [Command] = []
        var block: [String] = [], unblock: [String] = []
        let computerUse = ClaudeBuiltin.computerUse.rawValue, chrome = ClaudeBuiltin.chrome.rawValue
        switch (old.builtins.contains(chrome), new.builtins.contains(chrome)) {
        case (true, false): run.append(Command(command: "mcp", args: "disable \(chrome)"))
        case (false, true): run.append(Command(command: "mcp", args: "enable \(chrome)"))
        default: break
        }
        switch (old.builtins.contains(computerUse), new.builtins.contains(computerUse)) {
        case (true, false): block.append(computerUse)
        case (false, true):
            if blocked.contains(computerUse) { unblock.append(computerUse) } else { run.append(Command(command: "mcp", args: "enable \(computerUse)")) }
        default: break
        }
        for name in old.servers.subtracting(new.servers).sorted() {
            // A plugin's own server leaves with the plugin.
            let owner = name.hasPrefix("plugin:") ? name.split(separator: ":").dropFirst().first.map(String.init) : nil
            if let owner, !new.plugins.contains(where: { $0.hasPrefix("\(owner)@") }) { continue }
            run.append(Command(command: "mcp", args: "disable \(name)"))
        }
        if old.plugins != new.plugins { run.append(Command(command: "reload-plugins", args: "")) }
        return ReloadRequest(id: id, run: run, block: block, unblock: unblock)
    }
}

/// Reads and writes the per-session files.
struct ReloadInbox {
    let folder: URL

    private func url(_ session: String, _ kind: String) -> URL { folder.appendingPathComponent("\(session).\(kind)") }

    func isListening(_ session: String) -> Bool { FileManager.default.fileExists(atPath: url(session, "ready").path) }

    /// The add-on version running there. The first one wrote "1".
    func version(_ session: String) -> String? {
        (try? String(contentsOf: url(session, "ready"), encoding: .utf8)).map { $0 == "1" ? "1.0.0" : $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Servers whose tools this session refuses.
    func blocked(_ session: String) -> Set<String> {
        guard let data = try? Data(contentsOf: url(session, "block")) else { return [] }
        return Set((try? JSONDecoder().decode([String].self, from: data)) ?? [])
    }

    func setBlocked(_ names: Set<String>, for session: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if names.isEmpty {
            try? FileManager.default.removeItem(at: url(session, "block"))
        } else {
            try JSONEncoder().encode(names.sorted()).write(to: url(session, "block"), options: .atomic)
        }
    }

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
        where ["json", "done", "ready", "block"].contains(file.pathExtension) && !open.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
