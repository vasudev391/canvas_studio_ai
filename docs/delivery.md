# 4. Delivery: analysis, plan, build, deploy and maintenance

How the studio got to where it is, what's left, and how to release, run and look after it.
Setup for developers is in [setup.md](setup.md); how the code works is in [architecture.md](architecture.md) and
[workflows.md](workflows.md).

## 4.1 Analysis: the problem and the decisions

**Problem.** NJ's designers and developers spend days turning requirement documents (SRS/BRD) and screenshots into
first screens. The studio turns a request, a document or a screenshot into a clickable HTML prototype in minutes, using
NJ's own self-hosted model (Qwen on vLLM), so no data leaves the company network.

**Users.** Designers and developers (make screens), reviewers (view and comment on shared chats), admins (accounts,
limits, models, audit).

**Constraints.**

- On-premises only: no cloud AI, no CDNs in generated screens, no outside fonts or scripts.
- Each person's work is private unless they share it; admins can see it, and every such look is audited.
- Usage has to be capped per person (monthly and daily) because model capacity is shared.
- The repository is public: no secrets or real client data in it.

**Decisions so far** (Dec 2026, in order):

| Decision | Chosen | Instead of | Why |
|---|---|---|---|
| Studio front end | Next.js | Flutter web app | One web stack; Flutter stays only as a *target* (reference projects) |
| Backend | Inside the same Next.js project (`web/server/`) | Separate FastAPI service | One codebase, one deploy; modules stay framework-free so they can become a separate API for mobile later |
| Hosting model | Node server (`output: 'standalone'`) | Static export | Clean URLs (`/chat/[id]`), server-side API, httpOnly cookie sessions |
| Generated HTML | Files on the server, served only through guarded routes, downloadable, zip per chat | HTML in the database, public static files | Easy backup and download; access checked on every read |
| Database | PostgreSQL by default (embedded PGlite when no server), MySQL 8 as an option | Convex; MySQL only | No install for development; works with what IT already runs |
| Data at cutover | Start fresh | Migrate FastAPI data | The old system held only test data |
| Sessions | Short JWT + rotating refresh token, httpOnly cookies + CSRF header for the web | Tokens in localStorage | Scripts (including generated ones) can't steal a session |
| Planning | Plan with questions first, build after approval | Build at once | Better first screens, fewer wasted generations (plans don't count against limits) |

## 4.2 Plan and status

| Phase | Scope | Status |
|---|---|---|
| 0 | `web/` scaffold: Next.js 16.5, TypeScript, Tailwind 4, lint, tests | Done |
| 1–3 | Backend ported from FastAPI into `web/server/`: auth, limits, models, studio, files, projects, collab, admin, email, jobs. Guarded HTML files. PostgreSQL + MySQL. | Done (108 tests) |
| 4a | Screens: sign-in, studio shell, home, chat workspace (plan, approve, preview, revisions, download), history, change password | Done |
| 4b | Document uploads (PDF/Word/Excel/PowerPoint), projects, settings, shared styles, sharing, comments, copies, full admin panel | Done (browser-checked at desktop and phone width) |
| 5 | Prototypes page (all generated screens in one gallery) | Not started (placeholder page) |
| 6 | Live updates (server-sent events) so shared viewers see new revisions and comments without reloading | Proposed |
| 7 | Hardening and release: HTML files removed with retention, backups automated, load test against the real Qwen server, PR into the main line | Next |

**Known gaps** to keep in mind:

- `/prototypes` is a placeholder.
- Retention removes old messages and uploads but **not** chats, revisions or their HTML files.
- `password_resets` is unused: admins reset passwords with a one-time password.
- Background jobs run inside each server process. With more than one instance, run jobs on one only
  (`JOBS_INTERVAL_MINUTES=0` on the others).
- PGlite (embedded database) is for one process only. Use a PostgreSQL or MySQL server in production.
- No live updates yet: other people's new comments appear after a reload.

## 4.3 Design principles (for anyone adding features)

1. **Logic in `server/`, never in route files or components.** A route reads input, calls one server function, returns
   JSON. That keeps every feature reachable from a future mobile API.
2. **Same path, same JSON** as the documented API ([architecture.md](architecture.md#27-api-reference)). Additive changes only; don't rename fields clients read.
3. **Check access in the server function**, not only in the UI. Unknown or not-yours is 404.
4. **Every admin change is audited** with before and after.
5. **Both databases, always.** Change both schema files and generate both migrations.
6. **Every UI state**: loading, empty, error (with Retry), long content, phone width, keyboard only.
7. **No new dependency without a reason** written in the PR. UI is our own components.
8. **Nothing secret in the repo.** Settings come from the environment.

## 4.4 Build and release

### Branches and reviews

- Work happens on feature branches off `nextjs` (until it merges into the main line), then a pull request.
- A PR must pass: `npm run typecheck`, `npm run lint`, `npm test` (and `npm run test:mysql` when you touched SQL or a
  schema), `npm run build`, and `npm run e2e`.
- UI changes: attach a desktop and a phone screenshot to the PR.
- Database changes: the PR includes both migration files; say if the migration is slow on big tables.

### Building a release

```bash
cd web
npm ci
npm run typecheck && npm run lint && npm test
npm run build            # → .next/standalone/ (server.js + only the needed node_modules), public/ and static/ copied in
npm run e2e              # browser tests against that build
```

The build output is self-contained: copy `.next/standalone/` to a machine with Node 22 and run `node server.js`.
The Docker image (`web/Dockerfile`) does the same in two stages (`node:22-alpine`), runs as the `node` user, and keeps
data in the `/data` volume.

Tag releases on the main line as `vYYYY.MM.DD` (or semver once there are outside users) and write what changed in the
release notes, especially migrations and new settings.

## 4.5 Deploy

### What production needs

| Part | Recommendation |
|---|---|
| App server | 1 Linux VM or container host, 2 vCPU, 4 GB RAM is plenty for a team; Node 22 or Docker |
| Database | PostgreSQL 15+ (or MySQL 8.4) managed by IT, with daily backups |
| Files | `STORAGE_DIR` on persistent disk (or a mounted volume), backed up with the database |
| Model | The vLLM server reachable from the app server (not from browsers) |
| Mail | NJ's SMTP relay (optional; without it mail just waits in the outbox) |
| Front door | nginx (or the company load balancer) with HTTPS |

### Option A: Docker

```bash
# on the server, in the repo root
cp web/.env.example web/.env       # set the values below, keep the file readable only by the deploy user
docker compose up -d --build
```

Production values in `web/.env`:

```bash
DATABASE_URL=postgres://nj_studio:<password>@db.internal:5432/nj_studio
JWT_SECRET=<48+ random characters>
KEY_ENCRYPTION_KEY=<another random secret>   # so rotating JWT_SECRET doesn't lose model keys
COOKIE_SECURE=true                           # remove the COOKIE_SECURE "false" line from docker-compose.yml for production
APP_URL=https://canvas.njgroup.in
LLM_API_URL=http://qwen.internal:8000/v1
LLM_MODEL=<model name>
SMTP_HOST=… SMTP_PORT=587 SMTP_USER=… SMTP_PASSWORD=… SMTP_FROM=canvas@njgroup.in
DEFAULT_ADMIN_PASSWORD=<only for the first start; remove afterwards>
```

### Option B: Node with systemd

```ini
# /etc/systemd/system/nj-canvas.service
[Unit]
Description=NJ Canvas AI Studio
After=network.target

[Service]
User=njcanvas
WorkingDirectory=/opt/nj-canvas/standalone
EnvironmentFile=/etc/nj-canvas.env
Environment=NODE_ENV=production PORT=3000 HOSTNAME=127.0.0.1
ExecStart=/usr/bin/node server.js
Restart=always

[Install]
WantedBy=multi-user.target
```

Copy `web/.next/standalone/` to `/opt/nj-canvas/standalone/`, then `systemctl enable --now nj-canvas`.

### nginx in front

```nginx
server {
  listen 443 ssl http2;
  server_name canvas.njgroup.in;
  ssl_certificate     /etc/ssl/nj/canvas.crt;
  ssl_certificate_key /etc/ssl/nj/canvas.key;

  client_max_body_size 60m;          # uploads (match the plan's max_upload_mb, plus room for base64)
  proxy_read_timeout   240s;         # a build can take up to the model timeout (180 s by default)

  location / {
    proxy_pass http://127.0.0.1:3000;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;   # the app logs this IP in audits and sign-ins
    proxy_set_header X-Forwarded-Proto https;
  }
}
server { listen 80; server_name canvas.njgroup.in; return 301 https://$host$request_uri; }
```

### First start checklist

1. The database exists and the app's user can create tables (migrations run at start).
2. Start once with `DEFAULT_ADMIN_PASSWORD` set; sign in, change the password, then **remove** that variable.
3. Admin → Settings: decide `signup_open` and `allowed_domains` (e.g. `njgroup.in`); set retention.
4. Settings → AI model servers: test the connection.
5. Admin → Plans and limits: set the default plan for the team's model capacity.
6. Check `https://<host>/api/health` returns `{"ok":true}`.

## 4.6 Maintenance

### Backups

| What | How | How often |
|---|---|---|
| Database | `pg_dump -Fc nj_studio > nj_studio-$(date +%F).dump` (MySQL: `mysqldump --single-transaction nj_studio`) | Daily, keep 30 days |
| Files | `STORAGE_DIR` (`html/`, `uploads/`): `rsync` or volume snapshot, **at the same time** as the database | Daily |
| Settings | The env file, in the company secret store (not in git) | On change |

Test a restore every quarter: restore both into a spare machine and open a few chats.
With PGlite, stop the app before copying the data folder.

### Monitoring

- **Health**: poll `/api/health` every minute; alert after 3 failures.
- **Logs**: the server writes to stdout: unexpected errors (`console.error` from `errorResponse`) and
  `[jobs] sent N email(s), removed N old row(s)`. With systemd: `journalctl -u nj-canvas`; with Docker:
  `docker compose logs -f web`.
- **Usage and model health**: Admin → Overview shows success rate, average seconds and recent failures. A falling success
  rate or rising seconds usually means the model server is overloaded or down.
- **Audit**: Admin → Audit log; check admin actions weekly.

### Upgrades

- **App**: build, run the tests, deploy; migrations run on start. Take a backup first if the release has a migration.
- **Next.js / React / Drizzle**: one at a time, on a branch. Read the upgrade notes (Next ships its own docs under
  `node_modules/next/dist/docs/`), run the full test suite and the browser tests, and check the pages at phone width.
- **Node**: stay on the active LTS line; update the Docker base image at the same time.
- **Model**: adding a new model in Settings doesn't need a deploy. Test the connection, try a plan and a build, then make it active.

### Rotating secrets

| Secret | How | Effect |
|---|---|---|
| `JWT_SECRET` | Change and restart | Everyone signs in again. Model keys are safe only if `KEY_ENCRYPTION_KEY` is set. |
| `KEY_ENCRYPTION_KEY` | Change, restart, then re-enter each model's API key in Settings | Old encrypted keys can't be read |
| Database password | Change in the database and the env file, restart | none |
| SMTP password | Change in the env file, restart | Queued mail is sent on the next run |
| A person's password | Admin → Users → person → Reset password | Their sessions end |

### Routine checklist

**Daily (automatic)**: backups ran; health check green; `[jobs]` lines appear in the logs.

**Weekly**: approve or reject pending accounts; read the audit log; look at Overview for failures; check disk space
of `STORAGE_DIR` and the database.

**Monthly**: review plans and top-ups against model capacity; check `email_outbox` for `failed` rows; update
dependencies (`npm outdated`) on a branch; confirm retention matches company policy.

**Quarterly**: restore test; review who has admin roles; review allowed email domains; rotate the database and SMTP
passwords.

### When something breaks

| Symptom | Look at |
|---|---|
| Everyone gets "The model failed" | The model server: `curl $LLM_API_URL/models` from the app server; Settings → Test connection |
| Builds time out at the proxy | nginx `proxy_read_timeout` lower than the model timeout |
| People are signed out all the time | `COOKIE_SECURE=true` without HTTPS, or the clock on the server is wrong (JWT expiry) |
| No emails | `SMTP_HOST` unset; `email_outbox` rows stuck in `queued` or `failed` |
| "You've used N of N generations" | Expected limit; Admin → person → top-up or a bigger plan |
| A screen won't open (404) | The HTML file under `STORAGE_DIR/html/…` is missing (restore from backup), or the reader has no access |
| Start fails with a migration error | A migration half-applied: restore the backup, fix, start again. Never edit an applied migration file. |
