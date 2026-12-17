# 3. System workflows: what runs, in order, with the SQL

Each workflow below follows one action from the click in the browser to the database and back. Function names are
real (`file → function`). The SQL is what Drizzle actually sent to PostgreSQL in a traced run of the app
(columns shortened to `…` where a whole row is read; `$1` are bound parameters, never pasted text).
MySQL gets the same statements with backticks and `?` placeholders, except where [architecture.md](architecture.md#what-differs-between-postgresql-and-mysql) notes a difference.

Every API request starts the same way, so it's described once here:

```
Browser api()  ──▶ app/api/<path>/route.ts  ──▶ server/http/route.ts → route(fn)
                                                  ├─ getApp()            one context per process (db, settings, clock, llm)
                                                  ├─ await params
                                                  └─ fn(ctx, req, params)
                                                        └─ authenticate(ctx, req)     server/http/index.ts
                                                              ├─ accessTokenOf(req)   Bearer header, else nj_access cookie
                                                              │                       (+ X-NJ-CSRF: 1 required on non-GET)
                                                              └─ currentUser(ctx, token)   server/auth/service.ts
                                                                    ├─ decodeAccess(token)  JWT HS256, checks expiry
                                                                    ├─ SELECT the user
                                                                    ├─ statusError(user)    pending/disabled/rejected → 403
                                                                    └─ UPDATE last_active_at (at most once a minute)
Any thrown HttpError/zod error ──▶ errorResponse() ──▶ { "detail": "…" } with the right status
```

```sql
-- authenticate → currentUser (every authenticated request)
select … from "users" where "users"."id" = $1;
-- only when last_active_at is older than a minute:
update "users" set "last_active_at" = $1 where "users"."id" = $2;
```

## 3.1 Server start

`instrumentation.ts → register()` and the first request both call `server/app.ts → getApp()`:

1. `loadSettings(process.env)` checks every setting (`server/config.ts`). A bad value stops the start.
2. `openDatabase(DATABASE_URL)` (`server/db/client.ts`) picks PGlite, a PostgreSQL pool or a MySQL pool, then runs the
   Drizzle migrator over `server/db/migrations/<pg|mysql>/`. It creates `drizzle.__drizzle_migrations` and applies any
   migration not yet recorded there.
3. `seed(ctx)` (`server/seed/index.ts`):
   ```sql
   select … from "usage_plans" where "usage_plans"."is_default" = true;
   -- none yet:
   insert into "usage_plans" (id, name, monthly_generations, daily_generations, max_upload_mb, is_default)
     values ($1, 'Default', 100, 20, 25, true);
   select "id" from "users" where "users"."email" = $1;      -- for each default account with a password set
   insert into "users" (id, email, name, password_hash, role, status, must_change_password, approved_at, created_at)
     values ($1, $2, $3, $4, 'super_admin' | 'user', 'active', true, $5, $6);
   -- envModel(): when LLM_API_URL is set
   select … from "llm_providers";
   insert into "llm_providers" (…) values (…)   -- or update the row whose settings_json.source = 'env'
   ```
4. `register()` schedules `runJobs` every `JOBS_INTERVAL_MINUTES` (first run after 10 s). See [3.11](#311-background-jobs).

## 3.2 Sign in (web)

**Browser.** `app/login/login-form.tsx` posts `{ email, password, set_cookie: true }` to `/api/auth/login`.

**Server.** `app/api/auth/login/route.ts` → `readJson(req, LoginIn)` → `server/auth/service.ts → login()`:

1. Normalise the email (trim, lower case) and load the user.
2. Unknown email → record a failed `login_events` row, 401 "Wrong email or password." (same text as a wrong password, so emails can't be probed).
3. `locked_until` in the future → 403 "Account locked…".
4. `verifyPassword` (Argon2id). Wrong: `failed_logins + 1`; at 5, reset to 0 and set `locked_until = now + 15 min`; 401.
5. Right: clear `failed_logins`/`locked_until`. `statusError(user)`: pending, disabled or rejected → 403 with a sentence.
6. `as_admin` and not an admin → 403.
7. Stamp `last_login_at`/`last_active_at`, `issueRefresh()` (32 random bytes; only the SHA-256 is stored), record success.
8. Return `{ access, refresh, user }`. The route adds three cookies (`sessionCookies`): `nj_access` (Path=/api, 15 min),
   `nj_refresh` (Path=/api/auth, 7 days), and `nj_session=1` (Path=/, a hint for `proxy.ts`).

```sql
select … from "users" where "users"."email" = $1;
update "users" set "failed_logins" = $1, "locked_until" = $2 where "users"."id" = $3;
update "users" set "failed_logins" = 0, "locked_until" = null, "last_login_at" = $1, "last_active_at" = $2 where "users"."id" = $3;
select … from "users" where "users"."id" = $1;                       -- updateRow reads the row back
insert into "refresh_tokens" (id, user_id, token_hash, expires_at, user_agent, ip, created_at) values ($1, …);
insert into "login_events" (id, user_id, email_tried, success, reason, ip, user_agent, created_at) values ($1, …);
```

**Browser again.** If `user.must_change_password`, go to `/settings/password` (forced); else to `?next=` or `/`.

## 3.3 Staying signed in (refresh)

The access token lasts 15 minutes. When any `api()` call gets a **401**, `lib/api/client.ts` calls
`POST /api/auth/refresh` **once** (parallel calls share the same promise) and retries the original request.

`server/auth/service.ts → refresh(raw)`:

1. Find the token by its hash; missing, revoked or expired → 401 "Your session has expired."
2. The user must still exist and be active.
3. **Rotate**: revoke this token, issue a new one, return new tokens; the route resets the cookies.

```sql
select … from "refresh_tokens" where "refresh_tokens"."token_hash" = $1;
select … from "users" where "users"."id" = $1;
update "refresh_tokens" set "revoked_at" = $1 where "refresh_tokens"."id" = $2;
insert into "refresh_tokens" (…) values (…);
```

If the refresh fails too, `StudioDataProvider` sees 401 on `/me` and sends the user to `/login?next=<current page>`.
Sign out (`POST /auth/logout`) revokes the refresh token and clears all three cookies.

## 3.4 Sign up and approval

1. `/auth/signup` → `signup()`: refuses when `app_settings.signup_open` is false or the email's domain isn't in
   `allowed_domains` (when that list isn't empty); checks the password rule; 409 if the email exists.
2. Inserts the user with `status = 'pending'`, queues a `signup_pending` email to every active admin, and audits `user.signup`.
3. An admin opens **Admin → Users** (pending people come first) and presses **Approve** →
   `POST /admin/users/{uid}/approve` → `server/admin/users.ts → changeStatus(…, "approve")`: sets `status = 'active'`,
   `approved_by`, `approved_at`, queues the `approved` email, and audits with before/after. **Reject** and **Disable**
   also revoke all the person's refresh tokens.

```sql
-- signup
select "value_json" … from "app_settings" where "key" = 'signup_open';
select "value_json" … from "app_settings" where "key" = 'allowed_domains';
select … from "users" where "users"."email" = $1;
insert into "users" (…, status, role, …) values (…, 'pending', 'user', …);
select … from "users" where ("users"."role" in ('admin','super_admin') and "users"."status" = 'active');
insert into "email_outbox" (id, to_email, template, payload_json, created_at) values ($1, $2, 'signup_pending', $3, $4);
insert into "audit_logs" (id, actor_id, action, target_type, target_id, after_json, ip, created_at) values (…, null, 'user.signup', 'user', …);
-- approve
update "users" set "status" = 'active', "approved_by" = $1, "approved_at" = $2 where "users"."id" = $3;
insert into "email_outbox" (…) values (…, 'approved', …);
insert into "audit_logs" (…) values (…, 'user.approve', 'user', $uid, $before, $after, $ip, …);
```

## 3.5 Start a chat from the home page

**Browser** (`components/home/home.tsx`):

1. The person types a request, or picks a document or a screenshot. `lib/files.ts → readFile` turns images into data
   URLs and reads plain text in the browser; **PDF, Word, Excel and PowerPoint** go to `POST /api/files/read`
   (`server/documents → readDocument`), which returns their text and stores nothing (see [3.8](#38-reading-documents)).
2. `POST /api/chats { title, project_id, style_id, input }` with the active reference project **or** shared style.
3. The first request is put in `lib/pending.ts` and the browser goes to `/chat/{id}`; the workspace sends it as soon as
   it loads (plan first, unless the person turned **Plan first** off).

```sql
insert into "chats" (id, user_id, project_id, style_id, title, input_kind, created_at, updated_at) values ($1, …);
select … from "chats" where "chats"."id" = $1;
select … from "messages"  where "messages"."chat_id" = $1 order by "created_at" asc, "id" asc;
select … from "revisions" where "revisions"."chat_id" = $1 order by "created_at" asc, "id" asc;
```

## 3.6 Plan, approve, build: the core workflow

### Step 1: plan (`POST /api/plan-ui`)

`server/studio/generate.ts → plan(ctx, user, { chat_id, prompt, files, provider_id })`:

1. `ownChat()`: only the owner may ask (others get 404).
2. `limits.check()`: no point planning what can't be built (429 when the month or day is used up).
3. `getProvider()`: the chosen model or the active one; refuses a model not in the user's `allowed_provider_ids`.
4. `reference()`: the chat's shared style, else its project's design profile (only the name is used for the plan).
5. Build the messages: `PLAN_SYSTEM` (asks for JSON: summary, from_images, screens, approach, 3–6 questions with
   options) and the user turn from `content()`: the request, then each document's text
   (`--- name ---` + up to 60,000 chars), plus images as `image_url` parts when the model reads images.
6. Save the user's message and its attachments (`saveFiles`: images to `STORAGE_DIR/uploads/<user>/`, document text in
   `text_excerpt`; refuses files above the plan's `max_upload_mb`).
7. `ctx.llm(provider, msgs, temperature)` → `server/llm/client.ts → makeComplete`: `POST {base_url}/chat/completions`
   with `stream: false`, `max_tokens` (default 8192), a timeout (default 180 s), and for Qwen on vLLM
   `chat_template_kwargs.enable_thinking`. `<think>…</think>` is stripped from the answer.
8. `extractJson(answer)` takes the outermost `{…}`. No usable JSON → an AI error message, a failed usage event, 502.
9. `cleanPlan()` trims and limits every field; the plan is saved on an AI message as `plan_json` with
   `status: "waiting"` and `user_message_id` (the request it answers).
10. Bump `chats.updated_at`; record a `usage_events` row of kind **`plan`** (plans don't count against limits).

```sql
select … from "chats" where "chats"."id" = $1;
-- limits.check → usageFor
select … from "user_limits" where "user_limits"."user_id" = $1;
select … from "usage_plans" where "usage_plans"."is_default" = true;
select count(*) from "usage_events"
  where ("user_id" = $1 and "success" = true and "kind" in ('generate','srs') and "created_at" >= $month_start);
select sum("extra_generations") from "usage_topups" where ("user_id" = $1 and "month" = '2026-12');
select count(*) from "usage_events"
  where ("user_id" = $1 and "success" = true and "kind" in ('generate','srs') and "created_at" >= $day_start);
-- getProvider
select … from "llm_providers" where "llm_providers"."is_active" = true;
select … from "user_limits" where "user_limits"."user_id" = $1;
-- save the request (+ attachments when files were sent)
insert into "messages" (id, chat_id, sender, text, created_at) values ($1, $2, 'user', $3, $4);
insert into "attachments" (id, message_id, user_id, file_name, mime, size_bytes, storage_path, text_excerpt, created_at) values (…);
-- (model call here, outside the database)
insert into "messages" (id, chat_id, sender, text, plan_json, created_at) values ($1, $2, 'ai', $summary, $plan, $3);
update "chats" set "updated_at" = $1 where "chats"."id" = $2;
insert into "usage_events" (id, user_id, chat_id, provider_id, model, kind, success, error,
                            prompt_tokens, completion_tokens, seconds, created_at)
  values ($1, $2, $3, $4, $5, 'plan', true, '', $6, $7, $8, $9);
```

`$month_start` and `$day_start` are the instants when the current local month and day began in `TIMEZONE`
(`limits.starts`). For Asia/Kolkata on 17 Dec 2026, local time, they are `2026-11-30T18:30Z` (1 Dec, 00:00 IST) and
`2026-12-16T18:30Z` (17 Dec, 00:00 IST). A **reset today** moves the day start to `user_limits.day_reset_at`.

**Browser.** `components/workspace/plan-card.tsx` shows the summary, screens, approach and each question with its
options. The person picks answers and presses **Approve and build**.

### Step 2: build (`POST /api/generate-ui` with `plan_message_id`)

`generate(ctx, user, { chat_id, prompt, plan_message_id, answers, files, provider_id })`:

1. `ownChat`, `limits.check`, `getProvider`, `reference` (this time the **profile** is used).
2. With a plan: load the plan message (404 if it isn't this chat's plan, **409 if already approved**), load the original
   request and its stored files (`storedFiles`: document text from `text_excerpt`, images re-read from disk), and
   build the text: original request + `planText(plan with answers)` + anything typed now. Mark the plan `approved`.
3. If the chat already has a revision, put its HTML first:
   "Current prototype (change it as asked, keep the rest): ```html …```".
4. System prompt: `systemPrompt(profile, name)` = `SYSTEM` (one self-contained HTML document in a ```html block, inline
   CSS, no external fonts/scripts/CDNs, phone first, sample data only, 1–3 sentences before the code) plus, with a
   reference, "Colours (use only these): …", "Font: …", "Existing widgets to imitate: …", "Do not use: …"
   (widgets whose `reuse` is off).
5. Save the user's turn ("Approved the plan. Build it." when nothing was typed).
6. Call the model (temperature `html`, default 0.15).
   **On failure**: put the plan back to `waiting` so it can be approved again, save an AI error message, record a failed
   usage event, 502.
7. `extractHtml(answer)`: the ```html fence, else a bare `<!DOCTYPE html>…</html>`; wraps a fragment in a full
   document; the text outside the code (≤600 chars) becomes the note.
8. With HTML: count existing revisions → next label (A, B, …); `files/html.ts → save()` writes
   `STORAGE_DIR/html/<owner>/<chat>/<revision id>.html` via a `.tmp` file + rename (atomic), with its SHA-256 and size;
   insert the revision.
9. Save the AI reply with `revision_id = <label>`, bump the chat, record usage **`generate`** (success only when there
   was HTML; only successes count against limits).
10. Return `{ reply, revision }`; the browser reloads the chat and shows the new revision in the preview.

```sql
select … from "messages" where "messages"."id" = $plan_message_id;
select … from "messages" where "messages"."id" = $original_request_id;
select … from "attachments" where "attachments"."message_id" = $original_request_id;
update "messages" set "plan_json" = $approved_plan where "messages"."id" = $plan_message_id;
select … from "revisions" where "chat_id" = $1 order by "created_at" desc, "id" desc limit 1;   -- previous screen
insert into "messages" (id, chat_id, sender, text, created_at) values ($1, $2, 'user', 'Approved the plan. Build it.', $3);
-- (model call)
select count(*) from "revisions" where "revisions"."chat_id" = $1;                                 -- → label
insert into "revisions" (id, chat_id, label, note, html, file_path, sha256, size_bytes, model, seconds, created_by, created_at)
  values ($1, $2, 'A', $note, '', $file_path, $sha256, $size, $model, $seconds, $user, $now);
insert into "messages" (id, chat_id, sender, text, revision_id, error, created_at) values ($1, $2, 'ai', $note, 'A', '', $3);
update "chats" set "updated_at" = $1 where "chats"."id" = $2;
insert into "usage_events" (…, kind, success, …) values (…, 'generate', true, …);
```

### Step 3: change requests

Typing "Make the button green" in the chat sends `POST /api/generate-ui` **without** `plan_message_id`: same function,
skipping step 2 above. The previous revision's HTML goes into the prompt, so the model edits it; the new file becomes
revision **B**. With **Plan first** on and new files attached, the workspace plans first again.

### Viewing and downloading a screen

`GET /api/revisions/{id}/html` → `server/files/access.ts → revisionFile()`:

1. Load the revision (404 if missing).
2. `chatForReader()`: `chatAccess()` lets the owner and active shares through; an admin who is neither is let through
   **and audited** (`file.admin_read`); anyone else → 404 "That screen wasn't found."
3. Read the bytes from `file_path` (or the `html` column for imported rows) and answer with
   `Content-Security-Policy: sandbox allow-scripts allow-forms allow-popups allow-modals`, `nosniff`, `no-store`.

`/download` sends the same bytes as `<chat-title>-<label>.html`; `/api/chats/{id}/download` zips every revision
(`chatZip`, JSZip, DEFLATE).

```sql
select … from "revisions" where "revisions"."id" = $1;
select … from "chats" where "chats"."id" = $1;
-- when the reader isn't the owner:
select … from "chat_shares" where ("chat_id" = $1 and "user_id" = $2 and "revoked_at" is null);
```

## 3.7 Reference projects and shared styles

**Import** (`/projects`, `components/projects/projects.tsx`): the person picks the Flutter project folder
(`webkitdirectory`). The browser keeps only `.dart` files and `pubspec.yaml` (max 3,000 files, 30 MB) and posts their
text to `POST /api/projects`.

`server/projects/index.ts → create()` → `scan.ts → scanProject(files)` reads, with regular expressions:
colours (`Color(0x…)`, `Colors.*`, theme names) → `{ name, hex }`; text styles and `fontFamily`; spacing and radii;
conventions; hard-coded colours; widget classes (`class X extends StatelessWidget/StatefulWidget`) with a kind
(button, card, field…) and how often they're used; the state-management package from `pubspec.yaml`.
No Dart files → 422.

```sql
insert into "projects" (id, owner_id, name, state_management, widget_count, created_at) values (…);
select … from "projects" where "projects"."id" = $1;
insert into "design_profiles" (project_id, profile_json, scanned_files, updated_at) values ($1, $2, $3, $4);
```

Turning a widget's **reuse** off (`PATCH /projects/{id}/widgets/{name}`) rewrites `profile_json`; the next build lists it
under "Do not use". **Publish a style** copies a project's profile into `styles` so others can build on it without the
project; a chat with `style_id` uses that profile instead of a project's.

## 3.7a Design kits and kit chats (the Intermediate)

A **design kit** is the filter between a requirement and the model: the only colours, fonts, type sizes and weights,
spacing, radius, widgets, rules and patterns a screen may use. Chats that pick a kit follow a strict, signed-off
workflow; chats without a kit work as in 3.6.

**Kit bundle** (one zip per layer): `kit.json` (`name`, `layer`, `app`/`module`, `description`, `parents` by name),
`tokens.json`, `rules.md` (`R1 text (from: where)` per line), `widgets/<Name>/{meta.json, widget.dart, widget.html, preview.png}`,
`patterns/<name>/{pattern.md, pattern.html, screenshot}`, `screenshots/`, `fonts/<Family>-<weight>.woff2`.
`web/samples/kits/nj-demo/` is a worked example; `npm run sample:kit` zips it for import.

**Layers.** The monorepo's shared package is the `shared` kit, function modules are `module` kits, each app is an `app`
kit with its modules and the shared kit as parents. A chat on an app kit gets all of them merged, nearer layer winning
(`server/kits/resolve.ts`), each value tagged with the layer it came from.

### Stage 0: make the kits from the Flutter code (`/kits/new`)

1. The person picks the monorepo folder. The browser keeps `.dart`, `pubspec.yaml`, fonts and images in a
   `screenshots` folder, and posts them to `POST /api/kits/draft`.
2. `server/kits/draft.ts → startDraft` finds packages from the pubspecs (`monorepo.ts`: app if it has `lib/main.dart`,
   shared if every app depends on it, otherwise module) and runs in the background:
   K1 tokens per package (colours not found in the code are dropped) → K2 one call per widget for its HTML twin,
   checked against the kit and repaired up to 2 times → K4 one call per screen (max 80) → K3 rules and patterns
   (consecutive repeated screen structures fold into one pattern). Progress is in `STORAGE_DIR/kit-drafts/<id>/state.json`.
   Model calls are recorded as kind `kit-draft` and don't count toward limits.
3. The person checks each package (include, role) and publishes (`/publish`). Kits are created parents first.

Edit a kit at `/kits/[id]`: saving makes version N+1. Chats stay on their version until the owner presses **Move to vN**,
which re-checks the latest version of every screen against the new version.

### A kit chat, step by step

| Stage | What the person does | Server |
|---|---|---|
| requirement | picks the kit in the reference picker, describes the screens (SRS, screenshots, notes) | `POST /chats` with `kit_id` pins `kit_version` to the latest |
| analysis | reads the plan, answers questions, presses **Approve and plan screens** | `plan()` adds the kit's widgets and rules to the request |
| screen_plan | approves the screen plan; decides on every new widget (approve, or reject to ask again without it) | `kit-flow.ts → screenPlan`, `approveScreenPlan`. Unknown widget names become new widgets |
| build | **Build** each screen in the Screens tab; later messages ask for a change to the selected screen | `buildScreen`: one prompt per screen with the kit, the widgets' HTML twins, the rules, the approved new widgets; 422 if it is over 85% of the model's context |
| check | reads the Rules list; **Approve this screen** is disabled while it fails | `checkHtml` + page checks; up to 2 repairs; one request toward the limit |
| approved | every planned screen has an approved version | the zip download holds only approved screens |

**The checker** (`server/kits/checker.ts`) fails a screen for a colour, font family, font size or font weight outside the
kit (inline styles, `<style>`, SVG attributes and `var()` values all count; alpha variants of kit colours are allowed),
an unknown widget name in `data-nj-widget`, anything loaded from outside the page, or a script that writes styles.
Spacing and radius outside the scale only warn.

## 3.8 Reading documents

`POST /api/files/read` (multipart, ≤10 files, each ≤ the default plan's `max_upload_mb`) →
`server/documents/index.ts → readDocument(name, bytes)`:

| Type | How |
|---|---|
| .docx, .odt | Unzip (JSZip); read `word/document.xml` or `content.xml`; `xmlToText` turns paragraphs and table cells into lines |
| .xlsx, .ods | Unzip; shared strings + each sheet's cells, one row per line |
| .pptx, .odp | Unzip; each slide's text in order, "Slide N" headings |
| .pdf | Find each content stream, `inflateSync` when `FlateDecode`, read text from `Tj`/`TJ` operators (`pdfText`). A scanned PDF has no text: the reply says so in `note`. |
| text types | Decoded as UTF-8 |

Text is cut at 60,000 characters with a note. Nothing is stored here; the text is stored with the message when it's sent.

## 3.9 Sharing, comments and copies

**Share** (owner, Share button → `components/collab/share-dialog.tsx`) → `POST /api/chats/{id}/shares`
→ `server/collab/shares.ts → share()`: the email must be an **active** user (else 404 "No active account uses that email."), not yourself (422);
sharing again with the same person updates the permission; audited `chat.share`.

```sql
select … from "users" where ("email" = $1 and "status" = 'active' and "deleted_at" is null);
select … from "chat_shares" where ("chat_id" = $1 and "user_id" = $2 and "revoked_at" is null);
insert into "chat_shares" (id, chat_id, user_id, permission, created_by, created_at) values ($1, $2, $3, 'comment', $4, $5);
insert into "audit_logs" (…) values (…, 'chat.share', 'chat', $chat, null, {"with": …, "permission": …}, …);
```

**Shared with me** → `sharedWithMe()`:

```sql
select chats.*, chat_shares.*, users.*
  from "chats"
  inner join "chat_shares" on "chat_shares"."chat_id" = "chats"."id"
  inner join "users"       on "users"."id" = "chats"."user_id"
 where ("chat_shares"."user_id" = $me and "chat_shares"."revoked_at" is null and "chats"."deleted_at" is null)
 order by "chats"."updated_at" desc;
-- per chat, its latest revision label:
select "label" from "revisions" where "chat_id" = $1 order by "created_at" desc, "id" desc limit 1;
```

**Comment** → `comments.add()`: `chatAccess` gives the permission; `view` → 403; empty text → 422; a reply's parent
must be in the same chat. Resolve/reopen: chat owner or the comment's author. Delete: author only (soft).

```sql
select … from "chats" where "id" = $1;
select … from "chat_shares" where ("chat_id" = $1 and "user_id" = $2 and "revoked_at" is null);
insert into "comments" (id, chat_id, revision, parent_id, author_id, body, x, y, created_at) values (…);
select "name", "email" from "users" where "users"."id" = $author;
```

**Make a copy** → `shares.fork(revision?)`: copies one revision (the shown one, or the latest) into a **new chat owned
by the reader**, titled "… (copy)", with its **own HTML file** under the new owner, plus an AI message saying where it
came from. The style carries over only if the reader may see it. Audited `chat.fork`.

```sql
select … from "revisions" where "chat_id" = $1 order by "created_at" asc, "id" asc;
insert into "chats" (id, user_id, style_id, title, input_kind, created_at, updated_at) values ($1, $reader, …, 'Login (copy)', …);
insert into "revisions" (…, label, note, …) values (…, 'A', 'Forked from Cat Deo''s revision A', …);
insert into "messages" (…, sender, text, revision_id, …) values (…, 'ai', 'Copied from “Login”, revision A. …', 'A', …);
insert into "audit_logs" (…) values (…, 'chat.fork', …);
```

## 3.10 Admin actions and the audit log

Every admin route starts with `authenticateAdmin()` (403 for non-admins). Changes go through `server/admin/*`, and each
calls `server/audit → log(ctx, actorId, action, targetType, targetId, { before, after, ip })`.

| Action | Function | Rules |
|---|---|---|
| Approve / reject / enable / disable | `users.changeStatus` | Only a super admin changes another admin (`guard`); the last active super admin can't be disabled (`keepsASuperAdmin`); reject/disable revoke all sessions |
| Edit name, department, role | `users.edit` | Role change: super admin only; revokes sessions so the new role applies at next sign-in |
| Reset password | `users.resetPassword` | `tempPassword()` (meets the rule), `must_change_password = true`, unlock, revoke sessions; shown once |
| Limits | `users.setLimits` | Upsert `user_limits`; fields left out keep their value, `null` clears |
| Top-up | `users.topup` | Insert `usage_topups` for this month |
| Reset today | `users.resetToday` | Upsert `user_limits.day_reset_at = now` |
| Plans | `config.savePlans` | In one transaction; exactly one default |
| Settings | `config.putSettings` | Upsert `app_settings`; domains are cleaned and sorted |
| View prompts / designs / someone's chats | `history.*` | Audited as views (`prompts.view`, `designs.view`, …) |

```sql
-- top-up
insert into "usage_topups" (id, user_id, month, extra_generations, reason, granted_by, created_at)
  values ($1, $2, '2026-12', 5, 'demo', $admin, $now);
insert into "audit_logs" (…) values (…, 'limits.topup', 'user', $uid, null, {"extra_generations":5,"reason":"demo"}, …);
-- reset today (PostgreSQL; MySQL uses ON DUPLICATE KEY UPDATE)
insert into "user_limits" ("user_id", "day_reset_at") values ($1, $2)
  on conflict ("user_id") do update set "day_reset_at" = $2;
-- users list: pending first, then newest
select … from "users" where "deleted_at" is null
 order by "users"."status" <> 'pending', "users"."created_at" desc limit $size offset $skip;
```

**Overview** (`overview.overview(days)`) reads `usage_events` for the range once and counts in code: generations per
local day, success rate, average seconds, top 5 people this month, top 5 models, the last 10 failures.

## 3.11 Background jobs

`instrumentation.ts` runs `server/jobs → runJobs(ctx)` every `JOBS_INTERVAL_MINUTES` inside the server process:

1. **Email**: `email.sendPending()`: does nothing without `SMTP_HOST`. Otherwise sends each `queued` row (STARTTLS on
   587, TLS on 465), marks it `sent`, or adds an attempt and gives up (`failed`) after 5.
2. **Retention**: `retention.purgeOld(days = app_settings.retention_days, default 180)`: deletes messages older than
   the cutoff, and their attachments plus any older attachment, **and the upload files on disk**. Chats, revisions and
   HTML files are kept.

```sql
select "value_json" from "app_settings" where "key" = 'retention_days';
select "id" from "messages" where "messages"."created_at" < $cutoff;
select "id", "storage_path", "created_at" from "attachments"
  where ("created_at" < $cutoff or "message_id" in ($old_ids…));
delete from "attachments" where "id" in (…);
delete from "messages" where "id" in (…);
-- email
select … from "email_outbox" where "status" = 'queued';
update "email_outbox" set "attempts" = $1, "status" = 'sent', "sent_at" = $2 where "id" = $3;
```

## 3.12 Where to change things

| You want to… | Change |
|---|---|
| Change what the model is told | `server/llm/prompts.ts` (and the tests in `tests/plan.test.ts`, `tests/studio.test.ts`) |
| Support another model API format | `server/llm/client.ts → makeComplete` (keep the `LlmCall` signature) |
| Add an API route | logic in `server/<module>/`, input schema next to it, a thin `app/api/<path>/route.ts` using `route()`, a test in `tests/` |
| Add a page | `app/(studio)/<path>/page.tsx` exporting `metadata` and rendering a client component from `components/<area>/` |
| Add a column or table | both schema files, then `npm run db:generate` ([setup.md](setup.md#17-changing-the-database)) |
| Change limits logic | `server/limits/index.ts` (`COUNTED_KINDS`, `usageFor`) |
| Change who can see a chat | `server/collab/access.ts → chatAccess` (used by files, comments, shares, forks) |
