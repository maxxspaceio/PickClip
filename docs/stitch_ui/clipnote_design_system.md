---
name: "ClipNote Desktop Design System"
description: "A calm, precision-crafted Windows desktop design system inspired by Apple Notes and Claude Code for multi-platform web clipping, AI summarization, and local-first knowledge management."
---

## Overview

ClipNote is a local-first, multi-platform web clipper and personal knowledge workspace designed for Windows desktop users who value speed, clarity, and long-term ownership of their reading archive. Inspired by the quiet precision of Apple desktop apps and developer-grade tools like Claude Code and Codex, the interface pairs airy, paper-like surfaces with hairline structural dividers, restrained cobalt accents, and high-legibility typography.

The design avoids visual noise: no heavy drop shadows, no decorative gradients, and no cluttered toolbars. Content—the clipped article, its original URL provenance, and its AI-generated summary and tags—takes center stage.

## Colors

The palette pairs a crisp, focused Cobalt Blue primary (`#004AC6` / `#2563EB`) for active states, primary actions, and semantic highlights with a cool slate-tinted paper surface hierarchy (`#FAF8FF` to `#FFFFFF`) that keeps long-form reading effortless on Windows displays. Warm terracotta (`#943700`) serves as a restrained tertiary accent for AI-generated insights and smart classification badges.

- **Primary:** Reserved for primary actions (Save Clip, Sync Now, Export), active navigation states, and focus rings.
- **Surfaces:** Tonal tiers (`surface-container-low` for sidebars, `surface-container-lowest` for the reading canvas and cards) establish spatial hierarchy without heavy borders.
- **Status:** Semantic `success`, `warning`, and `error` tokens communicate sync state, offline queue status, and import/export validation only.

```yaml
colors:
  success: "#15803D"
  on-success: "#FFFFFF"
  success-container: "#DCFCE7"
  on-success-container: "#14532D"
  warning: "#B45309"
  on-warning: "#FFFFFF"
  warning-container: "#FEF3C7"
  on-warning-container: "#78350F"
  light:
    primary: "#004AC6"
    on-primary: "#FFFFFF"
    primary-container: "#2563EB"
    on-primary-container: "#EEEFFF"
    secondary: "#495C95"
    on-secondary: "#FFFFFF"
    secondary-container: "#ACBFFF"
    on-secondary-container: "#394C84"
    tertiary: "#943700"
    on-tertiary: "#FFFFFF"
    tertiary-container: "#BC4800"
    on-tertiary-container: "#FFEDE6"
    error: "#BA1A1A"
    on-error: "#FFFFFF"
    error-container: "#FFDAD6"
    on-error-container: "#93000A"
    background: "#FAF8FF"
    on-background: "#191B23"
    surface: "#FAF8FF"
    surface-dim: "#D9D9E5"
    surface-bright: "#FAF8FF"
    surface-container-lowest: "#FFFFFF"
    surface-container-low: "#F3F3FE"
    surface-container: "#EDEDF9"
    surface-container-high: "#E7E7F3"
    surface-container-highest: "#E1E2ED"
    on-surface: "#191B23"
    surface-variant: "#DFE1F4"
    on-surface-variant: "#434655"
    outline: "#737686"
    outline-variant: "#C3C6D7"
    inverse-surface: "#2E3039"
    inverse-on-surface: "#F0F0FB"
    inverse-primary: "#B4C5FF"
  dark:
    primary: "#B4C5FF"
    on-primary: "#002A78"
    primary-container: "#2563EB"
    on-primary-container: "#EEEFFF"
    secondary: "#B4C5FF"
    on-secondary: "#182D63"
    secondary-container: "#33467E"
    on-secondary-container: "#A4B6F5"
    tertiary: "#FFB596"
    on-tertiary: "#581E00"
    tertiary-container: "#BC4800"
    on-tertiary-container: "#FFEDE6"
    error: "#FFB4AB"
    on-error: "#690005"
    error-container: "#93000A"
    on-error-container: "#FFDAD6"
    background: "#11131B"
    on-background: "#E1E2ED"
    surface: "#11131B"
    surface-dim: "#11131B"
    surface-bright: "#373942"
    surface-container-lowest: "#0C0E16"
    surface-container-low: "#191B23"
    surface-container: "#1D1F27"
    surface-container-high: "#282A32"
    surface-container-highest: "#32343D"
    on-surface: "#E1E2ED"
    surface-variant: "#434655"
    on-surface-variant: "#C3C6D7"
    outline: "#8D90A0"
    outline-variant: "#434655"
    inverse-surface: "#E1E2ED"
    inverse-on-surface: "#2E3039"
    inverse-primary: "#0053DB"
```

## Typography

A three-role typographic system optimized for bilingual (Chinese + English) knowledge work and URL/metadata precision. **Red Hat Display** provides crisp geometric structure for article titles and view headers. **Commissioner** handles all UI controls, navigation labels, and long-form reading copy with open counters and comfortable line height. **Reddit Mono** renders source URLs, keyboard shortcuts (`Ctrl+K`), Markdown frontmatter, and sync timestamps with tabular alignment.

```yaml
typography:
  display-lg:
    fontFamily: "Red Hat Display"
    fontSize: 36px
    fontWeight: 700
    lineHeight: 44px
    letterSpacing: -0.5px
  display-lg-mobile:
    fontFamily: "Red Hat Display"
    fontSize: 28px
    fontWeight: 700
    lineHeight: 34px
    letterSpacing: -0.25px
  headline-lg:
    fontFamily: "Red Hat Display"
    fontSize: 24px
    fontWeight: 600
    lineHeight: 32px
    letterSpacing: -0.25px
  headline-md:
    fontFamily: "Red Hat Display"
    fontSize: 20px
    fontWeight: 600
    lineHeight: 28px
    letterSpacing: -0.15px
  title-md:
    fontFamily: "Commissioner"
    fontSize: 16px
    fontWeight: 600
    lineHeight: 24px
    letterSpacing: 0px
  title-sm:
    fontFamily: "Commissioner"
    fontSize: 14px
    fontWeight: 600
    lineHeight: 20px
    letterSpacing: 0px
  body-lg:
    fontFamily: "Commissioner"
    fontSize: 16px
    fontWeight: 400
    lineHeight: 26px
    letterSpacing: 0px
  body-md:
    fontFamily: "Commissioner"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 22px
    letterSpacing: 0px
  body-sm:
    fontFamily: "Commissioner"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 18px
    letterSpacing: 0.1px
  label-lg:
    fontFamily: "Commissioner"
    fontSize: 14px
    fontWeight: 500
    lineHeight: 20px
    letterSpacing: 0.1px
  label-md:
    fontFamily: "Commissioner"
    fontSize: 12px
    fontWeight: 500
    lineHeight: 16px
    letterSpacing: 0.2px
  label-sm:
    fontFamily: "Commissioner"
    fontSize: 12px
    fontWeight: 500
    lineHeight: 14px
    letterSpacing: 0.3px
  mono-md:
    fontFamily: "Reddit Mono"
    fontSize: 13px
    fontWeight: 400
    lineHeight: 20px
    letterSpacing: 0px
  mono-sm:
    fontFamily: "Reddit Mono"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 16px
    letterSpacing: 0px
```

## Layout & Spacing

ClipNote uses a **Fluid Desktop Split-Pane** architecture tailored for Windows 1280px+ viewports, built on an 8px base grid (with 4px half-steps for compact desktop controls). The primary workspace divides into a 240px navigation rail, a 320px scannable clip list, and a flexible reading canvas (`max-w-prose` for article body) paired with a collapsible AI & metadata inspector.

```yaml
spacing:
  gutter-xs: 4px
  gutter-sm: 8px
  gutter-md: 12px
  gutter-lg: 16px
  gutter-xl: 24px
  section: 32px
  page-margin: 24px
```

## Elevation & Depth

Hierarchy relies on **tonal surface layering** and **hairline 1px borders** (`outline-variant`) rather than drop shadows—echoing the flat, tactile clarity of Claude Code and Apple desktop utilities. Floating overlays (the Quick Clipper window and `Ctrl+K` command palette) use a single crisp ambient shadow (`0 16px 40px -12px rgba(25, 27, 35, 0.14)`) with a 1px border to separate from the underlying desktop.

## Shapes

Corner radii are disciplined and slightly compact to suit a Windows desktop utility: `4px` for keyboard shortcut badges and inline tags, `8px` for buttons, inputs, and list items, `12px` for cards and AI summary callouts, and `16px` for floating modal windows.

```yaml
rounded:
  sm: 4px
  DEFAULT: 8px
  md: 12px
  lg: 16px
  xl: 24px
  full: 9999px
```

## Motion & Micro-interaction

Motion is crisp, immediate, and understated. Hover and selection transitions complete in `100ms` so keyboard navigation (`↑`/`↓`, `Ctrl+K`) feels instantaneous. Floating panels (Quick Clipper, Search Command) decelerate smoothly over `180ms` without bounce.

```yaml
motion:
  state-change:
    duration: 100ms
    delay: 0ms
    timingFunction: ease-out
  surface-enter:
    duration: 180ms
    delay: 0ms
    timingFunction: cubic-bezier(0.2, 0, 0, 1)
  surface-exit:
    duration: 120ms
    delay: 0ms
    timingFunction: cubic-bezier(0.3, 0, 1, 1)
```

## Voice & Content Strategy

- **Tone of voice:** Calm, precise, and transparent. Copy states what the system did or will do without hype or filler (e.g., "已保存正文与原链接 · 本地库已同步", not "为您无缝开启智能阅读体验").
- **Capitalisation & Bilingual Formatting:** Keep Chinese UI copy concise and natural; use Sentence case for English labels and exact product/format names (`Markdown`, `Obsidian Vault`, `WebDAV`, `JSON`).
- **Button & action labels:** Verb-led and outcome-specific (`立即剪藏`, `导出 Markdown`, `重建索引`, `立即同步`).
- **Numbers & timestamps:** Use `tabular-nums` for counts, file sizes, and relative or ISO timestamps (`10:42`, `2.4 MB`, `128 篇`).

## Components

Component implementations live as individual HTML sticker sheet files in
`components/`. Each file contains the canonical, styled HTML components with
`<!-- COMPONENT: name -->` comment markers. Read each file before use.

- **Button** → `@components/button.html` — `button-primary`, `button-icon`, `button-with-icon`
- **Card** → `@components/card.html` — `card-elevated`, `card-action`, `card-interactive`, `card-interactive-2`
- **Chip** → `@components/chip.html` — `chip-action`, `chip-input`, `chip-with-icon`
- **Input Field** → `@components/input-field.html` — `input-field-text`, `input-field-icon`
