# NJ Canvas AI Studio: web app (Next.js)

The whole studio, frontend and backend, in one Next.js project. It replaces `flutter_app/`
and the FastAPI server in `../backend` (see the migration plan doc). Every FastAPI route is ported; the UI is next.

- Next.js 16.5 (App Router, `output: 'standalone'` Node server), React 19, TypeScript strict, Tailwind CSS 4.
- **`server/`** is the backend: one folder per module (`auth`, `limits`, `audit`, `seed`, `db`, …), plain TypeScript
  with no Next.js imports, so any module can later move behind a separate API service (for example for mobile).
- **`app/api/`** route handlers are thin adapters over `server/` at the same paths and JSON shapes as the FastAPI
  API, so the Flutter app and future mobile apps can call them. Pages call `server/` directly.
- Database: MySQL 8 through Drizzle ORM (`server/db/schema.ts`, migrations in `server/db/migrations`, applied on
  start). All database code stays inside `server/`, so moving to another database later touches only that folder.
  `docker compose up mysql` starts a local MySQL for development and tests.
- Sign-in: Bearer tokens for other clients; httpOnly cookies for the web app (`set_cookie: true` at login).
  `lib/api/client.ts` adds the `X-NJ-CSRF` header to state-changing calls.
- Modules: `auth`, `limits`, `audit`, `app-settings`, `seed`, `llm` (models, encrypted keys, prompts), `studio` (chats,
  plan and generate), `projects`, `files` (generated HTML stored per owner, guarded view and download), `collab` (styles,
  shares, forks, comments), `admin`, `email` (outbox over SMTP), `retention`, `jobs`.
- Background jobs (queued email, removing old prompts and uploads) run inside the server every
  `JOBS_INTERVAL_MINUTES` (`instrumentation.ts`), so there is no cron job to set up.
- Colours and fonts come from `flutter_app/lib/core/theme/studio_colors.dart` (see `app/globals.css`), dark or light by system setting.

## Run

```bash
cp .env.example .env.local   # then set JWT_SECRET and the default passwords
docker compose up -d mysql   # from the repository root: local MySQL on port 3306
npm install
npm run dev                  # http://localhost:3000
```

| Script | What |
|---|---|
| `npm run build` / `npm start` | Production build and the standalone server (`.next/standalone/server.js`). |
| `npm run typecheck`, `npm run lint` | TypeScript and ESLint. |
| `npm test` | Unit tests (Vitest, `tests/`) against MySQL: each worker uses its own `nj_test_N` database. Set `MYSQL_TEST_URL` for a server other than the local one. |
| `npm run e2e` | Browser tests (Playwright, `e2e/`) against the built server: run `npm run build` first. |
| `npm run db:generate` | After changing `server/db/schema.ts`: writes the next SQL migration. |
| `npm run api:types` | Regenerates `lib/api/schema.d.ts` from the old FastAPI schema (only during the move). |

Docker: `docker compose up --build` from the repository root runs the app on http://localhost:3000.
