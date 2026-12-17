# 1. Setup and configuration

How to get NJ Canvas AI Studio running on your machine, configure it, and run its tests.
Everything lives in `web/`: the pages, the API and the database code are one Next.js project.

> Next: [architecture.md](architecture.md) explains how the parts fit together. Design kits on your own servers: [kits-quickstart.md](kits-quickstart.md).

## 1.1 What you need

| Tool | Version | Why |
|---|---|---|
| Node.js | 22 LTS (20.9 is the minimum for Next.js 16) | Runs the app, the build and the tests |
| npm | comes with Node | Installs packages (`package-lock.json` is committed) |
| Git | 2.40+ | Source code |
| An OpenAI-compatible model server | vLLM, Ollama, LM Studio or llama.cpp | Generates the screens. NJ uses Qwen on vLLM. The app runs without one, but planning and building fail with "No AI model is set up yet". |
| Docker + Docker Compose | optional | To run the app as a container, or a local MySQL for MySQL tests |
| MySQL 8.4 or PostgreSQL 15+ | optional | Only if you don't want the embedded database |
| Chromium | optional | For the browser tests (`npx playwright install chromium`) |

You do **not** need Python, Flutter or a separate database server for day-to-day work.
With no `DATABASE_URL` (or `pglite:<folder>`), an embedded PostgreSQL (PGlite) runs inside Node.

## 1.2 First run

```bash
git clone https://github.com/vasudev391/canvas_studio_ai.git
cd canvas_studio_ai
git checkout nextjs
cd web
npm install
cp .env.example .env.local        # never committed
```

Edit `.env.local`. These three settings are all you need to start:

```bash
JWT_SECRET=<a random string, at least 32 characters>   # e.g. `openssl rand -base64 48`
DEFAULT_ADMIN_PASSWORD=<pick one>                       # creates the admin on first start
DEFAULT_USER_PASSWORD=<pick one>                        # creates a plain user on first start
```

Then:

```bash
npm run dev            # http://localhost:3000
```

On first start the server:

1. Opens the database and applies the migrations in `server/db/migrations/<pg|mysql>/` (`server/db/client.ts → openDatabase`).
2. Runs `server/seed/index.ts → seed`:
   - creates the **Default** usage plan (100 generations a month, 20 a day, 25 MB uploads);
   - creates the admin (`DEFAULT_ADMIN_EMAIL`, role `super_admin`) and the user (`DEFAULT_USER_EMAIL`, role `user`), but only when their password is set;
   - adds the model from `LLM_API_URL` / `LLM_MODEL` as the active model, if set.
3. Schedules the background jobs (`instrumentation.ts`).

Sign in with either account. Both must choose a new password at first sign-in (`must_change_password`).

> The seed never overwrites an existing account. Changing `DEFAULT_ADMIN_PASSWORD` later does nothing; reset passwords in the admin panel instead.

## 1.3 Connect the AI model

Two ways, use either:

- **In `.env.local`** (simplest, kept in step on every start):
  ```bash
  LLM_API_URL=http://<qwen-host>:8000/v1
  LLM_MODEL=Qwen/Qwen3-32B
  LLM_API_KEY=            # only if the server needs one
  LLM_READS_IMAGES=false  # true only for a vision model (e.g. Qwen-VL) that reads screenshots
  ```
- **In the app**: sign in as admin → Settings → AI model servers → Add. You can test the connection before you save. API keys are stored encrypted (AES-256-GCM, see `server/llm/secrets.ts`).

To try the app without a real model, run any server that answers `POST /v1/chat/completions` in the OpenAI format.

**How the app talks to Qwen** (`server/llm/client.ts`):

- Every call is streamed. The model's "Time limit" is an idle limit: the call stops when the model sends nothing for that long (180 s by default), with a 15-minute ceiling (`max_seconds`).
- Qwen models get Qwen's recommended sampling: 0.7 / top_p 0.8 / top_k 20 without thinking, 0.6 / 0.95 / 20 with it. Screens are always built without thinking. Plans and BRD reading think when "Thinking" is Medium or High.
- Plans and BRD screen lists ask for JSON of a fixed shape (`response_format: json_schema`). A server that rejects it is asked again without it.
- Each request is fitted to the model's context window, read from vLLM's `/v1/models` (`max_model_len`). Long documents are shortened, and a request that can't fit is refused before anything is saved.
- A cut-off answer (`finish_reason: length`) is continued once. A page that is cut off or loads files from outside is sent back once for repair.

Advanced settings, set through the API (`PATCH /api/llm/providers/{id}`), are kept in the model's settings: `sampling` (per task: `{ "plan": {...}, "build": {...}, "srs": {...} }` with `temperature`, `top_p`, `top_k`, `min_p`, `presence_penalty`), `context_tokens` (overrides the window), `structured_output: false`, `max_output_tokens` (8192), `max_seconds` (900).

Recommended vLLM flags for Qwen3: `--reasoning-parser qwen3` (thinking comes back separately) and a `--max-model-len` that fits your GPUs.

## 1.4 Every setting

All settings come from environment variables, checked at start-up by `server/config.ts` (zod). A missing or invalid value stops the server with a readable message.

| Variable | Default | What it does |
|---|---|---|
| `DATABASE_URL` | empty | Which database. Empty: embedded PostgreSQL **in memory** (lost on restart). `pglite:.data/db`: embedded PostgreSQL on disk. `postgres://user:pass@host:5432/db`: a PostgreSQL server. `mysql://user:pass@host:3306/db`: a MySQL 8 server. |
| `JWT_SECRET` | none (required, ≥32 chars) | Signs the access tokens. Changing it signs everyone out. |
| `KEY_ENCRYPTION_KEY` | empty → `JWT_SECRET` | Encrypts model-server API keys. If you change it, re-enter saved keys. |
| `ACCESS_MINUTES` | 15 | Lifetime of an access token |
| `REFRESH_DAYS` | 7 | Lifetime of a refresh token (the "stay signed in" period) |
| `DEFAULT_ADMIN_EMAIL` / `DEFAULT_ADMIN_PASSWORD` | `johndeo@gmail.com` / empty | First super admin, created only when the password is set |
| `DEFAULT_USER_EMAIL` / `DEFAULT_USER_PASSWORD` | `catdeo@gmail.com` / empty | First plain user, same rule |
| `LLM_DISPLAY_NAME` | Qwen on NJ server | Name shown in the model picker |
| `LLM_PROVIDER` | vllm | The server kind, e.g. `vllm` or `ollama`. With `vllm` and a Qwen model the app sends Qwen's thinking switch and `top_k`/`min_p` (see 1.3). |
| `LLM_API_URL` / `LLM_MODEL` / `LLM_API_KEY` | empty | The model added at start-up |
| `LLM_READS_IMAGES` | false | Send screenshots to the model. Only for vision models such as Qwen-VL: text-only models (e.g. Qwen3-32B) reject them. |
| `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD`, `SMTP_FROM` | empty, 587 | Outgoing mail. With no `SMTP_HOST`, mail stays queued in `email_outbox`. |
| `APP_URL` | http://localhost:3000 | Used in links inside emails |
| `TIMEZONE` | Asia/Kolkata | Where "today" and "this month" start for usage limits |
| `STORAGE_DIR` | storage | Generated HTML (`html/`) and uploads (`uploads/`). Back this up. |
| `COOKIE_SECURE` | true | Session cookies only over HTTPS. Set `false` for local http only. |
| `JOBS_INTERVAL_MINUTES` | 5 | How often queued email is sent and old prompts and uploads are removed. 0 turns it off. |
| `LEGACY_API_ORIGIN` | unset | Only during the move: unknown `/api` routes fall through to the old FastAPI server. Leave unset. |

`DATABASE_URL` must be in the environment **before** the server starts: the database type is chosen once at import (`server/db/schema/index.ts → DIALECT`).

## 1.5 PostgreSQL or MySQL

PostgreSQL is the default; MySQL 8 is supported the same way.

| | PostgreSQL | MySQL |
|---|---|---|
| Schema file | `server/db/schema/pg.ts` | `server/db/schema/mysql.ts` |
| Migrations | `server/db/migrations/pg/` | `server/db/migrations/mysql/` |
| Local server | none needed (PGlite) | `docker compose --profile mysql up -d mysql` |
| Example URL | `pglite:.data/db` | `mysql://nj:nj-local-dev@127.0.0.1:3306/nj_studio?allowPublicKeyRetrieval=true` |

For MySQL in production, connect over TLS: `?ssl={"rejectUnauthorized":true}`. The app creates the database if it doesn't exist.

## 1.6 Scripts

Run from `web/`:

| Command | What it does |
|---|---|
| `npm run dev` | Development server with hot reload |
| `npm run typecheck` | TypeScript, strict |
| `npm run lint` | ESLint (Next.js + React hooks rules, including the React Compiler checks) |
| `npm test` | 108 unit and API tests (Vitest) on a fresh in-memory PostgreSQL per test |
| `npm run test:mysql` | The same tests on MySQL (needs the MySQL container or `MYSQL_TEST_URL`) |
| `npm run build` | Production build into `.next/standalone/` |
| `npm start` | Runs the production build (`node .next/standalone/server.js`) |
| `npm run e2e` | Browser tests (Playwright, `e2e/`) against the production build: run `npm run build` first |
| `npm run db:generate` | After changing **both** schema files, writes the next migration for each database |

Before you push: `npm run typecheck && npm run lint && npm test`.

## 1.7 Changing the database

1. Change the table in **both** `server/db/schema/pg.ts` and `server/db/schema/mysql.ts`. `tests/schema-parity.test.ts` fails if they differ.
2. `npm run db:generate`, which writes `server/db/migrations/pg/000N_*.sql` and `server/db/migrations/mysql/000N_*.sql`.
3. Read both SQL files, then commit them with the schema change.
4. The next server start applies them (`openDatabase → migrate`). Migrations only go forward; to undo one, write a new one.

## 1.8 Running with Docker

From the repository root:

```bash
cp web/.env.example web/.env      # set JWT_SECRET and the passwords
docker compose up --build         # http://localhost:3000
```

The `data` volume holds the embedded database (`/data/db`), generated HTML and uploads (`/data/storage`). See [delivery.md](delivery.md#53-deploy) for production.

## 1.9 Common problems

| You see | Cause and fix |
|---|---|
| `JWT_SECRET: Set JWT_SECRET (at least 32 characters)` | `.env.local` is missing or the secret is too short |
| `DATABASE_URL must be set in the environment before start-up` | You changed `DATABASE_URL` without restarting, or set it after import. Restart the server. |
| Signing in works but every page goes back to /login | `COOKIE_SECURE=true` on plain http. Set it to `false` locally. |
| "No AI model is set up yet" | Set `LLM_API_URL` / `LLM_MODEL`, or add a model in Settings |
| "Couldn't reach the model server at …" | The model URL is wrong or unreachable from the server (not from your browser) |
| "The model didn't send a plan" | The model answered without JSON. Try again, or turn off Plan first. |
| "Public Key Retrieval is not allowed" on MySQL | Add `?allowPublicKeyRetrieval=true` (local only) or connect over TLS |
| Data gone after restart | `DATABASE_URL` is empty (in-memory). Use `pglite:.data/db` or a server. |
| Stale route types after deleting a page | `rm -rf .next/types .next/dev/types && npx next typegen` |
