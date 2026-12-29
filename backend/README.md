# NJ Canvas AI — backend (FastAPI)

Accounts, admin panel API, usage limits and model calls for the studio app.
Design: `docs/superpowers/specs/2026-12-10-admin-panel-design.md`.

## One database on a developer PC

From the project folder:

| Command | What it does |
|---|---|
| `bash run.sh` | Backend (port 8100) + `flutter run` (port 8090) |
| `bash build-web.sh`, then `bash serve-web.sh` | Release web build and backend together at http://localhost:8100 |
| `bash setup-qwen.sh [model]` | Installs Ollama in the home folder and a small Qwen, tests it, and sets it in `dev_accounts.env` |
| `python3 backend/to_postgres.py` | Exports the data as a `.sql` file for PostgreSQL |
| `python3 backend/to_postgres.py --copy` | Copies the data into `POSTGRES_URL` (`--replace` overwrites what is there) |

All of them use `../studio-data/`, next to the project folder: `studio.db`, `files/` (uploads) and
`server.env` (this PC's keys). Back up that whole folder. Accounts and the AI model come from
`flutter_app/dev_accounts.env`. Set `NJ_DATA_DIR` to keep the data elsewhere.

To run on PostgreSQL afterwards, set `DATABASE_URL` in `server.env`. On a new server, also carry over
`KEY_ENCRYPTION_KEY` (saved model API keys need it) and copy `files/` to `STORAGE_DIR`.

## Error monitoring

- **Admin → Errors** lists every failure in the app, the server and the AI model: one row per bug, with a count, the number of
  people hit, the page or API route and the stack. Mark a bug fixed; it reopens by itself if it happens again.
- **Copy report** gives all open errors as text for a ticket or an AI assistant.
- `studio-data/logs/server.log` has the server's warnings and errors (5 files of 2 MB at most).
- In the app, call `reportError(e, st)` in any `catch` that shows a message. It does nothing in local mode and tests.
- Emails, tokens, passwords, long numbers and files are masked, and request bodies are never stored (`services/errors.py`).

## Run it by hand (the backend VM)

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

`.env` is in `.gitignore`. Never commit it — the repository is public.

### Connect the app

```bash
cd flutter_app
flutter run -d chrome --web-port 8080 --dart-define=LOCAL_MODE=false --dart-define=API_BASE_URL=http://localhost:8000
```

Then sign in as an admin, open **Admin → AI models** and add the Qwen server (the backend calls it, not the browser).
Its address must lead to this computer or a private network address; any other one is refused.

### Housekeeping (emails, deleting old data)

The server does it itself while it runs: it sends queued emails every 5 minutes, and once a day it deletes prompts and
uploads older than the retention setting (default 180 days).

### Run as a service (backend VM)

`/etc/systemd/system/nj-canvas.service`:

```ini
[Unit]
Description=NJ Canvas AI backend
After=network.target postgresql.service

[Service]
WorkingDirectory=/opt/nj-canvas/backend
ExecStart=/opt/nj-canvas/backend/.venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000 --workers 1
Restart=always
User=njcanvas

[Install]
WantedBy=multi-user.target
```

Keep it at one worker: usage limits, waiting requests and housekeeping are looked after inside that one process.

## Tests

```bash
pytest -q
TEST_POSTGRES_URL=postgresql://… pytest -q   # the same tests on PostgreSQL; use an EMPTY throwaway database, all tables are dropped
```

## Layout

- `app/models` — database tables · `app/schemas` — request shapes
- `app/routers` — `auth`, `me`, `studio` (chats, generate, projects), `llm` (AI models), `admin`
- `app/services` — `auth` (passwords, tokens, lockout), `limits`, `audit`, `llm_client`, `email`, `retention`
- `alembic/` — database migrations (`alembic revision --autogenerate -m "…"` after changing a model)
