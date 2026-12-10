# Sketch Manifest — NJGroup AI UI Studio

## Design Direction
A clean, minimal, dark-first desktop IDE experience built specifically for Flutter engineers and UI designers at NJGroup. Inspired by Vercel v0's prompt-driven iterative preview loop, Google Stitch's visual design-system and screenshot exploration, and VS Code's disciplined panel hierarchy. Subtle 1px borders, restrained semantic accents, crisp developer typography (`Inter` + `JetBrains Mono`), and zero unnecessary decorative gradients.

## Reference Points
- **Vercel v0**: Prompt-driven UI generation, live interactive preview, version history, inline component refinement.
- **Google Stitch AI**: Screenshot-to-UI exploration, multi-screen artboard flow, design-system consistency.
- **Visual Studio Code**: Three-panel IDE navigation, collapsible drawers, keyboard-friendly project/file awareness.

## Sketches

| # | Name | Design Question | Winner | Tags |
|---|------|----------------|--------|------|
| 001 | ide-workspace-layout | How should the 3-panel IDE (project/chat nav, preview/input canvas, AI chat/inspector) balance density and ergonomics? | **A: VS Code + v0 Workbench** | layout, workspace, chat, preview |
| 002 | project-design-system | How do users import a Flutter project and inspect/override its extracted design tokens, common widgets, and architecture? | **B: Split Explorer + Styleguide** | design-system, analyzer, widgets |
| 003 | multimodal-ingestion | How should Screenshot-to-UI and SRS-to-UI upload, widget mapping, and screen extraction feel? | **A: Split Mapper View** | screenshot, srs, mapping |
| 004 | component-edit-and-versions | How does direct component selection, natural-language editing, Dart code view, and version diffing work together? | **C: Widget Tree + Alternatives Drawer** | editing, versioning, diff |
| 005 | sso-dashboard-and-sharing | How do NJGroup SSO login, welcome dashboard, prototype sharing permissions, and settings align with the IDE? | **A: Minimalist IDE Entry & Modal Share** | auth, sharing, prototypes, settings |
