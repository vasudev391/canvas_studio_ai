"use client";

import { useState, type FormEvent } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, Icon, Skeleton, cx, initials, timeAgo } from "@/components/ui";
import { ErrorNote, Textarea } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import type { Comment } from "@/lib/api/types";
import { useResource } from "@/lib/use-resource";

/**
 * Comments on a chat's screens, one thread per top-level comment with its replies.
 * The owner and a comment's author can resolve it; only the author can delete it.
 */
export function Comments({ chatId, canComment, isOwner, revision }: { chatId: string; canComment: boolean; isOwner: boolean; revision: string | null }) {
  const { me } = useStudio();
  const res = useResource<{ comments: Comment[] }>(`/chats/${chatId}/comments`);
  const [show, setShow] = useState<"open" | "resolved">("open");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const all = res.data?.comments ?? [];
  const threads = all.filter((c) => !c.parent_id);
  const replies = (id: string) => all.filter((c) => c.parent_id === id);
  const open = threads.filter((c) => !c.resolved);
  const resolved = threads.filter((c) => c.resolved);
  const list = show === "open" ? open : resolved;
  const myId = me.data?.id;

  async function act(key: string, run: () => Promise<unknown>) {
    setBusy(key);
    setError(null);
    try {
      await run();
      res.reload();
      return true;
    } catch (e) {
      setError(errorMessage(e));
      return false;
    } finally {
      setBusy(null);
    }
  }
  const post = (body: string, parent_id: string | null) =>
    act(parent_id ?? "new", () => api(`/chats/${chatId}/comments`, { method: "POST", body: JSON.stringify({ body, parent_id, revision }) }));

  return (
    <div className="flex min-h-0 flex-1 flex-col">
      <div className="flex shrink-0 items-center gap-1 border-b border-line px-3 py-2" role="radiogroup" aria-label="Which comments">
        {(["open", "resolved"] as const).map((s) => (
          <button
            key={s}
            type="button"
            role="radio"
            aria-checked={show === s}
            onClick={() => setShow(s)}
            className={cx("h-7 rounded-md px-2.5 text-xs", show === s ? "bg-bg2 text-text" : "text-text3 hover:text-text2")}
          >
            {s === "open" ? `Open (${open.length})` : `Resolved (${resolved.length})`}
          </button>
        ))}
      </div>

      <div className="min-h-0 flex-1 overflow-y-auto px-3 py-3" aria-busy={res.loading}>
        {res.loading && !res.data ? (
          <Skeleton lines={3} label="Loading comments" />
        ) : res.error ? (
          <ErrorNote onRetry={res.reload}>{res.error}</ErrorNote>
        ) : list.length === 0 ? (
          <p className="px-1 py-6 text-center text-[13px] leading-relaxed text-text3">
            {show === "open" ? (canComment ? "No open comments. Write the first one below." : "No open comments.") : "Nothing resolved yet."}
          </p>
        ) : (
          <ul className="flex flex-col gap-3">
            {list.map((c) => (
              <li key={c.id} className="rounded-lg border border-line bg-sheet p-3">
                <CommentBody c={c} />
                {replies(c.id).map((r) => (
                  <div key={r.id} className="mt-3 border-l-2 border-line pl-3">
                    <CommentBody c={r} />
                    {r.author_id === myId && (
                      <button type="button" className="mt-1 text-xs text-text3 hover:text-warning" disabled={busy !== null} onClick={() => act(r.id, () => api(`/comments/${r.id}`, { method: "DELETE" }))}>
                        Delete reply
                      </button>
                    )}
                  </div>
                ))}
                <div className="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1">
                  {(isOwner || c.author_id === myId) && (
                    <button
                      type="button"
                      className="text-xs text-accent hover:underline disabled:opacity-50"
                      disabled={busy !== null}
                      onClick={() => act(c.id, () => api(`/comments/${c.id}/${c.resolved ? "reopen" : "resolve"}`, { method: "POST" }))}
                    >
                      {c.resolved ? "Reopen" : "Resolve"}
                    </button>
                  )}
                  {c.author_id === myId && (
                    <button type="button" className="text-xs text-text3 hover:text-warning disabled:opacity-50" disabled={busy !== null} onClick={() => act(c.id, () => api(`/comments/${c.id}`, { method: "DELETE" }))}>
                      Delete
                    </button>
                  )}
                  {busy === c.id && <span className="text-xs text-text3">Saving…</span>}
                </div>
                {canComment && !c.resolved && <Composer key={c.id} reply busy={busy === c.id} onPost={(b) => post(b, c.id)} />}
              </li>
            ))}
          </ul>
        )}
      </div>

      {error && (
        <div className="shrink-0 px-3 pb-2">
          <ErrorNote>{error}</ErrorNote>
        </div>
      )}
      {canComment ? (
        <div className="shrink-0 border-t border-line p-3">
          <Composer busy={busy === "new"} revision={revision} onPost={(b) => post(b, null)} />
        </div>
      ) : (
        <p className="shrink-0 border-t border-line p-3 text-xs text-text3">You can view this chat but not comment on it.</p>
      )}
    </div>
  );
}

function CommentBody({ c }: { c: Comment }) {
  return (
    <div className="flex gap-2.5">
      <span aria-hidden="true" className="grid size-7 shrink-0 place-items-center rounded-full bg-bg2 text-[11px] font-medium text-text2">
        {initials(c.author_name || c.author_email)}
      </span>
      <div className="min-w-0 flex-1">
        <p className="flex flex-wrap items-baseline gap-x-2 text-xs">
          <span className="font-medium text-text">{c.author_name || c.author_email}</span>
          <time dateTime={c.created_at} className="text-text3">
            {timeAgo(c.created_at)}
          </time>
          {c.revision && <span className="font-mono text-[10px] text-text3">REV {c.revision}</span>}
        </p>
        <p className="mt-1 whitespace-pre-wrap text-[13px] leading-relaxed text-text2 [overflow-wrap:anywhere]">{c.body}</p>
      </div>
    </div>
  );
}

function Composer({ onPost, busy, reply, revision }: { onPost: (body: string) => Promise<boolean>; busy: boolean; reply?: boolean; revision?: string | null }) {
  const [text, setText] = useState("");
  const [opened, setOpened] = useState(!reply);
  if (!opened)
    return (
      <button type="button" onClick={() => setOpened(true)} className="mt-2 inline-flex items-center gap-1 text-xs text-text2 hover:text-text">
        <Icon name="edit" size={12} /> Reply
      </button>
    );
  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!text.trim() || busy) return;
    if (await onPost(text)) {
      setText("");
      if (reply) setOpened(false);
    }
  }
  return (
    <form onSubmit={submit} className={cx("flex flex-col gap-2", reply && "mt-2")}>
      <label>
        <span className="sr-only">{reply ? "Reply" : "Comment"}</span>
        <Textarea
          rows={reply ? 2 : 3}
          value={text}
          autoFocus={reply}
          onChange={(e) => setText(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) submit(e);
          }}
          placeholder={reply ? "Write a reply" : revision ? `Comment on revision ${revision}` : "Write a comment"}
        />
      </label>
      <div className="flex justify-end gap-2">
        {reply && (
          <Button dense kind="ghost" onClick={() => setOpened(false)}>
            Cancel
          </Button>
        )}
        <Button dense kind="primary" type="submit" busy={busy} disabled={!text.trim()}>
          {reply ? "Reply" : "Comment"}
        </Button>
      </div>
    </form>
  );
}
