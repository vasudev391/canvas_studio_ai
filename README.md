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
frontend/
  index.html   The whole web app in one file (plain HTML, CSS and JavaScript; no build step, no CDN)
```

## Run the frontend

Open `frontend/index.html` in Chrome. That's it.

- **Demo mode** (switch in the top bar) uses built-in sample data, so you can click through the full flow without a backend.
- With demo mode **off**, the page calls the backend at the API base URL shown in settings (default `http://localhost:8000`).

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

- The NJ brand colours in `index.html` are placeholders (CSS variables in `:root`) until the design system file is ready.
