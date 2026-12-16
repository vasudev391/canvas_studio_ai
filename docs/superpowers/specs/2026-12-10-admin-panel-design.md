# Admin panel, user accounts and backend — design

Date: 2026-12-10 · Status: **draft, waiting for approval** · Owner: Vasudev Vyas (lead)

## 1. Why

NJ Canvas AI (NJGroup AI UI Studio) is moving from a one-person demo to a tool that several
NJ people use at once on one self-hosted Qwen server. That needs:

- **Accounts**: users and admins sign in; later, people sign up and an admin approves them.
- **Control**: an admin can enable or disable people and limit how much each person generates,
  because the GPU server is shared and slow (27B model).
- **Visibility**: an admin can see who uses it, for what, how often, and what came out — for the
  hackathon's business-value story (measured use) and for day-to-day running.

Two tracks run in parallel:

1. **Demo track (now):** the Flutter app gets the login tabs and the full admin panel, working in
   local mode (one browser) with the two default accounts. Good for showing the flow this week.
2. **Real track (next 4–5 weeks):** a Python FastAPI backend with a database. Same screens, same
   API contract. Switching is one flag (`LOCAL_MODE=false`).

## 2. What others do (research, Dec 2026)

| Product | How usage is limited | Admin side |
|---|---|---|
| **v0 (Vercel)** | Credits per person per month (Team: $30 of credits per user per month); extra purchased credits shared by the team | Team plan has central billing and sharing; SSO on Enterprise. Teams have asked for moving credits between members or topping up one person, which v0 doesn't offer yet. |
| **Google Stitch** | Per Google account: reported 350 Standard + 50 Experimental generations a month; newer reports describe a daily credit pool that resets at midnight GMT | No admin console; each account stands alone. |
| **Cursor Teams** (same pattern as ChatGPT/Claude Team) | Per-seat limits + admin-set spend limits | Admins add/remove members, change roles, set usage limits, see team analytics; members see only their own usage. |

What we take from this:

- **Count generations per person**, with a **monthly and a daily** cap (Stitch-style), shown to the
  user as a meter.
- **Admin can top up or reset one person** (the gap v0 users complain about).
- **Two roles to start**: admin and user; users see only their own data and usage.
- **Analytics + audit log** for admins; SSO later (NJ's provider is still an open question).

## 3. Goals, non-goals, anti-goals

**Goals**
- Login screen with **User** and **Admin** tabs; email + password.
- Admin: approve / reject sign-ups, enable / disable users, change role, reset password.
- Admin: monitor users (last active, generations, failures), analytics (daily use, top users, model
  latency, success rate), each user's history (chats, prompts, revisions, uploads, projects).
- Admin: usage plans and per-user limits (monthly, daily, upload size, which models).
- Everything saved: users, logins, prompts, answers, revisions, uploads, projects, usage, admin actions.
- Later in the same design: self sign-up → pending → admin approves → approval email.

**Non-goals (for now)**
- Billing / money. Limits are counts, not rupees.
- Teams / departments as separate spaces (a `department` field is enough).
- SSO (planned; NJ provider unknown).

**Anti-goals (would make it a failure even if it works)**
- **Passwords in the public GitHub repo.** Default accounts come from a local file or server
  environment that is never committed.
- **Limits or admin checks that only the app enforces** in server mode. The backend must check
  every request; the app only shows what the backend decides.
- Storing client personal data from BRDs, or showing it in analytics.

## 4. Approaches considered

| | Picked? | Why |
|---|---|---|
| **A. FastAPI backend + database, app switches to it** | ✅ (real track) | Real shared accounts, limits and analytics; matches the plan in `nj-ui-studio-CLAUDE.md`; Python has the AI and document libraries. |
| **B. App-only admin in local mode** | ✅ (demo track only) | Fast to show; sees only accounts on that browser and is not secure. Kept as a demo, clearly labelled. |
| C. Java Spring Boot backend | ❌ | Strong for enterprise auth, but slower to build and adds more setup for the AI and document work. Revisit only if NJ IT requires Java for hosting; the API contract below stays the same either way. |
| D. Firebase / Supabase cloud | ❌ | Breaks the on-premises, no-cloud rule. |

## 5. Roles and permissions

| Can… | User | Admin | Super admin |
|---|:-:|:-:|:-:|
| Use the studio, see own chats, usage and projects | ✅ | ✅ | ✅ |
| See all users, history, prompts, designs, analytics | | ✅ | ✅ |
| Approve / reject / enable / disable users | | ✅ | ✅ |
| Set limits and plans | | ✅ | ✅ |
| Configure AI model servers (server mode) | | ✅ | ✅ |
| Make or remove admins; change app settings (sign-up on/off, email domains, retention) | | | ✅ |

Account **status**: `pending` (signed up, waiting) → `active` → `disabled` (admin turned off) ·
`rejected`. Only `active` accounts can sign in.

## 6. Sign-in, sign-up and the default accounts

- **Login screen**: two tabs, **User login** and **Admin login**. Same email + password form; the
  Admin tab only lets in accounts with role admin/super admin and opens the admin panel. A user
  trying the Admin tab gets "This account isn't an admin".
- **Passwords**: Argon2 hashes on the server (never stored or logged in plain text). 5 wrong tries
  locks the account for 15 minutes. Minimum 10 characters, letters + number + symbol.
- **Sessions**: short access token (JWT, 15 min) + refresh token (7 days, stored hashed, revoked on
  sign-out, disable or password change). Disabling a user ends their sessions at once.
- **Default accounts** (as requested):
  - Admin: `johndeo@gmail.com` (super admin) · User: `catdeo@gmail.com` (user)
  - Passwords are **not in the code**. Demo: `flutter run --dart-define-from-file=dev_accounts.json`
    (file is in `.gitignore`; `dev_accounts.example.json` shows the shape). Server: `.env` on the
    server creates them on first start. Both are flagged `must_change_password` with a banner until
    changed.
- **Sign-up (later phase)**: form (name, work email, department, reason) → status `pending` →
  admins see a badge → approve or reject → email via NJ's SMTP relay ("Your access is approved —
  sign in here"). Optional allowlist of email domains (e.g. NJ domains) set by the super admin.
  `@gmail.com` is allowed only for the two default accounts.

## 7. Usage and limits

- **Unit**: one *generation* = one request to the model (new screen, change, SRS reading). Tokens
  and seconds are recorded too, for analytics.
- **Default plan** (my call, admin can change): 100 generations / month, 20 / day, uploads up to
  25 MB, all active models allowed.
- **Per-user override**: admin sets a different monthly / daily limit, adds a **top-up** for this
  month, or resets today's count. Every change is in the audit log.
- **Enforcement** (server mode): before calling Qwen the backend checks status, monthly and daily
  counts; if over, it answers `429` with "You've used 100 of 100 generations this month. Ask an
  admin for more." No model call is made.
- **User side**: a small meter in the chat box ("23 / 100 this month · 4 / 20 today").
- Counts reset on the 1st of each month and at midnight IST.

## 8. Admin panel (screens)

Shown in the same studio style; admins get an **Admin** item in the activity rail; on phones it is
a tab.

1. **Overview** — KPI row (active users today / this month, generations today / month, success
   rate, average generation time, pending approvals), a 30-day generations chart, top 5 users, top
   models, recent failures.
2. **Users** — table: name, email, role, status, last active, generations this month / limit.
   Filters (status, role), search, bulk enable/disable. Row actions: approve, reject, enable,
   disable, make admin, reset password, set limit.
3. **User detail** — profile, status and role controls, usage chart, limit and top-up, login
   history, and tabs: **Chats** (with prompts and answers), **Designs** (revision gallery),
   **Projects**, **Uploads**.
4. **Prompts** — every prompt across users: search, filter by user / date / model / success,
   open the answer and the generated screen.
5. **Projects** — every reference project: owner, widgets found, chats using it.
6. **Designs** — gallery of generated screens (latest revision per chat), open full screen.
7. **Usage & limits** — default plan, per-user overrides, top-ups this month.
8. **AI models** — the model-server settings (moves here, admin-only, in server mode).
9. **Audit log** — who did what to whom, when (approve, disable, limit change, role change,
   password reset, model change, setting change).
10. **Settings** (super admin) — sign-up open/closed, allowed email domains, retention (days to
    keep prompts and uploads), SMTP status.

Approval queue sketch:

```
Users  [All 12] [Pending 2] [Active 9] [Disabled 1]        🔍 Search
┌──────────────────────┬────────────────────┬────────┬──────────┬──────────────┐
│ Vrushti Bhatt        │ vrushti@nj…        │ user   │ PENDING  │ Approve Reject│
│ Abhishek Choksi      │ abhishek@nj…       │ user   │ ACTIVE   │ 23/100  ⋯    │
└──────────────────────┴────────────────────┴────────┴──────────┴──────────────┘
```

## 9. Database (PostgreSQL in production; SQLite for the demo server)

All ids are UUIDs; all times UTC (`timestamptz`); soft delete with `deleted_at` where marked (SD).

| Table | Key columns | Notes |
|---|---|---|
| **users** (SD) | id, email (unique, lower-case), name, password_hash, role (`user`/`admin`/`super_admin`), status (`pending`/`active`/`disabled`/`rejected`), department, must_change_password, failed_logins, locked_until, approved_by → users, approved_at, last_login_at, last_active_at, created_at | |
| **refresh_tokens** | id, user_id, token_hash, expires_at, revoked_at, user_agent, ip, created_at | |
| **login_events** | id, user_id?, email_tried, success, reason, ip, user_agent, created_at | for monitoring and lockout |
| **usage_plans** | id, name, monthly_generations, daily_generations, max_upload_mb, is_default | |
| **user_limits** | user_id (PK), plan_id, monthly_override?, daily_override?, allowed_provider_ids[]? , updated_by, updated_at | null = use plan |
| **usage_topups** | id, user_id, month (`YYYY-MM`), extra_generations, reason, granted_by, created_at | |
| **usage_events** | id, user_id, chat_id?, provider_id, model, kind (`generate`/`srs`/`test`), success, error, prompt_tokens, completion_tokens, seconds, created_at | one row per model call; counts come from here |
| **projects** (SD) | id, owner_id, name, state_management, widget_count, created_at | reference projects |
| **design_profiles** | project_id (PK), profile_json, scanned_files, updated_at | colours, type, widgets (JSON) |
| **chats** (SD) | id, user_id, project_id?, title, input_kind, archived, created_at, updated_at | |
| **messages** | id, chat_id, sender (`user`/`ai`), text, revision_id?, error, created_at | prompts and answers |
| **attachments** | id, message_id, user_id, file_name, mime, size_bytes, storage_path, text_excerpt, created_at | files on disk under `storage/uploads/` |
| **revisions** | id, chat_id, label (`A`, `B`…), note, html, model, seconds, is_alternative, created_by, created_at | never overwritten |
| **llm_providers** | id, name, kind, base_url, model, api_key_encrypted, settings_json, is_active, created_by, updated_at | key encrypted with a server secret |
| **audit_logs** | id, actor_id, action, target_type, target_id, before_json, after_json, ip, created_at | append-only |
| **app_settings** | key (PK), value_json, updated_by, updated_at | sign-up open, domains, retention |
| **email_outbox** | id, to_email, template, payload_json, status, attempts, sent_at, created_at | approval / rejection mails |
| **password_resets** (later) | id, user_id, token_hash, expires_at, used_at | |

Main relations: users 1–n chats 1–n messages 1–n attachments; chats 1–n revisions; users 1–n
usage_events; users 1–1 user_limits n–1 usage_plans; projects 1–1 design_profiles; users 1–n
audit_logs (as actor).

Indexes: `usage_events(user_id, created_at)`, `messages(chat_id, created_at)`,
`chats(user_id, updated_at)`, `audit_logs(created_at)`, `users(status)`, full-text on
`messages.text` (Postgres) for prompt search.

## 10. API contract (backend and app share this)

Auth: `POST /api/auth/login {email, password, as_admin}` → `{access, refresh, user}` ·
`POST /api/auth/refresh` · `POST /api/auth/logout` · `POST /api/auth/signup` (later) ·
`POST /api/auth/change-password`.

Me: `GET /api/me` · `GET /api/me/usage` → `{month_used, month_limit, day_used, day_limit}`.

Studio (existing, now per user): `/api/chats…`, `/api/projects…`, `/api/generate-ui`,
`/api/analyze-brd`, `/api/llm/providers…` (admin-only writes).

Admin (role checked on every call):

| Route | Purpose |
|---|---|
| `GET /api/admin/overview?days=30` | KPIs and charts |
| `GET /api/admin/users?status=&role=&q=&page=` | user table |
| `GET /api/admin/users/{id}` | profile, limits, usage, logins |
| `POST /api/admin/users/{id}/approve` · `/reject` · `/enable` · `/disable` | status changes (+ email, + audit) |
| `PATCH /api/admin/users/{id}` `{role?, name?, department?}` | edit |
| `POST /api/admin/users/{id}/reset-password` | temp password, must change |
| `PUT /api/admin/users/{id}/limits` · `POST …/topups` · `POST …/reset-today` | limits |
| `GET /api/admin/users/{id}/chats` · `/designs` · `/projects` · `/uploads` · `/logins` | history |
| `GET /api/admin/prompts?q=&user=&from=&to=&success=` | prompt log |
| `GET /api/admin/projects` · `GET /api/admin/designs` | all projects / screens |
| `GET/PUT /api/admin/plans` | usage plans |
| `GET /api/admin/audit?actor=&action=&from=` | audit log |
| `GET/PUT /api/admin/settings` | super admin only |

Errors: `401` signed out / expired, `403` not allowed or account disabled, `429` over limit,
`422` invalid input — always `{detail: "message a person can read"}`.

## 11. Backend layout

```
backend/
  app/
    main.py            FastAPI app, CORS (allowlist), routers
    config.py          settings from .env (pydantic-settings)
    db.py              SQLAlchemy engine/session
    models/            tables (section 9)
    schemas/           request/response (section 10)
    routers/           auth, me, chats, projects, generate, llm, admin
    services/          auth (argon2, JWT), limits, llm_client (openai SDK → Qwen),
                       documents (pypdf, python-docx, openpyxl, python-pptx), email, audit
    seed.py            default plan + default accounts from .env
  alembic/             migrations
  storage/uploads/     uploaded files (outside git)
  tests/
  .env.example         every setting, no real secrets
```

## 12. App changes (Flutter)

- `LoginView`: tabs User / Admin; email + password; sign-up link (later).
- `SessionState`: user with `role`, `status`, `mustChangePassword`; router sends admins to
  `/admin` after Admin login and blocks `/admin/*` for users.
- New feature `admin/` (views + ViewModels) for section 8, using `AdminRepository`.
- Data sources: `LocalStudioDataSource` gets users, usage events and an audit log in device
  storage (demo); `HttpStudioDataSource` calls section 10. Chats, projects and revisions get an
  owner (`userId`) so history is per user.
- Usage meter in the chat box; "limit reached" message instead of calling the model.
- Design canvas: new artboards for Login (tabs), Admin overview, Users, User detail, Prompts,
  Usage & limits, Audit log.

## 13. Security and privacy

- Server mode is the only real security; local mode is labelled **Demo** in the admin panel.
- Secrets only in `.env` on the server (JWT secret, key-encryption key, SMTP, default passwords).
- CORS limited to the app's address; HTTPS when NJ provides a certificate.
- Admins seeing prompts is powerful: every admin view of a user's history is written to the audit
  log, and retention (default 180 days for prompts and uploads) deletes old data.
- Never send client personal data; the BRD upload screen keeps the warning.
- `pypdf` (BSD) instead of PyMuPDF (AGPL licence) to avoid licence review.

## 14. Testing

- Backend: pytest for auth (lockout, disabled user, admin tab with a user account), limits
  (429 at the limit, top-up, reset), admin routes (403 for users), audit rows written.
- App: ViewModel tests with fake data sources; widget test for login tabs and admin redirect.

## 15. Decided by the builder (my calls — check these)

- Default limits 100 / month, 20 / day, 25 MB.
- Retention 180 days. Lockout 5 tries / 15 min. Token lifetimes 15 min / 7 days.
- `johndeo@gmail.com` is **super admin**; `catdeo@gmail.com` is a normal user.
- Demo-mode admin sees only accounts on that browser.

## 16. Open — need an answer from the team / NJ

1. Is there an NJ SMTP relay for approval emails (host, port, sender address)?
2. Which email domains may sign up (e.g. NJ's own domains)?
3. Should admins be able to read users' prompts and answers, or only counts? (Privacy call.)
4. Server for the backend: a VM next to the Qwen GPU server, or the same machine?

See `docs/archive/it-install-request.md` for what to ask IT to install.
