import { Download } from 'lucide-react'
import Link from 'next/link'
import { ThemeToggle } from '@/components/theme-toggle'
import { download, site } from '@/data/site'

const NAV = [
  { href: '/#features', label: 'Features' },
  { href: '/#how', label: 'How it works' },
  { href: '/#command', label: 'Command' },
  { href: '/#faq', label: 'Questions' },
]

function Mark() {
  return (
    // The app icon, drawn as in the menu bar.
    <svg className="mark" viewBox="0 0 32 32" aria-hidden>
      <rect width="32" height="32" rx="7.5" fill="var(--accent)" />
      <g transform="translate(5.5 5.5) scale(0.656)" fill="#fff" stroke="#fff" strokeWidth="0.5">
        <path d="M21,30.36H11c-2.404,0-4.36-1.956-4.36-4.36V10c0-2.404,1.956-4.36,4.36-4.36h0.655 c0.184-2.236,2.062-4,4.345-4s4.162,1.764,4.346,4H21c2.404,0,4.36,1.956,4.36,4.36v16C25.36,28.404,23.404,30.36,21,30.36z M11,6.36c-2.007,0-3.64,1.633-3.64,3.64v16c0,2.007,1.633,3.64,3.64,3.64h10c2.007,0,3.64-1.633,3.64-3.64V10 c0-2.007-1.633-3.64-3.64-3.64C21,6.36,11,6.36,11,6.36z M12.377,5.64h7.245C19.44,3.801,17.886,2.36,16,2.36 S12.559,3.801,12.377,5.64z M9.36,23H8.64v-2c0-0.199,0.161-0.36,0.36-0.36h14v0.721H9.36V23z M9.36,16H8.64v-2h0.72 C9.36,14,9.36,16,9.36,16z M23.36,15h-0.72v-5c0-0.904-0.735-1.64-1.64-1.64H11c-0.904,0-1.64,0.736-1.64,1.64v3H8.64v-3 c0-1.301,1.059-2.36,2.36-2.36h10c1.302,0,2.36,1.059,2.36,2.36V15z" />
      </g>
    </svg>
  )
}

export function SiteHeader() {
  return (
    <header className="header">
      <div className="header-inner">
        <Link className="brand" href="/" aria-label="Loadout, home">
          <Mark />
          <span>Loadout</span>
        </Link>
        <nav className="nav" aria-label="Sections">
          {NAV.map((item) => (
            <Link key={item.href} className="nav-link" href={item.href}>
              {item.label}
            </Link>
          ))}
        </nav>
        <div className="header-actions">
          <a className="icon-link" href={site.repo} aria-label="Loadout on GitHub">
            <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden fill="currentColor">
              <path d="M12 .5a11.5 11.5 0 0 0-3.64 22.41c.58.1.79-.25.79-.56v-2c-3.2.7-3.88-1.37-3.88-1.37-.52-1.34-1.28-1.7-1.28-1.7-1.05-.72.08-.7.08-.7 1.16.08 1.77 1.2 1.77 1.2 1.03 1.77 2.71 1.26 3.37.96.1-.75.4-1.26.73-1.55-2.55-.29-5.24-1.28-5.24-5.69 0-1.26.45-2.29 1.19-3.1-.12-.29-.52-1.46.11-3.05 0 0 .97-.31 3.17 1.18a11 11 0 0 1 5.77 0c2.2-1.49 3.17-1.18 3.17-1.18.63 1.59.23 2.76.11 3.05.74.81 1.19 1.84 1.19 3.1 0 4.42-2.7 5.39-5.26 5.68.41.36.78 1.06.78 2.14v3.17c0 .31.21.67.8.56A11.5 11.5 0 0 0 12 .5Z" />
            </svg>
          </a>
          <ThemeToggle />
          <a className="button button-primary button-small" href={download}>
            <Download size={15} strokeWidth={2} aria-hidden />
            Download
          </a>
        </div>
      </div>
    </header>
  )
}

export function SiteFooter() {
  return (
    <footer className="footer">
      <div className="footer-inner">
        <div className="brand brand-quiet">
          <Mark />
          <span>Loadout</span>
        </div>
        <p className="footer-note">
          A menu bar app for Claude Code, Codex, Antigravity and Cursor. The projects, clients and servers in the
          screenshots are made up.
        </p>
        <ul className="footer-links">
          <li>
            <a href={site.repo}>Source</a>
          </li>
          <li>
            <a href={`${site.repo}/releases`}>Releases</a>
          </li>
          <li>
            <a href={`${site.repo}/issues`}>Report a problem</a>
          </li>
        </ul>
      </div>
    </footer>
  )
}
