---
sketch: 004
name: component-edit-and-versions
question: "How should direct component selection, natural-language component editing, interactive prototype navigation, Dart diffs, and version comparison work together?"
winner: "C"
tags: [editing, versioning, diff, prototype, components]
---

# Sketch 004: Interactive Component Editing, Prototype Navigation & Version History

## Design Question
How should developers select individual Flutter widgets inside the live preview, modify or swap them with existing project widgets, test interactive prototype navigation (tabs, dialogs, screen transitions), and compare or restore saved versions?

## Winner
**Variant C: Widget Tree + Alternatives Drawer** — Selected for giving developers an explicit VS Code-style Flutter Widget Tree alongside the live interactive preview and version/alternative inspector.

## How to View
Open `.planning/sketches/004-component-edit-and-versions/index.html` in any browser.

## Variants
- **A: Direct-Select Popover + Version Timeline Rail** — Clicking any widget in the preview opens an inline floating quick-edit bar (natural language prompt + swap project widget + generate alternatives), paired with a bottom Version Timeline strip.
- **B: Side-by-Side Version Compare + Property Inspector** — Center stage toggles seamlessly between **Interactive Prototype** mode (with working navigation & bottom sheets) and **Version Compare** (`v2` vs `v3` visual side-by-side + Dart diff), paired with the right AI Chat & Inspector panel.
- **C: Widget Tree + Alternatives Drawer ★ Selected** — VS Code-style Flutter Widget Tree on the left (`Scaffold → NJAppBar / NJMetricCard / NJAllocationBar`), live preview in the center, and a Version & Alternative Designs gallery on the right.
