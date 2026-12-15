# Loadout site: design notes

The plan the site is built to. Later passes keep to it, or change it here first.

## Brief

- **Subject:** Loadout, a free, open source macOS menu bar app that controls what Claude Code, Codex, Antigravity and Cursor load: plugins, MCP servers, connectors, skills, settings and CLAUDE.md, globally or per project.
- **Audience:** developers and designers who run coding agents across several projects and clients, and notice their context filling up with tools they don't need there.
- **Job:** explain what it does in detail, show the real app, get the download.
- **Assets:** the app's own debug snapshot mode renders real panels. The data in them is an invented demo home (clients Northwind, Halcyon Studio, Personal), so no real projects or accounts appear.
- **Constraint:** the style follows slane.app: white ground, a serif display face for the big statements, a quiet system sans, black pill buttons, light gray rounded stages. The features sections use the sans only.

## Concept

Three directions were weighed:

| Concept | Anchor | Originality | Fit | Feasible | Portable (lower is better) |
|---|---|---|---|---|---|
| A packing list: tools ticked off per trip | "loadout" as kit for a mission | 3 | 3 | 5 | 3 |
| One panel, many projects: pick a project and watch its set change | per-project control is the thing no agent's own UI does | 4 | 5 | 5 | 1 |
| A token meter that fills as tools load | skills cost tokens per session | 4 | 3 | 4 | 2 |

Picked the second: it is the product's one idea, and the real screenshots can carry it without decoration.

```
Idea:        Every project carries its own set of tools, and one panel switches them.
Metaphor:    A switchboard: the same rows, set differently per project.
Signature:   The hero's project switcher. atlas-web, halcyon-site and Global swap the real
             panel in place, and the caption says what changed.
Emotion:     Calm and exact. This is a tool that tidies, not one that shouts.
Motion verb: Flip like a switch: short, firm, no bounce.
Screenshot:  The hero panel with the switcher above it.
```

## System

**Palette** (light / dark)

| Role | Light | Dark |
|---|---|---|
| ground | #ffffff | #0f0f11 |
| ink | #1a1a1a | #ededee |
| muted | #6b6b6b | #9b9ba1 |
| line | #e6e6e6 | #2a2a2e |
| stage | #f3f3f3 | #18181b |
| accent (links, focus, the app's blue) | #165ee6 | #6ea2ff |

Buttons are ink on ground, inverted: a black pill in light, a white pill in dark.

**Type**

- Display: `ui-serif` (New York on Apple devices, Georgia elsewhere), weight 400, for the hero h1 and the h2s of the non-feature sections (how it works, what it touches, questions, the closing call). Tracking -0.015em at 68px, -0.015em at 44px.
- Text and every features section: the system sans (`-apple-system`, SF Pro). Feature h2 at 34px weight 600, tracking -0.02em. Body 17px, leading 1.55. Small UI 13 to 14px.
- Code: `ui-monospace` (SF Mono).
- Fluid sizes with `clamp()`, re-tuned at 390px.

**Grid:** a 1120px column with 24px side margins on phones. Splits are 5/7 and alternate sides. Section rhythm varies: the stage sections sit tight, the features breathe at 128px.

**Shape:** stages 28px radius, screenshots 14px, buttons and chips full pills.

**Motion:** one ease, `cubic-bezier(0.22, 1, 0.36, 1)`. Buttons press to 0.97 in 120ms. The switcher crossfades in 320ms with a 1% settle. Nav underlines draw from the left. Nothing fades in on scroll.

**Idle:** the switcher advances every 5 seconds while it is on screen, until the visitor picks a tab. Off under reduced motion. That is the page's only motion at rest, on purpose: a product page should hold still while it is being read.

## Composition

```
header     logo · nav · theme · [Download]
hero       badge / serif h1 / sub / [Download] [GitHub] / meta
           [atlas-web | halcyon-site | Global]  caption
           ┌──────────── stage: real panel ────────────┐
chips      a wrapped row of what's in the panel
how        gray stage, three white step cards (a real sequence)
features   tools and skills: definition rows with hairlines
           split  text | login shot
           split  client shot | text
           full   CLAUDE.md shot, three short columns under it
           split  text | settings shot
           full   Codex shot (cropped, faded), then the per-tool table
           bento  search | ports
           split  global-off shot | text
           split  text | terminal with the loadout command
files      serif h2, the list of files it writes
faq        serif h2, accordion
cta        serif h2, buttons
footer
```

## Genericness check

A generic model would lead with a dark gradient hero and three equal cards. Here the hero is white and the real app carries it, the cards are steps in an actual order, and every feature gets a real screenshot or a real command.
