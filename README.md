# NJ Canvas AI Studio

An in-house tool, in the spirit of Google Stitch or Vercel v0, that turns a business requirements document (BRD/SRS) into a styled HTML screen prototype.

**How it works**

1. Upload or paste a BRD and pick the project and screen type.
2. The AI reads it and asks 3 to 5 clarifying questions.
3. Answer them, and the studio generates an HTML prototype, shown in a phone-frame preview, with a list of design checks.
4. Ask for changes in the chat. Each change creates a new version.
5. Later phase: convert the approved HTML into Flutter (Dart) code.

The AI model runs on a self-hosted server. No outside AI services or cloud calls are used.

## What's in this repo

```
app/           The studio app: React + TypeScript (Vite). Runs on web, desktop and mobile.
  src/lib/       State, API calls and demo data
  src/components Header, chat messages, composer, output tabs
  public/        App icon, PWA manifest and service worker (installable, opens offline)
frontend/
  index.html   The first version in one plain HTML file (no build step). Kept as a fallback for demos.
flutter_app/   NJGroup AI UI Studio in Flutter (MVVM, Riverpod, go_router, http):
               one codebase for web, Windows, macOS, Linux, Android and iOS.
               See flutter_app/README.md.
```

## Run the app

You need Node.js 20 or newer.

```bash
cd app
npm install
npm run dev        # open the link it prints, e.g. http://localhost:5173
```

To make the files you deploy: `npm run build`. They go to `app/dist/`. Any web server can host that folder, or the backend can serve it.

**One codebase, every platform**

| Platform | How |
|---|---|
| Web | Open the hosted `dist/` folder in any browser |
| Desktop | Install it from Chrome or Edge (install icon in the address bar). For a real .exe or .app later, wrap `dist/` with Electron or Tauri |
| Mobile | The layout switches to Chat / Screen views on phones, and it can be added to the home screen. For Play Store or App Store apps later, wrap `dist/` with Capacitor |

The old single file still works too: open `frontend/index.html` in Chrome.

- **Demo mode** (switch in the top bar) uses built-in sample data, so you can click through the full flow without a backend.
- With demo mode **off**, the page calls the backend at the API base URL shown in settings (default `http://localhost:8000`).

## Run the Flutter app

You need Flutter 3.32 or newer.

```bash
cd flutter_app
flutter create . --platforms=web,windows,macos,linux,android,ios   # once
flutter pub get
flutter run -d chrome          # web
flutter run -d linux           # or windows / macos / a phone
```

Web build: `flutter build web --release`, then host `flutter_app/build/web/`.
It starts empty in local mode and talks to your own model server (Settings → AI model). Pass `--dart-define=LOCAL_MODE=false --dart-define=API_BASE_URL=http://<server>:8000` to use the backend.

## Backend (planned)

The backend is not built yet. The language is still being decided: Python (FastAPI) or Java (Spring Boot). Whichever is used, it needs to serve these routes and allow CORS from the page:

| Route | Sends | Returns |
|---|---|---|
| `POST /api/analyze-brd` | multipart: `project`, `screen_type`, `brd_text`, `file` | `{ summary, questions[] }` |
| `POST /api/generate-ui` | JSON: `project`, `screen_type`, `brd_text`, `answers[{question, answer}]`, `typography_mode`, `refinement`, `previous_html` | `{ html, checks[{name, status, detail}], time_seconds, run_id }` |
| `POST /api/to-flutter` | JSON: `html`, `file_name` | `{ dart_code, run_id }` |
| `GET /api/logs` | | `{ runs[{run_id, time, step, project, seconds, ok, error}] }` |

`status` in checks is `pass`, `fail` or `warn`. Each item in `questions` can be a plain string or `{ question, suggestion }`.

## Roadmap

- **Phase 1:** BRD to HTML prototype (frontend done, backend next).
- **Phase 2:** HTML to Flutter Dart, with an automatic `flutter analyze` fix loop.
- **Phase 3:** Reuse existing shared code and components.

## Notes

- The NJ brand colours are placeholders (CSS variables in `:root` in `app/src/styles.css`) until the design system file is ready.
- Everything is bundled locally: no CDN fonts, scripts or images, so it works on an on-premises network.
