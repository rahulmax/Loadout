# Loadout (menu bar app)

A macOS menu bar app for controlling what Claude Code, Codex, Antigravity and Cursor load into context, as a default and per project.

## Why this exists

Every tool has its own switches, in its own files, with its own rules:

- `/skills` sets a skill to on, name-only, slash-only or off. It saves to that project's `.claude/settings.local.json`.
- `/mcp` disables a server for one project (`projects[<path>].disabledMcpServers` in `~/.claude.json`). A new folder starts with everything back on.
- `/plugin disable` removes the plugin's skills, agents and MCP servers. `skillOverrides` can't touch plugin skills, so it's the only switch for them.
- `deniedMcpServers` blocks a server everywhere, with no UI, and a project can't undo it. Connectors you never listed still load.
- One service, like Figma, can be a plugin, an MCP server and a claude.ai connector at once, plus separate entries in Codex and Cursor.

Loadout shows each service as one row, and each row can be set as the default or for one project.

## What it does

The menu bar shows a project and how much it loads, like **Synacor 14**: the plugins, MCPs and connectors, and skills that are on there. It follows the project of the Claude session used last, then the project open in Loadout, then Global.

Clicking it opens one wide panel. The sidebar sets what every switch changes: **Global**, a client, or a project. Each client lists its ten most recently used projects, with **Show all** for the rest, and **+2** by a project means two things are on there beyond Global and the client's usual tools. The page lists **Plugins**, **MCPs and connectors** and **Skills** together, three across, with one search (⌘F, arrows, Space) and an **All / On / Off** filter. Two rows come with Claude Code itself: **Computer use** goes on one project at a time (Claude Code keeps that in `~/.claude.json`), and **Claude in Chrome** has one switch on Global, which a project can turn off but not on. Codex, Antigravity and Cursor have their own tabs when they're installed. The panel closes when you click away, but stays open behind the folder picker and while you sign in. The **pin** (⌘P) keeps it open over other apps, and lets you drag it by its top bar and resize it.

- **MCPs.** One row per service, however many copies it has: a plugin's server, your own entry, a claude.ai connector. A service with several logins has a chip naming the one in use.
- **Skills.** **Auto** (the agent can pick it), **Manual** (only when you type `/name`), **Off**. **Name only** is on right-click. A skill that sets `disable-model-invocation` can't be Auto. Plugin skills follow their plugin.
- **Clients.** A client holds the logins its projects share and the tools a new project starts with. A project can still pick its own. A client doesn't choose the Claude login, so claude.ai connectors follow whichever login a project was last opened with.
- **Logins.** Adding one creates another entry for the service, like `figma-dbiz`, and signs in through the browser. In a project, Loadout allows the service and blocks the entries that aren't picked, so only one account connects.
- **Turn almost everything off…** (in the **…** menu) empties the global set except what you tick. Folders used in the last 30 days keep exactly what they have, and everything else starts nearly empty. **Put back what was on before…** undoes it later.
- **Settings.** The second tab on Global and on a project: model, permissions, context, terminal, notifications, environment. Each row shows its value, which file it comes from, and a way back. A project has two files, **Only me** (`settings.local.json`) and **Shared** (`settings.json`). Anything without a control stays as it is, and **Edit as text** opens the whole file with a JSON check.
- **CLAUDE.md.** The third tab lists every instruction file Claude loads there, with rules and `CLAUDE.local.md`, one card per section. The switch hides a section from Claude and leaves its text in the file. Open a card to edit it.
- **Open sessions.** With the add-on, which Loadout sets up the first time it runs, changes reach open Claude sessions by themselves a moment after the last switch, and the footer says how many reloaded. Only sessions a change affects are touched. Codex, Antigravity and the Cursor command line can't reload a running session, so the footer says how many of theirs to restart.
- **The `loadout` command.** The same switches from a terminal or an agent: `loadout status`, `loadout off figma`, `loadout on "computer use"`, `loadout follow figma`, `loadout skill better-ui manual`. Inside a Claude session it changes that session's project unless given `--project` or `--global`, and open sessions reload as they do from the panel, the one running it once its reply ends. Run from inside Codex, Antigravity or Cursor it changes that tool instead; `--tool` picks another. It's the app's own binary, `/Applications/Loadout.app/Contents/MacOS/Loadout`. The add-on carries a `loadout` skill, so Claude knows to use it when asked to turn something on or off. While Codex, Antigravity or Cursor is shown, Loadout also keeps a `loadout` skill in `~/.agents/skills`, where those three look, and takes it out when none is.
- **Ports.** The sidebar lists local dev servers (detection ported from [port-whisperer](https://github.com/LarsenCundric/port-whisperer)) with a health dot from a live HTTP/TCP probe. Click one to open, restart or stop it. Restart relaunches the same command in the same folder, detached so it survives Loadout quitting.

The sidebar shows folders with a config file for a tool: `.claude`, `CLAUDE.md` or `.mcp.json` for Claude, `.codex`, `AGENTS.md` or trust in Codex, `.agents` or `GEMINI.md` for Antigravity, `.cursor` or `.cursorrules` for Cursor. **Add project** adds any other folder for good. Desktop, Documents and Downloads aren't looked inside, since that can bring up a macOS permission prompt.

The footer says what was saved, and has **Undo** for each change this session. The **…** menu also holds presets.

## Per project, per tool

| | Claude Code | Codex | Antigravity | Cursor |
|---|---|---|---|---|
| MCP servers | Both ways | Both ways, trusted folders | Project can add; global ones stay on | Read only |
| claude.ai / ChatGPT connectors | Both ways | Both ways, trusted folders | None | None |
| Plugins | Both ways | Both ways, trusted folders | Global only, not offered | Not offered |
| Skills | Both ways | Through `.agents/skills` | Through `.agents/skills` | Through `.agents/skills` |

## The one-time switch

Claude Code's user deny list always wins, so a server blocked for all projects can't be turned on in one. Per-project control needs the reverse: an allowlist, so servers are off unless allowed. That also stops new connectors turning on by themselves.

Loadout never makes this change alone. A banner explains it and waits for **Switch**. It backs up `settings.json`, allows everything on today, and removes deny entries that match a known server, so nothing changes on the day. It waits until connector discovery has finished, because a connector it didn't know about would go off. **Undo** works straight after, and **Restore settings from before the switch** in the **…** menu works later. Before the switch, a project can still turn things off.

## Architecture

Single executable wrapped into a `.app` bundle with `LSUIElement=true`. SwiftUI views in an AppKit panel hung off an `NSStatusItem`.

**The tools' own files stay the source of truth.** Loadout keeps no profile of on/off choices that could drift, and reads everything back on each open. Its own `~/Library/Application Support/Loadout/state.json` holds only what no tool's config can: clients and login labels, presets, connector URLs, Antigravity servers turned off in a project, and where the backup is.

**Files:**
- `Sources/Loadout/App.swift` — entry point, debug snapshots
- `Sources/Loadout/Panel.swift` — menu bar item, the panel, when it opens and closes
- `Sources/Loadout/MainView.swift` — top bar, sidebar, footer, popups
- `Sources/Loadout/ToolsPage.swift`, `SettingsPage.swift`, `InstructionsPage.swift`, `ClientPage.swift`, `Dialogs.swift` — the pages and dialogs
- `Sources/Loadout/CodeEditor.swift` — plain text editing, without the Mac's curly quotes
- `Sources/Loadout/Theme.swift` — colors, type and shared controls
- `Sources/Loadout/Store.swift` — what the panel shows; runs each action as one undoable step
- `Sources/Loadout/SessionReloader.swift` — sends changes to open sessions
- `Sources/Loadout/Ports.swift` — scanner, health probing, stop/restart, grouping and views
- `Sources/Loadout/Core/Model.swift` — scope, tools, Claude rule matching, saved state
- `Sources/Loadout/Core/Items.swift` — turns what's configured into rows, with each one's logins and problems
- `Sources/Loadout/Core/Logins.swift`, `Profiles.swift` — clients, sign-in, other Claude login folders
- `Sources/Loadout/Core/Inventory.swift` — reads every tool's config
- `Sources/Loadout/Core/Engine.swift`, `GlobalOff.swift` — every write, per scope and per tool
- `Sources/Loadout/Core/ClaudeSettings.swift`, `Instructions.swift` — Claude's settings files and instruction files
- `Sources/Loadout/Core/Reload.swift` — the add-on and the files it reads
- `Sources/Loadout/Core/SessionReload.swift` — what each open session has to run, and the tidying up after
- `Sources/Loadout/Core/Command.swift` — the `loadout` command and the skill that explains it
- `Sources/Loadout/Core/OtherSessions.swift` — open Codex, Antigravity and Cursor command-line sessions
- `Sources/Loadout/Core/ConfigIO.swift` — atomic writes, undo, `.git/info/exclude`
- `Sources/Loadout/Core/TOML.swift` — line-based editor that keeps comments and formatting
- `Tests/LoadoutTests` — unit tests on a temp home, plus tests that ask the real `claude` and `codex` CLIs about what the engine wrote (fake `HOME` and `CODEX_HOME`; skipped if a CLI is absent)
- `docs/per-project-plan.md` — how each tool was tested, and the design that came from it
- `docs/intent-model.ts` — typed model of what Loadout manages, each intent and what it writes, the reload protocol, the rules that never bend and the facts they rest on. Type-checked, not compiled into the app; change it with the behaviour

**Where it writes:**

| Scope | Tool | File |
|---|---|---|
| Global | Claude Code | `~/.claude/settings.json` |
| Global | Codex | `~/.codex/config.toml` |
| Global | Antigravity | `~/.gemini/config/mcp_config.json` |
| Project | Claude Code | `<project>/.claude/settings.local.json`; clears a `/mcp` disable in `~/.claude.json` when you turn that server on |
| Project | Codex | `<project>/.codex/config.toml`. **Trust** adds the folder to `~/.codex/config.toml`, only when you press it |
| Project | Antigravity | `<project>/.agents/mcp_config.json` |
| Project | Skills for other tools | Links in `<project>/.agents/skills` |

Generated project files go in `.git/info/exclude`, unless the repo already tracks them. Skill links are only ever removed when they point at a skill folder Loadout knows, so real folders and other links are left alone. Undo restores each file only if nobody has changed it since. `~/.claude.json` changes constantly, so undo there re-applies just the one change instead.

**Reads:** `~/.claude/plugins/installed_plugins.json` and each plugin's `.mcp.json` and skills; `~/.claude/settings.json`; `~/.claude.json`; each project's `.claude/settings.json`, `settings.local.json`, `.mcp.json`, `.claude/skills`; the Codex, Antigravity and Cursor configs above. Connectors come from `claude --setting-sources project,local mcp list`, run from a folder Loadout owns, so the user lists can't hide any. Ports uses `lsof`, `ps` and a per-port probe.

**Open sessions.** Claude Code connects a newly allowed MCP and picks up skill changes by itself. It needs `/reload-plugins` for plugins, and `/mcp disable` to drop an MCP that's already connected. Computer use and Claude in Chrome come and go only through `/mcp enable` and `/mcp disable`. `/mcp disable computer-use` turns it off in every project, though, so a session that should lose it has its tools refused for the rest of the session instead, and `/mcp enable computer-use` also turns it on for the account, which Loadout puts back once the session has run it. The add-on is a small Claude Code plugin, `loadout-reload@loadout`, that runs those commands when Loadout leaves a request in `~/Library/Application Support/Loadout/reload`, refuses those tools, and does nothing else. A request the `loadout` command can't wait for is listed in `pending.list` there, and the panel or the next command tidies up after it. A session started before the add-on, or before its last update, picks it up after one `/reload-plugins`. It's installed at the first launch, once: taking it out, in the **…** menu or in Claude Code, is final, and so is a **Not now** from an older version. `/mcp disable` also records the server for the project, so Loadout clears that record afterwards.

**Other Claude logins.** Folders like `~/.claude-work` are read too, if their `settings.json` is a link to the one in `~/.claude`. Each keeps its own servers, sign-ins and project history.

**Settings and CLAUDE.md.** The fields, choices and defaults in `SettingField.all` come from Claude Code's settings reference, so a new setting is one line there. Values resolve user, then shared, then personal, and a value a project file may not set is skipped. A section that's off is wrapped in `<!-- loadout:off` … `-->`, because Claude Code drops block comments, and imports inside them, before Claude sees the file (checked on 2.1.346, in all five places an instruction file can be). The marker has to start its line. A section with `-->` in it can't be turned off. `AGENTS.md` has no switches, since other tools read it as it is.

## Claude Code rules worth knowing

Tested on Claude Code 2.1.316. Full results in `docs/per-project-plan.md`.

- Allow and deny lists merge across scopes. Deny wins.
- Allow by name doesn't work on connectors or plugin servers. Allow by URL does, and one URL rule covers every copy of a server.
- Stdio plugin servers are matched by `serverCommand`.
- `https://host/*` also matches a URL with no path.
- A project's `enabledPlugins` wins over the user's, both ways.

**What each skill state costs.** The listing carries a name and description per skill; the body loads only when used. Auto costs the description (capped at 1,536 characters), Name only just the name, Manual and Off nothing. On a large set, Claude Code may trim the least-used descriptions itself. Token figures in the panel are estimates, at four characters a token.

## Build & run

```bash
swift test                              # unit tests, plus real-CLI tests where installed
./build.sh                              # Loadout.app, ad-hoc signed
./build.sh --zip                        # also Loadout-<version>.zip for a release
open Loadout.app                        # run from current dir
cp -R Loadout.app /Applications/        # install
```

To review the panel without clicking through the menu bar, render every page in light and dark (debug builds only):

```bash
swift build && LOADOUT_SNAPSHOT=/tmp/loadout-shots .build/debug/Loadout
```

Snapshot runs never write. Add `LOADOUT_HOME=/path/to/fixture` to read a fake home folder, with `mcp-list.txt` in it standing in for `claude mcp list`, and `LOADOUT_SCOPE=/path/to/project` to render one project.

A fixture home also keeps the `claude` commands Loadout starts inside it, by pointing `CLAUDE_CONFIG_DIR` at its `.claude`.

UI scripting a debug build called `Loadout` drives the installed app and its real settings. Copy the binary to another name and use `LOADOUT_HOME` first.

Requires macOS 14+.

## Known limitations

- **Not notarized.** Releases are ad-hoc signed, so macOS blocks the first launch. Use **Open Anyway** in System Settings → Privacy & Security, or run `xattr -d com.apple.quarantine /Applications/Loadout.app`.
- **Skills synced from claude.ai** (`anthropic-skills:…`) aren't listed. Plugins synced from there are.
- **CLAUDE.md changes reach new sessions.** An open one reads the file again after `/compact`.
- **A reload waits for a busy session.** It gets to it when it's done.
- **Computer use turned off stays listed in an open session.** Its tools are refused until the session restarts.
- **Codex, Antigravity and the Cursor command line keep what they started with.** None of them can be told to reload from outside. Codex picks up skill changes by itself; for the rest, restart the session.
- **Cursor is read only.** It keeps MCP on/off in its own app state. It still gets skills through `.agents/skills`.
- **Antigravity has no working per-project off.** `disabled: true` in a workspace file didn't stop the server when tested, so off removes the entry and Loadout remembers it. A server in the global file stays on in every project until it's off in Global.
- **Antigravity plugins are global.** Not offered per project.
- **Codex needs trust.** It ignores a project's `.codex/config.toml` until the folder is trusted. Loadout says so and offers the button.
- **Codex connectors show an ID, not a name.** `config.toml` holds only the ID.
- **Secrets are never copied.** A server with `env`, `headers`, a token in its arguments or plugin-relative paths can't be added to another tool. Connectors aren't copied either, since their sign-in belongs to claude.ai.
- **Plugin stdio servers using `${CLAUDE_PLUGIN_ROOT}`** are matched on the expanded path. None were installed to test this against.
- **A plugin's server can't stay on with the plugin off.** The two are one thing to Claude Code.
- **Skills linked for other tools share their state.** A link exists when a skill is on Auto. Manual has no equivalent there.
- **Repo-level settings are respected, not changed.** A block in a repo's `.claude/settings.json` shows as a lock naming the file.
- **Undo lasts for the session.**
- **Token figures cover skill descriptions only.** MCP tool names and server instructions aren't measured.
- **After the switch, a new connector or `.mcp.json` server stays off** until you turn it on. That's the point of it, but it can surprise you.
- **Upgrading from `_disabledMcpServers`** — very old versions parked servers in a custom key. On launch, Loadout backs up `~/.claude.json` once to `~/.claude.json.loadout-backup`, and moves them back, off.
- **Restart needs a known cwd** — restart re-invokes the exact command line `ps` reports in the exact directory `lsof` reports as its cwd. If a process can't report a cwd (already dead, sandboxed, permissions), restart is disabled for that row with an explanation in its tooltip. It does not restore env vars the original shell had beyond what login-shell (`zsh -l`) sourcing provides.
- **Ports health probe is best-effort** — an HTTP GET to `http://127.0.0.1:<port>/`, falling back to a raw TCP connect for non-HTTP services (databases, etc). A service that accepts TCP but hangs on the health path can read as healthy even if the app logic is stuck.
