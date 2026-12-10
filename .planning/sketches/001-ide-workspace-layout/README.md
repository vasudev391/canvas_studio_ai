---
sketch: 001
name: ide-workspace-layout
question: "How should the 3-panel IDE workspace (navigation, preview/canvas, AI chat & properties) balance density, multi-modal input, and v0/Stitch ergonomics?"
winner: "A"
tags: [layout, ide, workspace, preview, chat]
---

# Sketch 001: AI UI Studio Three-Panel IDE Workspace

## Design Question
How should NJGroup AI UI Studio organize project/chat navigation, multi-modal UI generation (Text, Screenshot, SRS), interactive Flutter preview, and conversational AI refinement on desktop?

## Winner
**Variant A: VS Code + v0 Split Workbench** — Selected as the foundational desktop shell (collapsible left project/chat sidebar, center Preview/Dart Code stage with device/zoom/version bar, and collapsible right AI Chat & Widget Inspector panel).

## How to View
Open `.planning/sketches/001-ide-workspace-layout/index.html` in any browser.

## Variants
- **A: VS Code + v0 Split Workbench ★ Selected** — Classic 3-column IDE (`Left Sidebar` + `Center Preview Stage` + `Right Collapsible AI Chat & Widget Inspector`). Familiar to VS Code / Android Studio developers.
- **B: Stitch Artboard Canvas Studio** — Compact 52px icon rail with expandable drawer, full-bleed dotted multi-screen artboard canvas, floating prompt/mode dock, and slide-over inspector.
- **C: v0 Dual-Pane Prompt Workbench** — Collapsible left nav drawer, dedicated wide conversational/upload studio pane on the left, and full-height preview/code/widget-tree stage on the right.

## What to Look For
1. **Prompt + Attachment ergonomics:** Does putting the Text/Screenshot/SRS composer in the right chat rail (A), floating bottom canvas dock (B), or wide left studio pane (C) feel most natural?
2. **Preview breathing room:** Compare how Mobile, Tablet, and Desktop Flutter previews fit alongside the chat and project sidebar.
3. **Component selection loop:** Click widgets inside the Flutter preview (e.g., `NJMetricCard`, `NJAllocationBar`) and test sending a quick refinement chip to see the live update.
4. **Theme & Toolbar:** Use the bottom-right Sketch Toolbar to toggle between Dark (`default`) and Light (`light`) themes and turn on `Inspect` annotations.
