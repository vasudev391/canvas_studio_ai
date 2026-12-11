# NJGroup AI UI Studio — frontend

One Flutter codebase for **Android, iOS, web, Windows, macOS and Linux**.
Starts empty (no sample data). In **local mode** (the default) it keeps your work on this device and talks to your own model server directly, so you can test with your hosted Qwen before the backend exists.

## First run (once)

```bash
cd flutter_app
flutter create . --org com.njgroup --project-name nj_ui_studio \
  --platforms=android,ios,web,windows,macos,linux   # adds the platform folders
flutter pub get
flutter run -d linux        # or: windows, macos, chrome, an Android device
```

`flutter create .` only adds the missing platform folders; it does not touch `lib/`.

## Run on the web

```bash
cd flutter_app
flutter create . --platforms=web        # once, adds web/
flutter run -d chrome                   # opens Chrome with hot reload
# or, to open it from other laptops on the network:
flutter run -d web-server --web-hostname 0.0.0.0 --web-port 8080
```

Build files to host anywhere:

```bash
flutter build web --release             # output: build/web/
cd build/web && python3 -m http.server 8080
```

Any static server works (nginx, the FastAPI backend, IIS). If it is hosted
under a sub-path, build with `--base-href /studio/`. When the backend is on a
different address, it must allow CORS from the page's origin; the same applies
to your model server in local mode (see below).

## Test with your hosted Qwen (local mode)

1. Run the app (web: `flutter run -d chrome`) and enter your name.
2. **Settings → AI model → Add provider** (or the model chip in the chat box → *Add a model server…*).
   Pick **vLLM** or **Custom on-prem server**, enter the base URL (e.g. `http://10.0.0.5:8000/v1`),
   API key if any, and press **Test connection**. Tap the model it lists, then **Save & use**.
3. Start a chat: type what you need, or **Attach** images and documents, and press **Generate UI**.
   The answer streams in, and the HTML appears in the preview.

On the **web**, the browser calls your model server directly, so the server must allow CORS
(vLLM: `--allowed-origins '["*"]'`, Ollama: `OLLAMA_ORIGINS=*`). Desktop and mobile apps don't need this.

Local mode stores chats, projects and model settings in browser storage (web) or the app's
settings file (desktop/mobile). Uploaded files are used for the request and kept for the session;
only their names are saved.

## Files: upload and download

- **Upload** (chat *Attach*, welcome screen, Screenshot → UI, SRS → UI, project import):
  images (PNG, JPG, WEBP, GIF), PDF, Word (.docx), Excel (.xlsx), PowerPoint (.pptx),
  OpenDocument, TXT/Markdown/CSV/JSON/XML/HTML and code files. Up to 25 MB each.
  Text is read from documents on the device (scanned PDFs have no text to read).
  Images go to the model as pictures when the provider has **Reads images** on (e.g. Qwen-VL).
- **Download**: the current screen as `.html`, all revisions as `.zip`, and any uploaded file
  (from the chat or the *Files* tab). Desktop/mobile show a save dialog; the web downloads the file.
- **Preview**: web uses a sandboxed iframe; Android, iOS and macOS use a WebView;
  Windows and Linux open the screen in your browser.

## Sign in and the admin panel

The login screen has two tabs: **User login** and **Admin login**. The Admin tab only
accepts admin accounts and opens the admin panel (approve people, enable/disable,
usage limits, prompts, designs, audit log).

Default accounts: `johndeo@gmail.com` (super admin) and `catdeo@gmail.com` (user).
Their passwords are **never in the repository** (it is public). Put them in a local
file that git ignores:

```bash
cp dev_accounts.example.env dev_accounts.env   # then fill in the passwords and the model
flutter run -d chrome --dart-define-from-file=dev_accounts.env
```

The same file sets the AI model everyone starts with, so nobody has to type it in
Settings: `LLM_DISPLAY_NAME`, `LLM_PROVIDER` (vllm, ollama, lmStudio, llamaCpp or
openAiCompatible), `LLM_API_URL`, `LLM_MODEL`, `LLM_API_KEY` and `LLM_READS_IMAGES`
(true unless the model can't read screenshots). When `LLM_API_URL` is set, the model
is saved and made active on start, and kept in step with the file. (The older
`dev_accounts.json` still works with the same keys.)

### Plan first

The first message in a chat, and any message with an image or document, gets a plan
before anything is built: what the model understood, what it sees in the screenshot,
the screens and approach, and 3–6 questions with tap-to-answer options. Press
**Approve and build** to generate; reply in the chat instead to get a new plan. Small
follow-up edits build straight away. Turn it off with the **Plan first** chip in the
composer.

In local mode this is a **demo**: accounts, usage and the audit log are saved in this
browser only (the admin panel shows a DEMO badge). Both accounts must change their
password at first sign-in. For the whole team, use server mode.

## Server mode (backend)

Start the backend first (`backend/README.md`), then:

```bash
flutter run -d chrome --dart-define=LOCAL_MODE=false --dart-define=API_BASE_URL=http://<server>:8000
```

Accounts, limits and history then live on the server; the default accounts come
from the server's `.env`. Sign-in tokens are kept in memory, so closing the tab signs out.

## AI model (Settings → AI model)

Each user can add any **self-hosted** model server and pick the one in use:

- Presets: **vLLM** (NJ Qwen server), **Ollama**, **LM Studio**, **llama.cpp server**, and
  **Custom on-prem server** for anything else that speaks the OpenAI-compatible API.
- Per provider: base URL, API key (write-only), model name, chat/models paths,
  auth header + prefix (e.g. `X-API-Key`), extra headers, temperatures for
  questions / HTML / Flutter, reasoning effort, max output tokens, context
  window, timeout, requests at once, vision and JSON mode.
- **Test connection** calls `GET {baseUrl}{modelsPath}`, shows latency and the
  models the server lists (tap one to use it). In local mode the app tests your
  server directly; with the backend on, the backend runs the test.
- Addresses outside localhost / private IPs / company hosts get a warning
  (hackathon rule: self-hosted only).

Backend routes expected: `GET/POST /api/llm/providers`, `PATCH/DELETE /api/llm/providers/{id}`,
`POST /api/llm/active`, `POST /api/llm/test`; `POST /api/generate-ui` receives `provider_id`.
The backend should store the key encrypted and return only `has_api_key`.

## Architecture (MVVM)

```
lib/
  main.dart                  ProviderScope = the dependency-injection container
  app.dart                   MaterialApp.router + theme
  core/
    config/app_config.dart   USE_MOCK, API_BASE_URL (--dart-define)
    network/api_client.dart  package:http wrapper for the backend: JSON, token, timeouts, errors
  services/
    llm_client.dart          OpenAI-compatible chat with streaming (vLLM, Ollama, LM Studio, gateways)
    document_reader.dart     text from PDF, Word, Excel, PowerPoint, text files
    file_service.dart        upload / download on every platform (file_picker), ZIP export
    project_scanner.dart     reads a Flutter project's Dart files into a design-system profile
    prompts.dart             the prompts sent to the model
    di/providers.dart        all services as Riverpod providers (DI)
    router/                  go_router: routes, sign-in guard, page transitions
    theme/                   studio colours (dark default + light), Material theme
    widgets/common.dart      buttons, panels, skeletons, error panel…
  data/
    models/                  immutable models with fromJson
    sources/                 StudioDataSource → Local… (device + model) and Http… (backend)
    repositories/            Auth, Project, Chat, Input, Prototype
  features/<feature>/
    view/                    widgets only (ConsumerWidget), no business logic
    view_model/              Notifier / AsyncNotifier: state + actions
```

Flow: **View** → **ViewModel** (Riverpod Notifier) → **Repository** → **DataSource**
(`LocalStudioDataSource`: device storage + `LlmClient` to your model, or `HttpStudioDataSource`: backend via `ApiClient`).

| Need | Used |
|---|---|
| State management | `flutter_riverpod` 3 (Notifier, AsyncNotifier, family) |
| Dependency injection | Riverpod providers in `core/di/providers.dart`; override in tests |
| Routing | `go_router` (ShellRoute, redirect when signed out, deep links / web URLs) |
| Networking | `http` via `ApiClient` (backend) and `LlmClient` (model) |
| Files | `file_picker`, `archive`; storage `shared_preferences`; preview `webview_flutter`, `url_launcher`, `web` |

### Routes

| Path | Screen |
|---|---|
| `/login` | Sign in: User / Admin tabs |
| `/account/password` | Change password |
| `/admin`, `/admin/users`, `/admin/users/:id` | Admin: overview, people, one person |
| `/admin/prompts`, `/admin/projects`, `/admin/designs` | Admin: everything people made |
| `/admin/limits`, `/admin/audit`, `/admin/settings` | Admin: usage plan, audit log, sign-up settings |
| `/new` | Welcome / new chat |
| `/new/screenshot`, `/new/srs` | Screenshot → UI, SRS → UI |
| `/chat/:id` | Workspace (preview + chat) |
| `/chat/:id/versions` | Revision history & compare |
| `/chat/:id/preview` | Full-screen prototype |
| `/projects`, `/projects/:id` | Projects, design-system analysis |
| `/prototypes`, `/history`, `/settings` | — |
| `/settings/ai-model`, `/settings/ai-model/:id` | AI model providers, add (`new`) / edit |

### Backend endpoints expected

Implemented in `backend/` (FastAPI). The app's side is in
`lib/data/sources/http_studio_data_source.dart` and `http_admin_data_source.dart`;
the contract is in `docs/superpowers/specs/2026-12-10-admin-panel-design.md` §10.

## Adaptive layout

Decided by window width, not device type:

- **≥1100 px**: activity rail + sidebar + preview + chat panel
- **700–1100 px**: rail + page; sidebar in a drawer; chat panel collapses
- **<700 px** (phones): bottom tabs; Preview / Chat toggle in the workspace

## Tests

```bash
flutter test
```

The tests swap in memory storage and a fake model server (DI):

- `widget_test.dart` — generation with a document, Word reading, custom provider, usage limit and meter
- `admin_local_test.dart` — demo accounts: lockout, admin tab, last super admin, limits in IST, audit
- `login_admin_test.dart` — login tabs and admin routing
- `admin_views_test.dart` — approve, disable, top-up, phone width
- `http_admin_test.dart` — token refresh, 429, admin API calls

## Next steps

- **NJ SSO**: add it next to email/password once NJ's provider is known.
- **Self sign-up form** in the app (the backend's `/api/auth/signup` is ready).
- **Phase 2**: HTML → Flutter code with a `flutter analyze` fix loop (backend).
- Keep uploaded files on the backend so they survive a reload.
- Save settings with `shared_preferences`.
