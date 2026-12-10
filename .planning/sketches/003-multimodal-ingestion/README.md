---
sketch: 003
name: multimodal-ingestion
question: "How should Screenshot-to-UI and SRS-to-UI upload, widget mapping to the active Flutter project, and screen flow extraction feel?"
winner: "A"
tags: [screenshot, srs, multimodal, widget-mapping, flows]
---

# Sketch 003: Screenshot-to-UI & SRS-to-UI Ingestion

## Design Question
How should NJGroup developers upload UI screenshots or SRS documents (PDF/DOCX/TXT), verify how detected UI elements map onto existing Flutter project widgets, and choose individual screens or full user flows to generate?

## Winner
**Variant A: Split Mapper View** — Selected for showing source evidence (screenshot regions / SRS requirement clauses) directly beside the structured project-widget mapping table and screen checklist.

## How to View
Open `.planning/sketches/003-multimodal-ingestion/index.html` in any browser.

## Variants
- **A: Split Mapper View ★ Selected** — Left pane displays the uploaded Screenshot (with detected layout regions) or SRS document clauses; right pane displays the structured Component/Screen-to-Project-Widget mapping table and generation controls.
- **B: Step-by-Step Pipeline** — Guided 3-step stepper (`1. Upload & Extract` → `2. Review Widget Matches & Flows` → `3. Generated Flutter Preview`) inside the IDE workspace.
- **C: Annotated Canvas & Flow Graph** — Interactive bounding-box overlay directly on the screenshot (click boxes to remap Flutter widgets) and an interactive SRS screen-flow graph (`PAN Verification → Bank Mandate → Nominee → eSign`) with live preview.
