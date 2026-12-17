# The Intermediate (rules-only prototypes) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Kit bundles made from NJ's Flutter monorepo, and a strict waterfall workflow in which the self-hosted model builds one HTML screen at a time with only kit values, checked by code and repaired up to 2 times.

**Architecture:** A new server module `web/server/kits/` holds everything kit-related as plain functions with no Next imports (same pattern as the rest of `web/server`): types and layer resolution, the checker, the monorepo and screen scan, stage-0 drafting prompts, the stage-4 prompt builder, and storage. `web/server/studio/` gains the kit-chat workflow (screen plan, per-screen build, check, approve) next to the existing quick-mode `generate()`, which stays unchanged. Thin route handlers in `web/app/api/` call these modules.

**Tech Stack:** Next.js 16.5 App Router, TypeScript, Drizzle (Postgres default via PGlite, MySQL option), zod, jszip, Vitest. No new runtime dependencies.

**Spec:** `docs/superpowers/specs/2026-12-16-intermediate-design.md`

## Global Constraints

- Model: self-hosted Qwen through the existing provider settings (`web/server/llm`). No outside calls, no CDN fonts, images or scripts.
- Only chats that pick a kit use the stages and the checker. Chats without a kit run today's `generate()` unchanged.
- Kit chats: one HTML file per screen, own model call, own check, own versions (A, B, C per screen), own approval.
- Colours, font family, font size and font weight outside the resolved kit = **fail**. Spacing and radius outside the kit = **warn**.
- Repair loop: at most 2 retries per screen build. Still failing → saved with its report, `rules_ok = false`, cannot be approved.
- A build and its retries count as one request against the user's limit (retries recorded with kind `repair`, which is not in `COUNTED_KINDS`).
- Only the chat owner approves stages and screens. Kits follow Styles: owner edits, admins mark Official.
- Layer precedence: app over module over shared. A chat may only use its app's resolved kit.
- Kit versions are never edited in place; a chat records `kit_id` + `kit_version`.
- Both DB schemas (`schema/pg.ts`, `schema/mysql.ts`) change together; `schema-parity.test.ts` must pass. Run `npm run db:generate` for migrations.
- Never put client personal data in prompts.
- Code style: simple, commented, small functions (the lead is new to AI and reads the code).

## Review Focus

1. **A model answer with colours hidden in places the checker might skip** (`rgb()` inside a gradient, `fill` on SVG, a `var()` that points at a hex, `style.background =` in a script, uppercase vs lowercase hex, 3-digit hex). Expect each to be reported as a fail with a `where`. → Task 2 tests.
2. **A monorepo where two layers define the same widget or token name.** Expect the app layer's version to win and the report/editor to name the layer. → Task 1 tests.
3. **The prompt does not fit the provider's context.** Expect a clear 422 "The kit is too big for this model…" and no model call, never silent cutting. → Task 7 test.
4. **The model fails (502) or answers with no HTML in the middle of a screen build or repair.** Expect the screen's earlier versions untouched, the limit not consumed, and a message the user can act on. → Task 9 tests.
5. **A kit is deleted or gets a new version while chats use it.** Expect existing chats to keep building against the pinned version until the owner picks "move to latest", which re-checks. → Task 10 test.

---

## File structure

```
web/server/kits/
  types.ts         Tokens, WidgetMeta, KitManifest, ResolvedKit types + zod schemas
  resolve.ts       resolveKit(layers) – merge shared → module → app
  css.ts           tiny CSS/HTML value extractor used by the checker (no deps)
  checker.ts       checkHtml(html, kit, approvedNew) → Report
  monorepo.ts      findPackages(files) → package map with roles and path deps
  scan.ts          scanLayer(files) → draft tokens + widgets (extends projects/scan.ts logic)
  screens.ts       findScreens(files, widgetNames) → ScreenScan[]
  prompts.ts       K1–K4 prompt builders, SCREEN_PLAN_SYSTEM, KIT_BUILD_SYSTEM, repairPrompt
  prompt-build.ts  buildScreenPrompt(...) with context budget
  storage.ts       read/write bundle files on disk, zip import/export
  service.ts       kits CRUD, versions, official, draft (stage 0)
  fonts.ts         inlineFonts(html, kit) → html with @font-face data URLs
web/server/studio/
  kit-flow.ts      screenPlan, approveScreenPlan, buildScreen, checkRevision, approveRevision, moveToLatest
web/app/api/kits/...            thin routes
web/app/api/screen-plan/...     thin routes
web/app/api/revisions/[id]/check|approve
web/app/(studio)/kits/          kit list + editor pages
web/tests/kits-*.test.ts, web/tests/kit-flow.test.ts
web/samples/kits/nj-demo/        sample kit bundle (Task 12)
```

---

### Task 1: Kit types and layer resolution

**Files:**
- Create: `web/server/kits/types.ts`, `web/server/kits/resolve.ts`
- Test: `web/tests/kits-resolve.test.ts`

**Interfaces:**
- Produces:
  - `type Layer = "shared" | "module" | "app"`
  - `Tokens = { colors: {name, hex, use}[]; fonts: {family, weights: number[]}[]; type: {name, size, weight, line_height}[]; spacing: number[]; radius: number[]; shadows: {name, css}[]; borders: {name, css}[] }`
  - `WidgetMeta = { name; kind; when_to_use; options: Record<string,string[]>; required: string[]; layer: Layer; source: string; deviations?: string[] }`
  - `KitManifest = { id; name; version: number; layer: Layer; app?: string; module?: string; tokens: Tokens; widgets: WidgetMeta[]; rules: {id, text, from}[]; patterns: {name, description, widgets: string[], screenshot?: string}[]; fonts: {family, weight, file}[] }`
  - `ResolvedKit = KitManifest-like with `layers: {id, version, layer}[]` and each token/widget tagged with `from: Layer``
  - `TokensSchema`, `KitManifestSchema` (zod) for import validation
  - `resolveKit(layers: KitManifest[]): ResolvedKit`

- [ ] **Step 1: Write failing tests** in `kits-resolve.test.ts`:
  - `resolveKit([shared, insuranceModule, appA])` where shared and appA both define colour `primary` (#0B4EA2 / #123456) → resolved `primary.hex === "#123456"`, `from === "app"`.
  - widget `NjCard` in shared and module → resolved widget `layer === "module"`.
  - spacing arrays are unioned and sorted: `[4,8]` + `[8,16]` → `[4,8,16]`.
  - order of input does not matter (pass app first) → same result.
  - `KitManifestSchema.safeParse` rejects a colour hex `"blue"` and accepts `"#0B4EA2"` (hex is upper-cased on parse).
- [ ] **Step 2:** Run `npx vitest run tests/kits-resolve.test.ts` → FAIL (module not found).
- [ ] **Step 3:** Implement `types.ts` and `resolveKit` (sort layers shared → module → app, then merge by name, later wins; numbers unioned).
- [ ] **Step 4:** Run the test → PASS.
- [ ] **Step 5:** Commit `kits: types and layer resolution`.

### Task 2: The checker

**Files:**
- Create: `web/server/kits/css.ts`, `web/server/kits/checker.ts`
- Test: `web/tests/kits-checker.test.ts`

**Interfaces:**
- Consumes: `ResolvedKit` (Task 1)
- Produces:
  - `type Check = { check: "colours"|"font-family"|"font-size"|"font-weight"|"spacing"|"radius"|"widgets"|"external"|"scripts"|"rules"; status: "pass"|"fail"|"warn"; detail: string; where: string }`
  - `type Report = Check[]`
  - `checkHtml(html: string, kit: ResolvedKit, approvedNew: string[]): Report`
  - `reportOk(report: Report): boolean` (true when no `fail`)
  - `css.ts`: `declarations(html: string): {prop, value, where}[]` — from `<style>` blocks, `style=""` attributes and SVG presentation attributes (`fill`, `stroke`, `stop-color`), with `var(--x)` resolved from declared custom properties.

- [ ] **Step 1: Write failing tests**, kit with colours `#0B4EA2`, `#FFFFFF`, font `Inter` 400/600, type sizes 12/14/16, spacing [4,8,16], radius [8]:
  - clean HTML using only those → every check `pass` except `rules` which is `pass` with detail "not machine-checked".
  - `color:#ff0000` → colours `fail`, `detail` contains `#FF0000`, `where` names the selector.
  - `#fff` (3-digit) → pass (expands to `#FFFFFF`); `rgba(11,78,162,.5)` → pass (alpha of kit colour); `linear-gradient(#0B4EA2, rgb(1,2,3))` → fail on `rgb(1,2,3)`.
  - `<svg><path fill="#00ff00"/></svg>` → colours fail.
  - `:root{--x:#00ff00} p{color:var(--x)}` → colours fail.
  - `transparent`, `inherit`, `currentColor` → pass; `color:red` → fail.
  - `font-family: Roboto, sans-serif` → fail; `Inter, sans-serif` → pass.
  - `font-size:15px` → fail; `font-weight:700` → fail.
  - `padding:10px` → spacing `warn`; `border-radius:12px` → radius `warn`.
  - `data-nj-widget="NjUnknown"` → widgets fail; `data-nj-new="DateRange"` with `approvedNew=[]` → fail, with `["DateRange"]` → pass.
  - `<img src="https://x.com/a.png">` and `@import url(http://…)` → external fail.
  - `<script>el.style.background='#000'</script>` → scripts fail; `el.classList.toggle('open')` → pass.
  - `reportOk` false when any fail, true with only warns.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement. Regex-based extraction is fine (we only read our own model's output); keep each check a small function. Colours parsed: hex 3/4/6/8, `rgb[a]()`, `hsl[a]()` (convert to hex), CSS named colours (keep a list of the 148 names).
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `kits: rule checker`.

### Task 3: Database tables

**Files:**
- Modify: `web/server/db/schema/pg.ts`, `web/server/db/schema/mysql.ts`, `web/server/db/schema/index.ts`
- Create: migrations via `npm run db:generate`
- Test: `web/tests/schema-parity.test.ts` (existing, must pass)

**Interfaces:**
- Produces tables:
  - `kits`: id, owner_id→users, name(120), description, layer(10), app(80), module(80), parent_ids json (ids of layers this one builds on, for an app kit), visibility (private|everyone), is_official bool, latest_version int, created_at, updated_at, deleted_at
  - `kit_versions`: id, kit_id→kits, version int, manifest_json json, storage_path(500), created_by→users, created_at; unique (kit_id, version)
  - `chats`: + `kit_id`(36, nullable) → kits, `kit_version` int nullable, `stage` varchar(20) default `""` (values: requirement · analysis · screen_plan · build · check · approved; `""` = quick mode)
  - `revisions`: + `screen` varchar(120) nullable, `report_json` json nullable, `rules_ok` bool default true, `approved_at` timestamp nullable
  - `messages`: + `screen_plan_json` json nullable
- Exports `kits`, `kitVersions` from `schema/index.ts`.

- [ ] **Step 1:** Add the columns and tables to both schema files.
- [ ] **Step 2:** Run `npm run db:generate`; check both migration files were written.
- [ ] **Step 3:** Run `npx vitest run tests/schema-parity.test.ts` → PASS; run `npm test` → existing tests still pass.
- [ ] **Step 4:** Commit `db: kits, kit versions, kit-chat columns`.

### Task 4: Kit storage, import/export and CRUD

**Files:**
- Create: `web/server/kits/storage.ts`, `web/server/kits/service.ts`
- Create routes: `web/app/api/kits/route.ts` (GET list, POST create), `web/app/api/kits/[kitId]/route.ts` (GET, PATCH, DELETE), `web/app/api/kits/[kitId]/versions/route.ts` (POST new version from manifest), `web/app/api/kits/import/route.ts` (POST zip), `web/app/api/kits/[kitId]/export/route.ts` (GET zip), `web/app/api/admin/kits/[kitId]/official/route.ts` (PUT)
- Test: `web/tests/kits-service.test.ts`

**Interfaces:**
- Consumes: `KitManifestSchema` (Task 1), tables (Task 3)
- Produces:
  - `storage.writeVersion(settings, kitId, version, files: Record<string, Buffer|string>): string` (returns folder `STORAGE_DIR/kits/<kitId>/<version>/`)
  - `storage.readFile(settings, kitVersion, relPath): Buffer` (rejects `..`)
  - `service.list(ctx, user)`, `service.get(ctx, user, id)`, `service.create(ctx, user, body)`, `service.newVersion(ctx, user, id, manifest, files)`, `service.importZip(ctx, user, zip: Buffer)`, `service.exportZip(ctx, user, id, version?) → Buffer`, `service.remove(ctx, user, id)`, `service.setOfficial(ctx, admin, id, official)`
  - `service.resolvedFor(ctx, kitId, version): Promise<ResolvedKit>` (loads the kit version and, for an app kit, the latest version of each `parent_ids` kit **as of** the pinned version's `created_at`, then `resolveKit`)
  - Zip layout = the spec's bundle layout; `kit.json` + `tokens.json` required.

- [ ] **Step 1: Write failing tests**:
  - import a zip with `kit.json`, `tokens.json`, `widgets/NjButton/{meta.json,widget.html}` → 200, `latest_version 1`, export returns a zip with the same files.
  - zip missing `tokens.json` → 422 "tokens.json is missing"; zip with `../x` path → 422.
  - `newVersion` → version 2; version 1 files unchanged on disk.
  - private kit invisible to another user (404); `everyone` visible; admin `official` only on `everyone` (422 otherwise); audit rows `kit.publish`, `kit.delete`, `kit.official`.
  - `resolvedFor` on an app kit with a shared parent returns merged tokens.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement, following `collab/styles.ts` for visibility, official and audit.
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `kits: storage, zip import/export, CRUD`.

### Task 5: Monorepo and screen scan

**Files:**
- Create: `web/server/kits/monorepo.ts`, `web/server/kits/scan.ts`, `web/server/kits/screens.ts`
- Test: `web/tests/kits-scan.test.ts`

**Interfaces:**
- Produces:
  - `findPackages(files: ScannedFile[]): Package[]` with `Package = { name; root; role: Layer; deps: string[]; files: ScannedFile[] }`. Role guess: has `lib/main.dart` → `app`; folder under `modules/` or `features/` → `module`; depended on by every app → `shared`; otherwise `module`. User can change roles (Task 6).
  - `scanLayer(files: ScannedFile[]): { tokens: Tokens; widgets: WidgetMeta[]; widgetSources: Record<string,string> }` — reuses `projects/scan.ts` regexes and adds `fontWeight: FontWeight.w600` → 600, `TextStyle(...)` groups → `type` entries with real weight and height, `BoxShadow(...)` → shadows css.
  - `findScreens(files, widgetNames: string[]): ScreenScan[]` with `ScreenScan = { name; file; package; widgets: string[] /* kit widgets in source order */; offKit: string[] /* raw Color(0x…) / TextStyle lines */ }`. A screen = public class whose name ends in `Screen` or `Page`, or a class passed to a route (`GoRoute(builder: … => X(`, `MaterialPageRoute(builder: … => X(`).

- [ ] **Step 1: Write failing tests** with an in-memory monorepo (apps/app_a, apps/app_b, packages/core_ui, modules/insurance) of small Dart strings:
  - `findPackages` → 4 packages; `core_ui` role `shared`; `insurance` role `module`; `app_a.deps` contains `core_ui`, `insurance`.
  - `scanLayer` reads `fontWeight: FontWeight.w600` → a type entry with weight 600; `TextStyle(fontSize: 14, fontWeight: FontWeight.w500, height: 1.4)` → `{size:14, weight:500, line_height:20}`; `BoxShadow(color: Color(0x1A000000), blurRadius: 8, offset: Offset(0,2))` → css `0px 2px 8px rgba(0,0,0,0.1)`.
  - `findScreens` lists `PolicyListScreen` with widgets `["NjAppBar","NjSearchBar","NjPolicyCard","NjPrimaryButton"]` in order, and `offKit` includes the line with a raw `Color(0xFFFF0000)`.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS; `tests/studio.test.ts` (project scan) still passes.
- [ ] **Step 5:** Commit `kits: monorepo, layer and screen scan`.

### Task 6: Stage 0 — draft kits from code (K1–K4)

**Files:**
- Create: `web/server/kits/prompts.ts` (K1–K4 builders), extend `web/server/kits/service.ts` with `draft`
- Create routes: `web/app/api/kits/draft/route.ts` (POST: files + optional screenshots/fonts + role overrides), `web/app/api/kits/draft/[draftId]/route.ts` (GET status/result), `web/app/api/kits/draft/[draftId]/publish/route.ts` (POST reviewed manifests)
- Test: `web/tests/kits-draft.test.ts`

**Interfaces:**
- Consumes: Task 5 scanners, Task 2 `checkHtml`, Task 4 `newVersion`, `ctx.llm`
- Produces:
  - `prompts.k1Tokens(draft: Tokens, files: ScannedFile[]): ChatMessage[]`, `k2Widget(tokens, name, source): ChatMessage[]`, `k3Rules(tokens, widgets, patternGroups, screenshots): ChatMessage[]`, `k4Screen(widgetNames, screen: ScreenScan, source): ChatMessage[]` — texts exactly as in the spec's "Stage 0" section.
  - `groupPatterns(screens: {structure: string[]}[]): {key: string; widgets: string[]; screens: string[]; count: number}[]` (same widget sequence ignoring repeats = same group; sorted by count).
  - `service.draft(ctx, user, body) → { draft_id }`; runs per package: scan → K1 → K2 per widget (each `widget.html` checked with a tokens-only `ResolvedKit`; on fail, `repairPrompt` up to 2 retries; still failing → kept with `deviations` and report) → K4 per screen → `groupPatterns` → K3 per app. Saves progress in a `drafts` folder (`STORAGE_DIR/kit-drafts/<id>/state.json`) so the GET can show "12 of 40 widgets done". Runs in the background in-process (same as `jobs`), one draft at a time per user.
  - `service.publishDraft(ctx, user, draftId, reviewed: KitManifest[])` → one kit per layer, `parent_ids` set from package deps, version 1.
  - All stage-0 model calls recorded with kind `kit-draft` (not counted against the limit; admins see it in usage).

- [ ] **Step 1: Write failing tests** with `fakeLlm` answering K1 JSON, K2 json+html, K4 JSON, K3 JSON in turn:
  - draft of the test monorepo ends `status: "ready"` with 3 layer manifests (shared, module, app) and each widget has `widget.html`.
  - a K2 answer using `#FF0000` → one repair call is made (assert `llm.calls` length and that the repair prompt lists `#FF0000`); a still-bad answer after 2 repairs → widget kept with `report` containing a fail.
  - `groupPatterns` groups two screens with `[AppBar, SearchBar, Card, Card]` and `[AppBar, SearchBar, Card]` into one group, count 2.
  - publish creates kits with app `parent_ids` = [shared id, module id]; draft from another user → 404.
  - model failure mid-draft → `status: "failed"`, `error` set, already-finished widgets kept.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `kits: stage 0 drafting from code`.

### Task 7: Stage-4 prompt builder with context budget

**Files:**
- Create: `web/server/kits/prompt-build.ts`; add `KIT_BUILD_SYSTEM`, `SCREEN_PLAN_SYSTEM`, `repairPrompt` to `web/server/kits/prompts.ts`
- Test: `web/tests/kits-prompt.test.ts`

**Interfaces:**
- Consumes: `ResolvedKit`, `storage.readFile`
- Produces:
  - `buildScreenPrompt(args: { kit: ResolvedKit; readWidgetHtml: (name) => string; screen: ScreenPlanItem; newWidgets: NewWidget[]; requirement: string; answers: string; previousHtml?: string; change?: string; contextTokens: number }): ChatMessage[]` — order: `KIT_BUILD_SYSTEM`, tokens JSON, rules, all widget metas (name, kind, when_to_use, options), `widget.html` only for `screen.widgets` + matching patterns, approved new-widget specs, requirement + answers, previous HTML + change request when present.
  - `estimateTokens(text) = Math.ceil(text.length / 3.5)`; throws `HttpError(422, "The kit is too big for this model's context (about N tokens, limit M). Use fewer widgets on this screen or a model with a bigger context.")` when over 85% of `contextTokens` (provider `settings_json.context_tokens`, default 32000).
  - `repairPrompt(html: string, report: Report, kit: ResolvedKit): ChatMessage` — lists every fail with `where`, then the allowed colours, fonts, sizes, weights; asks for the full corrected document.
  - `KIT_BUILD_SYSTEM` = today's `SYSTEM` rules plus: use only the given tokens; mark each widget root with `data-nj-widget="<Name>"` and each approved new widget with `data-nj-new="<Name>"`; no script may change styles, only toggle classes; build only the one screen named.

- [ ] **Step 1: Write failing tests**: prompt contains the `widget.html` of `NjButton` (in the screen plan) and not of `NjChart` (not in it); contains every widget's name; over-budget kit → 422 with the exact message start; `repairPrompt` text contains each failing value and its `where`.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `kits: build prompt with context budget`.

### Task 8: Kit chats and the screen-plan stage

**Files:**
- Modify: `web/server/studio/chats.ts` (accept `kit_id`, set `kit_version` = latest, `stage = "requirement"`), `web/server/studio/schemas.ts`, `web/server/studio/json.ts` (chat JSON gains `kit_id`, `kit_version`, `kit_name`, `stage`, `kit_latest`)
- Modify: `web/server/studio/generate.ts` `plan()` — for a kit chat, require stage `requirement`, then set stage `analysis`; append the app name and the kit's rule list to the plan request.
- Create: `web/server/studio/kit-flow.ts` with `screenPlan`, `approveScreenPlan`
- Create routes: `web/app/api/screen-plan/route.ts` (POST), `web/app/api/screen-plan/[messageId]/approve/route.ts` (POST)
- Test: `web/tests/kit-flow.test.ts`

**Interfaces:**
- Consumes: Task 4 `resolvedFor`, Task 7 `SCREEN_PLAN_SYSTEM`
- Produces:
  - `ScreenPlanItem = { name: string; purpose: string; widgets: string[]; patterns: string[]; new_widgets: string[] }`
  - `NewWidget = { name; why; kind; tokens_used: string[]; status: "waiting"|"approved"|"rejected" }`
  - `ScreenPlan = { screens: ScreenPlanItem[]; new_widgets: NewWidget[]; status: "waiting"|"approved"; problems: string[] }`
  - `screenPlan(ctx, user, { chat_id, plan_message_id })` — needs stage `analysis` and an approved analysis plan; asks the model (JSON, temperature "questions"); code then checks every `widgets[]` name exists in the resolved kit, otherwise moves it to `new_widgets` and adds a `problems` line; saves message with `screen_plan_json`; stage → `screen_plan`.
  - `approveScreenPlan(ctx, user, messageId, { new_widgets: {name, approved: boolean}[] })` — a rejected new widget triggers one more `screenPlan` call with "do not use <name>, use kit widgets" and returns that new plan (status waiting); all approved → status `approved`, stage → `build`.
  - Quick-mode chats (`kit_id` null) calling these routes → 409 "This chat has no kit."

- [ ] **Step 1: Write failing tests**: create kit chat → `stage: "requirement"`, `kit_version: 1`; plan → `analysis`; screen-plan before plan approval → 409; model lists `NjChart` not in kit → returned under `new_widgets` with a `problems` line; reject it → second model call's prompt contains "do not use NjChart"; approve all → stage `build`; a comment grantee calling approve → 404; quick chat → 409.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS; `tests/plan.test.ts` and `tests/studio.test.ts` still pass.
- [ ] **Step 5:** Commit `studio: kit chats and screen plan stage`.

### Task 9: Per-screen build with checker and repair loop

**Files:**
- Create: `web/server/kits/fonts.ts`
- Modify: `web/server/studio/kit-flow.ts` (add `buildScreen`), `web/server/studio/json.ts` (`revisionJson` gains `screen`, `report`, `rules_ok`, `approved`)
- Create route: `web/app/api/chats/[chatId]/screens/build/route.ts` (POST `{ screen, change? }`)
- Test: extend `web/tests/kit-flow.test.ts`

**Interfaces:**
- Consumes: Tasks 2, 7, 8; `htmlFiles.save`; `limits.check/record`
- Produces:
  - `buildScreen(ctx, user, { chat_id, screen: string, change?: string }) → { reply, revision }` — needs stage `build` or `check` and the screen in the approved plan. Calls model (temperature "html"), `extractHtml`, `checkHtml`; on fail sends `repairPrompt` up to 2 times; picks the last answer. If `reportOk` → `inlineFonts`. Saves revision with `screen`, per-screen label (A, B… counted per `chat_id`+`screen`), `report_json`, `rules_ok`. Stage → `check`.
  - First call recorded kind `generate` (counted); retries kind `repair` (not counted). `limits.check` once before the first call.
  - `inlineFonts(html: string, kit: ResolvedKit, readFont: (file) => Buffer): string` — adds `@font-face` with `data:font/woff2;base64,…` for each kit font family used in the HTML.

- [ ] **Step 1: Write failing tests**:
  - clean first answer → 1 model call, revision `screen: "Policy list"`, label `A`, `rules_ok: true`, font-face present in stored HTML.
  - bad, bad, good answers → 3 calls, `rules_ok: true`; usage events: 1 `generate`, 2 `repair`; `limits.usageFor` counts 1.
  - bad ×3 → `rules_ok: false`, report has fails, reply says which rules failed.
  - second screen build gets label `A` for its own screen; rebuilding the first gives `B`, first `A` unchanged.
  - model throws on a repair → 502, no revision saved, no counted usage, earlier revisions untouched.
  - answer with no HTML → no revision, message error "no html", usage not counted as success.
  - screen not in the approved plan → 422.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `studio: per-screen build with rule check and repair`.

### Task 10: Check, approve, move to latest kit, download

**Files:**
- Modify: `web/server/studio/kit-flow.ts` (add `checkRevision`, `approveRevision`, `moveToLatest`)
- Create routes: `web/app/api/revisions/[revisionId]/check/route.ts` (POST), `web/app/api/revisions/[revisionId]/approve/route.ts` (POST), `web/app/api/chats/[chatId]/kit/latest/route.ts` (POST)
- Modify: `web/server/files/...` chat zip download so kit chats zip only approved screens as `<screen>.html`.
- Test: extend `web/tests/kit-flow.test.ts`

**Interfaces:**
- Produces:
  - `checkRevision(ctx, user, revisionId) → { report, rules_ok }` — re-runs the checker against the chat's pinned kit; readable by anyone who can view the chat; updates the row only for the owner.
  - `approveRevision(ctx, user, revisionId)` — owner only; 422 "This screen failed the rules and can't be approved." when `rules_ok` false; sets `approved_at`, clears `approved_at` on that screen's other revisions; when every plan screen has an approved revision, stage → `approved`. A later `buildScreen` on an approved chat moves stage back to `check` and keeps old approvals.
  - `moveToLatest(ctx, user, chatId)` — sets `kit_version` to the kit's latest, re-checks the latest revision of each screen, returns reports.
  - Deleted kit: pinned chats keep building (versions are kept); kit pickers hide it.

- [ ] **Step 1: Write failing tests**: approve passing revision → `approved: true`; approve failing → 422; approve by comment grantee → 404; all screens approved → stage `approved`; new kit version 2 with colour removed → chat still builds on v1; `moveToLatest` → `kit_version 2` and report shows the fail; deleted kit → existing chat builds, `GET /api/kits` no longer lists it; chat zip holds only approved screens.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `studio: check, approve, move to latest kit`.

### Task 11: UI

**Files:**
- Create: `web/app/(studio)/kits/page.tsx` (list: Official first, layer badge, app/module, versions, Use · Edit · Export · Delete · Mark official), `web/app/(studio)/kits/new/page.tsx` (stage 0: pick monorepo folder, package map with role dropdowns, progress, review), `web/app/(studio)/kits/[kitId]/page.tsx` (editor: tokens form, widget list with HTML preview next to its screenshot and report, rules textarea, patterns; Save = new version)
- Modify: new-chat reference picker (lists kits by app, beside Styles/projects); chat page: stage strip (Requirement · Analysis · Screen plan · Build · Check), screen plan card (screens with widget chips, new widgets with Approve/Reject), screens list in the right pane with per-screen versions, **Rules** tab showing the report (fail red, warn amber, `where`), Approve button disabled when failing; "Move to latest kit" banner when `kit_latest > kit_version`; rail item **Kits**.
- Test: `web/e2e/kit-flow.spec.ts` (Playwright, demo/fake model)

**Interfaces:**
- Consumes: routes from Tasks 4, 6, 8, 9, 10. Follow existing page patterns in `app/(studio)/styles` and `app/(studio)/chat` (same components and tokens).

- [ ] **Step 1:** Write the Playwright test: import the sample kit zip (Task 12) → start kit chat → plan → approve → screen plan → approve → build screen → Rules tab shows all pass → Approve → stage strip shows done; a failing screen shows a disabled Approve with the failure list.
- [ ] **Step 2:** Run `npm run e2e -- --trace off kit-flow` → FAIL.
- [ ] **Step 3:** Build the pages, each state handled (loading, empty, error, long lists), keyboard reachable, phone width.
- [ ] **Step 4:** Run e2e → PASS; `npm run typecheck && npm run lint` clean.
- [ ] **Step 5:** Commit `ui: kits pages and kit-chat workflow`.

### Task 12: Sample kit and docs

**Files:**
- Create: `web/samples/kits/nj-demo/` (shared + one app layer: ~8 widgets incl. NjAppBar, NjPrimaryButton, NjCard, NjAlertBox, NjConfirmDialog, NjBottomSheet, NjChip, NjTextField; 10 rules; 2 patterns for the two demo screens: EVA Valuation Report, Insurance Desk Policy Report) and a script `npm run sample:kit` that zips it to `web/samples/kits/nj-demo.zip`
- Modify: `docs/workflows.md` (how to make a kit from the monorepo, review it, run a kit chat), `docs/architecture.md` (the `kits` module)
- Test: `web/tests/kits-sample.test.ts`

- [ ] **Step 1:** Test: the sample zip imports cleanly, and every `widget.html` passes `checkHtml` against the sample kit.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Write the sample and docs. **Step 4:** Run → PASS; full `npm test` passes.
- [ ] **Step 5:** Commit `kits: sample NJ demo kit and docs`.
