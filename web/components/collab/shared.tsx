"use client";

import Link from "next/link";
import { useParams, useRouter } from "next/navigation";
import { useState } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, ButtonLink, Icon, Skeleton, cx, timeAgo } from "@/components/ui";
import { ErrorNote, Input, PageHead } from "@/components/ui/field";
import { Preview } from "@/components/workspace/preview";
import { api, errorMessage } from "@/lib/api/client";
import type { Chat, SharedChat } from "@/lib/api/types";
import { useResource } from "@/lib/use-resource";
import { Comments } from "./comments";

/** Chats colleagues shared with the user. */
export function SharedList() {
  const res = useResource<{ chats: SharedChat[] }>("/shared-with-me");
  const [query, setQuery] = useState("");
  const q = query.trim().toLowerCase();
  const all = res.data?.chats ?? [];
  const list = all.filter((c) => !q || c.title.toLowerCase().includes(q) || c.owner_name.toLowerCase().includes(q) || c.owner_email.toLowerCase().includes(q));

  return (
    <div className="mx-auto w-full max-w-5xl px-4 py-8 sm:px-8">
      <PageHead title="Shared with me" sub="Chats colleagues shared with you. Open one to see its screens, comment, or make your own copy to change." />
      {all.length > 5 && (
        <label className="mt-5 block">
          <span className="sr-only">Search shared chats</span>
          <Input type="search" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search by title or person" />
        </label>
      )}
      <div className="mt-5" aria-busy={res.loading}>
        {res.loading && !res.data ? (
          <Skeleton lines={4} label="Loading shared chats" />
        ) : res.error ? (
          <ErrorNote onRetry={res.reload}>{res.error}</ErrorNote>
        ) : all.length === 0 ? (
          <div className="rounded-xl border border-dashed border-line p-8 text-center">
            <Icon name="people" size={24} className="mx-auto text-text3" />
            <p className="mt-3 text-sm text-text2">Nothing has been shared with you yet.</p>
            <p className="mt-1 text-[13px] text-text3">When a colleague shares a chat with your email, it shows up here.</p>
          </div>
        ) : list.length === 0 ? (
          <p className="text-sm text-text3">
            No shared chats match &ldquo;{query}&rdquo;.{" "}
            <button type="button" onClick={() => setQuery("")} className="text-accent underline underline-offset-2">
              Clear the search
            </button>
          </p>
        ) : (
          <ul className="grid gap-3 sm:grid-cols-2 min-[1100px]:grid-cols-3">
            {list.map((c) => (
              <li key={c.id}>
                <Link href={`/shared/${c.id}`} className="flex h-full flex-col gap-2 rounded-xl border border-line bg-sheet p-4 hover:border-line-strong">
                  <span className="line-clamp-2 text-sm font-medium text-text [overflow-wrap:anywhere]">{c.title}</span>
                  <span className="truncate text-xs text-text2">From {c.owner_name || c.owner_email}</span>
                  <span className="mt-auto flex items-center gap-2 pt-2 text-xs text-text3">
                    <span className={cx("rounded-full border px-2 py-0.5", c.permission === "comment" ? "border-accent/40 text-accent" : "border-line")}>
                      {c.permission === "comment" ? "Can comment" : "View only"}
                    </span>
                    {c.current && <span className="font-mono">REV {c.current}</span>}
                    <span className="ml-auto">{timeAgo(c.updated_at)}</span>
                  </span>
                </Link>
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}

type SharedFull = Chat & { permission: "owner" | "view" | "comment"; owner_name: string };

/** One shared chat: its screens read-only, the comments beside them, and "Make a copy". */
export function SharedChatView() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const { chats } = useStudio();
  const res = useResource<SharedFull>(`/shared/${id}`);
  const [shown, setShown] = useState<string | null>(null);
  const [pane, setPane] = useState<"preview" | "comments">("preview");
  const [forking, setForking] = useState(false);
  const [error, setError] = useState<string | null>(null);

  if (res.loading && !res.data)
    return (
      <div className="p-8">
        <Skeleton lines={4} label="Loading the shared chat" />
      </div>
    );
  if (!res.data)
    return (
      <div className="mx-auto flex max-w-md flex-col items-center gap-3 p-10 text-center">
        <p className="text-sm text-text2">{res.status === 404 ? "This chat isn't shared with you, or it was removed." : res.error}</p>
        {res.status === 404 ? <ButtonLink href="/shared">Back to Shared with me</ButtonLink> : <Button onClick={res.reload}>Try again</Button>}
      </div>
    );

  const chat = res.data;
  if (chat.permission === "owner")
    return (
      <div className="mx-auto flex max-w-md flex-col items-center gap-3 p-10 text-center">
        <p className="text-sm text-text2">This is your own chat.</p>
        <ButtonLink href={`/chat/${chat.id}`}>Open it</ButtonLink>
      </div>
    );

  async function fork() {
    setForking(true);
    setError(null);
    try {
      const copy = await api<{ id: string }>(`/chats/${id}/fork`, { method: "POST", body: JSON.stringify({ revision: shown }) });
      chats.reload();
      router.push(`/chat/${copy.id}`);
    } catch (e) {
      setError(errorMessage(e));
      setForking(false);
    }
  }

  return (
    <div className="flex h-full min-h-0 flex-col">
      <div className="flex shrink-0 flex-wrap items-center gap-x-3 gap-y-1 border-b border-line bg-bg1 px-4 py-2">
        <Link href="/shared" className="text-xs text-text3 hover:text-text2">
          Shared with me
        </Link>
        <span aria-hidden="true" className="text-text3">
          /
        </span>
        <h1 className="min-w-0 flex-1 truncate text-sm font-medium">{chat.title}</h1>
        <span className="text-xs text-text3">
          From {chat.owner_name} · {chat.permission === "comment" ? "Can comment" : "View only"}
        </span>
      </div>
      {error && (
        <div className="shrink-0 px-4 pt-2">
          <ErrorNote>{error}</ErrorNote>
        </div>
      )}
      <div role="tablist" aria-label="View" className="flex shrink-0 gap-1 border-b border-line bg-bg1 px-3 py-2 min-[900px]:hidden">
        {(["preview", "comments"] as const).map((p) => (
          <button key={p} type="button" role="tab" aria-selected={pane === p} onClick={() => setPane(p)} className={cx("h-8 rounded-md px-3 text-[13px]", pane === p ? "bg-bg2 text-text" : "text-text2")}>
            {p === "preview" ? "Preview" : "Comments"}
          </button>
        ))}
      </div>
      <div className="flex min-h-0 flex-1 flex-col min-[900px]:flex-row">
        <div className={cx("min-h-0 min-w-0 flex-1", pane === "preview" ? "flex" : "hidden", "min-[900px]:flex")}>
          <Preview
            chat={chat}
            shown={shown}
            onShow={setShown}
            actions={
              chat.revisions.length > 0 && (
                <Button dense icon="plus" busy={forking} onClick={fork} title="Copy the shown revision into a new chat of your own">
                  Make a copy
                </Button>
              )
            }
          />
        </div>
        <aside
          aria-label="Comments"
          className={cx("min-h-0 w-full flex-1 flex-col border-line bg-bg1 min-[900px]:w-[340px] min-[900px]:flex-none min-[900px]:border-l min-[1300px]:w-[380px]", pane === "comments" ? "flex" : "hidden", "min-[900px]:flex")}
        >
          <h2 className="hidden h-11 shrink-0 items-center border-b border-line px-4 text-sm min-[900px]:flex">Comments</h2>
          <Comments chatId={chat.id} canComment={chat.permission === "comment"} isOwner={false} revision={shown ?? chat.revisions.at(-1)?.id ?? null} />
        </aside>
      </div>
    </div>
  );
}
