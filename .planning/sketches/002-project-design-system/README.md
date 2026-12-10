---
sketch: 002
name: project-design-system
question: "How do users import a Flutter project and inspect, audit, and override its extracted design tokens, common widgets, and architecture?"
winner: "B"
tags: [design-system, analyzer, widgets, flutter, architecture]
---

# Sketch 002: Project Reference & Design System Analysis

## Design Question
How should NJGroup developers import an existing Flutter repository, inspect the analyzer's extracted design system (colors, typography, spacing, common widgets, architecture), and adjust the internal AI profile before generating screens?

## Winner
**Variant B: Split Explorer + Live Styleguide** — Selected for its VS Code-style file/token explorer tree paired with a live interactive Flutter styleguide specimen and direct Dart source/token inspector.

## How to View
Open `.planning/sketches/002-project-design-system/index.html` in any browser.

## Variants
- **A: Tabbed Design-System Studio** — Clean IDE sub-tabs (`Design Tokens & Theme`, `Common Widgets`, `Architecture & Conventions`, `Internal AI Profile`) inside the Variant A workspace, paired with a live widget preview rail.
- **B: Split Explorer + Live Styleguide ★ Selected** — VS Code-style source/token explorer tree on the left, interactive Flutter styleguide specimen in the center, and editable token/Dart source inspector on the right.
- **C: Reuse Audit & Guardrail Matrix** — Diagnostic guardrail view focused on enforcing widget reuse across categories (Buttons, Inputs, Cards, Navigation, Dialogs) with live override controls.
