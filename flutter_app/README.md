# NJGroup AI UI Studio — frontend

One Flutter codebase for **Android, iOS, web, Windows, macOS and Linux**.
Runs on mock data until the FastAPI backend is ready.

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
to the model server when you use **Test connection** in mock mode.

## Talk to the real backend

```bash
flutter run -d linux --dart-define=USE_MOCK=false --dart-define=API_BASE_URL=http://<server>:8000
```

Settings → Generation → Server shows which one is in use.

## AI model (Settings → AI model)

Each user can add any **self-hosted** model server and pick the one in use:

- Presets: **vLLM** (NJ Qwen server), **Ollama**, **LM Studio**, **llama.cpp server**, and
  **Custom on-prem server** for anything else that speaks the OpenAI-compatible API.
- Per provider: base URL, API key (write-only), model name, chat/models paths,
  auth header + prefix (e.g. `X-API-Key`), extra headers, temperatures for
  questions / HTML / Flutter, reasoning effort, max output tokens, context
  window, timeout, requests at once, vision and JSON mode.
- **Test connection** calls `GET {baseUrl}{modelsPath}`, shows latency and the
  models the server lists (tap one to use it). In mock mode the app tests your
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
    network/api_client.dart  package:http wrapper: JSON, token, timeouts, errors
    di/providers.dart        all services as Riverpod providers (DI)
    router/                  go_router: routes, sign-in guard, page transitions
    theme/                   studio colours (dark default + light), Material theme
    widgets/common.dart      buttons, panels, skeletons, error panel…
  data/
    models/                  immutable models with fromJson
    sources/                 StudioDataSource → Mock… and Http… implementations
    repositories/            Auth, Project, Chat, Input, Prototype
  features/<feature>/
    view/                    widgets only (ConsumerWidget), no business logic
    view_model/              Notifier / AsyncNotifier: state + actions
```

Flow: **View** → **ViewModel** (Riverpod Notifier) → **Repository** → **DataSource** (mock or HTTP) → **ApiClient** (`http`).

| Need | Used |
|---|---|
| State management | `flutter_riverpod` 3 (Notifier, AsyncNotifier, family) |
| Dependency injection | Riverpod providers in `core/di/providers.dart`; override in tests |
| Routing | `go_router` (ShellRoute, redirect when signed out, deep links / web URLs) |
| Networking | `http` via `ApiClient` |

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

`test/widget_test.dart` swaps the data source for an instant mock (DI) and
checks generation, restore and the sign-in redirect.

## Next steps

- **Real SSO**: replace `signIn()` in the data source with NJ's OAuth/OIDC flow.
- **File picking**: `file_picker` (all platforms) needs install approval; the
  screenshot and SRS screens send a sample until then.
- **HTML preview (phase 1)**: show `Revision.html` with `webview_flutter`
  (Android/iOS/macOS) and an `<iframe>` on web; on Windows/Linux open it in
  the browser until a webview package is approved.
- Save settings with `shared_preferences`.
