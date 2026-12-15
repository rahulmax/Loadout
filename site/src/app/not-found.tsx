import type { Metadata } from 'next'
import Link from 'next/link'
import { SiteFooter, SiteHeader } from '@/components/site-chrome'

export const metadata: Metadata = {
  title: 'Not found · Loadout',
  description: 'This page isn’t part of the Loadout site.',
}

export default function NotFound() {
  return (
    <>
      <a className="skip" href="#main">
        Skip to content
      </a>
      <SiteHeader />
      <main id="main" className="missing">
        <p className="kicker">404</p>
        <h1 className="display">
          Nothing loaded here.
          <span className="display-muted"> This page is off in every project.</span>
        </h1>
        <p className="lede">The address may be old, or mistyped. The rest of the site is one page.</p>
        <div className="actions">
          <Link className="button button-primary" href="/">
            Back to Loadout
          </Link>
        </div>
      </main>
      <SiteFooter />
    </>
  )
}
