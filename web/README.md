# NJ Canvas AI Studio: web app (Next.js)

The Next.js version of the studio, replacing `flutter_app/` screen by screen. Plan:
see the migration plan doc linked from the project. FastAPI in `../backend` stays the only backend.

- Next.js 16.5 (App Router, `output: 'standalone'` Node server), React 19, TypeScript strict, Tailwind CSS 4.
- The browser only talks to this app; `/api/*` is rewritten to FastAPI (`API_ORIGIN`, default `http://localhost:8000`).
- Sign-in uses FastAPI's httpOnly cookies (`set_cookie: true` at login). `lib/api/client.ts` adds the `X-NJ-CSRF` header to state-changing calls.
- Colours and fonts come from `flutter_app/lib/core/theme/studio_colors.dart` (see `app/globals.css`), dark or light by system setting.

## Run

```bash
# backend (see ../backend/README.md), then:
npm install
npm run dev            # http://localhost:3000
```

| Script | What |
|---|---|
| `npm run build` / `npm start` | Production build and the standalone server (`.next/standalone/server.js`). |
| `npm run typecheck`, `npm run lint` | TypeScript and ESLint. |
| `npm test` | Unit tests (Vitest, `tests/`). |
| `npm run e2e` | Browser tests (Playwright, `e2e/`) against the built server: run `npm run build` first. |
| `npm run api:types` | Regenerates `lib/api/schema.d.ts` from FastAPI's OpenAPI schema (backend must be running). |

Docker: `docker compose up --build` from the repository root runs FastAPI and this app on http://localhost:3000.
