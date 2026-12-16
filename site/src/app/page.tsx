import {
  ArrowRight,
  Briefcase,
  Download,
  FileText,
  Folder,
  KeyRound,
  Layers,
  Plug,
  Puzzle,
  Radio,
  SlidersHorizontal,
  Sparkles,
  SquareTerminal,
  Undo2,
  type LucideIcon,
} from 'lucide-react'
import { ProjectSwitcher } from '@/components/project-switcher'
import { Shot } from '@/components/shot'
import { SiteFooter, SiteHeader } from '@/components/site-chrome'
import { chips, command, download, faq, features, files, rows, site, steps, tools, type Feature } from '@/data/site'

const ICONS: Record<(typeof chips)[number]['icon'], LucideIcon> = {
  puzzle: Puzzle,
  plug: Plug,
  sparkles: Sparkles,
  folder: Folder,
  briefcase: Briefcase,
  key: KeyRound,
  file: FileText,
  sliders: SlidersHorizontal,
  layers: Layers,
  radio: Radio,
  terminal: SquareTerminal,
  undo: Undo2,
}

const HALF = '(min-width: 1180px) 640px, (min-width: 900px) 58vw, 100vw'

function FeatureText({ feature }: { feature: Feature }) {
  return (
    <div className="feature-text">
      <p className="kicker">{feature.kicker}</p>
      <h3 className="feature-title" id={`${feature.id}-title`}>
        {feature.title}
      </h3>
      {feature.body.map((paragraph) => (
        <p key={paragraph} className="feature-body">
          {paragraph}
        </p>
      ))}
      {feature.points && (
        <ul className="points">
          {feature.points.map((point) => (
            <li key={point}>{point}</li>
          ))}
        </ul>
      )}
    </div>
  )
}

function Split({ feature, flip }: { feature: Feature; flip?: boolean }) {
  return (
    <section className="split" data-flip={flip} id={feature.id} aria-labelledby={`${feature.id}-title`}>
      <div className="feature-text-wrap">
        <FeatureText feature={feature} />
      </div>
      <figure className="stage stage-soft">
        <Shot name={feature.shot!} alt={feature.alt!} sizes={HALF} />
      </figure>
    </section>
  )
}

function Wide({ feature, columns }: { feature: Feature; columns?: boolean }) {
  return (
    <section className="wide" id={feature.id} aria-labelledby={`${feature.id}-title`}>
      <div className="wide-head">
        <FeatureText feature={columns ? { ...feature, points: undefined } : feature} />
      </div>
      <figure className="stage stage-soft">
        <Shot name={feature.shot!} alt={feature.alt!} />
      </figure>
      {columns && feature.points && (
        <ul className="columns">
          {feature.points.map((point) => (
            <li key={point}>{point}</li>
          ))}
        </ul>
      )}
    </section>
  )
}

export default function Home() {
  return (
    <>
      <a className="skip" href="#main">
        Skip to content
      </a>
      <SiteHeader />
      <main id="main">
        <section className="hero" aria-labelledby="hero-title">
          <a className="badge" href={`${site.repo}/releases/latest`}>
            <span className="badge-new">New</span>
            Clients, logins and a settings tab in {site.version.replace(/\.0$/, '')}
            <ArrowRight size={14} strokeWidth={2} aria-hidden />
          </a>
          <h1 id="hero-title" className="display">
            Decide what your agents load.
            <span className="display-muted"> Project by project.</span>
          </h1>
          <p className="lede">
            Loadout is a menu bar app for Claude Code, Codex, Antigravity and Cursor. Every plugin, MCP server and
            skill sits in one panel, and each project keeps its own set.
          </p>
          <div className="actions">
            <a className="button button-primary" href={download}>
              <Download size={17} strokeWidth={2} aria-hidden />
              Download for Mac
            </a>
            <a className="button button-secondary" href={site.repo}>
              View on GitHub
            </a>
          </div>
          <p className="meta">Free and open source · No account, no tracking · macOS 14 or later</p>
          <ProjectSwitcher />
        </section>

        <section className="chips-section" aria-labelledby="chips-title">
          <h2 id="chips-title" className="chips-title">
            In the panel
          </h2>
          <ul className="chips">
            {chips.map((chip) => {
              const Icon = ICONS[chip.icon]
              return (
                <li key={chip.label} className="chip">
                  <Icon size={16} strokeWidth={1.75} aria-hidden />
                  {chip.label}
                </li>
              )
            })}
          </ul>
        </section>

        <section className="how" id="how" aria-labelledby="how-title">
          <div className="stage stage-how">
            <h2 id="how-title" className="display-2">
              How it works
            </h2>
            <p className="section-lede">Click the menu bar item. Three steps, and the panel closes when you click away.</p>
            <ol className="steps">
              {steps.map((step, i) => (
                <li key={step.title} className="step">
                  <span className="step-number" aria-hidden>
                    {i + 1}
                  </span>
                  <h3 className="step-title">{step.title}</h3>
                  <p>{step.body}</p>
                </li>
              ))}
            </ol>
          </div>
        </section>

        <div className="features" id="features">
          <section className="intro" aria-labelledby="intro-title">
            <div className="intro-head">
              <p className="kicker">Plugins, MCPs and skills</p>
              <h2 id="intro-title" className="feature-title feature-title-lg">
                Everything an agent loads, on one screen.
              </h2>
              <p className="feature-body">
                Each tool keeps its switches in different files with different rules. Loadout reads them all and gives
                every service one row, set for Global, a client or a single project.
              </p>
            </div>
            <dl className="rows">
              {rows.map((row) => (
                <div key={row.term} className="row">
                  <dt>{row.term}</dt>
                  <dd>{row.body}</dd>
                </div>
              ))}
            </dl>
          </section>

          <Split feature={features.logins} />

          <Wide feature={features.clients} />

          <Split feature={features.settings} flip />

          <Wide feature={features.instructions} columns />

          <section className="bento" aria-label="Search and ports">
            {[features.search, features.ports].map((feature) => (
              <article key={feature.id} className="tile" id={feature.id} aria-labelledby={`${feature.id}-title`}>
                <FeatureText feature={feature} />
                <figure className={`tile-shot tile-shot-${feature.id}`}>
                  <Shot
                    name={feature.shot!}
                    alt={feature.alt!}
                    sizes={feature.id === 'ports' ? '380px' : '(min-width: 900px) 640px, 100vw'}
                  />
                </figure>
              </article>
            ))}
          </section>

          <section className="wide" id="tools" aria-labelledby="tools-title">
            <div className="wide-head">
              <FeatureText feature={features.tools} />
            </div>
            <figure className="stage stage-soft">
              <Shot name="codex" alt={features.tools.alt!} />
            </figure>
            <div className="table-wrap">
              <table className="table">
                <caption className="sr-only">What Loadout can change in each tool</caption>
                <thead>
                  <tr>
                    <th scope="col">Per project</th>
                    <th scope="col">MCP servers</th>
                    <th scope="col">Connectors</th>
                    <th scope="col">Plugins</th>
                    <th scope="col">Skills</th>
                  </tr>
                </thead>
                <tbody>
                  {tools.map((tool) => (
                    <tr key={tool.name}>
                      <th scope="row">{tool.name}</th>
                      <td>{tool.servers}</td>
                      <td>{tool.connectors}</td>
                      <td>{tool.plugins}</td>
                      <td>{tool.skills}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </section>



          <Split feature={features.off} flip />

          <section className="split" id="command" aria-labelledby="command-title">
            <div className="feature-text-wrap">
              <div className="feature-text">
                <p className="kicker">The loadout command</p>
                <h3 className="feature-title" id="command-title">
                  Your agent can flip the switches too.
                </h3>
                <p className="feature-body">
                  The same controls from a terminal, or from inside a session. Ask Claude, Codex, Antigravity or Cursor
                  to turn Figma off here, and it runs the command for itself and the project it is in. Loadout gives
                  each of them a skill, so they know the command exists.
                </p>
                <ul className="points">
                  <li>
                    <code>--global</code> for every project, <code>--project</code> for another one
                  </li>
                  <li>
                    <code>--tool</code> to change another agent than the one running it
                  </li>
                  <li>Open Claude sessions reload as they do from the panel, the one running it once its reply ends</li>
                </ul>
              </div>
            </div>
            <figure className="terminal" aria-label="A terminal session using the loadout command">
              <div className="terminal-bar" aria-hidden>
                <span />
                <span />
                <span />
              </div>
              <pre tabIndex={0} aria-label="Commands and their output">
                <code>
                  {command.map((line, i) => (
                    <span key={i} className={line.prompt ? 'line line-prompt' : 'line'}>
                      {line.prompt && (
                        <span className="prompt" aria-hidden>
                          ${' '}
                        </span>
                      )}
                      {line.text}
                    </span>
                  ))}
                </code>
              </pre>
            </figure>
          </section>
        </div>

        <section className="files" id="files" aria-labelledby="files-title">
          <div className="files-head">
            <h2 id="files-title" className="display-2">
              Your files stay in charge.
            </h2>
            <p className="section-lede">
              Loadout keeps no profile that could drift. It reads the tools’ own files each time the panel opens, writes
              them atomically, and leaves anything it doesn’t understand as it was.
            </p>
          </div>
          <dl className="file-list">
            {files.map((file) => (
              <div key={file.what} className="file-row">
                <dt>{file.what}</dt>
                <dd>
                  <code>{file.where}</code>
                </dd>
              </div>
            ))}
          </dl>
        </section>

        <section className="faq" id="faq" aria-labelledby="faq-title">
          <h2 id="faq-title" className="display-2">
            Questions
          </h2>
          <div className="faq-list">
            {faq.map((item) => (
              <details key={item.q} className="faq-item">
                <summary>
                  {item.q}
                  <span className="faq-mark" aria-hidden />
                </summary>
                <p>{item.a}</p>
              </details>
            ))}
          </div>
        </section>

        <section className="closing" aria-labelledby="closing-title">
          <h2 id="closing-title" className="display">
            Carry only what the work needs.
          </h2>
          <p className="lede">Unzip it, move it to Applications, and click the icon in your menu bar.</p>
          <div className="actions">
            <a className="button button-primary" href={download}>
              <Download size={17} strokeWidth={2} aria-hidden />
              Download for Mac
            </a>
            <a className="button button-secondary" href={`${site.repo}/releases`}>
              Release notes
            </a>
          </div>
          <p className="meta">Version {site.version} · macOS 14 or later · Free</p>
        </section>
      </main>
      <SiteFooter />
    </>
  )
}
