# The Intermediate: rules-only screen prototypes — design

Date: 2026-12-16 · Status: approved by the lead in chat (17 Dec, "Go ahead")

## Why

NJ teams build Flutter apps from a shared kit: common widgets, colour codes, font sizes and
weights, decorations, alerts, popups and screen patterns. A prototype is only useful if a
Flutter developer can build it with that kit and no redesign. Today the model gets a few
colours and widget names and then designs freely, and nothing checks what comes back
(`web/server/llm/prompts.ts` `systemPrompt`; no validator anywhere). So off-kit colours,
sizes and look-alike widgets reach the user.

The Intermediate sits between the requirement and the self-hosted model:

```
requirement (SRS, screenshots, notes)
      │
      ▼
┌─ Intermediate ───────────────────────────────────┐
│ kit bundle (tokens, rules, widgets, patterns)    │
│ builds the prompt from the kit only              │
│ checks every answer against the kit              │
│ sends failures back to the model to fix          │
└──────────────────────────────────────────────────┘
      │                     ▲
      ▼                     │
  hosted model (Qwen, on-prem, OpenAI-compatible)
```

It works like a filter: the model may only use what the kit defines.

## Goals

1. A **kit bundle** per app: one versioned set of files holding every allowed value and widget.
2. **Waterfall workflow** for the prototype: five stages, each signed off by the user before
   the next starts.
3. The model writes HTML **with the kit in its prompt**, and a **checker** rejects anything
   outside the kit and asks the model to fix it (up to 2 tries).
4. **New widgets** are allowed only when the kit has nothing for a need. They use only kit
   tokens, are marked "new", and the user approves them in stage 3.
5. A **rule report** on every version: what passed, what failed, where.

## Non-goals (now)

- Dart / Flutter code output. That is the second stage, after the prototype workflow works.
- The tool drawing widgets itself from a widget list (considered, not chosen; see Approaches).
- Editing the user's Flutter project or committing to it.
- Fine-tuning the model. Quality comes from the kit, the prompt and the checker.

## Anti-goals (a failure even if it works)

- A colour, font, font size or font weight on screen that is not in the kit, without the
  report showing it as a failure.
- A new widget appearing without being listed and approved in stage 3.
- A version that failed the rules being approvable as final.
- Any call outside the company network (no CDN fonts, images, scripts, no cloud AI).

## Approaches

| | How | Trade-off |
|---|---|---|
| **1. Prompt + checker (chosen)** | Kit goes into the prompt; model writes HTML; checker rejects off-kit values and asks for a fix, ≤2 retries. | Quickest (about 1 week of core work). The model copies widgets by hand, so small look differences are possible; the checker catches values, not exact shape. |
| 2. Model picks, tool draws | Model returns a widget tree; the tool pastes each widget's fixed HTML. | Exact look and a clean path to Dart, but needs an HTML twin per widget and ~2–3 weeks. |
| 3. Kit tags only | Model may only use tags like `<nj-button>`; tool injects kit CSS and strips other styles. | Middle effort; layout still the model's. |

The lead picked **1** (16 Dec 2026). Dart is not a priority now, so approach 2's main
advantage matters less. Approach 1 can move toward 2 later: the widget `widget.html`
reference files written for the prompt are the same files approach 2 would use.

## The kit bundle

One folder per kit and version. Proposed layout:

```
<kit>/
  kit.json          id, name, version, app it belongs to, description
  tokens.json       the ONLY allowed values:
                      colors      [{name, hex, use}]         e.g. primary #0B4EA2 "buttons, links"
                      fonts       [{family, weights[]}]
                      type        [{name, size, weight, line_height}]  e.g. body 14/400/20
                      spacing     [4, 8, 12, 16, 24]
                      radius      [4, 8, 16]
                      shadows     [{name, css}]
                      borders     [{name, css}]
  rules.md          plain-language rules, one per line, with an id:
                      R1 Primary button is full width on phone.
                      R2 Errors show in AlertBox, never as red text.
  widgets/<Name>/
    meta.json       name, kind (button, card, dialog, alert, sheet…), when to use,
                    options (e.g. type: primary|secondary, size: s|m|l)
    widget.dart     the real common widget source (reference only)
    widget.html     the widget in HTML/CSS using only tokens (reference for the model)
    preview.png     optional screenshot of the real widget
  patterns/<name>/  whole reusable sections (list + filter bar, form page):
    pattern.md, pattern.html, screenshot.png
  screenshots/      real app screens, each with a .md note on what it shows
  fonts/            the kit's font files (woff2/ttf), so the preview looks like the app
```

**Starting point.** The tool already reads colours, font sizes, spacing, radii and widget names
from uploaded Dart files (`web/server/projects/scan.ts`); stage 0 extends it (it must also
read `fontWeight`, which it skips today, plus shadows and text styles). A kit can also be
imported as a zip in the layout above, and exported the same way.

**Making a kit is stage 0** (see "Stage 0: make the kit from code" below). The scan and
the model draft the whole bundle; a person reviews it before it can be used.

**Versions.** A kit is never edited in place; saving makes a new version. A chat records the
kit id and version it was built with, so old screens can always be re-checked against the
kit they used.

**Relation to Styles.** Today a chat follows a Style or a reference project's design profile
(`styles`, `design_profiles`). A kit replaces both as the thing a chat follows. Existing
Styles keep working as "kits with tokens only" (no rules, no widget HTML) so nothing breaks.

## Monorepo: layered kits

NJ's Flutter code is a monorepo: several packages split by function (modules), shared
common widgets, and **3 apps**, each of which adds or replaces some common widgets.
So one app's kit is not one folder of code; it is layers:

```
shared kit      common widgets/tokens used by every app   (e.g. packages/core_ui)
  └ module kits widgets that live inside a feature module (e.g. modules/insurance/widgets)
      └ app kit the app's own widgets and overrides       (app_a, app_b, app_c)
```

- Stage 0 finds the layers itself: every folder with its own `pubspec.yaml` is a package,
  and `path:` dependencies between them show which app uses which modules and shared
  packages. The user confirms the map (which package is shared, module, app).
- Each layer is its own kit bundle with its own versions. An app's **resolved kit** =
  shared + the modules that app depends on + the app layer. When two layers define the same
  token or widget name, the nearer layer wins (app over module over shared), and the kit
  editor shows the override.
- A chat picks an **app** (and optionally a module); the Intermediate builds the prompt and
  runs the checker against that app's resolved kit only. Widgets from another app's layer
  are not allowed.
- Every widget's `meta.json` records its layer and source path, so the report can say
  "NjPolicyCard (insurance module)".

## Stage 0: make the kit from code

Done once per app (and again when the app's common code changes). Owner: the kit owner.

| Step | What happens | Model? |
|---|---|---|
| 0.1 Upload | User picks the Flutter project's `lib/` folder and `pubspec.yaml` (today's project upload), plus optional app screenshots and font files. | no |
| 0.2 Scan | Code scan finds colour constants, theme, text styles (size, weight, family), spacing, radius, shadows, and every public widget class with its source file and use count (`scan.ts`, extended). Output: draft `tokens.json` and a widget list. | no |
| 0.3 Tokens | One model call reads the colour/constant/theme files and the draft tokens, and names each value's use ("primary: buttons, links"), merges duplicates, and flags hard-coded values. Prompt K1. | yes |
| 0.4 Widgets | One model call **per common widget** (small prompts): reads `widget.dart` + `tokens.json`, writes `meta.json` and `widget.html`. Each `widget.html` goes through the same checker as screens, with the same repair loop. Prompt K2. | yes |
| 0.45 Screens | Code scan finds every screen (classes named `*Screen`/`*Page`, or used as routes) in each app and module, and reads which kit widgets each screen's `build` uses and in what order (top bar, filters, list, form, bottom actions, dialogs, sheets). Then one small model call **per screen** (prompt K4) summarises its layout as a short structure. | scan + yes |
| 0.5 Rules & patterns | Screen structures are grouped in code (same widget sequence = same pattern) and counted. One model call per app reads the tokens, the widget list, the pattern groups with counts and the screenshots, and drafts `rules.md` and `patterns/` (each with example screens). A pattern used on many screens becomes a rule ("list screens use SearchBar + FilterChips + NjCard list"). Prompt K3. | yes |
| 0.6 Review | Kit editor shows every token, every widget's HTML preview next to its screenshot if any, and the draft rules. The person fixes, deletes or accepts. **Publish** makes version 1. Nothing is usable before this. | no |

The prompts (the builder may tune wording; the shape of each answer is fixed):

**K1 · tokens**
```
You are reading a Flutter app's design constants. Below are its colour, theme,
text-style and constant files, and a draft tokens.json found by a code scan.
Answer ONLY with JSON in the tokens.json shape:
{"colors":[{"name","hex","use"}], "fonts":[{"family","weights":[]}],
 "type":[{"name","size","weight","line_height"}], "spacing":[], "radius":[],
 "shadows":[{"name","css"}], "borders":[{"name","css"}],
 "notes":["anything odd: duplicates, hard-coded values, unused values"]}
Rules: keep only values that appear in the files. Never invent a value.
Give each colour a short "use" from how the code uses it. Convert Flutter
values to CSS (Color(0xFF0B4EA2) -> #0B4EA2, BoxShadow -> box-shadow).
```

**K2 · one widget** (sent once per widget)
```
You are converting one Flutter common widget into an HTML/CSS reference.
Allowed values (use ONLY these): <tokens.json>
Widget source: <widget.dart>
Answer with two parts:
1. A ```json block: {"name","kind","when_to_use","options":{"<param>":["values"]},
   "required":["params"]}  taken from the constructor and its defaults.
2. A ```html block: the widget's root element with data-nj-widget="<Name>",
   one example per option value, inline <style> using only the allowed
   colours, fonts, sizes, weights, spacing, radius and shadows.
No external assets. If the widget uses a value not in the allowed list,
use the nearest allowed value and say which in a "deviations" field of the JSON.
```

**K4 · one screen** (sent once per screen; code-found widget list attached)
```
You are reading one screen of a Flutter app. Kit widgets available: <names>.
Screen source: <screen.dart>   Widgets found by scan, in order: <list>
Answer ONLY with JSON:
{"screen":"<ClassName>","app":"","module":"","purpose":"one line",
 "structure":["AppBar: NjAppBar(title, back)","Filter: NjSearchBar + NjChipRow",
   "Body: list of NjPolicyCard","Bottom: NjPrimaryButton full width"],
 "dialogs":["NjConfirmDialog on delete"],"states":["empty: NjEmptyState","loading: NjLoader"],
 "off_kit":["raw Container with Color(0xFF..) at line 88"]}
Use only widget names from the kit or the screen source. Do not guess what you can't see.
```

**K3 · rules and patterns**
```
You are writing the design rules of a Flutter app for a UI prototype tool.
Inputs: tokens.json, the widget list (name, kind, when_to_use), and app
screenshots. Answer ONLY with JSON:
{"rules":[{"id":"R1","text":"one rule a designer must follow","from":"which
  widget, file or screenshot shows it"}],
 "patterns":[{"name","description","widgets":["names used"],"screenshot":"file"}]}
Write 10-30 rules about: which widget to use for what (buttons, alerts, popups,
sheets, forms, lists), layout on phone, headers, empty and error states.
Only write rules you can point to in the inputs.
```

## The workflow (waterfall)

Each stage ends with the user's OK. Going back to an earlier stage creates new versions;
nothing is overwritten.

| # | Stage | Who does what | Signed off by |
|---|---|---|---|
| 1 | Requirement | User uploads SRS / BRD, screenshots, notes; picks a kit. | "Continue" |
| 2 | Analysis | Model lists screens, fields, actions, and questions (today's plan step, `PLAN_SYSTEM`). | User answers questions, approves |
| 3 | Screen plan | Per screen, the model lists which kit widgets and patterns it will use, and any **new widgets** it needs (name, why, which tokens). Checked: every named widget exists in the kit or is listed as new. | User approves screen plan and each new widget (or rejects a new widget, which sends the model back to use kit widgets) |
| 4 | Build | Model writes the HTML per the approved screen plan, **one call and one file per screen**. Checker runs; failures go back to the model (≤2 retries). | — (goes straight to 5) |
| 5 | Check | Per screen: user sees the preview and the rule report. Can ask for changes to that screen (back to 4 for it, new version) or approve it. | User approves each screen's version (only if its report has no failures) |

Stage 4 prompt contents, in order: system rules (today's `SYSTEM`, made stricter), full
`tokens.json`, `rules.md`, `meta.json` of every kit widget (so it knows what exists), and the
`widget.html` of only the widgets and patterns named in the approved screen plan (to keep the
prompt short), plus the approved new-widget specs, the requirement and answers.

The model must mark the root element of every widget it places:
`data-nj-widget="NjButton"`, and for an approved new widget `data-nj-new="DateRangePicker"`.

## The checker

Runs on every HTML answer in stage 4, and on demand on any saved version. Pure code, no model.

| Check | Fails when |
|---|---|
| Colours | Any colour in CSS or inline style (hex, rgb/rgba, hsl, named colours other than `transparent`/`inherit`/`currentColor`) is not in `tokens.colors`. Alpha variants of a kit colour are allowed. |
| Font family | Any `font-family` not in `tokens.fonts` (generic fallbacks like `sans-serif` allowed at the end). |
| Font size / weight | Any `font-size` or `font-weight` not in `tokens.type`. |
| Spacing / radius | Any margin, padding, gap or border-radius not in `tokens.spacing` / `tokens.radius` → **warning**, not failure (builder's call: too strict otherwise; can be raised to failure per kit). |
| Widgets | A `data-nj-widget` name not in the kit, or a `data-nj-new` name not approved in stage 3. |
| SVG colours | Inline SVG `fill`, `stroke`, `stop-color` follow the same colour rule. |
| CSS variables | `var(--x)` is resolved to its declared value and checked like any other value. |
| Scripts | Small inline JS is allowed for tabs, dialogs and sheets, but any script that writes styles (`.style`, `setAttribute('style'`, `cssText`, `insertRule`) fails. Toggling classes is fine. |
| External assets | Any `http(s)://` in `src`, `href`, `@import`, `url()`. |
| Rules | `rules.md` rules are given to the model only; the checker does not test them (they are prose). Listed in the report as "not machine-checked". |

Report shape (stored with the version): `[{check, status: pass|fail|warn, detail, where}]`,
where `where` is a CSS selector or line number.

**Repair loop.** On failures, the Intermediate sends the model its own HTML plus the failure
list ("these values are not allowed; use only these tokens") and asks for a corrected
document. At most 2 retries. If it still fails, the version is saved with its report and
marked **"rules failed"**; the user sees exactly what failed and can ask for changes, but
cannot approve it.

## Decided by the lead

- **Only kit chats are strict** (17 Dec). The 5-stage workflow and the checker apply when a
  chat picks a kit. A chat without a kit works as today (quick mode, no checker, no stages).
  Old Styles and scanned projects without a kit stay in quick mode.
- **One HTML file per screen** (17 Dec). In a kit chat, each screen from the approved screen
  plan is built by its own model call, checked on its own, versioned on its own (A, B, C per
  screen) and approved on its own. A failing screen does not block the others. The chat is
  done when every screen has an approved version. Download gives all approved screens as a
  zip. Quick-mode chats keep one file per version as today.

## Our calls (made in writing this up; the lead can change them)

- **Sign-off:** only the chat owner approves stages and versions. Comment and view grantees
  comment as today. Kits follow Styles: owner edits, admins mark a kit **Official**.
- **Fonts:** after the check passes, the tool adds `@font-face` rules with the kit's fonts as
  inline data, so the stored HTML stays self-contained and the preview shows the real font.
- **After approval:** a new change request starts another build → check cycle and a new
  version; the approved one stays approved. The chat stays on its kit version; the owner can
  choose "move to latest kit", which re-runs the check on the current version.
- **Usage limits:** repair retries are recorded with their tokens, but a build with its
  retries counts as one request against the user's limit.

## Data and API (proposal, details to the builder)

- New `kits` (id, owner, name, visibility, is_official, latest_version) and `kit_versions`
  (kit_id, version, manifest_json, storage path, created_by, created_at). Bundle files on disk
  under `STORAGE_DIR/kits/<kit_id>/<version>/`, served only to people who can see the kit.
- `chats` gain `kit_id`, `kit_version`, and a `stage` (requirement · analysis · screen_plan ·
  build · check · approved).
- `revisions` gain `screen` (screen name from the plan, null in quick mode), `report_json`,
  `rules_ok` and `approved_at`; labels count per screen.
- Messages gain a `screen_plan_json` like today's `plan_json`.
- Routes: kits CRUD + import/export zip + "make kit from project scan"; `POST /api/screen-plan`,
  `POST /api/screen-plan/{id}/approve`; `POST /api/revisions/{id}/check`;
  `POST /api/revisions/{id}/approve`. Existing `plan-ui` and `generate-ui` keep their shapes;
  `generate-ui` gains the checker and retries.
- Both DB schemas (Postgres default, MySQL option) changed together, per the project rule.

## Constraints

- Self-hosted Qwen only, via the existing provider settings (`web/server/llm`). No outside calls.
- Prompt size: the full kit can be large. Only `meta.json` for all widgets plus `widget.html`
  for the widgets in the screen plan go in. Total prompt must stay under the provider's
  context setting; if it doesn't fit, the build step says so instead of cutting silently.
- No new heavy packages without approval; an HTML/CSS parser for the checker should be a
  small, common one (builder's choice).
- Never put client personal data in prompts (existing rule).

## Left to the builder

- Exact table columns, route names and zip import validation.
- Which HTML/CSS parser to use.
- How the screen-plan and check stages look in the existing chat UI, following its layout
  (chat on the left, preview and tabs on the right), with the rule report as a new tab.
- Kit editor UI: a form for tokens and widget meta, a text area for `rules.md` and
  `widget.html`, upload for screenshots. Simple first.
- A sample kit for the two demo screens (EVA Valuation Report, Insurance Desk Policy Report),
  so the workflow can be shown end to end.
