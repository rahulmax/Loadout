// Every word on the page lives here. The screenshots come from the app's own snapshot
// mode, run on an invented home folder: Northwind, Halcyon Studio and their projects
// are made up.

export const site = {
  name: 'Loadout',
  version: '0.4.2',
  repo: 'https://github.com/rahulmax/Loadout',
  // Vercel sets this at build time. Other builds use the repo's homepage.
  url: process.env.VERCEL_PROJECT_PRODUCTION_URL
    ? `https://${process.env.VERCEL_PROJECT_PRODUCTION_URL}`
    : 'https://loadoutmac.vercel.app',
  title: 'Loadout: decide what your coding agents load, per project',
  description:
    'A Mac menu bar app for Claude Code, Codex, Antigravity and Cursor. Every plugin, MCP server and skill in one panel, and each project keeps its own set.',
}

export const download = `${site.repo}/releases/latest/download/Loadout-${site.version}.zip`

export type ShotName =
  | 'project-atlas'
  | 'project-halcyon'
  | 'project-global'
  | 'login'
  | 'client'
  | 'instructions'
  | 'settings'
  | 'codex'
  | 'search'
  | 'ports'
  | 'global-off'

/** Pixel size of the 2x file, so every image reserves its space before it loads. */
export const shotSize: Record<ShotName, [number, number]> = {
  'project-atlas': [2640, 1680],
  'project-halcyon': [2640, 1680],
  'project-global': [2640, 1680],
  login: [1080, 540],
  client: [2170, 1288],
  instructions: [2160, 1104],
  settings: [1070, 760],
  codex: [2170, 588],
  search: [1440, 680],
  ports: [760, 860],
  'global-off': [1640, 1280],
}

export const projects: {
  id: string
  label: string
  client: string
  shot: ShotName
  alt: string
  caption: string
}[] = [
  {
    id: 'atlas',
    label: 'atlas-web',
    client: 'Northwind',
    shot: 'project-atlas',
    alt: 'The Loadout panel on the atlas-web project: Figma, Playwright, Vercel and Superpowers plugins on, Figma signed in as Northwind, and skills set to Auto, Manual or Off.',
    caption:
      'Figma signs in as Northwind. Vercel and Playwright are on here and nowhere else. 11 things load, and skills add about 77 tokens a session.',
  },
  {
    id: 'halcyon',
    label: 'halcyon-site',
    client: 'Halcyon Studio',
    shot: 'project-halcyon',
    alt: 'The Loadout panel on the halcyon-site project: Figma signed in as Halcyon, Frontend Design on, and the halcyon-tokens and motion-design skills on Auto.',
    caption:
      'Same Mac, another client. Figma signs in as Halcyon, Frontend Design is on, and the studio’s own tokens skill loads.',
  },
  {
    id: 'global',
    label: 'Global',
    client: 'Every project',
    shot: 'project-global',
    alt: 'The Loadout panel on Global: only Superpowers, Context7 and web-research are on for every project.',
    caption:
      'The default every project starts from. Three things, so a new folder starts light and turns on only what it needs.',
  },
]

export const chips = [
  { icon: 'puzzle', label: 'Plugins' },
  { icon: 'plug', label: 'MCP servers and connectors' },
  { icon: 'sparkles', label: 'Skills' },
  { icon: 'folder', label: 'Per project' },
  { icon: 'briefcase', label: 'Clients' },
  { icon: 'key', label: 'Several logins per service' },
  { icon: 'file', label: 'CLAUDE.md sections' },
  { icon: 'sliders', label: 'Claude settings' },
  { icon: 'layers', label: 'Codex, Antigravity, Cursor' },
  { icon: 'radio', label: 'Local dev servers' },
  { icon: 'terminal', label: 'A command for agents' },
  { icon: 'undo', label: 'Undo for every change' },
] as const

export const steps = [
  {
    title: 'Pick where a change applies',
    body: 'The sidebar lists Global, your clients and their projects, most recent first. Whatever you pick there is what every switch changes.',
  },
  {
    title: 'Turn things on or off',
    body: 'Plugins, MCP servers, connectors and skills sit together, three across. One search finds any of them, and arrows and Space work too.',
  },
  {
    title: 'Open sessions catch up',
    body: 'A moment after the last switch, open Claude sessions that the change affects reload by themselves. The footer says how many did.',
  },
]

export const rows = [
  {
    term: 'One row per service',
    body: 'Figma can be a plugin, your own MCP entry and a claude.ai connector at once. Loadout shows it once, with one switch, and the chip on the row names the login in use.',
  },
  {
    term: 'Auto, Manual or Off',
    body: 'Auto lets the agent pick a skill. Manual loads it only when you type its name. Off hides it. Name only is on right-click. Each skill shows what it costs a session.',
  },
  {
    term: 'The project’s own tag',
    body: 'Anything a project changes from Global says so on the row, and +2 in the sidebar means a project has two things on beyond Global and its client.',
  },
  {
    term: 'Built-in rows',
    body: 'Computer use goes on one project at a time. Claude in Chrome has one switch on Global, which a project can turn off but not on.',
  },
]

export type Feature = {
  id: string
  kicker: string
  title: string
  body: string[]
  points?: string[]
  shot?: ShotName
  alt?: string
}

export const features: Record<string, Feature> = {
  logins: {
    id: 'logins',
    kicker: 'Logins',
    title: 'The right account in every project.',
    body: [
      'Work for two companies in Figma, Linear or Sentry and you have two accounts for one service. Loadout keeps both and lets each project pick one.',
      'Add a login and Loadout creates another entry for the service, like figma-northwind, and signs in through your browser. In a project it allows the service and blocks the entries that aren’t picked, so only one account connects.',
    ],
    points: [
      'The chip on the row names the login in use. Click it to switch',
      'Cancel a sign-in and everything it blocked is unblocked again',
      'Labels are yours: “Northwind” instead of an entry name',
    ],
    shot: 'login',
    alt: 'A menu on the Figma row listing two logins, Halcyon and Northwind, with Northwind picked for atlas-web.',
  },
  clients: {
    id: 'clients',
    kicker: 'Clients',
    title: 'Group projects by who they’re for.',
    body: [
      'A client holds the logins its projects share and the tools a new project starts with. Pick Figma as Northwind once, and every Northwind project signs in that way.',
      'A project can still pick its own. The client page lists each project with how many things it has on, and whether it follows the client’s logins.',
    ],
    points: [
      'Usual tools: what a new project for this client starts with',
      'Each client lists its ten most recent projects, with Show all',
      'Changing a client’s login reloads its open sessions',
    ],
    shot: 'client',
    alt: 'The Northwind client page: Figma signed in as Northwind, other services with no login chosen, and the projects atlas-api and atlas-web.',
  },
  instructions: {
    id: 'instructions',
    kicker: 'CLAUDE.md',
    title: 'Instructions, one section at a time.',
    body: [
      'The CLAUDE.md tab lists every instruction file Claude reads in that place: the global file, the project’s CLAUDE.md, CLAUDE.local.md and rules. Each section is a card with its token count.',
    ],
    points: [
      'The switch hides a section from Claude and leaves its text in the file',
      'Open a card to edit that section, or edit the whole file as text',
      'Shared files say so: once committed, what you turn off is off for everyone',
    ],
    shot: 'instructions',
    alt: 'The CLAUDE.md tab on Global: sections How I work, Voice, Code, Commits and Reviews, each with a token count and a switch, with Voice open for editing.',
  },
  settings: {
    id: 'settings',
    kicker: 'Settings',
    title: 'Claude’s settings, with labels.',
    body: [
      'Model, effort, permissions, memory, compaction, terminal and notifications, as controls instead of JSON keys. Each row shows its value and which file it comes from.',
      'A project has two files, Only me and Shared, and you can see which one a value lives in before you change it.',
    ],
    points: [
      'Allow, Ask first and Never rules for permissions',
      'Anything without a control stays as it is',
      'Edit as text opens the whole file, with a JSON check before it saves',
    ],
    shot: 'settings',
    alt: 'The Settings tab for atlas-web: model, effort and output style on the left, permissions with allow, ask first and never rules on the right.',
  },
  tools: {
    id: 'tools',
    kicker: 'Codex, Antigravity, Cursor',
    title: 'The same switches for your other agents.',
    body: [
      'Each tool you use gets its own tab with its MCP servers and plugins, by default or per project. Skills reach Codex, Antigravity and Cursor through .agents/skills, so a skill set to Auto in Claude loads there too.',
      'The row at the top shows only the tools you use. Hiding one changes what Loadout shows and edits, never the tool.',
    ],
    shot: 'codex',
    alt: 'The Codex tab for atlas-web: Context7 and Linear on, Figma, GitHub, Sentry and Supabase off, and skills shared with Claude.',
  },
  search: {
    id: 'search',
    kicker: 'Search',
    title: 'Find it from the keyboard.',
    body: [
      '⌘F searches names and descriptions across plugins, servers and skills. Arrows move, Space switches, Esc clears.',
    ],
    shot: 'search',
    alt: 'A search for “design” with three matches: the Figma and Frontend Design plugins and the motion-design skill.',
  },
  ports: {
    id: 'ports',
    kicker: 'Ports',
    title: 'Your dev servers, in the same place.',
    body: [
      'The sidebar lists every local dev server with its project and a dot from a live check. Open, restart or stop one from its card.',
    ],
    shot: 'ports',
    alt: 'A card for port 3000: a Next.js server for atlas-web, running for 2 hours 14 minutes, with Restart, Open in browser and Stop.',
  },
  off: {
    id: 'off',
    kicker: 'Start light',
    title: 'Turn almost everything off.',
    body: [
      'Years of installs pile up in the global set. This empties it except what you tick. Folders you used in the last 30 days keep exactly what they have now, and everything else starts nearly empty.',
      'Your settings are backed up first, and Put back what was on before brings them back later.',
    ],
    shot: 'global-off',
    alt: 'The Turn almost everything off dialog: checkboxes for every plugin, MCP server and skill, to choose what stays on in every project.',
  },
}

// Real output from the command, run on the demo home with no sessions open.
export const command: { prompt?: boolean; text: string }[] = [
  { prompt: true, text: 'loadout status' },
  { text: 'Claude Code in ~/Code/atlas-web' },
  { text: '' },
  { text: 'Plugins' },
  { text: '  on  Figma  (set in this project)' },
  { text: '  off Frontend Design' },
  { text: '  on  Superpowers' },
  { text: '  …' },
  { text: '' },
  { prompt: true, text: 'loadout off vercel' },
  { text: 'Vercel is off in atlas-web.' },
  { prompt: true, text: 'loadout skill release-notes manual' },
  { text: 'release-notes is manual in atlas-web.' },
  { prompt: true, text: 'loadout follow sentry' },
  { text: 'Sentry follows Global again in atlas-web.' },
]

export const files = [
  { what: 'Plugins, servers and skills, by default', where: '~/.claude/settings.json' },
  { what: 'What one project changes', where: '.claude/settings.local.json' },
  { what: 'Shared project settings', where: '.claude/settings.json' },
  { what: 'Instructions', where: 'CLAUDE.md, CLAUDE.local.md, rules' },
  { what: 'Codex', where: '~/.codex/config.toml, .codex/config.toml' },
  { what: 'Antigravity', where: '~/.gemini/config/mcp_config.json, .agents/mcp_config.json' },
  { what: 'Skills for other agents', where: '.agents/skills' },
  { what: 'Clients and login labels', where: '~/Library/Application Support/Loadout' },
]

export const tools = [
  { name: 'Claude Code', servers: 'Both ways', connectors: 'Both ways', plugins: 'Both ways', skills: 'Both ways' },
  { name: 'Codex', servers: 'Trusted folders', connectors: 'Trusted folders', plugins: 'Trusted folders', skills: 'Through .agents/skills' },
  { name: 'Antigravity', servers: 'Projects can add', connectors: 'None', plugins: 'Global only', skills: 'Through .agents/skills' },
  { name: 'Cursor', servers: 'Read only', connectors: 'None', plugins: 'Not offered', skills: 'Through .agents/skills' },
]

export const faq = [
  {
    q: 'What does it cost?',
    a: 'Nothing. Loadout is free and open source, with no account and no tracking. Its only network calls are health checks to dev servers on your own Mac.',
  },
  {
    q: 'Does it keep its own copy of my settings?',
    a: 'No. The tools’ own files stay the source of truth, and Loadout reads them again every time the panel opens. Its own file holds only what no tool’s config can: clients, login labels, presets and where a backup is.',
  },
  {
    q: 'What is the one-time switch?',
    a: 'Claude Code’s global block list always wins, so a server blocked everywhere can’t be turned on in one project. Per-project control needs an allow list instead. Loadout asks before making that change, allows everything that is on today so nothing changes on the day, and backs up settings.json first. Undo works straight after.',
  },
  {
    q: 'Do open sessions see a change?',
    a: 'Claude Code sessions do, through a small add-on Loadout sets up on first run. Codex, Antigravity and Cursor can’t reload a running session, so the footer says how many of theirs to restart.',
  },
  {
    q: 'Can I undo a change?',
    a: 'Every change this session has Undo in the footer. Loadout writes atomically and refuses to undo over a file that something else changed since.',
  },
  {
    q: 'Why does macOS block the first open?',
    a: 'The build is signed ad hoc, not notarized. Use Open Anyway in System Settings, Privacy and Security, or run xattr -d com.apple.quarantine /Applications/Loadout.app once.',
  },
]
