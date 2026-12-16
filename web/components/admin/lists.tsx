"use client";

import Link from "next/link";
import { useState, type FormEvent } from "react";
import { Button } from "@/components/ui";
import { Input } from "@/components/ui/field";
import { AdminPage, Loaded, Table, Td, usePaged, when } from "./common";
import { DesignRows, type Design } from "./user-detail";

/** A search box with optional date range that applies on submit. */
function Filters({ onApply, placeholder, dates }: { onApply: (f: { q: string; from: string; to: string }) => void; placeholder: string; dates?: boolean }) {
  const [q, setQ] = useState("");
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  function submit(e: FormEvent) {
    e.preventDefault();
    onApply({ q: q.trim(), from, to });
  }
  return (
    <form onSubmit={submit} className="mb-4 flex flex-col gap-2 sm:flex-row sm:items-end">
      <label className="flex-1">
        <span className="sr-only">{placeholder}</span>
        <Input type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder={placeholder} />
      </label>
      {dates && (
        <>
          <label className="flex flex-col gap-1 text-xs text-text3">
            From
            <Input type="date" value={from} onChange={(e) => setFrom(e.target.value)} className="sm:w-40" />
          </label>
          <label className="flex flex-col gap-1 text-xs text-text3">
            To
            <Input type="date" value={to} onChange={(e) => setTo(e.target.value)} className="sm:w-40" />
          </label>
        </>
      )}
      <Button type="submit">Apply</Button>
    </form>
  );
}

type Prompt = { id: string; text: string; created_at: string; chat_id: string; chat_title: string; user_id: string; user_email: string; user_name: string };

export function AdminPrompts() {
  const [f, setF] = useState({ q: "", from: "", to: "" });
  const { res, pager } = usePaged<Prompt>("/admin/prompts", f);
  return (
    <AdminPage title="Prompts" sub="What people asked for, newest first. Searching here is recorded in the audit log.">
      <Filters onApply={setF} placeholder="Search the text of requests" dates />
      <Loaded res={res} isEmpty={(d) => !d.items.length} empty={f.q ? `No requests contain "${f.q}".` : "No requests in this range."}>
        {(d) => (
          <ul className="flex flex-col gap-2">
            {d.items.map((p) => (
              <li key={p.id} className="rounded-lg border border-line bg-sheet p-3">
                <p className="flex flex-wrap gap-x-2 text-xs text-text3">
                  <Link href={`/admin/users/${p.user_id}`} className="text-text2 hover:underline">
                    {p.user_name || p.user_email}
                  </Link>
                  <span>in &ldquo;{p.chat_title}&rdquo;</span>
                  <span>· {when(p.created_at)}</span>
                </p>
                <p className="mt-1 line-clamp-6 whitespace-pre-wrap text-[13px] leading-relaxed text-text [overflow-wrap:anywhere]">{p.text}</p>
              </li>
            ))}
          </ul>
        )}
      </Loaded>
      {pager}
    </AdminPage>
  );
}

export function AdminDesigns() {
  const { res, pager } = usePaged<Design>("/admin/designs", {}, 25);
  return (
    <AdminPage title="Designs" sub="The latest screen of every chat, newest first. Opening this list is recorded in the audit log.">
      <Loaded res={res} isEmpty={(d) => !d.items.length} empty="No screens have been made yet.">
        {(d) => <DesignRows items={d.items} showUser />}
      </Loaded>
      {pager}
    </AdminPage>
  );
}

type AdminProject = { id: string; name: string; widget_count: number; chat_count: number; state_management: string; created_at: string; owner_email: string; owner_name: string };

export function AdminProjects() {
  const { res, pager } = usePaged<AdminProject>("/admin/projects", {}, 25);
  return (
    <AdminPage title="Projects" sub="Flutter projects people imported as a reference for their screens.">
      <Loaded res={res} isEmpty={(d) => !d.items.length} empty="No projects have been imported yet.">
        {(d) => (
          <Table head={["Project", "Owner", "Widgets", "Chats", "State", "Imported"]} label="Projects">
            {d.items.map((p) => (
              <tr key={p.id}>
                <Td className="text-text">{p.name}</Td>
                <Td>{p.owner_name || p.owner_email}</Td>
                <Td className="tabular-nums">{p.widget_count}</Td>
                <Td className="tabular-nums">{p.chat_count}</Td>
                <Td>{p.state_management || "—"}</Td>
                <Td className="whitespace-nowrap">{when(p.created_at)}</Td>
              </tr>
            ))}
          </Table>
        )}
      </Loaded>
      {pager}
    </AdminPage>
  );
}

type AuditRow = {
  id: string;
  action: string;
  actor_email: string;
  actor_name: string;
  target_type: string;
  target_id: string;
  target_label: string;
  before: unknown;
  after: unknown;
  ip: string;
  created_at: string;
};

export function AdminAudit() {
  const [f, setF] = useState({ q: "", from: "", to: "" });
  const { res, pager } = usePaged<AuditRow>("/admin/audit", { action: f.q, from: f.from, to: f.to });
  const [open, setOpen] = useState<string | null>(null);
  return (
    <AdminPage title="Audit log" sub="Every admin change and every look at someone else's work, newest first.">
      <Filters onApply={setF} placeholder="Exact action, like user.approve" dates />
      <Loaded res={res} isEmpty={(d) => !d.items.length} empty="Nothing recorded for these filters.">
        {(d) => (
          <Table head={["When", "Who", "Action", "On", ""]} label="Audit log">
            {d.items.map((a) => (
              <tr key={a.id}>
                <Td className="whitespace-nowrap">{when(a.created_at)}</Td>
                <Td>
                  {a.actor_name}
                  {a.actor_email && <span className="block text-xs text-text3">{a.actor_email}</span>}
                </Td>
                <Td className="font-mono text-xs">{a.action}</Td>
                <Td>
                  {a.target_label || a.target_type}
                  {open === a.id && (
                    <pre className="mt-2 max-h-64 overflow-auto rounded-md bg-bg2 p-2 font-mono text-[11px] text-text2">
                      {JSON.stringify({ before: a.before, after: a.after, ip: a.ip }, null, 2)}
                    </pre>
                  )}
                </Td>
                <Td>
                  {(a.before != null || a.after != null) && (
                    <button type="button" className="text-xs text-accent hover:underline" aria-expanded={open === a.id} onClick={() => setOpen(open === a.id ? null : a.id)}>
                      {open === a.id ? "Hide" : "Details"}
                    </button>
                  )}
                </Td>
              </tr>
            ))}
          </Table>
        )}
      </Loaded>
      {pager}
    </AdminPage>
  );
}
