import { shotSize, type ShotName } from '@/data/site'

type Props = {
  name: ShotName
  alt: string
  sizes?: string
  eager?: boolean
  className?: string
}

/**
 * A real snapshot of the app, in the page's theme. Both versions ship and the
 * stylesheet shows one with display, which also hides the other from screen
 * readers. A lazy hidden one only loads if the theme flips.
 */
export function Shot({ name, alt, sizes = '(min-width: 1180px) 1120px, 100vw', eager, className }: Props) {
  const [width, height] = shotSize[name]
  return (
    <span className={`shot ${className ?? ''}`}>
      {(['light', 'dark'] as const).map((theme) => (
        // Static export: next/image can't optimize here, and these are already sized.
        // eslint-disable-next-line @next/next/no-img-element
        <img
          key={theme}
          className={`shot-${theme}`}
          src={`/shots/${name}-${theme}.webp`}
          srcSet={`/shots/${name}-${theme}-1x.webp ${width / 2}w, /shots/${name}-${theme}.webp ${width}w`}
          sizes={sizes}
          width={width}
          height={height}
          alt={alt}
          loading={eager ? 'eager' : 'lazy'}
          decoding="async"
        />
      ))}
    </span>
  )
}
