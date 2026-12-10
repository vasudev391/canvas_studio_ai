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

## Server mode (backend)

```bash
flutter run -d chrome --dart-define=LOCAL_MODE=false --dart-define=API_BASE_URL=http://<server>:8000
```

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
| `/login` | NJGroup SSO sign-in |
| `/new` | Welcome / new chat |
| `/new/screenshot`, `/new/srs` | Screenshot → UI, SRS → UI |
| `/chat/:id` | Workspace (preview + chat) |
| `/chat/:id/versions` | Revision history & compare |
| `/chat/:id/preview` | Full-screen prototype |
| `/projects`, `/projects/:id` | Projects, design-system analysis |
| `/prototypes`, `/history`, `/settings` | — |
| `/settings/ai-model`, `/settings/ai-model/:id` | AI model providers, add (`new`) / edit |

### Backend endpoints expected

See `lib/data/sources/http_studio_data_source.dart`. Phase 1 needs
`POST /api/analyze-brd` and `POST /api/generate-ui`; the rest come in the
hackathon build. Change paths in that one file only.

## Adaptive layout

Decided by window width, not device type:

- **≥1100 px**: activity rail + sidebar + preview + chat panel
- **700–1100 px**: rail + page; sidebar in a drawer; chat panel collapses
- **<700 px** (phones): bottom tabs; Preview / Chat toggle in the workspace

## Tests

```bash
flutter test
```

`test/widget_test.dart` swaps in memory storage and a fake model server (DI) and
checks: empty start, streaming generation with a document, Word text reading,
adding a custom provider, and sign-in.

## Next steps

- **Real SSO**: replace `signIn()` in the data source with NJ's OAuth/OIDC flow.
- **Phase 2**: HTML → Flutter code with a `flutter analyze` fix loop (backend).
- Keep uploaded files on the backend so they survive a reload.
- Save settings with `shared_preferences`.
