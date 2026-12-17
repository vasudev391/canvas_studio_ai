/** JSON shapes the clients read (snake_case, matching the Flutter app's fromJson). */
import { asc, eq, inArray } from "drizzle-orm";
import type { Ctx } from "../context";
import { attachments, kits, messages, revisions, styles, type Chat, type Revision } from "../db/schema";
import { latestLayers } from "../kits/service";
import * as htmlFiles from "../files/html";
import { iso } from "../users/json";

type Attachment = typeof attachments.$inferSelect;

export const attachmentJson = (a: Attachment) => ({ id: a.id, name: a.file_name, mime: a.mime, size: a.size_bytes });

/** Guarded links to the revision's HTML file: open it in a sandboxed frame, or save it. */
export const fileUrls = (r: Pick<Revision, "id">) => ({
  revision_id: r.id,
  view_url: `/api/revisions/${r.id}/html`,
  download_url: `/api/revisions/${r.id}/download`,
});

export const revisionJson = (r: Revision) => ({
  id: r.label,
  note: r.note,
  created_at: iso(r.created_at),
  html: htmlFiles.read(r),
  ...fileUrls(r),
  model: r.model,
  seconds: r.seconds,
  alternative: r.is_alternative,
  // Kit chats: one file per screen, checked against the kit, approved by the owner.
  screen: r.screen ?? null,
  report: r.report_json ?? null,
  rules_ok: r.rules_ok,
  approved: Boolean(r.approved_at),
  revision_uuid: r.id,
});

export async function chatJson(ctx: Ctx, c: Chat, full = true) {
  const out: Record<string, unknown> = {
    id: c.id,
    title: c.title,
    project_id: c.project_id,
    input: c.input_kind,
    updated_at: iso(c.updated_at),
    archived: c.archived,
    user_id: c.user_id,
    style_id: c.style_id,
  };
  if (c.style_id) {
    const [st] = await ctx.db.select().from(styles).where(eq(styles.id, c.style_id));
    out.style_removed = !st || Boolean(st.deleted_at);
    out.style_name = st?.name ?? "";
  }
  if (c.kit_id) {
    const [k] = await ctx.db.select().from(kits).where(eq(kits.id, c.kit_id));
    // Newer when this kit or any layer under it has a version the chat isn't pinned to.
    const latest = await latestLayers(ctx, c.kit_id);
    const pins = c.kit_layers ?? { [c.kit_id]: c.kit_version ?? 0 };
    const kit_newer = Object.entries(latest).some(([id, v]) => v > (pins[id] ?? (id === c.kit_id ? (c.kit_version ?? 0) : v)));
    Object.assign(out, { kit_id: c.kit_id, kit_version: c.kit_version, stage: c.stage, kit_name: k?.name ?? "", kit_latest: k?.latest_version ?? c.kit_version, kit_newer, kit_removed: !k || Boolean(k.deleted_at) });
  } else {
    Object.assign(out, { kit_id: null, kit_version: null, stage: "" });
  }
  if (!full) return out;
  const msgs = await ctx.db.select().from(messages).where(eq(messages.chat_id, c.id)).orderBy(asc(messages.created_at), asc(messages.id));
  const atts: Record<string, ReturnType<typeof attachmentJson>[]> = {};
  if (msgs.length) {
    const rows = await ctx.db.select().from(attachments).where(inArray(attachments.message_id, msgs.map((m) => m.id)));
    for (const a of rows) (atts[a.message_id!] ??= []).push(attachmentJson(a));
  }
  const revs = await ctx.db.select().from(revisions).where(eq(revisions.chat_id, c.id)).orderBy(asc(revisions.created_at), asc(revisions.id));
  out.messages = msgs.map((m) => ({
    id: m.id,
    sender: m.sender,
    text: m.text,
    revision: m.revision_id,
    attachments: atts[m.id] ?? [],
    error: Boolean(m.error),
    created_at: iso(m.created_at),
    plan: m.plan_json,
    screen_plan: m.screen_plan_json ?? null,
  }));
  out.revisions = revs.map(revisionJson);
  return out;
}

export const projectJson = (
  p: { id: string; name: string; state_management: string; widget_count: number; owner_id: string; created_at: Date },
  chatCount = 0,
) => ({
  id: p.id,
  name: p.name,
  path: "",
  flutter_version: "—",
  state_management: p.state_management || "—",
  widget_count: p.widget_count,
  chat_count: chatCount,
  status: "analysed",
  progress: 1,
  owner_id: p.owner_id,
  created_at: iso(p.created_at),
});
