# 2. Architecture: frontend, backend, API and database

How NJ Canvas AI Studio is built, and where each piece of code lives. Read [setup.md](setup.md) first if you
haven't run the app yet. For what happens inside each request, step by step with SQL, see [workflows.md](workflows.md).

## 2.1 What the system does, in one paragraph

A designer describes a screen in words, a document (PDF, Word, Excel, PowerPoint) or a screenshot. The studio asks the
company's self-hosted model (Qwen on vLLM) for a **plan** with questions. The designer answers and approves it, and the
model then returns **one self-contained HTML file**: a clickable prototype. Each change request makes a new
**revision** (A, B, C…). Screens can follow a **reference project** (colours, type and widgets read from a Flutter app)
or a **shared style**. Chats can be shared for viewing or commenting, and copied. Admins approve accounts, set usage
limits, choose model servers and see an audit log.

```
 Browser (React pages)                     Same Node.js process                         Outside
┌──────────────────────┐  fetch /api/*  ┌──────────────────────────────────┐        ┌───────────────────┐
│ app/(studio)/*  pages│ ─────────────▶ │ app/api/**/route.ts  (thin)      │        │ Model server      │
│ components/*         │  httpOnly      │        │ route() → getApp()     │  HTTP  │ (vLLM / Ollama,   │
│ lib/api/client.ts    │  cookies       │        ▼                         │ ─────▶ │ OpenAI-compatible)│
│                      │ ◀───────────── │ server/<module>/*.ts  (logic)    │        └───────────────────┘
│ <iframe sandbox> ◀───┼── /api/revisions/{id}/html (CSP sandbox)          │        ┌───────────────────┐
└──────────────────────┘                │        │ Drizzle ORM             │ SMTP   │ Mail server       │
                                        │        ▼                         │ ─────▶ │ (optional)        │
                                        │ PostgreSQL (PGlite or server)    │        └───────────────────┘
                                        │   or MySQL 8                     │
                                        │ STORAGE_DIR: html/, uploads/     │
                                        └──────────────────────────────────┘
```

## 2.2 Technology, and why

| Layer | Choice | Why |
|---|---|---|
| Framework | **Next.js 16.5** (App Router, `output: 'standalone'`) | One project and one Node process for pages and API, as Vasudev asked: no separate backend to deploy. Standalone output is a small self-contained server for Docker or a VM. |
| UI | **React 19.3**, **TypeScript** (strict) | Typed end to end; the same types describe API responses (`lib/api/types.ts`). |
| Styling | **Tailwind CSS 4** with design tokens in `app/globals.css` | Colours and fonts in one place (ported from the Flutter theme); dark and light themes by `data-theme` or the system setting. |
| UI components | **Our own** (`components/ui/*`), no UI library | Few needs (buttons, dialogs, fields, icons); fewer dependencies to keep up to date. Dialogs use the native `<dialog>`. |
| Database access | **Drizzle ORM** | Typed SQL that stays close to the real SQL; one code base for PostgreSQL and MySQL; plain SQL migrations. |
| Database | **PostgreSQL** by default (embedded **PGlite** when no server), **MySQL 8** as an option | PGlite needs no install for development and tests; a real server for production. |
| Validation | **zod 4** | Every request body, query string and setting is checked; errors become readable 422s. |
| Passwords | **Argon2id** (`@node-rs/argon2`) | Same parameters as the old Python backend, so old hashes would still verify. |
| Tokens | **JWT HS256** (`jose`) + opaque refresh tokens | Short access token (15 min), rotating refresh token (7 days) stored as a SHA-256 hash. |
| Documents | **JSZip** + `node:zlib` | Reads .docx, .xlsx, .pptx, .odt and PDFs on the server without native tools. |
| Mail | **nodemailer** | Outbox table plus a background job; works without SMTP (mail waits). |
| Tests | **Vitest** (108 tests), **Playwright** (browser) | Fast API tests that call the route handlers directly on a fresh database. |

## 2.3 Folder layout (`web/`)

```
web/
├── app/                      Next.js routes
│   ├── layout.tsx            <html>, fonts, theme script (applies the saved theme before paint)
│   ├── globals.css           design tokens (colours, fonts) and base styles
│   ├── login/                sign-in page (public)
│   ├── (studio)/             every signed-in page; layout.tsx wraps them in the studio shell
│   │   ├── page.tsx          home: describe a screen
│   │   ├── chat/[id]/        the workspace: preview + chat
│   │   ├── history/  projects/  projects/[id]/  styles/  shared/  shared/[id]/
│   │   ├── settings/  settings/password/  prototypes/ (placeholder)
│   │   └── admin/            admin panel (its own layout with section links)
│   └── api/**/route.ts       the HTTP API: 59 route files, thin adapters over server/
├── components/               React components, one folder per area
│   ├── ui/                   Button, IconButton, Icon, Dialog, Confirm, Field, Input, Select, Toggle, ErrorNote…
│   ├── studio/               shell (rail, sidebar, phone tabs, drawer), StudioDataProvider, pickers
│   ├── home/  workspace/  projects/  settings/  collab/  admin/
├── lib/                      browser helpers: api client, useResource, useStored, file reading
├── server/                   the backend: plain TypeScript, no Next.js imports
├── proxy.ts                  sends signed-out page visits to /login (Next 16's name for middleware)
├── instrumentation.ts        starts the background jobs when the server starts
├── tests/                    Vitest API and unit tests
└── e2e/                      Playwright browser tests
```

The rule that keeps it modular: **`server/` never imports from Next.js.** It works on standard `Request`/`Response`
objects and a context object, so any module can later move behind a separate API service (for a mobile app) unchanged.

## 2.4 Frontend

### Pages

| URL | File → component | What it shows |
|---|---|---|
| `/login` | `app/login/login-form.tsx` | Email + password. Sends `set_cookie: true`, then goes to `?next=` or home. |
| `/` | `components/home/home.tsx` | "What screen do you need?": prompt, SRS document or screenshot tabs, 8 examples, recent chats and projects, project or style picker, model picker. Creates a chat, hands the first request to the chat page (`lib/pending.ts`). |
| `/chat/[id]` | `components/workspace/workspace.tsx` | Preview (device sizes, revision picker, open, download, zip, **Share**) and the right panel: **Chat** (plan card, approve, change requests, attachments), **Comments**, **Code**. On phones the three are tabs. A **kit chat** also shows the stage strip, the kit version (with **Move to vN** when a newer version is out), the screen plan card, and a **Screens** tab (build each screen, its versions, the kit check, **Approve this screen**); see `components/workspace/kit-flow.tsx`. |
| `/history` | `components/studio/history.tsx` | All chats with search |
| `/projects`, `/projects/[id]` | `components/projects/*` | Import a Flutter project folder; see its colours, type, spacing, widgets; toggle widget reuse; delete |
| `/styles` | `components/collab/styles.tsx` | Shared styles: use, publish from a project, delete own; admins mark official |
| `/kits` | `components/kits/kits.tsx` | Design kits: use for new chats, import a kit zip, edit, export, delete own; admins mark official (only kits shared with everyone) |
| `/kits/new` | `components/kits/kit-new.tsx` | Stage 0: pick the Flutter monorepo folder, the model drafts one kit per package; check roles and publish. `?draft=<id>` keeps the page on a running draft |
| `/kits/[kitId]` | `components/kits/kit-editor.tsx` | One kit: colours, type, widgets (HTML twin beside the app screenshot), patterns, rules and tokens. Saving makes a new version |
| `/shared`, `/shared/[id]` | `components/collab/shared.tsx` | Chats shared with me; read-only preview, comments, **Make a copy** |
| `/settings` | `components/settings/settings.tsx` | Account, usage meters, theme, AI model servers (admins edit) |
| `/settings/password` | `components/studio/change-password.tsx` | Change password (forced when `must_change_password`) |
| `/admin/*` | `components/admin/*` | Overview, users, person page, plans, prompts, designs, projects, audit log, settings. Non-admins see a stop page; the API checks again. |

### How a page gets its data

- **`lib/api/client.ts → api(path, init)`** calls `/api` + path with `credentials: "include"`, adds `X-NJ-CSRF: 1` to
  non-GET calls, and on a **401 refreshes the session once** (`POST /api/auth/refresh`, one shared promise for parallel
  calls) and retries. Errors become `ApiError` with the server's `detail` text; `errorMessage(e)` gives readable text.
- **`lib/use-resource.ts → useResource<T>(path)`** is the GET hook: `{ data, error, status, loading, reload, set }`.
  It aborts a stale request when the path changes, keeps old data on screen while reloading, and `set` updates the
  data after a write without another fetch.
- **`components/studio/studio-data.tsx → StudioDataProvider`** loads what every page shares: `/me`, `/chats`,
  `/projects`, `/llm/providers`, `/styles`, plus the active project or style (saved in `localStorage` through
  `lib/stored.ts → useStored`). A 401 from `/me` sends the user to `/login?next=…`.
- **`lib/files.ts`** reads picked files: images become data URLs, text files are read in the browser, and PDF, Word,
  Excel and PowerPoint files go to `POST /api/files/read` for their text.

### Shell and layout

`components/studio/shell.tsx`: a title bar, a left **activity rail** (Chats, Projects, Prototypes, History, Styles,
Shared, Admin, Settings), the **sidebar** with chats and reference projects on the chat pages, and on phones
(<700 px) **bottom tabs** plus a drawer. Breakpoints: phone <700, tablet 700–1100, desktop ≥1100; the workspace splits
into two panes from 900 px.

### Rules the UI follows

- Every list and form has loading, empty and error states (`Skeleton`, `ErrorNote` with Retry).
- Keyboard first: real `<button>`/`<a>`, visible focus rings, native `<dialog>` for modals, labelled icon buttons.
- The generated screen is shown in `<iframe sandbox="allow-scripts allow-forms allow-popups allow-modals">` without
  `allow-same-origin`, and the server also sends a CSP sandbox header, so generated code can never reach the app's
  cookies or API.
- React Compiler lint rules are on: no `setState` straight inside effects; derive state during render instead.

## 2.5 Backend (`server/`)

Every server function takes a **context** first (`server/context.ts → Ctx`): `{ db, settings, now(), llm, llmProbe }`.
`server/app.ts → getApp()` builds one context per process (opens and migrates the database, runs the seed); tests
build their own with `createCtx` and a fake model.

| Module | Main functions | Responsibility |
|---|---|---|
| `config.ts` | `loadSettings` | Reads and checks environment settings |
| `http/index.ts` | `authenticate`, `authenticateAdmin`, `accessTokenOf`, `sessionCookies`, `readJson`, `readQuery`, `json`, `errorResponse`, `htmlView`, `download` | The HTTP edge: tokens from Bearer header or cookie, CSRF check, cookie writing, JSON and error format `{ detail }` |
| `http/route.ts` | `route(fn)` | Wraps every route handler: gets the context, passes params, turns thrown errors into JSON |
| `auth/` | `login`, `refresh`, `logout`, `currentUser`, `changePassword`, `signup`; `hashPassword`, `verifyPassword`, `checkPasswordRule`, `tempPassword`; `accessToken`, `decodeAccess` | Accounts, lockout (5 wrong passwords → 15 min), tokens, password rule (10+ chars with a letter, number and symbol) |
| `users/json.ts` | `userJson`, `iso` | The user as the API returns it |
| `limits/` | `usageFor`, `check`, `record`, `topups`, `resetToday`, `maxUploadBytes`, `starts`, `monthKey` | Monthly and daily generation limits in the studio's time zone |
| `llm/client.ts` | `makeComplete`, `makeProbe`, `makeContext`, `requestBody`, `stripThinking` | Calls `POST {base_url}/chat/completions` (OpenAI format), always streamed; idle time limit; Qwen thinking switch and recommended sampling per task; structured outputs (JSON Schema) with a fallback; reads the context window from `/models` |
| `llm/prompts.ts` | `SYSTEM`, `PLAN_SYSTEM`, `SRS_SYSTEM`, `systemPrompt`, `planText`, `cleanPlan`, `extractHtml`, `extractJson` | Prompt text and answer parsing |
| `llm/providers.ts` | `getProvider`, `list`, `create`, `edit`, `remove`, `setActive`, `test` | Model servers; per-user allowed models |
| `llm/secrets.ts` | `encrypt`, `decrypt`, `keySecret` | AES-256-GCM for API keys |
| `studio/chats.ts` | `list`, `create`, `get`, `patch`, `remove` | Chats (delete is soft: `deleted_at`) |
| `studio/generate.ts` | `plan`, `generate`, `analyze` | The model calls: plan with questions, build or change the HTML, read an SRS. Fits each request to the context window, continues a cut-off answer once, repairs bad JSON or a failing page once |
| `studio/checks.ts` | `checkHtml` | Quick checks on a generated page: complete document, nothing loaded from outside |
| `studio/json.ts` | `chatJson`, `revisionJson`, `fileUrls`, `projectJson` | Response shapes |
| `files/html.ts` | `save`, `read`, `bytes`, `pathFor` | Generated HTML files on disk: `STORAGE_DIR/html/<owner>/<chat>/<revision>.html`, written atomically |
| `files/access.ts` | `revisionFile`, `chatZip` | Who may read a file (owner, shared users, admins with audit); everyone else gets 404 |
| `documents/` | `readDocument`, `pdfText`, `xmlToText` | Text from PDF, DOCX, XLSX, PPTX, ODF (max 60,000 chars) |
| `projects/` | `list`, `create`, `profile`, `setReuse`, `remove`; `scan.ts → scanProject` | Reference projects; reads colours, type, spacing, widgets and state management from Dart files |
| `collab/` | `styles.*`, `shares.share/unshare/sharedWithMe/shared/fork`, `comments.list/add/setResolved/remove`, `access.chatAccess/ownChat/visibleStyle` | Shared styles, sharing, copies, comments, and the permission check (`owner`, `comment`, `view`) |
| `kits/` | `types.ts` (schemas), `resolve.ts → resolveKit`, `checker.ts → checkHtml/reportOk`, `css.ts`, `storage.ts` (zip, files, manifest), `service.ts` (list, get, import, versions, export, delete, official, `resolvedFor`, `fileReader`), `monorepo.ts → findPackages`, `scan.ts → scanLayer`, `screens.ts → findScreens`, `prompts.ts` (K1–K4, screen plan, build, repair), `draft.ts` (stage 0: `startDraft`, `getDraft`, `publishDraft`), `prompt-build.ts → buildScreenPrompt`, `fonts.ts → inlineFonts` | Design kits: the only colours, fonts, sizes, widgets and rules a kit chat may use. Layers shared → module → app; the nearer layer wins. Each version is immutable under `STORAGE_DIR/kits/<kit>/<version>/` |
| `studio/kit-flow.ts` | `screenPlan`, `approveScreenPlan`, `buildScreen`, `checkRevision`, `approveRevision`, `moveToLatest` | The strict workflow for chats with a kit: analysis → screen plan → one screen per call, checked against the kit and repaired up to 2 times → owner approves each screen |
| `admin/` | `users.list/detail/changeStatus/edit/resetPassword/setLimits/topup/resetToday`, `overview.overview`, `config.plans/savePlans/auditList/settings/putSettings`, `history.*` | Admin panel |
| `audit/` | `log` | Writes `audit_logs` rows |
| `app-settings/` | `getAll`, `get`, `put` | Key/value settings: `signup_open`, `allowed_domains`, `retention_days` |
| `email/` | `render`, `smtpSender`, `sendPending` | Outbox templates (`signup_pending`, `approved`, `rejected`) and sending |
| `retention/` | `purgeOld` | Deletes messages and uploads older than the retention setting |
| `jobs/` | `runJobs` | `sendPending` + `purgeOld`, run every `JOBS_INTERVAL_MINUTES` |
| `seed/` | `seed` | Default plan, default accounts, the `.env` model |
| `db/` | `openDatabase`, `insertRow`, `updateRow`, `upsert`, `containsText`, `stamp` | Connection, migrations, the few dialect differences |
| `errors.ts` | `HttpError(status, detail)` | Thrown anywhere; becomes `{ "detail": "…" }` with that status |

### Errors

Every error reaches the client as JSON `{ "detail": "a sentence a person can read" }`:
`HttpError` keeps its status, a zod error becomes **422** "Check email: …", anything else is logged and becomes **500**
"Something went wrong on our side." Status codes used: 401 (sign in again), 403 (not allowed, CSRF missing,
account pending/disabled), 404 (not found, or not yours), 409 (already exists, plan already built), 422 (bad input),
429 (usage limit reached), 502 (the model failed).

## 2.6 Security model

| Concern | How it's handled |
|---|---|
| Sign-in | Argon2id hashes; 5 wrong passwords lock the account for 15 minutes; every attempt goes to `login_events` |
| Sessions (web) | `nj_access` (JWT, 15 min, `Path=/api`) and `nj_refresh` (7 days, `Path=/api/auth`) cookies: `HttpOnly`, `SameSite=Lax`, `Secure` when `COOKIE_SECURE`. Scripts can't read them. |
| Sessions (other clients) | `Authorization: Bearer <access>`; refresh by sending `{ "refresh": "…" }` |
| Refresh tokens | Random 32 bytes; only the SHA-256 is stored; rotated on every refresh; revoked on password change, disable, role change |
| CSRF | A cookie-authenticated POST/PUT/PATCH/DELETE must carry `X-NJ-CSRF: 1`, which another site's page can't send |
| Page guard | `proxy.ts` checks the secret-free `nj_session=1` hint cookie only to redirect to /login; **every API route checks the session itself** |
| Access to data | `collab/access.ts → chatAccess` returns 404 (not 403) for chats you can't see, so ids can't be probed. Admin reads of others' work are audited. |
| Generated HTML | Served only through `/api/revisions/{id}/html` with `Content-Security-Policy: sandbox …` and `nosniff`, `no-store`; shown in a sandboxed iframe |
| Model API keys | AES-256-GCM at rest; never returned by the API (`has_api_key` only) |
| Secrets | Only in environment variables; nothing secret in the repo (the repo is public) |
| Admin actions | All written to `audit_logs` with before/after and IP |

## 2.7 API reference

All paths start with `/api`. "User" means any signed-in active account; "Admin" means `admin` or `super_admin`.
Request and response bodies are JSON unless noted. Input schemas live next to each module (`server/*/schemas.ts`).

### Auth and account

| Method | Path | Who | Request → Response |
|---|---|---|---|
| POST | `/auth/login` | anyone | `{ email, password, as_admin?, set_cookie? }` → `{ access, refresh, user }` (+ cookies when `set_cookie`) |
| POST | `/auth/refresh` | anyone with a refresh token | `{ refresh? }` or the cookie → new `{ access, refresh, user }` (old token revoked) |
| POST | `/auth/logout` | anyone | revokes the refresh token, clears cookies → 204 |
| POST | `/auth/signup` | anyone, when sign-up is open | `{ name, email, password, department?, reason? }` → `{ detail }`; account is `pending` |
| POST | `/auth/change-password` | User | `{ current, new }` → new tokens; other sessions signed out |
| GET | `/me` | User | the user (`userJson`) |
| GET | `/me/usage` | User | `{ month_used, month_limit, day_used, day_limit }` |
| GET | `/health` | anyone | `{ "ok": true }` (use it for load-balancer checks) |

### Chats, planning and building

| Method | Path | Who | Request → Response |
|---|---|---|---|
| GET | `/chats` | User | `{ chats: [summary] }`, own chats, newest first |
| POST | `/chats` | User | `{ title, project_id?, style_id?, input }` → the chat |
| GET | `/chats/{id}` | owner | full chat: `messages[]` (with `plan`, `attachments`), `revisions[]` |
| PATCH | `/chats/{id}` | owner | `{ title?, archived? }` |
| DELETE | `/chats/{id}` | owner | soft delete → 204 |
| POST | `/plan-ui` | owner | `{ chat_id, prompt, files[], provider_id? }` → `{ message_id, plan, steps }` |
| POST | `/generate-ui` | owner | `{ chat_id, prompt, files[], provider_id?, plan_message_id?, answers[] }` → `{ reply, revision, steps }` |
| POST | `/analyze-brd` | User | `{ file, provider_id? }` → `{ summary, screens[], questions[] }` |
| POST | `/files/read` | User | multipart `file` fields (≤10) → `{ files: [{ name, mime, size, text, note }] }`; nothing stored |
| GET | `/revisions/{id}/html` | owner, shared users, admins | the HTML, sandboxed |
| GET | `/revisions/{id}/download` | same | the HTML as an attachment `<chat>-<label>.html` |
| GET | `/chats/{id}/download` | same | every revision as `<chat>.zip` |

`files[]` items are `{ name, mime, text?, data_url? }`: documents as text, images as `data:` URLs.

`/plan-ui`, `/generate-ui` and `/analyze-brd` stream when the request sends `Accept: text/event-stream` (the web app does, through `apiStream` in `lib/api/client.ts`). The events are `status` `{ stage }` (`thinking`, `writing`, `continuing`, `repairing`), `text` `{ append }` or `{ text }` (the answer so far, without thinking), then `done` with the same JSON as the plain call, or `error` `{ status, detail }`. Without that header they answer with JSON at the end, as before. Closing the connection stops the model call.

### Projects and styles

| Method | Path | Who | Request → Response |
|---|---|---|---|
| GET | `/projects` | User | `{ projects: [] }` |
| POST | `/projects` | User | `{ name, files[] (Dart + pubspec text), profile?, state_management? }` → project; 422 if no Dart files |
| GET | `/projects/{id}/profile` | owner | the design profile (colours, type, spacing, widgets…) |
| PATCH | `/projects/{id}/widgets/{widget}` | owner | `{ reuse }` |
| DELETE | `/projects/{id}` | owner | soft delete |
| GET | `/styles` | User | `{ styles: [] }`: own + published |
| POST | `/styles` | User | `{ name, description?, source_project_id?, profile?, visibility }` |
| PATCH / DELETE | `/styles/{id}` | owner | edit / soft delete |
| PUT | `/admin/styles/{id}/official` | Admin | `{ official }` |

### Design kits and kit chats

| Method | Path | Who | Request → Response |
|---|---|---|---|
| GET | `/kits` | User | `{ kits: [] }`: own + shared with everyone, official first; deleted kits left out |
| POST | `/kits/import` | User | `{ zip (base64), visibility?, kit_id? }` → kit (with `kit_id`: a new version of your kit). 422 for a bad zip, `..` paths, over 2,000 files or 50 MB |
| GET / PATCH / DELETE | `/kits/{id}` | read: visible; edit: owner | `?version=` → kit + `manifest` + `files[]`; `{ name?, description?, visibility? }`; soft delete (chats on it keep building) |
| POST | `/kits/{id}/versions` | owner | `{ files: {path: text or data URL}, remove[] }` → the next version, on top of the latest |
| GET | `/kits/{id}/export` | visible | `?version=` → zip |
| GET | `/kits/{id}/files` | visible | `?path&version` → one file (HTML is served sandboxed) |
| PUT | `/admin/kits/{id}/official` | Admin | `{ official }`; 422 unless shared with everyone |
| POST | `/kits/draft` | User | stage 0: `{ files[{name,text}], binaries[{name,data_url}], roles? }` → `{ draft_id }`; runs in the background |
| GET | `/kits/draft/{id}` | owner | `{ status running|ready|failed|published, step, done, total, packages[], kit_ids[] }` |
| GET | `/kits/draft/{id}/files` | owner | `?package&path` → one drafted file |
| POST | `/kits/draft/{id}/publish` | owner | `{ packages[{name, include?, role?, files?}], visibility }` → `{ kits[] }` (parents linked by pubspec path dependencies) |
| POST | `/screen-plan` | chat owner | `{ chat_id, plan_message_id, answers[] }` → `{ message_id, screen_plan }`; 409 without a kit or an analysis plan |
| POST | `/screen-plan/{messageId}/approve` | chat owner | `{ new_widgets[{name, approved}] }`; 422 unless every new widget has a decision; a rejection asks the model again |
| POST | `/chats/{id}/screens/build` | chat owner | `{ screen, change }` → `{ reply, revision }`; counts as one request with its repairs; 422 if the prompt is too big for the model's context |
| POST | `/revisions/{uuid}/check` | anyone who can see the chat | → `{ report, rules_ok }` (saved only when the owner asks) |
| POST | `/revisions/{uuid}/approve` | chat owner | → revision; 422 "This screen failed the rules and can't be approved." |
| POST | `/chats/{id}/kit/latest` | chat owner | → `{ kit_version, screens[{screen, revision_id, report, rules_ok}] }` |

The chat zip (`/chats/{id}/download`) of a kit chat holds only the approved version of each screen, named `<screen>.html`.

### Sharing and comments

| Method | Path | Who | Request → Response |
|---|---|---|---|
| GET / POST | `/chats/{id}/shares` | owner | list / `{ email, permission: view\|comment }` |
| DELETE | `/shares/{id}` | owner | revoke |
| GET | `/shared-with-me` | User | `{ chats: [… permission, owner_name, owner_email, current] }` |
| GET | `/shared/{chatId}` | shared user | full chat + `permission`, `owner_name` |
| POST | `/chats/{id}/fork` | owner or shared user | `{ revision? }` → a new chat of your own with that revision as A |
| GET / POST | `/chats/{id}/comments` | owner or shared user (POST needs `comment`) | list / `{ body, revision?, parent_id?, x?, y? }` |
| POST | `/comments/{id}/resolve`, `/reopen` | chat owner or comment author | |
| DELETE | `/comments/{id}` | author | soft delete |

### Models (LLM providers)

| Method | Path | Who | Notes |
|---|---|---|---|
| GET | `/llm/providers` | User | `{ providers: [], active_id }`; keys never returned (`has_api_key` only) |
| POST | `/llm/providers` | Admin | `{ name, kind, base_url, model, api_key?, …settings }` |
| PATCH / DELETE | `/llm/providers/{id}` | Admin | blank `api_key` keeps the saved key |
| POST | `/llm/active` | Admin | `{ id }` → 204 |
| POST | `/llm/test` | Admin | tries unsaved settings → `{ ok, message, models[], model_found }` |

### Admin

| Method | Path | Notes |
|---|---|---|
| GET | `/admin/overview?days=30` | Activity, generations per day, top users and models, recent failures |
| GET | `/admin/users?status=&role=&q=&page=&size=` | `{ items, total }`, pending first |
| GET / PATCH | `/admin/users/{uid}` | detail with usage and limits / `{ name?, department?, role? }` (role: super admin only) |
| POST | `/admin/users/{uid}/approve`, `/reject`, `/enable`, `/disable` | status changes; approve/reject queue an email |
| POST | `/admin/users/{uid}/reset-password` | `{ temp_password }`, shown once |
| PUT | `/admin/users/{uid}/limits` | `{ plan_id?, monthly_override?, daily_override?, allowed_provider_ids? }` |
| POST | `/admin/users/{uid}/topups` | `{ extra_generations, reason }` for this month |
| POST | `/admin/users/{uid}/reset-today` | today's count starts again |
| GET | `/admin/users/{uid}/chats`, `/designs`, `/projects`, `/uploads`, `/logins` | history (chats, designs, uploads are audited) |
| GET / PUT | `/admin/plans` | the plans array; exactly one `is_default` |
| GET / PUT | `/admin/settings` | `{ signup_open, allowed_domains[], retention_days }` |
| GET | `/admin/prompts?q=&user=&from=&to=` | user requests (audited) |
| GET | `/admin/designs`, `/admin/projects` | latest revision of every chat; all projects |
| GET | `/admin/audit?actor=&action=&from=&to=` | the audit log |

## 2.8 Database

21 tables. Every id is a UUID string (`varchar(36)`, made by the app). Timestamps are stamped by the app in UTC
(`server/db/clock.ts → stamp`). Deletes of user work are **soft** (`deleted_at`), except retention, which really deletes
old messages and uploads. Schema: `server/db/schema/pg.ts` (PostgreSQL) and `mysql.ts` (MySQL), kept identical.

```
users ─┬─< refresh_tokens          users ─┬─< chats ─┬─< messages ─< attachments
       ├─< login_events                   │          ├─< revisions
       ├── user_limits >── usage_plans    │          ├─< chat_shares >── users
       ├─< usage_topups                   │          └─< comments (parent_id → comments)
       ├─< usage_events                   ├─< projects ── design_profiles
       ├─< password_resets                └─< styles (source_project_id → projects)
       └─< audit_logs (actor)        chats.project_id → projects, chats.style_id → styles
 llm_providers   app_settings   email_outbox        (─< one to many, ── one to one, >── many to one)
```

### Accounts and sign-in

**`users`**: one row per person.
`id`, `email` (unique, lower case), `name`, `password_hash` (Argon2id), `role` (`user` | `admin` | `super_admin`),
`status` (`pending` | `active` | `disabled` | `rejected`, indexed), `department`, `reason` (why they asked for access),
`must_change_password`, `failed_logins`, `locked_until`, `approved_by` → users, `approved_at`, `last_login_at`,
`last_active_at` (updated at most once a minute), `created_at`, `deleted_at`.

**`refresh_tokens`**: `user_id` → users, `token_hash` (SHA-256, unique), `expires_at`, `revoked_at`, `user_agent`, `ip`, `created_at`.
A token is valid when it exists, isn't revoked and hasn't expired.

**`login_events`**: every sign-in attempt: `user_id` (null for unknown emails), `email_tried`, `success`, `reason`
(`wrong password`, `locked`, `status pending`, `admin`, `user`…), `ip`, `user_agent`, `created_at`.

**`password_resets`**: reserved for email reset links: `user_id`, `token_hash`, `expires_at`, `used_at` (admins reset with a temporary password today).

### Limits and usage

**`usage_plans`**: `name`, `monthly_generations`, `daily_generations`, `max_upload_mb`, `is_default` (exactly one).

**`user_limits`** (one per user, key `user_id`): `plan_id` → usage_plans (null = default), `monthly_override`,
`daily_override` (null = the plan's), `allowed_provider_ids` (JSON list; empty = all models), `updated_by`,
`updated_at`, `day_reset_at` (set by "reset today").

**`usage_topups`**: extra generations for one month: `user_id`, `month` (`YYYY-MM` in `TIMEZONE`), `extra_generations`, `reason`, `granted_by`, `created_at`.

**`usage_events`**: one row per model call: `user_id`, `chat_id`, `provider_id`, `model`, `kind` (`plan`, `generate`,
`srs`, `test`), `success`, `error`, `prompt_tokens`, `completion_tokens`, `seconds`, `created_at`.
Index (`user_id`, `created_at`). **Only successful `generate` and `srs` rows count against limits**; plans are free.

### Work

**`chats`**: `user_id` (owner), `project_id` → projects, `style_id` → styles, `kit_id` → kits (one or none), `kit_version` (pinned), `stage` (`requirement`, `analysis`, `screen_plan`, `build`, `check`, `approved`; empty for chats without a kit), `title`, `input_kind`
(`prompt` or `screenshot`, as the home page sends it), `archived`, `created_at`, `updated_at` (bumped on each message), `deleted_at`.
Index (`user_id`, `updated_at`).

**`messages`**: `chat_id`, `sender` (`user` | `ai`), `text`, `revision_id` (the **label** of the revision an AI reply
made, e.g. `B`), `error` (non-empty when the call failed), `plan_json` (the plan for a plan message:
`summary`, `from_images`, `screens[]`, `approach`, `questions[]`, `status` `waiting|approved`, `answers[]`,
`user_message_id`), `screen_plan_json` (kit chats: `screens[{name, purpose, widgets, patterns, new_widgets}]`, `new_widgets[{name, why, kind, tokens_used, status}]`, `status` `waiting|approved|replaced`, `problems[]`, `analysis_message_id`), `created_at`. In kit chats `revision_id` holds the revision's id, not its label.

**`attachments`**: files sent with a message: `message_id`, `user_id`, `file_name`, `mime`, `size_bytes`,
`storage_path` (images, under `STORAGE_DIR/uploads/<user>/`), `text_excerpt` (document text, ≤60,000 chars).

**`revisions`**: one generated screen: `chat_id`, `label` (A, B, … Z, then R27…), `note` (what changed),
`file_path`, `sha256`, `size_bytes` (the HTML file), `html` (empty for new rows; kept for imported rows),
`model`, `seconds`, `is_alternative`, `created_by`, `created_at`. Kit chats add `screen` (labels count per screen), `report_json` (the kit check), `rules_ok`, `approved_at` (one approved version per screen).

**`kits`**: `owner_id`, `name`, `description`, `layer` (`shared` | `module` | `app`), `app`, `module`, `parent_ids` (kits it builds on), `visibility`, `is_official`, `latest_version`, `created_at`, `updated_at`, `deleted_at`.

**`kit_versions`**: `kit_id`, `version` (unique together), `manifest_json` (tokens, widgets, rules, patterns, fonts), `storage_path` (the version's files), `created_by`, `created_at`.

**`projects`**: reference Flutter projects: `owner_id`, `name`, `state_management`, `widget_count`, `created_at`, `deleted_at`.

**`design_profiles`** (one per project): `profile_json` (colours `{name, hex}`, type, spacing, radii, `font_family`,
conventions, hard-coded colours, widgets `{name, kind, uses, reuse}`), `scanned_files`, `updated_at`.

**`styles`**: a shareable copy of a profile: `owner_id`, `name`, `description`, `source_project_id`, `profile_json`,
`version`, `visibility` (`private` | `everyone`), `is_official`, `created_at`, `updated_at`, `deleted_at`.

### Collaboration

**`chat_shares`**: `chat_id`, `user_id` (who it's shared with), `permission` (`view` | `comment`), `created_by`,
`created_at`, `revoked_at` (null = active). Index (`user_id`, `revoked_at`).

**`comments`**: `chat_id`, `revision` (label), `parent_id` → comments (replies), `author_id`, `body`, `x`, `y`
(pin position 0–1, optional), `resolved_at`, `resolved_by`, `created_at`, `deleted_at`.

### System

**`llm_providers`**: `name`, `kind`, `base_url`, `model`, `api_key_encrypted` (`v1:` + base64 of iv | tag | ciphertext),
`settings_json` (vision, timeout_seconds, reasoning_effort, temperature, max_output_tokens, chat_path, models_path,
extra_headers, `source: "env"` for the `.env` model), `is_active` (exactly one), `created_by`, `updated_at`.

**`audit_logs`**: `actor_id` (null = system), `action` (e.g. `user.approve`, `limits.topup`, `chat.share`,
`file.admin_read`, `prompts.view`), `target_type`, `target_id`, `before_json`, `after_json`, `ip`, `created_at`.
Indexed by actor, action and time.

**`app_settings`**: key/value JSON: `signup_open` (false), `allowed_domains` ([]), `retention_days` (180).

**`email_outbox`**: `to_email`, `template`, `payload_json`, `status` (`queued` | `sent` | `failed`), `attempts` (gives up after 5), `sent_at`, `created_at`.

### What differs between PostgreSQL and MySQL

| | PostgreSQL | MySQL |
|---|---|---|
| JSON columns | `jsonb` | `json` |
| Returning a row after insert/update | could use `RETURNING`, but the app doesn't | no `RETURNING`: `server/db/rows.ts → insertRow/updateRow` make the id first and read the row back |
| Upsert | `ON CONFLICT … DO UPDATE` | `ON DUPLICATE KEY UPDATE` (`server/db/dialect.ts → upsert`) |
| Case-insensitive search | `lower(col) like '%x%'` | same SQL (`dialect.ts → containsText`) |
| Driver | `pg` pool, or PGlite in-process | `mysql2` pool (10 connections), `timezone: "Z"`, `utf8mb4` |
