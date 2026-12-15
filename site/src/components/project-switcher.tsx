'use client'

import { useEffect, useRef, useState, type KeyboardEvent } from 'react'
import { Shot } from '@/components/shot'
import { projects } from '@/data/site'

const STEP_MS = 5000

/**
 * The hero: three real panels, one per project, under tabs. It steps through them
 * while on screen until someone picks one, and holds still under reduced motion.
 */
export function ProjectSwitcher() {
  const [index, setIndex] = useState(0)
  const [chosen, setChosen] = useState(false)
  const [visible, setVisible] = useState(false)
  const root = useRef<HTMLDivElement>(null)
  const tabs = useRef<(HTMLButtonElement | null)[]>([])

  useEffect(() => {
    const node = root.current
    if (!node) return
    const watch = new IntersectionObserver(([entry]) => setVisible(entry.isIntersecting), { threshold: 0.4 })
    watch.observe(node)
    return () => watch.disconnect()
  }, [])

  useEffect(() => {
    if (chosen || !visible || matchMedia('(prefers-reduced-motion: reduce)').matches) return
    const timer = window.setInterval(() => setIndex((i) => (i + 1) % projects.length), STEP_MS)
    return () => window.clearInterval(timer)
  }, [chosen, visible])

  const pick = (next: number, focus = false) => {
    setChosen(true)
    setIndex(next)
    if (focus) tabs.current[next]?.focus()
  }

  const onKey = (event: KeyboardEvent) => {
    const step = event.key === 'ArrowRight' ? 1 : event.key === 'ArrowLeft' ? -1 : 0
    if (event.key === 'Home') pick(0, true)
    else if (event.key === 'End') pick(projects.length - 1, true)
    else if (step) pick((index + step + projects.length) % projects.length, true)
    else return
    event.preventDefault()
  }

  const current = projects[index]

  return (
    <div className="switcher" ref={root}>
      <div className="switcher-bar">
        <div className="segmented" role="tablist" aria-label="Show the panel for" onKeyDown={onKey}>
          {projects.map((project, i) => (
            <button
              key={project.id}
              ref={(node) => {
                tabs.current[i] = node
              }}
              type="button"
              role="tab"
              id={`tab-${project.id}`}
              aria-selected={i === index}
              aria-controls="switcher-stage"
              tabIndex={i === index ? 0 : -1}
              className="segment"
              onClick={() => pick(i)}
            >
              <span className="segment-label">{project.label}</span>
              <span className="segment-client">{project.client}</span>
            </button>
          ))}
        </div>
        <p className="switcher-caption" aria-live="polite">
          {current.caption}
        </p>
      </div>
      <div className="stage stage-hero" id="switcher-stage" role="tabpanel" aria-labelledby={`tab-${current.id}`}>
        <div className="switcher-frames">
          {projects.map((project, i) => (
            <div key={project.id} className="switcher-frame" data-on={i === index} aria-hidden={i !== index}>
              <Shot name={project.shot} alt={project.alt} eager={i === 0} />
            </div>
          ))}
        </div>
      </div>
    </div>
  )
}
