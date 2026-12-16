"use client";

import { useState, type FormEvent } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, Diamond, Icon, Skeleton, cx, timeAgo } from "@/components/ui";
import { Confirm, Dialog } from "@/components/ui/dialog";
import { ErrorNote, Field, Input, PageHead, Select, Textarea } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import type { Style } from "@/lib/api/types";

const isAdmin = (role?: string) => role === "admin" || role === "super_admin";

/** Design styles people publish from their projects, for anyone to build new chats on. */
export function Styles() {
  const { me, styles, projects, activeStyleId, setActiveStyleId } = useStudio();
  const [publishing, setPublishing] = useState(false);
  const [removing, setRemoving] = useState<Style | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [query, setQuery] = useState("");
  const admin = isAdmin(me.data?.role);
  const q = query.trim().toLowerCase();
  const list = (styles.data?.styles ?? [])
    .filter((st) => !q || st.name.toLowerCase().includes(q) || st.description.toLowerCase().includes(q))
    .sort((a, b) => Number(b.is_official) - Number(a.is_official) || b.use_count - a.use_count);

  async function act(id: string, run: () => Promise<unknown>) {
    setBusy(id);
    setError(null);
    try {
      await run();
      styles.reload();
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  }

  return (
    <div className="mx-auto w-full max-w-5xl px-4 py-8 sm:px-8">
      <PageHead
        title="Shared styles"
        sub="A style is a project's colours, type and widgets that others can build on without having the project. Official styles are marked by an admin."
        action={
          <Button kind="primary" icon="plus" onClick={() => setPublishing(true)} disabled={!projects.data?.projects.length} title={projects.data?.projects.length ? undefined : "Import a project first"}>
            Publish a style
          </Button>
        }
      />
      <label className="mt-5 block">
        <span className="sr-only">Search styles</span>
        <Input type="search" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search styles" />
      </label>
      {error && (
        <div className="mt-3">
          <ErrorNote>{error}</ErrorNote>
        </div>
      )}
      <div className="mt-4">
        {styles.loading && !styles.data ? (
          <Skeleton lines={4} label="Loading styles" />
        ) : styles.error && !styles.data ? (
          <ErrorNote onRetry={styles.reload}>Couldn&apos;t load styles. {styles.error}</ErrorNote>
        ) : list.length === 0 ? (
          <p className="flex flex-col items-center gap-2 rounded-[10px] border border-line p-8 text-center text-[13px] text-text3">
            <Icon name="palette" size={22} />
            {q ? `No style matches "${query.trim()}".` : "No shared styles yet. Publish one from a project you imported."}
          </p>
        ) : (
          <ul className="grid gap-3 min-[760px]:grid-cols-2">
            {list.map((st) => {
              const colors = (Array.isArray(st.profile.colors) ? st.profile.colors : []) as { hex: string; name: string }[];
              const mine = st.owner_id === me.data?.id;
              const active = st.id === activeStyleId;
              return (
                <li key={st.id} className={cx("flex flex-col rounded-[10px] border bg-bg1 p-4", active ? "border-reference/60" : "border-line")}>
                  <div className="flex items-start gap-2">
                    <Diamond active={active} />
                    <div className="min-w-0 flex-1">
                      <h2 className="truncate font-semibold" title={st.name}>
                        {st.name}
                        {st.is_official && <span className="ml-2 align-middle font-mono text-[10px] text-reference">OFFICIAL</span>}
                      </h2>
                      <p className="text-xs text-text3">
                        {mine ? "You" : st.owner_name} · {st.visibility === "everyone" ? "everyone" : "only you"} · used in {st.use_count} chat{st.use_count === 1 ? "" : "s"} · {timeAgo(st.updated_at)}
                      </p>
                    </div>
                  </div>
                  {st.description && <p className="mt-2 line-clamp-3 text-[13px] text-text2 [overflow-wrap:anywhere]">{st.description}</p>}
                  {colors.length > 0 && (
                    <ul aria-label="Colours" className="mt-3 flex flex-wrap gap-1">
                      {colors.slice(0, 12).map((c) => (
                        <li key={c.name} title={`${c.name} ${c.hex}`} className="h-5 w-5 rounded border border-line" style={{ background: c.hex }} />
                      ))}
                    </ul>
                  )}
                  <div className="mt-auto flex flex-wrap gap-1.5 pt-3">
                    {active ? (
                      <Button dense kind="ghost" onClick={() => setActiveStyleId(null)}>
                        Stop using
                      </Button>
                    ) : (
                      <Button dense onClick={() => setActiveStyleId(st.id)}>
                        Use for new chats
                      </Button>
                    )}
                    {admin && (
                      <Button
                        dense
                        kind="ghost"
                        busy={busy === `o${st.id}`}
                        onClick={() => act(`o${st.id}`, () => api(`/admin/styles/${st.id}/official`, { method: "POST", body: JSON.stringify({ official: !st.is_official }) }))}
                      >
                        {st.is_official ? "Unmark official" : "Mark official"}
                      </Button>
                    )}
                    {mine && (
                      <Button dense kind="ghost" onClick={() => setRemoving(st)} aria-label={`Delete ${st.name}`}>
                        Delete
                      </Button>
                    )}
                  </div>
                </li>
              );
            })}
          </ul>
        )}
      </div>
      {publishing && (
        <PublishDialog
          onClose={() => setPublishing(false)}
          onDone={() => {
            setPublishing(false);
            styles.reload();
          }}
        />
      )}
      <Confirm
        open={removing !== null}
        onClose={() => setRemoving(null)}
        title={`Delete ${removing?.name ?? ""}?`}
        body="People can't start new chats with it. Chats already using it keep their screens; new requests in them use no reference."
        action="Delete style"
        busy={busy === removing?.id}
        onConfirm={() =>
          removing &&
          act(removing.id, () => api(`/styles/${removing.id}`, { method: "DELETE" })).then(() => {
            if (removing.id === activeStyleId) setActiveStyleId(null);
            setRemoving(null);
          })
        }
      />
    </div>
  );
}

function PublishDialog({ onClose, onDone }: { onClose: () => void; onDone: () => void }) {
  const { projects } = useStudio();
  const list = projects.data?.projects ?? [];
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const f = new FormData(e.currentTarget);
    setBusy(true);
    setError(null);
    try {
      await api("/styles", {
        method: "POST",
        body: JSON.stringify({ name: f.get("name"), description: f.get("description"), source_project_id: f.get("project"), visibility: f.get("visibility") }),
      });
      onDone();
    } catch (err) {
      setError(errorMessage(err));
      setBusy(false);
    }
  }

  return (
    <Dialog open onClose={onClose} title="Publish a style">
      <form onSubmit={submit} className="flex flex-col gap-3">
        <Field label="From project">
          <Select name="project" required defaultValue={list[0]?.id}>
            {list.map((p) => (
              <option key={p.id} value={p.id}>
                {p.name}
              </option>
            ))}
          </Select>
        </Field>
        <Field label="Style name">
          <Input name="name" required maxLength={120} defaultValue={list[0]?.name ?? ""} />
        </Field>
        <Field label="What it's for" hint="Optional. Say which apps or teams it suits.">
          <Textarea name="description" maxLength={2000} rows={3} />
        </Field>
        <Field label="Who can use it">
          <Select name="visibility" defaultValue="everyone">
            <option value="everyone">Everyone in the studio</option>
            <option value="private">Only me</option>
          </Select>
        </Field>
        {error && <ErrorNote>{error}</ErrorNote>}
        <div className="mt-2 flex justify-end gap-2">
          <Button kind="ghost" onClick={onClose}>
            Cancel
          </Button>
          <Button type="submit" kind="primary" busy={busy}>
            Publish
          </Button>
        </div>
      </form>
    </Dialog>
  );
}
