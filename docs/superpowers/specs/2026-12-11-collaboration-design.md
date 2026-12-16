# Collaboration: shared styles, shared screens, comments — design

Date: 2026-12-11 · Status: approved by the lead in chat (“collaboration idea is much better … start implement”)

## Why
People want to reuse each other's design looks, and to review screens where they are.
A chat app with friend requests was rejected (Teams already exists, high cost, records burden).
Sharing lives on the design instead. See `docs/archive/system-guide.html` → Proposal.

## Scope now (phases 1 and 2)
1. **Styles.** Publish a reference project's design profile as a named Style
   (`private` or `everyone`). Anyone picks a visible Style in New chat; generation then uses
   the Style's profile. The owner edits (profile change bumps `version`) or deletes it.
   Admins mark Styles **Official**: listed first, badge. `use_count` = chats using it.
2. **Share a screen.** The chat owner shares a chat with a colleague by email as `view` or
   `comment`. Grantees see it under **Shared with me**, read-only: preview, revisions, comments.
   Anyone who can view can **Fork**: a new chat of their own starting from the chosen revision
   (as revision A) with the same Style.
3. **Comments.** On a chat, pinned to a revision label; optional reply (`parent_id`);
   resolve/reopen by the chat owner or the author; delete by the author.
   Owner + `comment` grantees can write; `view` grantees read only.
   **Turn open comments into a prompt** (owner, in the workspace) sends the unresolved
   comments of the current revision as the next change request.

Later (phase 3, not now): access requests, notifications (bell + email), teams.

## Rules
- Only the owner shares, unshares, generates, renames, deletes. Grantees never generate on
  someone else's chat (no use of their limit).
- Share target must be an existing **active** account; not yourself; one share per person
  (re-sharing updates the permission).
- A private Style is visible only to its owner (admins see it in the admin panel); deleting a
  Style keeps chats working: they keep the profile copy they started with? — **No copy:** the
  chat falls back to “no reference” and the UI says the style was removed. (Builder's call:
  simpler, honest.)
- Every share, unshare, fork, official change is in the audit log.

## Data (server)
- `styles` id, owner_id→users, name, description, source_project_id→projects (nullable),
  profile_json, version, visibility (private·everyone), is_official, created_at, updated_at, deleted_at
- `chats.style_id` → styles (nullable)
- `chat_shares` id, chat_id→chats, user_id→users, permission (view·comment), created_by→users,
  created_at, revoked_at; unique (chat_id, user_id) among non-revoked rows (enforced in code)
- `comments` id, chat_id→chats, revision (label, nullable), parent_id→comments, author_id→users,
  body, x, y (0–1 on the preview, nullable), resolved_at, resolved_by→users, created_at, deleted_at

Demo mode keys: `nj.styles`, `nj.shares`, `nj.comments`; chats carry `style_id`.

## API
`GET/POST /api/styles`, `PATCH/DELETE /api/styles/{id}`, `PUT /api/admin/styles/{id}/official`,
`GET/POST /api/chats/{id}/shares`, `DELETE /api/shares/{id}`, `GET /api/shared-with-me`,
`GET /api/shared/{chat_id}` (grantee read), `POST /api/chats/{id}/fork`,
`GET/POST /api/chats/{id}/comments`, `POST /api/comments/{id}/resolve|reopen`, `DELETE /api/comments/{id}`.
`POST /api/chats` and the chat JSON gain `style_id`.

## App
- **Styles** page (`/styles`, rail item): gallery, Official first; swatches, font, widget count,
  owner, uses, visibility; Use in new chat · Edit · Delete · Mark official (admin).
- **Publish as style** button on Project analysis.
- **New chat**: reference picker lists Styles as well as projects.
- **Workspace**: Share button (dialog: email, permission, current shares); **Comments** tab
  in the chat panel with “Turn open comments into a prompt”.
- **Shared with me** (`/shared`) and the read-only shared view (`/shared/:id`) with Fork.

## Tests
Backend pytest for visibility, ownership, official (admin only), shares (not self, inactive,
re-share updates), grantee read/denied, fork copies the revision, comment permissions,
resolve rules, generation uses the style profile. App: demo-store tests for the same rules.
