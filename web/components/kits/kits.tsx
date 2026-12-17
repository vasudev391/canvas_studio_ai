"use client";

import Link from "next/link";
import { useRef, useState } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, ButtonLink, Diamond, Icon, Skeleton, cx, timeAgo } from "@/components/ui";
import { Confirm } from "@/components/ui/dialog";
import { ErrorNote, Input, PageHead } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import type { Kit } from "@/lib/api/types";

const isAdmin = (role?: string) => role === "admin" || role === "super_admin";
const MAX_ZIP = 50 * 1024 * 1024;

export const LAYER_NAMES = { shared: "Shared", module: "Module", app: "App" } as const;

export function LayerBadge({ kit }: { kit: Pick<Kit, "layer" | "app" | "module"> }) {
  const where = kit.layer === "app" ? kit.app : kit.layer === "module" ? kit.module : null;
  return (
    <span className="inline-flex max-w-full items-center gap-1 rounded-full border border-line px-2 py-0.5 font-mono text-[10px] uppercase text-text2">
      {LAYER_NAMES[kit.layer]}
      {where && <span className="truncate normal-case">· {where}</span>}
    </span>
  );
}

/** Reads a file as base64 (no data: prefix) for the JSON import call. */
const base64 = (f: File) =>
  new Promise<string>((resolve, reject) => {
    const r = new FileReader();
    r.onload = () => resolve(String(r.result).replace(/^data:[^,]*,/, ""));
    r.onerror = () => reject(new Error(`Couldn't read ${f.name}.`));
    r.readAsDataURL(f);
  });

/**
 * Design kits: the only colours, type, widgets and rules a kit chat may use. Layers: shared
 * (used by every app), module, and app; a chat on an app kit also gets its parents.
 */
export function Kits() {
  const { me, kits, activeKitId, setActiveKitId } = useStudio();
  const [removing, setRemoving] = useState<Kit | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const [query, setQuery] = useState("");
  const zipRef = useRef<HTMLInputElement>(null);
  const admin = isAdmin(me.data?.role);
  const q = query.trim().toLowerCase();
  const order = { shared: 0, module: 1, app: 2 };
  const list = (kits.data?.kits ?? [])
    .filter((k) => !q || [k.name, k.description, k.app ?? "", k.module ?? ""].some((t) => t.toLowerCase().includes(q)))
    .sort((a, b) => Number(b.is_official) - Number(a.is_official) || order[a.layer] - order[b.layer] || a.name.localeCompare(b.name));

  async function act(id: string, run: () => Promise<unknown>, ok?: string) {
    setBusy(id);
    setError(null);
    setDone(null);
    try {
      await run();
      kits.reload();
      if (ok) setDone(ok);
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  }

  async function importZip(file: File | undefined) {
    if (!file) return;
    if (file.size > MAX_ZIP) return setError("That zip is over 50 MB. Leave out large screenshots.");
    await act("import", async () => api("/kits/import", { method: "POST", body: JSON.stringify({ zip: await base64(file), visibility: "private" }) }), `Imported ${file.name}. It's private until you share it.`);
  }

  return (
    <div className="mx-auto w-full max-w-5xl px-4 py-8 sm:px-8">
      <PageHead
        title="Design kits"
        sub="A kit holds the only colours, type sizes, widgets and rules a kit chat may use. Screens built from a kit are checked against it, and off-kit values are fixed or flagged."
        action={
          <div className="flex flex-wrap gap-2">
            <Button icon="download" busy={busy === "import"} onClick={() => zipRef.current?.click()}>
              Import a kit zip
            </Button>
            <ButtonLink href="/kits/new" kind="primary" icon="sparkle">
              Make a kit from code
            </ButtonLink>
          </div>
        }
      />
      <input ref={zipRef} type="file" accept=".zip,application/zip" className="hidden" aria-label="Kit zip file" onChange={(e) => (importZip(e.target.files?.[0]), (e.target.value = ""))} />
      <label className="mt-5 block">
        <span className="sr-only">Search kits</span>
        <Input type="search" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search kits, apps or modules" />
      </label>
      <div aria-live="polite">
        {error && (
          <div className="mt-3">
            <ErrorNote>{error}</ErrorNote>
          </div>
        )}
        {done && <p className="mt-3 text-[13px] text-success">{done}</p>}
      </div>
      <div className="mt-4">
        {kits.loading && !kits.data ? (
          <Skeleton lines={4} label="Loading kits" />
        ) : kits.error && !kits.data ? (
          <ErrorNote onRetry={kits.reload}>Couldn&apos;t load kits. {kits.error}</ErrorNote>
        ) : list.length === 0 ? (
          <p className="flex flex-col items-center gap-2 rounded-[10px] border border-line p-8 text-center text-[13px] text-text3">
            <Icon name="badge" size={22} />
            {q ? `No kit matches "${query.trim()}".` : "No design kits yet. Make one from your Flutter code, or import a kit zip."}
          </p>
        ) : (
          <ul className="grid gap-3 min-[760px]:grid-cols-2">
            {list.map((k) => {
              const mine = k.owner_id === me.data?.id;
              const active = k.id === activeKitId;
              return (
                <li key={k.id} className={cx("flex flex-col rounded-[10px] border bg-bg1 p-4", active ? "border-reference/60" : "border-line")}>
                  <div className="flex items-start gap-2">
                    <Diamond active={active} />
                    <div className="min-w-0 flex-1">
                      <h2 className="truncate font-semibold" title={k.name}>
                        <Link href={`/kits/${k.id}`} className="hover:underline">
                          {k.name}
                        </Link>
                        {k.is_official && <span className="ml-2 align-middle font-mono text-[10px] text-reference">OFFICIAL</span>}
                      </h2>
                      <p className="text-xs text-text3">
                        {mine ? "You" : k.owner_name} · v{k.latest_version} · {k.visibility === "everyone" ? "everyone" : "only you"} · {timeAgo(k.updated_at)}
                      </p>
                    </div>
                    <LayerBadge kit={k} />
                  </div>
                  {k.description && <p className="mt-2 line-clamp-3 text-[13px] text-text2 [overflow-wrap:anywhere]">{k.description}</p>}
                  {k.parent_ids.length > 0 && <p className="mt-1 text-xs text-text3">Builds on {k.parent_ids.length} parent kit{k.parent_ids.length === 1 ? "" : "s"}.</p>}
                  <div className="mt-auto flex flex-wrap gap-1.5 pt-3">
                    {active ? (
                      <Button dense kind="ghost" onClick={() => setActiveKitId(null)}>
                        Stop using
                      </Button>
                    ) : (
                      <Button dense onClick={() => setActiveKitId(k.id)} aria-label={`Use ${k.name} for new chats`}>
                        Use for new chats
                      </Button>
                    )}
                    <ButtonLink dense href={`/kits/${k.id}`}>
                      {mine ? "Edit" : "Open"}
                    </ButtonLink>
                    <a href={`/api/kits/${k.id}/export`} download className="inline-flex h-8 items-center rounded-md px-2.5 text-[13px] text-text2 hover:bg-bg2 hover:text-text" aria-label={`Export ${k.name} as a zip`}>
                      Export
                    </a>
                    {admin && k.visibility === "everyone" && (
                      <Button
                        dense
                        kind="ghost"
                        busy={busy === `o${k.id}`}
                        onClick={() => act(`o${k.id}`, () => api(`/admin/kits/${k.id}/official`, { method: "PUT", body: JSON.stringify({ official: !k.is_official }) }))}
                      >
                        {k.is_official ? "Unmark official" : "Mark official"}
                      </Button>
                    )}
                    {mine && (
                      <Button dense kind="ghost" onClick={() => setRemoving(k)} aria-label={`Delete ${k.name}`}>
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
      <Confirm
        open={removing !== null}
        onClose={() => setRemoving(null)}
        title={`Delete ${removing?.name ?? ""}?`}
        body="Nobody can start new chats with it. Chats already on it keep their pinned version and can still build."
        action="Delete kit"
        busy={busy === removing?.id}
        onConfirm={() =>
          removing &&
          act(removing.id, () => api(`/kits/${removing.id}`, { method: "DELETE" })).then(() => {
            if (removing.id === activeKitId) setActiveKitId(null);
            setRemoving(null);
          })
        }
      />
    </div>
  );
}
