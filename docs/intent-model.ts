/**
 * Loadout's intent model: what exists, what people want to do with it, what each
 * intent writes, how it reaches running sessions, and the rules that never bend.
 *
 * This is a specification, not code that runs. It's written as TypeScript so it can
 * be type-checked, and read by people and agents, apart from the Swift app. The
 * `satisfies` checks mean a new tool or intent can't be added without its entry.
 *
 * Check it with:  pnpm --package=typescript@5.6 dlx tsc --strict --noEmit --target es2022 docs/intent-model.ts
 *
 * Keep it true. When the app's behaviour changes, change this file in the same commit.
 */

// ─────────────────────────────────────────────────────────────────────────────
// 1. The tools Loadout manages
// ─────────────────────────────────────────────────────────────────────────────

export type ToolId = 'claude' | 'codex' | 'antigravity' | 'cursor'

/** How far a tool lets a project differ from the default, for one kind of thing. */
export type PerProject =
  | { kind: 'both-ways' } // a project can turn it on or off
  | { kind: 'off-only'; why: string } // a project can turn it off, not on
  | { kind: 'by-workaround'; how: string } // no switch, so Loadout does something else
  | { kind: 'none'; why: string } // global only
  | { kind: 'read-only'; why: string } // Loadout can only list it

/** What happens in a session that's already running when the file changes. */
export type LiveReload =
  | { kind: 'by-itself' } // the tool picks it up on its own
  | { kind: 'by-command'; commands: string[] } // the add-on runs these in the session
  | { kind: 'refused-until-restart'; how: string } // kept, but its tools refused
  | { kind: 'restart'; why: string } // nothing reaches it: the person restarts

export interface ToolCapabilities {
  label: string
  /** Files in a folder that make it a project for this tool. */
  projectMarkers: string[]
  plugins: PerProject | null
  mcps: PerProject
  skills: PerProject | null
  live: { mcpOn: LiveReload; mcpOff: LiveReload; plugins: LiveReload | null; skills: LiveReload | null }
  /** Something the person has to do before a project's file counts. */
  projectGate?: { what: string; action: Intent['kind'] }
}

export const tools = {
  claude: {
    label: 'Claude Code',
    projectMarkers: ['.claude', 'CLAUDE.md', '.mcp.json'],
    plugins: { kind: 'both-ways' },
    mcps: { kind: 'both-ways' },
    skills: { kind: 'both-ways' },
    live: {
      mcpOn: { kind: 'by-itself' },
      mcpOff: { kind: 'by-command', commands: ['/mcp disable <name>'] },
      plugins: { kind: 'by-command', commands: ['/reload-plugins'] },
      skills: { kind: 'by-itself' },
    },
  },
  codex: {
    label: 'Codex',
    projectMarkers: ['.codex', 'AGENTS.md'],
    plugins: { kind: 'both-ways' },
    mcps: { kind: 'both-ways' },
    skills: { kind: 'by-workaround', how: 'Linked into <project>/.agents/skills. [[skills.config]] had no effect.' },
    live: {
      mcpOn: { kind: 'restart', why: 'No config watcher; a plain TUI exposes no socket.' },
      mcpOff: { kind: 'restart', why: 'Same.' },
      plugins: { kind: 'restart', why: 'Same.' },
      skills: { kind: 'by-itself' },
    },
    projectGate: { what: 'Codex ignores <project>/.codex until the folder is trusted.', action: 'trust-codex-project' },
  },
  antigravity: {
    label: 'Antigravity',
    projectMarkers: ['.agents', 'GEMINI.md'],
    plugins: { kind: 'none', why: 'Docs say nothing about per-project plugins.' },
    mcps: { kind: 'by-workaround', how: 'disabled: true still started, so off removes the entry and Loadout remembers it.' },
    skills: { kind: 'by-workaround', how: 'Linked into <project>/.agents/skills.' },
    live: {
      mcpOn: { kind: 'restart', why: 'Its refresh call needs a token only the session holds.' },
      mcpOff: { kind: 'restart', why: 'Same.' },
      plugins: null,
      skills: { kind: 'restart', why: 'Not tested.' },
    },
  },
  cursor: {
    label: 'Cursor',
    projectMarkers: ['.cursor', '.cursorrules'],
    plugins: null,
    mcps: { kind: 'read-only', why: 'Cursor keeps MCP on/off in its own app state, not a file.' },
    skills: { kind: 'by-workaround', how: 'Linked into <project>/.agents/skills.' },
    live: {
      mcpOn: { kind: 'by-itself' }, // the editor watches mcp.json; cursor-agent restarts
      mcpOff: { kind: 'by-itself' },
      plugins: null,
      skills: { kind: 'restart', why: 'Not tested.' },
    },
  },
} as const satisfies Record<ToolId, ToolCapabilities>

// ─────────────────────────────────────────────────────────────────────────────
// 2. What exists
// ─────────────────────────────────────────────────────────────────────────────

/** An absolute folder path, as the tools key it: realpath, so /tmp/x is /private/tmp/x. */
export type ProjectPath = string & { readonly __brand: 'ProjectPath' }

/** What a switch changes. A client is a grouping, never a scope of its own. */
export type Scope = { kind: 'global' } | { kind: 'project'; path: ProjectPath }

/** What the sidebar can open. A client page edits the client, not files. */
export type Page = { kind: 'global' } | { kind: 'client'; clientId: string } | { kind: 'project'; path: ProjectPath }

export interface Project {
  path: ProjectPath
  /** Newest session file or the folder's date. Sorts the sidebar; ten shown per client. */
  lastActive: Date | null
  clientId: string | null
  /** Service key → login entry this project uses instead of its client's. */
  loginOverrides: Record<string, string>
  /** Added by hand, so it's listed even without a marker file. */
  addedByHand: boolean
  hiddenByHand: boolean
}

/** A company or team the person works for. Holds what its projects share. */
export interface Client {
  id: string
  name: string
  /** Service key → the login entry its projects sign in with. */
  logins: Record<string, string>
  /** Row ids a project starts with when it joins the client. */
  usual: string[]
}

/**
 * One real-world tool, like Figma. It can exist as a plugin, an MCP server and a
 * claude.ai connector at once, in several tools: Loadout shows it as one row per tool.
 */
export interface Service {
  key: string // e.g. "url:mcp.figma.com" or "name:scrapling"
  name: string
  rows: Row[]
}

/** One row in one tool's list: a plugin, or an MCP with every copy and login it has. */
export interface Row {
  id: string
  tool: ToolId
  kind: 'plugin' | 'mcp'
  name: string
  on: boolean
  /** This project sets it, instead of following Global. */
  setHere: boolean
  lock: Lock | null
  alert: Alert | null
  login: LoginChoice | null
  controls: Control[]
}

/** One thing a file can switch. A row has one or more. */
export type Control = { id: string; target: ControlTarget; definedIn: Source[] }

export type ControlTarget =
  | { kind: 'claude-plugin'; pluginId: string } // enabledPlugins
  | { kind: 'claude-server'; names: string[]; urls: string[]; command: string[] | null } // allow/deny rules
  | { kind: 'claude-builtin'; which: 'computer-use' | 'claude-in-chrome' }
  | { kind: 'codex-plugin'; id: string }
  | { kind: 'codex-app'; id: string }
  | { kind: 'codex-server'; name: string; definedGlobally: boolean }
  | { kind: 'antigravity-server'; name: string; definedGlobally: boolean }
  | { kind: 'cursor-server'; name: string } // listed only

export type Source =
  | { kind: 'user-config' } // e.g. mcpServers in ~/.claude.json
  | { kind: 'project-config' } // .mcp.json, .codex/config.toml, .agents/mcp_config.json
  | { kind: 'plugin'; pluginId: string }
  | { kind: 'connector'; login: string } // claude.ai, per Claude login
  | { kind: 'builtin' }

/** Why a switch can't move here, always with the way out. */
export interface Lock {
  reason: LockReason
  /** Shown to the person in plain words. */
  says: string
  fix?: 'trust-codex' | 'switch-to-default-off' | 'open-a-project' | 'turn-on-in-global' | 'edit-that-file'
}

export type LockReason =
  | 'blocked-by-repo-settings' // .claude/settings.json in the repo denies it
  | 'blocked-everywhere-by-user' // deniedMcpServers in ~/.claude/settings.json
  | 'per-project-only' // computer use has no Global switch
  | 'off-everywhere-from-slash-mcp' // computerUseChoices says off
  | 'project-cannot-turn-on' // Chrome is off in Global
  | 'codex-untrusted'
  | 'defined-globally-in-antigravity'
  | 'cursor-read-only'
  | 'plugin-follows-plugin' // a plugin's skill follows its plugin

export type Alert = 'sign-in' | 'login-expired' | 'token-rejected' | 'cant-connect' | 'plugin-server-not-allowed'

/** A service with more than one login, like figma and figma-dbiz. */
export interface LoginChoice {
  options: string[] // entry names
  inUse: string
  from: 'project' | 'client' | 'only-one' | 'claude-login' // claude.ai connectors follow the Claude login
}

/** A skill, in Claude Code's terms and in the panel's. */
export interface Skill {
  key: string
  source: 'user' | 'project' | 'plugin'
  state: SkillState
  setHere: boolean
  /** The skill sets disable-model-invocation, so it can't be Auto. */
  authorManualOnly: boolean
  /** Estimated tokens its listing costs, at four characters a token. */
  tokens: number
}

export type SkillState = 'auto' | 'name-only' | 'manual' | 'off'

/** The value written to skillOverrides for each state. */
export const skillOverrideValue = {
  auto: 'on', // and, on Global, no entry at all
  'name-only': 'name-only',
  manual: 'user-invocable-only',
  off: 'off',
} as const satisfies Record<SkillState, string>

/** What a skill's listing costs in every session where it's loaded. */
export const skillCost = {
  auto: 'description, capped at 1,536 characters',
  'name-only': 'name only',
  manual: 'nothing',
  off: 'nothing',
} as const satisfies Record<SkillState, string>

/** A Claude login folder: ~/.claude, or one beside it whose settings.json links to it. */
export interface ClaudeLogin {
  id: string // "" for ~/.claude, ".claude-work" for ~/.claude-work
  configDir: string
  /** Keeps its own servers, sign-ins, connectors and project history. */
  claudeJson: string
}

// ─────────────────────────────────────────────────────────────────────────────
// 3. How "on" is decided
// ─────────────────────────────────────────────────────────────────────────────

/**
 * For one row in one project, the first layer that says something wins. Loadout
 * never stores the answer: every read works it out again from the tools' files.
 */
export const resolution = {
  claude: [
    'A deny anywhere wins: repo .claude/settings.json, then ~/.claude/settings.json, then the project-local file.',
    'With an allowlist in ~/.claude/settings.json, a server loads only if some layer allows it.',
    'A project-local allow turns on what Global leaves off; a project-local deny turns off what Global leaves on.',
    "/mcp's own per-project disabledMcpServers in ~/.claude.json turns a server off until cleared.",
    "A project's enabledPlugins wins over the user's, both ways.",
    'skillOverrides: project-local, then user. Plugin skills follow their plugin.',
    'Computer use: on only if the project lists it in enabledMcpServers and computerUseChoices is not off.',
    'Chrome: on if claudeInChromeDefaultEnabled is true for the Claude login and no deny names it.',
  ],
  codex: [
    '<project>/.codex/config.toml, if the folder is trusted, then ~/.codex/config.toml. `enabled` flips either way.',
  ],
  antigravity: ['Workspace .agents/mcp_config.json adds servers. A server in the global file is on everywhere.'],
  cursor: ['Its own app state. Loadout reads the files only to list.'],
} as const satisfies Record<ToolId, readonly string[]>

/** Which login a project signs in with for a service. */
export const loginResolution = [
  'The project’s own pick (Project.loginOverrides).',
  'Its client’s pick (Client.logins).',
  'The one entry, when there is only one.',
  'For claude.ai connectors: whichever Claude login the project was last opened with. A client can’t choose this.',
] as const

/** What the sidebar's badge means for a project. */
export interface ProjectCount {
  total: number
  /** On here beyond Global and the client's usual tools: "+N". Chrome never counts. */
  added: string[]
  /** On in Global, turned off by this project's own choice: "−N". Missing from its login doesn't count. */
  turnedOff: string[]
}

// ─────────────────────────────────────────────────────────────────────────────
// 4. Intents: what a person, or an agent for them, wants to do
// ─────────────────────────────────────────────────────────────────────────────

export type Intent =
  // Rows
  | { kind: 'set-row'; rowId: string; on: boolean; scope: Scope }
  | { kind: 'follow-global'; rowId: string; project: ProjectPath }
  | { kind: 'set-service'; serviceKey: string; on: boolean; scope: Scope } // every tool's row at once
  // Skills
  | { kind: 'set-skill'; key: string; state: SkillState; scope: Scope }
  | { kind: 'follow-global-skill'; key: string; project: ProjectPath }
  // Clients and logins
  | { kind: 'create-client'; name: string }
  | { kind: 'assign-client'; project: ProjectPath; clientId: string | null }
  | { kind: 'set-client-login'; clientId: string; serviceKey: string; login: string | null }
  | { kind: 'set-client-usual'; clientId: string; rowIds: string[] }
  | { kind: 'pick-login'; project: ProjectPath; serviceKey: string; login: string | null }
  | { kind: 'add-login'; serviceKey: string; label: string }
  // Bulk and one-time
  | { kind: 'turn-almost-everything-off'; keep: string[] }
  | { kind: 'put-back-before-everything-off' }
  | { kind: 'switch-to-default-off' } // writes the allowlist migration
  | { kind: 'undo-switch-to-default-off' }
  | { kind: 'save-preset'; name: string }
  | { kind: 'apply-preset'; name: string; scope: Scope }
  | { kind: 'reset-project'; project: ProjectPath }
  | { kind: 'trust-codex-project'; project: ProjectPath }
  // Projects list
  | { kind: 'add-project'; path: ProjectPath }
  | { kind: 'hide-project'; path: ProjectPath }
  // Settings and instructions
  | { kind: 'set-setting'; field: string; layer: SettingsLayer; value: unknown }
  | { kind: 'reset-setting'; field: string; layer: SettingsLayer }
  | { kind: 'toggle-instruction-section'; file: string; section: number; on: boolean }
  | { kind: 'edit-instruction-file'; file: string; text: string }
  // Running sessions and the add-on
  | { kind: 'install-reload-addon' }
  | { kind: 'remove-reload-addon' }
  // Reading
  | { kind: 'status'; scope: Scope; tool: ToolId }
  // Every change
  | { kind: 'undo' }

export type SettingsLayer = 'user' | 'shared' | 'local'

/** Who asked. An agent acts through the `loadout` command, for the person. */
export type Actor = 'person-in-panel' | 'agent-via-command' | 'person-via-command'

export interface IntentSpec {
  /** In plain words, as the footer would say it. */
  says: string
  /** Who can do it today. */
  actors: Actor[]
  /** Before it happens. "agent-asks" means the agent asks the person first, even when asked. */
  confirm: 'never' | 'two-step' | 'agent-asks' | 'banner-button'
  writes: Write[]
  reaches: Reach
  undo: 'one-step' | 'own-way-back' | 'none'
}

/** How a change gets to the tools. */
export type Reach =
  | 'open-sessions-reload' // see section 5
  | 'new-sessions' // nothing running is touched
  | 'nothing-to-reach' // Loadout's own state, or a read

export const intents = {
  'set-row': {
    says: '<Name> is on|off in <project>|every project',
    actors: ['person-in-panel', 'agent-via-command', 'person-via-command'],
    confirm: 'never', // Global from an agent: 'agent-asks', enforced by the skill
    writes: ['claude-rules', 'claude-plugins', 'claude-builtin', 'codex-enabled', 'antigravity-entry'],
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'follow-global': {
    says: '<Name> follows Global again in <project>',
    actors: ['person-in-panel', 'agent-via-command', 'person-via-command'],
    confirm: 'never',
    writes: ['claude-rules', 'claude-plugins', 'claude-builtin', 'codex-enabled', 'antigravity-entry'],
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'set-service': {
    says: '<Service> is on|off in <tool> <where>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['claude-rules', 'claude-plugins', 'codex-enabled', 'antigravity-entry'],
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'set-skill': {
    says: '<skill> is auto|manual|off <where>',
    actors: ['person-in-panel', 'agent-via-command', 'person-via-command'],
    confirm: 'never',
    writes: ['claude-skill-overrides', 'agents-skill-links'],
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'follow-global-skill': {
    says: '<skill> follows Global again in <project>',
    actors: ['person-in-panel', 'agent-via-command', 'person-via-command'],
    confirm: 'never',
    writes: ['claude-skill-overrides', 'agents-skill-links'],
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'create-client': {
    says: 'Added <client>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['loadout-state'],
    reaches: 'nothing-to-reach',
    undo: 'one-step',
  },
  'assign-client': {
    says: '<project> is <client>’s',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['loadout-state', 'claude-rules'], // turns on the client's usual tools, applies its logins
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'set-client-login': {
    says: '<client> uses <login> for <service>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['loadout-state', 'claude-rules'], // in every project of the client
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'set-client-usual': {
    says: 'New <client> projects start with these',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['loadout-state'],
    reaches: 'nothing-to-reach',
    undo: 'one-step',
  },
  'pick-login': {
    says: '<project> uses <login> for <service>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['loadout-state', 'claude-rules'], // denies the other entries, so only one account connects
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'add-login': {
    says: 'Added a <service> login', // removed again if the sign-in fails
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['claude-server-entries', 'loadout-state'], // copies how the existing entry signs in
    reaches: 'new-sessions',
    undo: 'one-step',
  },
  'turn-almost-everything-off': {
    says: 'Turned N things off globally. N recent folders keep what they had', // recent: used in Claude in the last 30 days
    actors: ['person-in-panel'],
    confirm: 'two-step',
    writes: ['backup-folder', 'claude-rules', 'claude-plugins', 'claude-skill-overrides', 'loadout-state'],
    reaches: 'open-sessions-reload',
    undo: 'one-step', // and later, from the backup: put-back-before-everything-off
  },
  'put-back-before-everything-off': {
    says: 'Put everything back as it was before',
    actors: ['person-in-panel'],
    confirm: 'two-step',
    writes: ['claude-rules', 'claude-plugins', 'claude-skill-overrides', 'loadout-state'],
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'switch-to-default-off': {
    says: 'Switched to per-project control', // needs the full connector list first
    actors: ['person-in-panel'],
    confirm: 'banner-button',
    writes: ['backup-folder', 'claude-rules'],
    reaches: 'new-sessions',
    undo: 'one-step', // and later, from the backup: undo-switch-to-default-off
  },
  'undo-switch-to-default-off': {
    says: 'Restored settings from before the switch',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['claude-rules'], // only the two lists, from the backup
    reaches: 'new-sessions',
    undo: 'one-step',
  },
  'save-preset': {
    says: 'Saved <name>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['loadout-state'],
    reaches: 'nothing-to-reach',
    undo: 'one-step',
  },
  'apply-preset': {
    says: 'Applied preset <name> <where>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['claude-rules', 'claude-plugins', 'claude-skill-overrides', 'codex-enabled', 'antigravity-entry'],
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'reset-project': {
    says: '<project> follows Global again',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['claude-rules', 'claude-plugins', 'claude-skill-overrides', 'codex-enabled', 'agents-skill-links'],
    reaches: 'open-sessions-reload',
    undo: 'one-step',
  },
  'trust-codex-project': {
    says: 'Codex trusts <project>',
    actors: ['person-in-panel'],
    confirm: 'never', // the button itself is the explicit act; never done implicitly
    writes: ['codex-trust'],
    reaches: 'new-sessions',
    undo: 'one-step',
  },
  'add-project': {
    says: 'Added <project>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['loadout-state'],
    reaches: 'nothing-to-reach',
    undo: 'one-step',
  },
  'hide-project': {
    says: 'Took <project> off the list',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['loadout-state'],
    reaches: 'nothing-to-reach',
    undo: 'one-step',
  },
  'set-setting': {
    says: '<field> is <value> in <layer>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['claude-settings-value'],
    reaches: 'new-sessions',
    undo: 'one-step',
  },
  'reset-setting': {
    says: '<field> follows <layer above> again',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['claude-settings-value'],
    reaches: 'new-sessions',
    undo: 'one-step',
  },
  'toggle-instruction-section': {
    says: '<heading> is hidden from Claude | back',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['instruction-marker'],
    reaches: 'new-sessions',
    undo: 'one-step',
  },
  'edit-instruction-file': {
    says: 'Saved <file>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['instruction-text'],
    reaches: 'new-sessions',
    undo: 'one-step',
  },
  'install-reload-addon': {
    says: 'Open Claude sessions now pick up changes by themselves',
    actors: ['person-in-panel'], // also once, quietly, at the first launch
    confirm: 'never',
    writes: ['claude-plugin-install'],
    reaches: 'new-sessions', // and old ones after one /reload-plugins
    undo: 'own-way-back',
  },
  'remove-reload-addon': {
    says: 'Open sessions no longer reload by themselves',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: ['claude-plugin-install'],
    reaches: 'new-sessions',
    undo: 'none', // final: it's never installed again by itself
  },
  status: {
    says: 'What’s on here, with the names to use',
    actors: ['agent-via-command', 'person-via-command'],
    confirm: 'never',
    writes: [],
    reaches: 'nothing-to-reach',
    undo: 'none',
  },
  undo: {
    says: 'Undid: <message>',
    actors: ['person-in-panel'],
    confirm: 'never',
    writes: [],
    reaches: 'open-sessions-reload',
    undo: 'none',
  },
} as const satisfies Record<Intent['kind'], IntentSpec>

// ─────────────────────────────────────────────────────────────────────────────
// 5. What gets written, and how
// ─────────────────────────────────────────────────────────────────────────────

export type Write =
  | 'claude-rules' // allowedMcpServers / deniedMcpServers
  | 'claude-plugins' // enabledPlugins
  | 'claude-builtin' // computer use and Chrome, see builtins below
  | 'claude-skill-overrides' // skillOverrides
  | 'claude-server-entries' // mcpServers in a Claude login's .claude.json
  | 'claude-settings-value' // any other key in a settings file
  | 'claude-plugin-install' // `claude plugin install|uninstall`
  | 'codex-enabled' // [mcp_servers.x] / [plugins."x"] enabled
  | 'codex-trust' // [projects."<path>"] trust_level in ~/.codex/config.toml
  | 'antigravity-entry' // add or remove a server entry, remembering removed ones
  | 'agents-skill-links' // symlinks in <project>/.agents/skills
  | 'instruction-marker' // <!-- loadout:off … --> around a section
  | 'instruction-text'
  | 'loadout-state' // ~/Library/Application Support/Loadout/state.json
  | 'backup-folder' // a copy of every file first

export interface FileTarget {
  path: string
  /** Running tools rewrite it, so a change is one key with an inverse, never the whole file. */
  rewrittenByTools: boolean
  /** Generated in a project, so it goes in .git/info/exclude unless the repo tracks it. */
  generatedInProject: boolean
}

export const files = {
  claudeUserSettings: { path: '~/.claude/settings.json', rewrittenByTools: false, generatedInProject: false },
  claudeJson: { path: '~/.claude.json (and each other login’s)', rewrittenByTools: true, generatedInProject: false },
  claudeProjectLocal: { path: '<project>/.claude/settings.local.json', rewrittenByTools: false, generatedInProject: true },
  claudeProjectShared: { path: '<project>/.claude/settings.json', rewrittenByTools: false, generatedInProject: false },
  codexUser: { path: '~/.codex/config.toml', rewrittenByTools: true, generatedInProject: false },
  codexProject: { path: '<project>/.codex/config.toml', rewrittenByTools: false, generatedInProject: true },
  antigravityUser: { path: '~/.gemini/config/mcp_config.json', rewrittenByTools: false, generatedInProject: false },
  antigravityProject: { path: '<project>/.agents/mcp_config.json', rewrittenByTools: false, generatedInProject: true },
  agentsSkills: { path: '<project>/.agents/skills/<name> → skill folder', rewrittenByTools: false, generatedInProject: true },
  loadoutState: { path: '~/Library/Application Support/Loadout/state.json', rewrittenByTools: false, generatedInProject: false },
  reloadInbox: { path: '~/Library/Application Support/Loadout/reload/', rewrittenByTools: true, generatedInProject: false },
} as const satisfies Record<string, FileTarget>

/** Where each kind of choice is written, per scope. Global and a project never share a file. */
export const writes = {
  claude: {
    global: { file: 'claudeUserSettings', keys: ['allowedMcpServers', 'deniedMcpServers', 'enabledPlugins', 'skillOverrides'] },
    project: {
      file: 'claudeProjectLocal',
      keys: ['allowedMcpServers', 'deniedMcpServers', 'enabledPlugins', 'skillOverrides'],
      also: 'Clears /mcp’s disabledMcpServers in claudeJson when a server goes on.',
    },
  },
  codex: {
    global: { file: 'codexUser', keys: ['mcp_servers.<name>.enabled', 'plugins."<id>".enabled'] },
    project: {
      file: 'codexProject',
      keys: ['mcp_servers.<name>.enabled', 'plugins."<id>".enabled'],
      also: 'Copies a server’s definition in when it exists only in a project, never its secrets.',
    },
  },
  antigravity: {
    global: { file: 'antigravityUser', keys: ['mcpServers.<name>'] },
    project: { file: 'antigravityProject', keys: ['mcpServers.<name>'], also: 'Off removes the entry; state.json keeps it for On.' },
  },
  cursor: null,
} as const

/** The two rows that come with Claude Code, and nothing in a config file until switched. */
export const builtins = {
  'computer-use': {
    global: 'No switch. Claude Code turns it on one project at a time.',
    projectOn: 'projects[<path>].enabledMcpServers += "computer-use" in claudeJson (targeted), plus a local allow rule when the allowlist is on.',
    projectOff: 'Remove it from enabledMcpServers.',
    accountKey: 'computerUseChoices[<org>:<user>] in claudeJson. "off" turns it off in every project.',
  },
  'claude-in-chrome': {
    global: 'claudeInChromeDefaultEnabled in every Claude login’s claudeJson. On in Global only if on in all of them.',
    projectOn: 'Remove the local deny. A project can’t turn it on when Global is off.',
    projectOff: 'deniedMcpServers += { serverName: "claude-in-chrome" } in the project-local file.',
    accountKey: null,
  },
} as const

// ─────────────────────────────────────────────────────────────────────────────
// 6. Reaching running sessions
// ─────────────────────────────────────────────────────────────────────────────

/** What a session has loaded, as far as Loadout's switches go. Compared before and after. */
export interface LoadedSet {
  servers: string[] // the names /mcp lists them under
  plugins: string[]
  skills: Record<string, SkillState>
  builtins: Array<'computer-use' | 'claude-in-chrome'>
}

/** The only commands the add-on ever runs. Anything else in a request is skipped. */
export type AddonCommand =
  | { command: 'reload-plugins'; args: '' }
  | { command: 'mcp'; args: `disable ${string}` } // never "disable computer-use"
  | { command: 'mcp'; args: 'enable computer-use' | 'enable claude-in-chrome' }

/** What changed, and what the session needs for it. */
export const reloadPlan = [
  { change: 'MCP allowed or turned on', does: 'nothing: Claude Code connects it by itself' },
  { change: 'Skill state changed', does: 'nothing: Claude Code picks it up by itself' },
  { change: 'MCP turned off', does: '/mcp disable <name>, then Loadout clears the name /mcp records for the project' },
  { change: 'A plugin’s own server, with the plugin turned off', does: 'nothing extra: it leaves with the plugin' },
  { change: 'Plugin on or off', does: '/reload-plugins' },
  { change: 'Chrome off', does: '/mcp disable claude-in-chrome, then cleared as above' },
  { change: 'Chrome on', does: 'wait up to 8 s for it to come back by itself; else /mcp enable claude-in-chrome' },
  { change: 'Computer use on', does: '/mcp enable computer-use, then Loadout puts computerUseChoices back' },
  { change: 'Computer use off', does: 'its tools are refused for the rest of the session (the .block file)' },
  { change: 'Computer use on again while refused', does: 'stop refusing; nothing to run' },
] as const

/** The files in the reload inbox, per session id. */
export const inbox = {
  '<id>.ready': 'The add-on is running there; holds its version ("1" means 1.0.0).',
  '<id>.json': 'The request: { id, run: AddonCommand[] }. Replaced by the next one.',
  '<id>.done': 'The id of the last request it ran. Also stops a reload from running one twice.',
  '<id>.block': 'Server names whose tools the session refuses.',
  'pending.list': 'Requests still to tidy up after (slash-disable records, the account key), shared by panel and command.',
} as const

/** How a change reaches each open session, and what the person is told. */
export type SessionOutcome =
  | { kind: 'reloaded' } // ran, or needed nothing
  | { kind: 'when-free' } // sent; the session is busy (an agent's own session: once its reply ends)
  | { kind: 'run-reload-plugins-once' } // no add-on, or one too old for this change
  | { kind: 'restart'; tool: Exclude<ToolId, 'claude'> } // Codex, Antigravity, the Cursor command line

export interface ReloadFlow {
  /** 1. Before writing: what every open Claude session has loaded. */
  baseline: (sessions: OpenSession[]) => Map<string, LoadedSet>
  /** 2. Write the change (one undo step). */
  write: (intent: Intent) => void
  /** 3. A moment after the last switch (1.5 s in the panel, at once in the command): diff and send. */
  send: (baseline: Map<string, LoadedSet>) => SessionOutcome[]
  /** 4. When a session answers, or closes: clear slash-disable records, restore the account key. */
  collect: () => void
}

export interface OpenSession {
  id: string
  pid: number
  folder: ProjectPath
  tool: ToolId
  /** Add-on version for Claude sessions; null without one. */
  addon: string | null
}

// ─────────────────────────────────────────────────────────────────────────────
// 7. The command agents use
// ─────────────────────────────────────────────────────────────────────────────

/** `loadout <verb> …`: the app's own binary. Same engine, same writes, same reload. */
export type Command =
  | { verb: 'status'; scope: CommandScope; tool: ToolId }
  | { verb: 'on' | 'off' | 'follow'; names: string[]; scope: CommandScope; tool: ToolId; wait: boolean }
  | { verb: 'skill'; name: string; state: 'auto' | 'manual' | 'off' | 'follow'; scope: CommandScope; wait: boolean }

export type CommandScope =
  | { kind: 'calling-session' } // default: the folder of the Claude session it runs in, else the current folder
  | { kind: 'project'; path: string } // --project, resolved to a realpath
  | { kind: 'global' } // --global; the skill tells the agent to ask first

export const commandRules = [
  'Names match the panel’s, ignoring case, spaces and punctuation. More than one match is an error that lists them.',
  'A locked row fails with its reason. The agent reports it and doesn’t work around it.',
  'Exit 0 on success; 1 with a message on stderr otherwise. Nothing is written on failure.',
  'It waits up to 3 s for idle sessions to reload, then leaves the rest in pending.list.',
  'Changes from the command aren’t in the panel’s undo. The way back is the opposite command.',
] as const

// ─────────────────────────────────────────────────────────────────────────────
// 8. Rules that never bend
// ─────────────────────────────────────────────────────────────────────────────

export interface Invariant {
  rule: string
  why: string
  /** Where the code keeps it. */
  keptIn: string
}

export const invariants: Invariant[] = [
  {
    rule: 'One action is one undo step. A failure part way puts back what was already written.',
    why: 'The person can always get back to where they were.',
    keptIn: 'ConfigWriter (Core/ConfigIO.swift), AppStore.perform',
  },
  {
    rule: 'Undo restores a file only if nobody changed it since.',
    why: 'Never overwrite someone else’s later edit.',
    keptIn: 'ConfigWriter.undo',
  },
  {
    rule: 'Files tools rewrite (~/.claude.json) are changed one key at a time, with an inverse for undo.',
    why: 'Running sessions save that file constantly; a whole-file restore would lose their writes.',
    keptIn: 'ConfigWriter.editJSONTargeted',
  },
  {
    rule: 'A per-project choice never writes the global deny list.',
    why: 'A global deny can’t be undone by any project. Turning things off per project is Loadout’s job.',
    keptIn: 'Engine.setClaudeServer',
  },
  {
    rule: 'Never run /mcp disable computer-use.',
    why: 'It turns computer use off in every project (computerUseChoices = off).',
    keptIn: 'ReloadRequest.between, the add-on’s allowed()',
  },
  {
    rule: 'Side effects a session command has beyond the project are put back.',
    why: '/mcp enable computer-use also turns it on for the whole account.',
    keptIn: 'SessionReload.collect → Engine.restoreComputerUseChoices',
  },
  {
    rule: 'The add-on runs only reload-plugins, /mcp disable <name>, and /mcp enable for the two built-ins.',
    why: 'A file in a folder must never become a way to run arbitrary commands in a session.',
    keptIn: 'ReloadAddon module: allowed()',
  },
  {
    rule: 'Connectors are allowed by URL, never by name. One URL rule covers every copy of a server.',
    why: 'Allow by name doesn’t work on connectors or plugin servers.',
    keptIn: 'ClaudeServerRef.allowRule',
  },
  {
    rule: 'With an allowlist, the key is always written, even empty.',
    why: 'Without the key, everything is allowed.',
    keptIn: 'Engine.setClaudeServerDefault',
  },
  {
    rule: 'Secrets are never copied between tools.',
    why: 'A server with env, headers, a token in its args or plugin-relative paths stays where it is.',
    keptIn: 'ServerDefinition, Engine.setCodexServer',
  },
  {
    rule: 'Generated project files go in .git/info/exclude unless the repo tracks them. Tracked files are merged, not replaced.',
    why: 'Loadout’s choices are one person’s, not the team’s.',
    keptIn: 'Core/ConfigIO.swift',
  },
  {
    rule: 'Only links that point at a skill folder Loadout knows are ever removed.',
    why: 'Real folders and other people’s links are left alone.',
    keptIn: 'Engine.syncSkillLinks',
  },
  {
    rule: 'On/off is never stored by Loadout. Every read works it out from the tools’ files.',
    why: 'The tools can be changed behind Loadout’s back (/mcp, /plugin, hand edits); the files are the truth.',
    keptIn: 'InventoryLoader. Exceptions: removed Antigravity entries, clients, logins, presets',
  },
  {
    rule: 'Projects are keyed by realpath.',
    why: 'Claude Code keys /tmp/x as /private/tmp/x; anything else writes to a project nobody opens.',
    keptIn: 'LoadoutCommand.realPath, OpenSessions',
  },
  {
    rule: 'Connector discovery runs from a folder Loadout owns, with --setting-sources project,local.',
    why: 'In the home folder, .claude/settings.json reads as both user and project, and user lists hide connectors.',
    keptIn: 'Inventory discovery',
  },
  {
    rule: 'An agent asks the person before any change to Global. In the panel, the scope is always on screen and every change is one undo step.',
    why: 'A global change is the one that surprises people.',
    keptIn: 'The loadout skill’s text (LoadoutCommand.skill); the sidebar',
  },
  {
    rule: 'A locked switch names its reason and its fix.',
    why: 'A switch that silently doesn’t move is worse than none.',
    keptIn: 'Lock / ControlLock',
  },
  {
    rule: 'Codex trust is only ever added by the person pressing Trust.',
    why: 'Trust lets a repo’s config run code; it isn’t Loadout’s to give.',
    keptIn: 'Engine.trustCodex',
  },
  {
    rule: 'Removing the reload add-on is final. Loadout never reinstalls it by itself.',
    why: 'Respect a no.',
    keptIn: 'AppStore.setUpReloading (dismissedHints)',
  },
]

// ─────────────────────────────────────────────────────────────────────────────
// 9. Facts the design rests on
// ─────────────────────────────────────────────────────────────────────────────

/** How a fact is known. Only 'tested' is safe to build on without checking again. */
export type Evidence = 'tested' | 'docs' | 'source' | 'binary-strings' | 'inferred'

export interface Fact {
  tool: ToolId
  claim: string
  evidence: Evidence
  checked: string // tool version or date
  consequence: string
}

export const facts: Fact[] = [
  // Claude Code
  { tool: 'claude', claim: 'A user-level deny can’t be undone by a project.', evidence: 'tested', checked: '2026-11-01', consequence: 'The global deny list has to go: switch to default-off.' },
  { tool: 'claude', claim: 'User allowedMcpServers: [] plus a project allow loads only that server.', evidence: 'tested', checked: '2026-11-01', consequence: 'Default-off works; a new folder starts empty.' },
  { tool: 'claude', claim: 'A project deny beats any allow.', evidence: 'tested', checked: '2026-11-01', consequence: 'A project can turn off what Global leaves on.' },
  { tool: 'claude', claim: 'Project enabledPlugins works both ways.', evidence: 'tested', checked: '2026-11-01', consequence: 'Plugins are per project.' },
  { tool: 'claude', claim: 'Deny by name works for connectors; allow by name doesn’t.', evidence: 'tested', checked: '2026-11-01', consequence: 'Allow connectors by URL.' },
  { tool: 'claude', claim: 'https://host/* also matches a URL with no path.', evidence: 'tested', checked: '2026-11-01', consequence: 'One rule covers a server’s URL variants.' },
  { tool: 'claude', claim: 'serverCommand allow and deny work for stdio plugin servers.', evidence: 'tested', checked: '2026-11-01', consequence: 'Rule by command for those.' },
  { tool: 'claude', claim: 'A block comment in CLAUDE.md, and imports in it, are dropped before Claude sees the file.', evidence: 'tested', checked: '2.1.346', consequence: 'Sections turn off with <!-- loadout:off … -->.' },
  { tool: 'claude', claim: '/mcp disable computer-use sets computerUseChoices to off: off in every project.', evidence: 'tested', checked: '2.1.347', consequence: 'Never sent; refuse its tools instead.' },
  { tool: 'claude', claim: '/mcp enable computer-use sets computerUseChoices to on and adds it to the project.', evidence: 'tested', checked: '2.1.347', consequence: 'Put the account key back after.' },
  { tool: 'claude', claim: 'Writing enabledMcpServers alone doesn’t connect computer use in a running session.', evidence: 'tested', checked: '2.1.347', consequence: 'Needs /mcp enable.' },
  { tool: 'claude', claim: 'A running session drops Chrome on a project deny, and brings it back when the deny goes.', evidence: 'tested', checked: '2.1.347', consequence: 'Wait for it before /mcp enable.' },
  { tool: 'claude', claim: '/reload-plugins loads an updated add-on into an open session.', evidence: 'tested', checked: '2.1.347', consequence: 'Sessions on an old add-on are told to run it once.' },
  { tool: 'claude', claim: 'A session’s own /mcp disable records the name in projects[<path>].disabledMcpServers.', evidence: 'tested', checked: '2.1.347', consequence: 'Cleared after, or it keeps the server off later.' },
  { tool: 'claude', claim: 'claudeInChromeDefaultEnabled is the global Chrome default.', evidence: 'binary-strings', checked: '2.1.347', consequence: 'Not in the docs; check after Claude Code updates.' },
  { tool: 'claude', claim: 'Whether allowedMcpServers covers computer use.', evidence: 'inferred', checked: '2.1.347', consequence: 'Loadout adds a local allow rule to be safe.' },
  { tool: 'claude', claim: 'Commands a mod runs show in the transcript like typed ones.', evidence: 'tested', checked: '2.1.347', consequence: 'The loadout skill tells agents they’re Loadout’s.' },
  // Codex
  { tool: 'codex', claim: 'Project [mcp_servers.x] enabled flips the global value both ways.', evidence: 'tested', checked: '0.159.3', consequence: 'MCP per project.' },
  { tool: 'codex', claim: 'An untrusted project’s .codex/ is ignored.', evidence: 'tested', checked: '0.159.3', consequence: 'Show it, offer an explicit Trust.' },
  { tool: 'codex', claim: 'Symlinks in .agents/skills load; [[skills.config]] had no effect on them.', evidence: 'tested', checked: '0.159.3', consequence: 'Skills by linking.' },
  { tool: 'codex', claim: 'No config.toml watcher; skills have one (10 s).', evidence: 'source', checked: 'main, 2026-12-15', consequence: 'Restart note for MCP and plugins.' },
  { tool: 'codex', claim: 'config/mcpServer/reload exists on the app-server, over WebSocket on a unix socket.', evidence: 'source', checked: 'main, 2026-12-15', consequence: 'Reaches only daemon sessions; plain `codex` doesn’t use one. Not used.' },
  // Antigravity
  { tool: 'antigravity', claim: 'A workspace entry with disabled: true still started.', evidence: 'tested', checked: 'agy 1.4.10', consequence: 'Off removes the entry.' },
  { tool: 'antigravity', claim: 'RefreshMcpServers needs a CSRF token from the session’s environment.', evidence: 'binary-strings', checked: '2026-12-15', consequence: 'No outside reload.' },
  // Cursor
  { tool: 'cursor', claim: 'MCP on/off lives in app state, not a file.', evidence: 'docs', checked: '2026-11-01', consequence: 'Listed read-only.' },
  { tool: 'cursor', claim: 'The editor watches mcp.json and re-initialises servers.', evidence: 'binary-strings', checked: '2026-12-15', consequence: 'Forum reports say not always; nothing Loadout can add.' },
]

/** Not checked yet. Each needs a test before anything is built on it. */
export const untested = [
  'A computer use tool call refused by the .block file, in a real session.',
  'Chrome turned on or off in Global reaching an open session.',
  'An add-on installed for the first time loading through /reload-plugins (only updates were tried).',
  'Antigravity and Cursor skills reaching an open session.',
  'Cursor’s editor reloading mcp.json every time.',
] as const
