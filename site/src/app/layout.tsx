import type { Metadata, Viewport } from 'next'
import { Geist } from 'next/font/google'
import { site } from '@/data/site'
import './globals.css'

const sans = Geist({
  subsets: ['latin'],
  variable: '--font-geist-sans',
  display: 'swap',
})

export const metadata: Metadata = {
  metadataBase: new URL(site.url),
  title: site.title,
  description: site.description,
  alternates: { canonical: '/' },
  openGraph: {
    type: 'website',
    siteName: site.name,
    title: site.title,
    description: site.description,
    images: [{ url: '/og.png', width: 1200, height: 630, alt: 'The Loadout panel on a project' }],
  },
  twitter: { card: 'summary_large_image', title: site.title, description: site.description, images: ['/og.png'] },
}

export const viewport: Viewport = {
  themeColor: [
    { media: '(prefers-color-scheme: light)', color: '#ffffff' },
    { media: '(prefers-color-scheme: dark)', color: '#0f0f11' },
  ],
}

/**
 * Resolve the mode before first paint. An effect would run after the browser
 * has painted, so the page would show light and then swap. `data-theme` is
 * always concrete, so the stylesheet keys dark on one attribute only.
 */
const PREPAINT = `try{
var t=localStorage.getItem('loadout:theme');
if(t!=='light'&&t!=='dark')t=matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light';
document.documentElement.dataset.theme=t;
}catch(e){}`

const SCHEMA = JSON.stringify({
  '@context': 'https://schema.org',
  '@type': 'SoftwareApplication',
  name: site.name,
  operatingSystem: 'macOS 14 or later',
  applicationCategory: 'DeveloperApplication',
  softwareVersion: site.version,
  description: site.description,
  offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
  url: site.url,
}).replace(/</g, '\\u003c')

export default function RootLayout({ children }: LayoutProps<'/'>) {
  return (
    <html lang="en" className={sans.variable} suppressHydrationWarning>
      <head>
        <script dangerouslySetInnerHTML={{ __html: PREPAINT }} />
        <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: SCHEMA }} />
      </head>
      <body>{children}</body>
    </html>
  )
}
