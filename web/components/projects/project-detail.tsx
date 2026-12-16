"use client";

import Link from "next/link";
import { useParams, useRouter } from "next/navigation";
import { useState, type ReactNode } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, ButtonLink, MonoLabel, Skeleton } from "@/components/ui";
import { Confirm } from "@/components/ui/dialog";
import { ErrorNote, Input, PageHead, Toggle } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import { useResource } from "@/lib/use-resource";

interface Profile {
  colors?: { name: string; hex: string }[];
  type?: { name: string; size: number; line_height: number; weight: number }[];
  spacing?: number[];
  radii?: number[];
  font_family?: string;
  conventions?: Record<string, string>;
  hard_coded_colours?: number;
  widgets?: { name: string; kind: string; uses: number; reuse: boolean }[];
  scanned_files?: number;
}

const SHOWN = 200;

/** What was read from a reference project, and which of its widgets new screens may reuse. */
export function ProjectDetail() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const { projects, activeProjectId, setActiveProjectId } = useStudio();
  const profile = useResource<Profile>(`/projects/${id}/profile`);
  const project = projects.data?.projects.find((p) => p.id === id);
  const [query, setQuery] = useState("");
  const [confirm, setConfirm] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function setReuse(widget: string, reuse: boolean) {
    setError(null);
    profile.set((p) => p && { ...p, widgets: p.widgets?.map((w) => (w.name === widget ? { ...w, reuse } : w)) });
    try {
      await api(`/projects/${id}/widgets/${encodeURIComponent(widget)}`, { method: "PATCH", body: JSON.stringify({ reuse }) });
    } catch (e) {
      setError(`Couldn't save ${widget}: ${errorMessage(e)}`);
      profile.reload();
    }
  }

  async function remove() {
    setDeleting(true);
    try {
      await api(`/projects/${id}`, { method: "DELETE" });
      if (activeProjectId === id) setActiveProjectId(null);
      projects.reload();
      router.replace("/projects");
    } catch (e) {
      setError(errorMessage(e));
      setDeleting(false);
      setConfirm(false);
    }
  }

  if (profile.loading && !profile.data) {
    return (
      <div className="mx-auto max-w-5xl p-8">
        <Skeleton lines={6} label="Loading the project" />
      </div>
    );
  }
  if (!profile.data) {
    return (
      <div className="mx-auto flex max-w-lg flex-col items-center gap-3 p-10 text-center">
        <p className="text-text2">{profile.status === 404 ? "This project wasn't found. It may have been deleted." : `Couldn't load this project. ${profile.error ?? ""}`}</p>
        <ButtonLink href="/projects">All projects</ButtonLink>
      </div>
    );
  }

  const p = profile.data;
  const q = query.trim().toLowerCase();
  const widgets = (p.widgets ?? []).filter((w) => !q || w.name.toLowerCase().includes(q) || w.kind.toLowerCase().includes(q));
  const name = project?.name ?? "Project";

  return (
    <div className="mx-auto w-full max-w-5xl px-4 py-8 sm:px-8">
      <Link href="/projects" className="text-[13px] text-text3 hover:text-text">
        ← Projects
      </Link>
      <div className="mt-2">
        <PageHead
          title={name}
          sub={`${p.scanned_files ?? 0} files read · ${p.widgets?.length ?? 0} widgets · ${p.colors?.length ?? 0} named colours`}
          action={
            <div className="flex flex-wrap gap-2">
              {activeProjectId === id ? (
                <span className="inline-flex h-10 items-center px-2 font-mono text-[11px] text-reference">ACTIVE FOR NEW CHATS</span>
              ) : (
                <Button onClick={() => setActiveProjectId(id)}>Use for new chats</Button>
              )}
              <Button kind="ghost" onClick={() => setConfirm(true)}>
                Delete
              </Button>
            </div>
          }
        />
      </div>
      {error && (
        <div className="mt-4">
          <ErrorNote>{error}</ErrorNote>
        </div>
      )}

      <div className="mt-6 grid gap-4 min-[900px]:grid-cols-2">
        <Card title="Colours">
          {p.colors?.length ? (
            <ul className="grid grid-cols-2 gap-2 min-[500px]:grid-cols-3">
              {p.colors.slice(0, 24).map((c) => (
                <li key={c.name} className="flex min-w-0 items-center gap-2 text-[13px]">
                  <span className="h-6 w-6 shrink-0 rounded border border-line" style={{ background: c.hex }} />
                  <span className="min-w-0">
                    <span className="block truncate">{c.name}</span>
                    <span className="font-mono text-[10px] text-text3">{c.hex}</span>
                  </span>
                </li>
              ))}
            </ul>
          ) : (
            <Muted>No named colours found.</Muted>
          )}
          {Boolean(p.hard_coded_colours) && <p className="mt-3 text-xs text-warning">{p.hard_coded_colours} colours are written inline instead of named.</p>}
        </Card>
        <Card title="Type, spacing and corners">
          <dl className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-2 text-[13px]">
            <dt className="text-text3">Font</dt>
            <dd>{p.font_family || "System default"}</dd>
            <dt className="text-text3">Sizes</dt>
            <dd className="font-mono text-xs">{p.type?.map((t) => t.size).join(" · ") || "—"}</dd>
            <dt className="text-text3">Spacing</dt>
            <dd className="font-mono text-xs">{p.spacing?.join(" · ") || "—"}</dd>
            <dt className="text-text3">Corners</dt>
            <dd className="font-mono text-xs">{p.radii?.join(" · ") || "—"}</dd>
            {Object.entries(p.conventions ?? {}).map(([k, v]) => (
              <Pair key={k} k={k} v={v} />
            ))}
          </dl>
        </Card>
      </div>

      <section className="mt-4 rounded-[10px] border border-line bg-bg1" aria-labelledby="widgets-h">
        <div className="flex flex-wrap items-center justify-between gap-3 border-b border-line px-4 py-3">
          <div>
            <h2 id="widgets-h" className="font-semibold">
              Widgets
            </h2>
            <p className="text-xs text-text3">New screens reuse these when they fit. Turn one off to keep the model from using it.</p>
          </div>
          <label className="w-full min-[600px]:w-64">
            <span className="sr-only">Search widgets</span>
            <Input type="search" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search widgets" />
          </label>
        </div>
        {widgets.length === 0 ? (
          <Muted className="p-6 text-center">{q ? `No widget matches "${query.trim()}".` : "No public widgets were found in the files read."}</Muted>
        ) : (
          <table className="w-full text-[13px]">
            <thead className="text-left text-xs text-text3">
              <tr>
                <th scope="col" className="px-4 py-2 font-normal">
                  Widget
                </th>
                <th scope="col" className="hidden px-2 py-2 font-normal min-[600px]:table-cell">
                  Kind
                </th>
                <th scope="col" className="px-2 py-2 text-right font-normal">
                  Uses
                </th>
                <th scope="col" className="px-4 py-2 text-right font-normal">
                  Reuse
                </th>
              </tr>
            </thead>
            <tbody>
              {widgets.slice(0, SHOWN).map((w) => (
                <tr key={w.name} className="border-t border-line/60">
                  <td className="max-w-0 truncate px-4 py-2 font-mono text-xs" title={w.name}>
                    {w.name}
                  </td>
                  <td className="hidden px-2 py-2 text-text2 min-[600px]:table-cell">{w.kind}</td>
                  <td className="px-2 py-2 text-right font-mono text-xs text-text2">{w.uses}</td>
                  <td className="px-4 py-2 text-right">
                    <Toggle checked={w.reuse} onChange={(v) => setReuse(w.name, v)} label={`Reuse ${w.name}`} hideLabel />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        {widgets.length > SHOWN && <Muted className="border-t border-line px-4 py-2">Showing {SHOWN} of {widgets.length}. Search to find the rest.</Muted>}
      </section>

      <Confirm
        open={confirm}
        onClose={() => setConfirm(false)}
        title={`Delete ${name}?`}
        body="Its design profile is removed. Chats that used it keep their screens but new requests in them use no reference."
        action="Delete project"
        busy={deleting}
        onConfirm={remove}
      />
    </div>
  );
}

const Card = ({ title, children }: { title: string; children: ReactNode }) => (
  <section className="rounded-[10px] border border-line bg-bg1 p-4">
    <MonoLabel as="h2">{title}</MonoLabel>
    <div className="mt-3">{children}</div>
  </section>
);
const Muted = ({ children, className = "" }: { children: ReactNode; className?: string }) => <p className={`text-[13px] text-text3 ${className}`}>{children}</p>;
const Pair = ({ k, v }: { k: string; v: string }) => (
  <>
    <dt className="text-text3">{k}</dt>
    <dd>{v}</dd>
  </>
);
