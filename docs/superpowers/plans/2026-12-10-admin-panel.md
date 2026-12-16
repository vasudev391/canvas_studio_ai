# Admin panel, accounts and Python backend — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add email/password sign-in with User/Admin tabs, per-user usage limits and a full admin panel to the Flutter app (working now in local demo mode), and build the FastAPI backend that serves the same contract.

**Architecture:** Two parallel tracks sharing one API contract (spec §10). The app gets an `AdminDataSource` interface with a local implementation (device storage, demo) and an HTTP one (backend). The backend is a FastAPI app in `backend/` with SQLAlchemy models (spec §9), services for auth/limits/audit, and routers per area.

**Tech Stack:** Flutter (Riverpod 3, go_router 16, http, MVVM), `crypto` package for local demo hashing; Python 3.12, FastAPI, SQLAlchemy 2, Alembic, argon2-cffi, pyjwt, openai SDK, pytest + httpx TestClient, SQLite (tests/demo) / PostgreSQL 16.

**Spec:** `docs/superpowers/specs/2026-12-10-admin-panel-design.md`

## Global Constraints

- No password, secret or key in the repository. Default passwords come only from `flutter_app/dev_accounts.json` (gitignored; `dev_accounts.example.json` committed with placeholders) via `--dart-define-from-file`, and from `backend/.env` (gitignored; `.env.example` committed).
- Default accounts: `johndeo@gmail.com` = `super_admin`, `catdeo@gmail.com` = `user`; both `must_change_password = true`.
- Roles `user` / `admin` / `super_admin`; statuses `pending` / `active` / `disabled` / `rejected`; only `active` signs in.
- Lockout: 5 wrong passwords → locked 15 minutes. Password rule: ≥10 chars with a letter, a digit and a symbol.
- Tokens: access JWT 15 min, refresh 7 days, stored hashed, revoked on sign-out / disable / password change.
- Default plan: 100 generations / month, 20 / day, 25 MB upload. Month resets on the 1st, day at midnight IST (Asia/Kolkata).
- Over limit → no model call; HTTP 429 with `{detail: "You've used N of N generations this month. Ask an admin for more."}` (or "today" for the daily cap).
- Errors are always `{detail: "<readable message>"}`; 401 signed out, 403 not allowed / disabled, 429 over limit, 422 bad input.
- Every admin write and every admin view of a user's history writes an `audit_logs` row.
- Retention default 180 days. PDF reading uses `pypdf` (not PyMuPDF).
- Model calls go only to the configured self-hosted server; no other outside AI service.
- Local mode admin panel shows a visible **Demo** badge.

## Review Focus

- Admin tab used with a normal user account → "This account isn't an admin", no session created. (Tests: B2, F2.)
- Disabling a user who is signed in → their next request fails 401/403 and refresh is refused. (Tests: B2, B5.)
- Last super admin demotes or disables themself → refused with 422 "There must be at least one active super admin". (Tests: B5, F2.)
- Email typed with capitals / spaces → treated as the same account. (Tests: B1, F2.)
- Daily limit reached while monthly isn't, and a top-up when the monthly is reached → generation allowed exactly up to the new total. (Tests: B3, F4.)

---

## File structure

**Backend (new):**
```
backend/app/main.py, config.py, db.py
backend/app/models/{user.py, usage.py, studio.py, admin.py}
backend/app/schemas/{auth.py, me.py, admin.py, studio.py}
backend/app/services/{security.py, auth.py, limits.py, audit.py, llm_client.py, documents.py, email.py}
backend/app/routers/{auth.py, me.py, studio.py, admin.py}
backend/app/deps.py           current_user, require_admin, require_super_admin
backend/app/seed.py
backend/alembic/, alembic.ini
backend/tests/{conftest.py, test_auth.py, test_limits.py, test_studio.py, test_admin.py}
backend/requirements.txt, .env.example, README.md
```

**Flutter (new / changed):**
```
lib/data/models/admin_models.dart        Role, AccountStatus, UsageSummary, AdminUser, UserLimit, AuditEntry, AdminOverview, PromptRow, AppSettingsData
lib/data/models/models.dart              UserProfile gains id, role (Role), status, mustChangePassword
lib/data/sources/admin_data_source.dart  interface
lib/data/sources/local_admin_store.dart  users/usage/audit on device (demo)
lib/data/sources/http_admin_data_source.dart
lib/data/repositories/admin_repository.dart
lib/core/config/dev_accounts.dart        reads dart-defines
lib/features/auth/view/login_view.dart   User/Admin tabs, email + password
lib/features/auth/view/change_password_view.dart
lib/features/admin/view/{admin_shell.dart, overview_view.dart, users_view.dart, user_detail_view.dart,
    prompts_view.dart, admin_projects_view.dart, designs_view.dart, limits_view.dart, audit_view.dart, admin_settings_view.dart}
lib/features/admin/view_model/{overview_vm.dart, users_vm.dart, user_detail_vm.dart, lists_vm.dart, limits_vm.dart, settings_vm.dart}
lib/features/workspace/view/usage_meter.dart
dev_accounts.example.json
```

---

### Task 0: Admin artboards in the design canvas

**Files:** Design artifact `00990910-7ab6-43ab-9da2-f180b07fd9bf` (Login artboard updated; new artboards AdminOverview, AdminUsers, AdminUserDetail, AdminPrompts, AdminLimits, AdminAudit).

- [ ] **Step 1:** Update Login artboard: tabs "User login" / "Admin login", email, password, "Sign in", "Request access" link (disabled, "coming soon").
- [ ] **Step 2:** Add the six admin artboards using the existing drafting-studio tokens (accent `#FF6B3D`, reference `#6CB4E0`), content per spec §8, with a Demo badge variant.
- [ ] **Step 3:** Publish; verify the canvas lists the new artboards.

### Task B1: Backend scaffold, models and seed

**Files:** Create everything under `backend/` except routers/services named in later tasks; `backend/tests/conftest.py`, `backend/tests/test_seed.py`.

**Interfaces — Produces:**
- `config.Settings` (pydantic-settings): `database_url="sqlite:///./studio.db"`, `jwt_secret`, `key_encryption_key`, `access_minutes=15`, `refresh_days=7`, `default_admin_email`, `default_admin_password`, `default_user_email`, `default_user_password`, `smtp_*` (optional), `cors_origins: list[str]`, `timezone="Asia/Kolkata"`.
- `db.Base`, `db.get_session()` dependency, `db.init_db(engine)`.
- SQLAlchemy models with tables and columns exactly as spec §9 (UUID string ids, UTC datetimes).
- `seed.run(session, settings) -> None` — idempotent; creates default plan and the two accounts if missing.
- `services.security.hash_password(p) -> str`, `verify_password(p, h) -> bool`, `check_password_rule(p) -> str | None` (message or None), `normalize_email(e) -> str` (strip + lower).
- `conftest`: in-memory SQLite engine, `client` fixture (TestClient with overridden session and test settings), `admin_token`, `user_token` fixtures.

- [ ] **Step 1: Failing test** `test_seed_creates_default_accounts_once`: run seed twice → exactly 2 users; `johndeo@gmail.com` role `super_admin`, status `active`, `must_change_password` True; password verifies; 1 default plan (100/20/25).
- [ ] **Step 2:** `test_normalize_email`: `"  JohnDeo@Gmail.com "` → `"johndeo@gmail.com"`; `test_password_rule`: `"short1!"` rejected, `"Longpassword1"` rejected (no symbol), `"Longpass1!x"` accepted.
- [ ] **Step 3:** Run `pytest backend/tests -q` → FAIL (modules missing).
- [ ] **Step 4:** Implement config, db, models, security, seed; `requirements.txt`; `.env.example` (placeholders only); `.gitignore` entries `backend/.env`, `backend/*.db`, `backend/storage/`.
- [ ] **Step 5:** Run → PASS. Commit `backend: scaffold, models, seed`.

### Task B2: Auth API

**Files:** `services/auth.py`, `routers/auth.py`, `routers/me.py`, `deps.py`, `schemas/auth.py`, `schemas/me.py`, `tests/test_auth.py`.

**Interfaces — Produces:**
- `POST /api/auth/login {email, password, as_admin: bool}` → `{access, refresh, user: {id, name, email, role, status, department, must_change_password}}`.
- `POST /api/auth/refresh {refresh}` → same shape (rotates refresh). `POST /api/auth/logout {refresh}` → 204. `POST /api/auth/change-password {current, new}` → 204, revokes all refresh tokens.
- `GET /api/me` → user. `deps.current_user`, `deps.require_admin`, `deps.require_super_admin`.
- Every login attempt writes `login_events`.

- [ ] **Step 1: Failing tests:** `test_login_ok_returns_tokens`; `test_wrong_password_401_and_lockout_after_5` (6th try with correct password → 423-style 403 "Account locked. Try again in 15 minutes."); `test_admin_tab_with_user_account_403` ("This account isn't an admin"); `test_disabled_user_cannot_login_or_refresh`; `test_email_case_insensitive`; `test_change_password_rule_and_revokes_refresh`; `test_me_requires_token_401`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement (pyjwt HS256, `sub`=user id, `role` claim; `current_user` re-reads the user and rejects non-active). **Step 4:** Run → PASS. **Step 5:** Commit `backend: auth`.

### Task B3: Usage limits

**Files:** `services/limits.py`, `routers/me.py` (usage), `tests/test_limits.py`.

**Interfaces — Produces:**
- `limits.usage_for(session, user, now) -> UsageSummary(month_used, month_limit, day_used, day_limit)` — counts `usage_events` with `success=True` and `kind in ('generate','srs')` since start of IST month/day; month_limit = override or plan + this month's top-ups.
- `limits.check(session, user, now) -> None` raises `HTTPException(429, detail)` with the exact Global Constraints wording.
- `limits.record(session, user, *, kind, provider_id, model, success, error, prompt_tokens, completion_tokens, seconds, chat_id) -> None`.
- `GET /api/me/usage`.

- [ ] **Step 1: Failing tests:** `test_daily_cap_429_today_wording` (20 events today → 429 "…20 of 20 generations today…"); `test_monthly_cap_and_topup` (100 this month → 429; top-up 5 → allowed, limit 105); `test_failed_events_dont_count`; `test_ist_day_boundary` (event at 18:29 UTC yesterday-IST vs 18:31 UTC today-IST).
- [ ] **Step 2–5:** Run FAIL → implement → PASS → commit `backend: usage limits`.

### Task B4: Studio API per user

**Files:** `services/llm_client.py`, `services/documents.py`, `routers/studio.py`, `schemas/studio.py`, `tests/test_studio.py`.

**Interfaces — Produces:** routes used by `HttpStudioDataSource` today (`/api/chats`, `/api/chats/{id}`, `/api/projects`, `/api/projects/{id}/profile`, `/api/generate-ui`, `/api/analyze-brd`, `/api/llm/providers`, `/api/llm/active`, `/api/llm/test`), all scoped to `current_user`; LLM provider writes require admin; API keys stored encrypted (Fernet from `key_encryption_key`) and never returned. `/api/generate-ui` calls `limits.check` before the model and `limits.record` after; streams SSE events matching `GenerationEvent` JSON. Uploads saved under `storage/uploads/<user_id>/`.
- `llm_client.complete(provider, messages) -> (text, usage)` via `openai.OpenAI(base_url=…)`; tests inject a fake.

- [ ] **Step 1: Failing tests:** `test_user_sees_only_own_chats`; `test_generate_saves_revision_and_usage_event` (fake LLM returns `<html>…</html>` → revision `A`, one usage event); `test_generate_over_limit_no_model_call` (fake asserts not called); `test_provider_key_never_returned`; `test_user_cannot_write_provider_403`.
- [ ] **Step 2–5:** FAIL → implement → PASS → commit `backend: studio routes`.

### Task B5: Admin API

**Files:** `services/audit.py`, `routers/admin.py`, `schemas/admin.py`, `tests/test_admin.py`.

**Interfaces — Produces:** every route in spec §10's admin table; `audit.log(session, actor, action, target_type, target_id, before, after, ip)`. Overview returns `{active_today, active_month, gens_today, gens_month, success_rate, avg_seconds, pending, daily: [{date, count}], top_users: [...], top_models: [...], recent_failures: [...]}`. Lists paginate `?page=&size=` (size ≤ 100) returning `{items, total}`.

- [ ] **Step 1: Failing tests:** `test_user_gets_403_on_admin_routes`; `test_approve_pending_user_sets_active_and_queues_email_and_audit`; `test_disable_revokes_sessions`; `test_cannot_remove_last_super_admin_422`; `test_only_super_admin_changes_roles_and_settings`; `test_set_limit_topup_reset_today`; `test_viewing_user_chats_is_audited`; `test_prompts_search_filters`; `test_overview_counts`.
- [ ] **Step 2–5:** FAIL → implement → PASS → commit `backend: admin routes`.

### Task B6: Sign-up, email outbox, retention, run docs

**Files:** `routers/auth.py` (signup), `services/email.py`, `app/main.py` (startup jobs), `backend/README.md`, Alembic initial migration, `tests/test_signup.py`.

**Interfaces — Produces:** `POST /api/auth/signup {name, email, password, department, reason}` → 202, status `pending`; refused when settings `signup_open` is false or domain not in `allowed_domains` (empty list = any). `email.send_pending(session)` sends `email_outbox` rows via SMTP when configured, otherwise leaves them `queued`. `purge_old(session, days)` deletes messages/attachments older than retention.

- [ ] **Step 1: Failing tests:** `test_signup_creates_pending`; `test_signup_closed_403`; `test_signup_domain_not_allowed_422`; `test_duplicate_email_409`; `test_retention_purges_old_messages`.
- [ ] **Step 2–5:** FAIL → implement → PASS. README: venv, `pip install -r requirements.txt`, `cp .env.example .env`, `alembic upgrade head`, `uvicorn app.main:app --port 8000`. Commit `backend: signup, email, retention`.

### Task F1: App models and admin data interface

**Files:** `lib/data/models/admin_models.dart`, `lib/data/models/models.dart`, `lib/data/sources/admin_data_source.dart`, `lib/data/repositories/admin_repository.dart`, `lib/core/di/providers.dart`.

**Interfaces — Produces:**
- `enum Role { user, admin, superAdmin }` (json `user`/`admin`/`super_admin`), `enum AccountStatus { pending, active, disabled, rejected }`.
- `UserProfile` adds `id`, `Role role`, `AccountStatus status`, `bool mustChangePassword`; `bool get isAdmin`.
- `UsageSummary(monthUsed, monthLimit, dayUsed, dayLimit)`; `AdminUser(profile, lastActiveAt, monthUsed, monthLimit)`; `UserLimit(monthlyOverride?, dailyOverride?, topUp)`; `AuditEntry`, `AdminOverview`, `PromptRow`, `AppSettingsData(signupOpen, allowedDomains, retentionDays, defaultMonthly, defaultDaily, maxUploadMb)`; `Page<T>(items, total)`.
- `StudioDataSource.signIn` becomes `signIn({required String email, required String password, required bool asAdmin})`; adds `changePassword(String current, String next)`, `myUsage() -> Future<UsageSummary>`.
- `abstract interface class AdminDataSource` with methods mirroring spec §10 admin routes (`overview(int days)`, `users({status, role, query, page})`, `user(id)`, `approve/reject/enable/disable(id)`, `updateUser(id, {role, name, department})`, `resetPassword(id) -> String`, `setLimit(id, UserLimit)`, `addTopUp(id, int, String reason)`, `resetToday(id)`, `userChats/userDesigns/userProjects/userLogins(id)`, `prompts({...})`, `allProjects()`, `allDesigns()`, `audit({...})`, `settings()`, `saveSettings(AppSettingsData)`); `adminDataSourceProvider`, `adminRepositoryProvider`.

- [ ] **Step 1:** Failing test `role_json_roundtrip` (`super_admin` ↔ `Role.superAdmin`; unknown → `Role.user`). **Step 2:** Implement. **Step 3:** analyze → no errors. **Step 4:** Commit `app: account and admin models`.

### Task F2: Local accounts store (demo)

**Files:** `lib/core/config/dev_accounts.dart`, `lib/data/sources/local_admin_store.dart`, `lib/data/sources/local_studio_data_source.dart`, `dev_accounts.example.json`, `.gitignore`, `test/admin_local_test.dart`.

**Interfaces — Produces:** `LocalAdminStore(KeyValueStore, DevAccounts, {DateTime Function() now})` implements `AdminDataSource` plus `signIn(email, password, asAdmin) -> UserProfile`, `recordUsage(...)`, `check(userId)` (throws `LimitReached(message)` with the Global Constraints wording), `usage(userId)`. Keys: `nj.users`, `nj.usage`, `nj.audit`, `nj.settings`. Passwords salted SHA-256 (demo only; comment says so). `DevAccounts.fromEnvironment()` reads `ADMIN_EMAIL`, `ADMIN_PASSWORD`, `USER_EMAIL`, `USER_PASSWORD`; seeds only when a password is provided. Chats/projects gain `ownerId`; local lists filter by signed-in user, admin lists see all.

- [ ] **Step 1: Failing tests** (MemoryStore, fixed clock): seed once; wrong password ×5 → locked message; admin tab with user → "This account isn't an admin"; case-insensitive email; disable then sign-in refused; last super admin cannot be disabled/demoted; limits daily/monthly/top-up as B3.
- [ ] **Step 2–4:** FAIL → implement → PASS (user runs `flutter test` on PC; analyzer via tools here). Commit `app: local accounts, limits, audit`.

### Task F3: Login tabs, change password, routing

**Files:** `lib/features/auth/view/login_view.dart`, `change_password_view.dart`, `view_model/session_view_model.dart`, `lib/core/router/{routes.dart, app_router.dart}`, `lib/features/shell/view/sidebar.dart`.

**Interfaces — Produces:** `Routes.admin='/admin'`, `adminUsers='/admin/users'`, `adminUser(id)`, `adminPrompts`, `adminProjects`, `adminDesigns`, `adminLimits`, `adminAudit`, `adminSettings`, `changePassword='/account/password'`. `SessionViewModel.signIn({email, password, asAdmin})`. Redirects: signed out → `/login`; `mustChangePassword` → `/account/password` banner route; non-admin on `/admin*` → `/new`; Admin-tab sign-in → `/admin`. Sidebar shows "Admin" item for admins.

- [ ] **Step 1: Failing widget test** `login_admin_tab_routes_to_admin`, `login_user_tab_routes_to_new`, `user_cannot_open_admin_route`.
- [ ] **Step 2–4:** FAIL → implement → PASS. Commit `app: login tabs and admin routing`.

### Task F4: Usage meter and enforcement in chat

**Files:** `lib/features/workspace/view/usage_meter.dart`, `chat_panel.dart`, `workspace_view_model.dart`, `local_studio_data_source.dart`.

- [ ] **Step 1: Failing test** `generate_over_limit_shows_message_no_llm_call` (fake LLM counter stays 0; chat shows the limit sentence); meter text `"23 / 100 this month · 4 / 20 today"`.
- [ ] **Step 2–4:** FAIL → implement (`myUsageProvider` refreshed after each send) → PASS. Commit `app: usage meter and limits`.

### Task F5: Admin shell, overview, users, user detail

**Files:** `lib/features/admin/view/{admin_shell.dart, overview_view.dart, users_view.dart, user_detail_view.dart}`, view models.

- [ ] **Step 1: Failing widget tests:** users table filters by "Pending" and Approve moves the row to Active; user detail Disable shows confirm then status chip "Disabled"; Demo badge visible in local mode.
- [ ] **Step 2–4:** FAIL → implement (adaptive: table on ≥1100 px, cards below 700 px; overview chart drawn with `CustomPainter`, no chart package) → PASS. Commit `app: admin overview and users`.

### Task F6: Prompts, projects, designs, limits, audit, settings

**Files:** remaining admin views and view models.

- [ ] **Step 1: Failing widget tests:** prompts search filters rows; limits screen top-up updates "x / 105"; settings visible only to super admin; audit lists the approve action from F5's flow.
- [ ] **Step 2–4:** FAIL → implement → PASS. Commit `app: remaining admin screens`.

### Task F7: Server mode wiring

**Files:** `lib/data/sources/http_admin_data_source.dart`, `http_studio_data_source.dart`, `lib/core/network/{api_client.dart, token_store.dart}`.

**Interfaces — Consumes:** B2–B6 routes. **Produces:** `ApiClient` refreshes once on 401 then signs out; maps 429 to `LimitReached`.

- [ ] **Step 1: Failing tests** with `MockClient`: refresh-then-retry on 401; 429 → `LimitReached` message shown; admin list parses `{items,total}`.
- [ ] **Step 2–4:** FAIL → implement → PASS. Commit `app: server mode for accounts and admin`; push; update PR #2 description.
