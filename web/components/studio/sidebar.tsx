"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState } from "react";
import { ButtonLink, Diamond, Icon, MonoLabel, Skeleton, cx, initials } from "@/components/ui";
import { useOpenChats, useStudio } from "./studio-data";

const rowClass = (selected: boolean) =>
  cx(
    "relative flex min-h-9 w-full items-center gap-2.5 rounded-md px-2.5 py-1.5 text-left text-[13px] transition-colors",
    selected ? "bg-bg2 text-text" : "text-text2 hover:bg-bg2 hover:text-text",
  );

/** Left sidebar: new chat, search, reference projects, chats, shared areas, account. */
export function Sidebar() {
  const path = usePathname();
  const { me, projects, activeProjectId, setActiveProjectId, activeStyleId, styles, signOut, chats: chatsRes } = useStudio();
  const all = useOpenChats();
  const [query, setQuery] = useState("");
  const active = projects.data?.projects.find((p) => p.id === activeProjectId) ?? null;
  const style = styles.data?.styles.find((st) => st.id === activeStyleId) ?? null;
  const q = query.trim().toLowerCase();
  const chats = all.filter((c) => (style ? c.style_id === style.id : !active || c.project_id === active.id) && (!q || c.title.toLowerCase().includes(q)));
  const user = me.data;

  return (
    <div className="flex h-full flex-col border-r border-line bg-bg1 px-3 pb-2 pt-3.5">
      <ButtonLink href="/" kind="primary" icon="plus">
        New chat
      </ButtonLink>
      <label className="relative mt-3 block">
        <span className="sr-only">Search chats</span>
        <Icon name="search" size={15} className="pointer-events-none absolute left-2.5 top-1/2 -translate-y-1/2 text-text3" />
        <input
          type="search"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="Search chats"
          className="h-9 w-full rounded-md border border-line bg-bg2 pl-8 pr-2 text-[13px] outline-none placeholder:text-text3 focus:border-accent"
        />
      </label>

      <div className="-mx-1 mt-4 min-h-0 flex-1 overflow-y-auto px-1">
        <div className="flex items-center justify-between">
          <MonoLabel as="h2">Reference projects</MonoLabel>
          <Link href="/projects" aria-label="Import a project" title="Import a project" className="rounded p-1 text-text3 hover:bg-bg2 hover:text-text">
            <Icon name="plus" size={15} />
          </Link>
        </div>
        <ul className="mt-1">
          <li>
            <button type="button" aria-pressed={!active && !style} onClick={() => setActiveProjectId(null)} className={rowClass(!active && !style)}>
              <Diamond active={!active && !style} reference={false} />
              No reference project
            </button>
          </li>
          {style && (
            <li>
              <Link href="/styles" className={rowClass(true)} title="Shared style chosen for new chats">
                <Diamond active />
                <span className="min-w-0 flex-1 truncate">{style.name}</span>
                <span className="font-mono text-[10px] text-reference">STYLE</span>
              </Link>
            </li>
          )}
          {projects.loading && !projects.data && <Skeleton lines={2} label="Loading projects" />}
          {projects.error && !projects.data && <li className="px-2.5 py-2 text-xs text-text3">Couldn&apos;t load projects.</li>}
          {projects.data?.projects.map((p) => (
            <li key={p.id}>
              <button type="button" aria-pressed={p.id === active?.id} onClick={() => setActiveProjectId(p.id)} className={rowClass(p.id === active?.id)} title={p.name}>
                <Diamond active={p.id === active?.id} />
                <span className="min-w-0 flex-1 truncate">{p.name}</span>
                {p.id === active?.id && <span className="font-mono text-[10px] text-reference">ACTIVE</span>}
              </button>
            </li>
          ))}
        </ul>

        <MonoLabel as="h2" className="mt-5">
          {style ? `Chats · ${style.name}` : active ? `Chats · ${active.name}` : "All chats"}
        </MonoLabel>
        <ul className="mt-1.5">
          {chatsRes.loading && !chatsRes.data && <Skeleton lines={3} label="Loading chats" />}
          {chatsRes.error && !chatsRes.data && (
            <li className="flex items-center gap-2 px-2.5 py-2 text-xs text-text3">
              Couldn&apos;t load chats.
              <button type="button" onClick={chatsRes.reload} className="text-accent underline underline-offset-2">
                Retry
              </button>
            </li>
          )}
          {chatsRes.data && chats.length === 0 && (
            <li className="px-2.5 py-2 text-xs text-text3">{q ? `No chat matches "${query.trim()}".` : "No chats yet. Start one with New chat."}</li>
          )}
          {chats.map((c) => {
            const here = path === `/chat/${c.id}`;
            return (
              <li key={c.id}>
                <Link href={`/chat/${c.id}`} aria-current={here ? "page" : undefined} className={rowClass(here)} title={c.title}>
                  {here && <span aria-hidden className="absolute left-0 top-2 h-5 w-0.5 rounded bg-accent" />}
                  <span className="min-w-0 flex-1 truncate">{c.title}</span>
                </Link>
              </li>
            );
          })}
          <li>
            <Link href="/history" className={cx(rowClass(false), "text-text3")}>
              All chats →
            </Link>
          </li>
        </ul>

        <MonoLabel as="h2" className="mt-5">
          Together
        </MonoLabel>
        <ul className="mt-1.5">
          <li>
            <Link href="/styles" className={rowClass(path.startsWith("/styles"))}>
              Shared styles
            </Link>
          </li>
          <li>
            <Link href="/shared" className={rowClass(path.startsWith("/shared"))}>
              Shared with me
            </Link>
          </li>
          <li>
            <Link href="/prototypes" className={rowClass(path.startsWith("/prototypes"))}>
              Generated screens
            </Link>
          </li>
        </ul>
      </div>

      {user && (
        <div className="mt-2 flex items-center gap-2.5 border-t border-line pt-2">
          <Link href="/settings" className="flex min-w-0 flex-1 items-center gap-2.5 rounded-md p-1.5 hover:bg-bg2">
            <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-bg2 font-mono text-[11px] text-text2">{initials(user.name)}</span>
            <span className="min-w-0">
              <span className="block truncate text-[13px] font-medium">{user.name}</span>
              <span className="block truncate text-[11px] text-text3">{user.department || user.email}</span>
            </span>
          </Link>
          <button type="button" onClick={signOut} aria-label="Sign out" title="Sign out" className="rounded-md p-2 text-text3 hover:bg-bg2 hover:text-text">
            <Icon name="logout" size={17} />
          </button>
        </div>
      )}
    </div>
  );
}
