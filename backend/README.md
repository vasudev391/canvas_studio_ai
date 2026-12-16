# NJ Canvas AI — backend (FastAPI)

Accounts, admin panel API, usage limits and model calls for the studio app.
Design: `docs/superpowers/specs/2026-12-10-admin-panel-design.md`.

## Run it (developer laptop or the backend VM)

```bash
cd backend
python3.12 -m venv .venv
source .venv/bin/activate            # Windows: .venv\Scripts\activate
pip install -r requirements.txt
cp .env.example .env                 # then edit .env (see below)
alembic upgrade head                 # creates the tables
uvicorn app.main:app --host 0.0.0.0 --port 8000
```

Check it: open http://localhost:8000/api/health → `{"ok": true}`. API docs: http://localhost:8000/docs.

### What to put in `.env`

| Setting | What |
|---|---|
| `JWT_SECRET` | Long random text: `python -c "import secrets;print(secrets.token_urlsafe(48))"` |
| `DEFAULT_ADMIN_PASSWORD`, `DEFAULT_USER_PASSWORD` | Passwords for `johndeo@gmail.com` (super admin) and `catdeo@gmail.com` (user). Accounts are created on first start only if set. Both must change their password at first sign-in. |
| `LLM_DISPLAY_NAME`, `LLM_PROVIDER`, `LLM_API_URL`, `LLM_MODEL`, `LLM_API_KEY`, `LLM_READS_IMAGES` | The AI model everyone starts with. When `LLM_API_URL` is set it is created on start, made active if no other model is, and updated whenever this file changes. `LLM_READS_IMAGES` defaults to true. The key is stored encrypted. |
| `DATABASE_URL` | SQLite for the demo (default). PostgreSQL: `postgresql+psycopg://user:pass@host:5432/nj_studio` |
| `CORS_ORIGINS` | Where the Flutter web app runs, e.g. `["http://localhost:8080"]` |
| `SMTP_*`, `APP_URL` | NJ mail relay for approval emails. Leave empty and emails just wait in the queue. |
| `STORAGE_DIR` | Where uploads and generated screens are kept (default `storage/`). Generated HTML goes to `storage/html/<user>/<chat>/<revision>.html`. Never serve this folder directly: files are only reachable through the guarded endpoints below. Back it up with the database. |
| `COOKIE_SECURE` | `true` (default) marks the web app's session cookies Secure, so they need HTTPS. Set `false` only for local http. |

`.env` is in `.gitignore`. Never commit it — the repository is public.

### Connect the app

```bash
cd flutter_app
flutter run -d chrome --web-port 8080 --dart-define=LOCAL_MODE=false --dart-define=API_BASE_URL=http://localhost:8000
```

Then sign in as an admin, open **Admin → AI models** and add the Qwen server (the backend calls it, not the browser).

### Generated screens: who can open and download them

Every generated screen is saved as an `.html` file on the server, never in a public folder. These endpoints check who is asking on every request:

| Endpoint | What |
|---|---|
| `GET /api/revisions/{id}/html` | Opens the screen (for the preview frame). Sent with a `sandbox` CSP, `nosniff` and `no-store`, so the page can't act as the studio even if opened directly. |
| `GET /api/revisions/{id}/download` | The same file as a download, named `<chat>-<revision>.html`. |
| `GET /api/chats/{id}/download` | Every revision of the chat as one `.zip`. |

Allowed: the chat's owner, people it is shared with (until the share is revoked), and admins (each admin read is written to the audit log). Anyone else gets 404. Revisions made before this change keep their HTML in the database and are served the same way.

Sign-in: the Flutter app sends `Authorization: Bearer <access>`. The web app signs in with `"set_cookie": true` and gets httpOnly cookies (`nj_access` on `/api`, `nj_refresh` on `/api/auth`); with a cookie, every request other than GET needs the header `X-NJ-CSRF: 1`.

### Housekeeping (emails, deleting old data)

Run every 5 minutes from cron or a systemd timer:

```bash
*/5 * * * * cd /opt/nj-canvas/backend && .venv/bin/python -m app.jobs
```

It sends queued emails and deletes prompts and uploads older than the retention setting (default 180 days).

### Run as a service (backend VM)

`/etc/systemd/system/nj-canvas.service`:

```ini
[Unit]
Description=NJ Canvas AI backend
After=network.target postgresql.service

[Service]
WorkingDirectory=/opt/nj-canvas/backend
ExecStart=/opt/nj-canvas/backend/.venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000 --workers 2
Restart=always
User=njcanvas

[Install]
WantedBy=multi-user.target
```

## Tests

```bash
pytest -q
```

## Layout

- `app/models` — database tables · `app/schemas` — request shapes
- `app/routers` — `auth`, `me`, `studio` (chats, generate, projects), `llm` (AI models), `admin`
- `app/services` — `auth` (passwords, tokens, lockout), `limits`, `audit`, `llm_client`, `email`, `retention`
- `alembic/` — database migrations (`alembic revision --autogenerate -m "…"` after changing a model)
