"use client";

import Link from "next/link";
import { useState } from "react";
import { Button, ButtonLink, Skeleton, timeAgo } from "@/components/ui";
import { useOpenChats, useStudio } from "./studio-data";

/** Every open chat, newest first, with a search. */
export function History() {
  const { chats, projects } = useStudio();
  const list = useOpenChats();
  const [query, setQuery] = useState("");
  const q = query.trim().toLowerCase();
  const shown = list.filter((c) => !q || c.title.toLowerCase().includes(q));
  const projectName = (id: string | null) => projects.data?.projects.find((p) => p.id === id)?.name;

  return (
    <div className="mx-auto w-full max-w-4xl px-4 py-8 sm:px-8">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <h1 className="text-[28px] font-semibold">Chat history</h1>
        <ButtonLink href="/" kind="primary" icon="plus" dense>
          New chat
        </ButtonLink>
      </div>
      <label className="mt-5 block">
        <span className="sr-only">Search chats</span>
        <input
          type="search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Search chats"
          className="h-10 w-full rounded-md border border-line bg-bg2 px-3 text-sm outline-none placeholder:text-text3 focus:border-accent"
        />
      </label>
      <div className="mt-4 rounded-[10px] border border-line">
        {chats.loading && !chats.data ? (
          <div className="p-4">
            <Skeleton lines={5} label="Loading chats" />
          </div>
        ) : chats.error && !chats.data ? (
          <div className="flex flex-col items-center gap-3 p-8 text-center text-text2">
            Couldn&apos;t load your chats. {chats.error}
            <Button dense onClick={chats.reload}>
              Retry
            </Button>
          </div>
        ) : shown.length === 0 ? (
          <p className="p-8 text-center text-text3">{q ? `No chat matches "${query.trim()}".` : "No chats yet. Your first request starts one."}</p>
        ) : (
          <ul>
            {shown.map((c) => (
              <li key={c.id} className="border-b border-line/60 last:border-b-0">
                <Link href={`/chat/${c.id}`} className="flex flex-wrap items-center gap-x-4 gap-y-1 px-4 py-3 hover:bg-bg2">
                  <span className="min-w-0 flex-1 basis-60 truncate">{c.title}</span>
                  <span className="truncate text-xs text-reference">{c.style_id ? `Style · ${c.style_name}` : (projectName(c.project_id) ?? "")}</span>
                  <span className="shrink-0 font-mono text-[11px] text-text3">{timeAgo(c.updated_at)}</span>
                </Link>
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}
