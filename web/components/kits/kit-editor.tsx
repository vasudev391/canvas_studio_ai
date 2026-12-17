"use client";

import Link from "next/link";
import { useParams } from "next/navigation";
import { useEffect, useState } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, MonoLabel, Skeleton, timeAgo } from "@/components/ui";
import { ErrorNote, Field, PageHead, Select, Textarea } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import type { KitDetail } from "@/lib/api/types";
import { useResource } from "@/lib/use-resource";
import { LayerBadge } from "./kits";

const fileUrl = (id: string, version: number, path: string) => `/api/kits/${id}/files?path=${encodeURIComponent(path)}&version=${version}`;

async function text(url: string): Promise<string> {
  const r = await fetch(url);
  if (r.status === 404) return "";
  if (!r.ok) throw new Error(`Couldn't read the file (${r.status}).`);
  return r.text();
}

/** One kit: its tokens, widgets (HTML twin beside the app screenshot), rules and patterns. Saving makes a new version. */
export function KitEditor() {
  const { kitId } = useParams<{ kitId: string }>();
  const { me, kits } = useStudio();
  const [version, setVersion] = useState<number | null>(null);
  const kit = useResource<KitDetail>(`/kits/${kitId}${version ? `?version=${version}` : ""}`);
  const [tokens, setTokens] = useState<string | null>(null);
  const [rules, setRules] = useState<string | null>(null);
  const [loadedFor, setLoadedFor] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState<string | null>(null);
  const k = kit.data;
  const key = k ? `${k.id}@${k.version}` : null;

  // The editable files of the version on screen.
  useEffect(() => {
    if (!k || key === loadedFor) return;
    let stale = false;
    Promise.all([text(fileUrl(k.id, k.version, "tokens.json")), text(fileUrl(k.id, k.version, "rules.md"))])
      .then(([t, r]) => {
        if (stale) return;
        setTokens(t);
        setRules(r);
        setLoadedFor(key);
      })
      .catch((e) => !stale && setError(errorMessage(e)));
    return () => {
      stale = true;
    };
  }, [k, key, loadedFor]);

  if (kit.loading && !k) return <div className="mx-auto max-w-5xl p-8"><Skeleton lines={8} label="Loading the kit" /></div>;
  if (!k)
    return (
      <div className="mx-auto max-w-5xl p-8">
        <ErrorNote onRetry={kit.status === 404 ? undefined : kit.reload}>{kit.status === 404 ? "This kit doesn't exist, or it isn't shared with you." : `Couldn't load the kit. ${kit.error ?? ""}`}</ErrorNote>
        <p className="mt-3 text-[13px]"><Link href="/kits" className="text-accent underline">Back to design kits</Link></p>
      </div>
    );

  const mine = k.owner_id === me.data?.id;
  const old = k.version !== k.latest_version;
  const m = k.manifest;
  const editable = mine && !old;

  async function save() {
    setBusy(true);
    setError(null);
    setSaved(null);
    try {
      try {
        JSON.parse(tokens ?? "{}");
      } catch {
        throw new Error("The tokens aren't valid JSON. Check the commas and quotes.");
      }
      await api(`/kits/${kitId}/versions`, { method: "POST", body: JSON.stringify({ files: { "tokens.json": tokens ?? "{}", "rules.md": rules ?? "" }, remove: [] }) });
      setVersion(null);
      setLoadedFor(null);
      kit.reload();
      kits.reload();
      setSaved(`Saved as version ${k!.latest_version + 1}. Chats on older versions keep theirs until they move.`);
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="mx-auto w-full max-w-5xl px-4 py-8 sm:px-8">
      <p className="mb-2 text-[13px]"><Link href="/kits" className="text-text2 hover:underline">← Design kits</Link></p>
      <PageHead
        title={k.name}
        sub={<>{mine ? "Yours" : k.owner_name} · {k.visibility === "everyone" ? "shared with everyone" : "only you"} · updated {timeAgo(k.updated_at)}</>}
        action={
          <div className="flex flex-wrap items-center gap-2">
            <LayerBadge kit={k} />
            <label className="flex items-center gap-2 text-[13px] text-text2">
              Version
              <Select className="h-8 w-24" value={k.version} onChange={(e) => (setVersion(Number(e.target.value)), setLoadedFor(null))}>
                {Array.from({ length: k.latest_version }, (_, i) => k.latest_version - i).map((v) => (
                  <option key={v} value={v}>v{v}{v === k.latest_version ? " (latest)" : ""}</option>
                ))}
              </Select>
            </label>
            <a href={`/api/kits/${k.id}/export?version=${k.version}`} download className="inline-flex h-8 items-center rounded-md px-2.5 text-[13px] text-text2 hover:bg-bg2 hover:text-text">Export zip</a>
          </div>
        }
      />
      {old && <p className="mt-3 rounded-md border border-line bg-bg2 px-3 py-2 text-[13px] text-text2">You&apos;re looking at version {k.version}. Only the latest version can be edited.</p>}
      {!m ? (
        <p className="mt-6 text-text3">This kit has no files yet.</p>
      ) : (
        <div className="mt-6 flex flex-col gap-8">
          <section aria-labelledby="colours">
            <MonoLabel as="h2" className="mb-2"><span id="colours">Colours ({m.tokens.colors.length})</span></MonoLabel>
            <ul className="grid grid-cols-2 gap-2 min-[600px]:grid-cols-4">
              {m.tokens.colors.map((c) => (
                <li key={c.name} className="flex min-w-0 items-center gap-2 rounded-md border border-line p-2">
                  <span aria-hidden className="h-7 w-7 shrink-0 rounded border border-line" style={{ background: c.hex }} />
                  <span className="min-w-0">
                    <span className="block truncate text-[13px]" title={c.name}>{c.name}</span>
                    <span className="block font-mono text-[11px] text-text3">{c.hex}</span>
                  </span>
                </li>
              ))}
            </ul>
            <p className="mt-3 text-[13px] text-text2">
              Type: {m.tokens.type.map((t) => `${t.name} ${t.size}/${t.weight}`).join(" · ") || "none"} · Fonts: {m.tokens.fonts.map((f) => f.family).join(", ") || "none"} · Spacing: {m.tokens.spacing.join(", ") || "none"} · Radius: {m.tokens.radius.join(", ") || "none"}
            </p>
          </section>

          <section aria-labelledby="widgets">
            <MonoLabel as="h2" className="mb-2"><span id="widgets">Widgets ({m.widgets.length})</span></MonoLabel>
            {m.widgets.length === 0 ? (
              <p className="text-[13px] text-text3">No widgets in this layer.</p>
            ) : (
              <ul className="grid gap-3 min-[760px]:grid-cols-2">
                {m.widgets.map((w) => {
                  const shot = k.files.includes(`widgets/${w.name}/preview.png`);
                  return (
                    <li key={w.name} className="rounded-[10px] border border-line bg-bg1 p-3">
                      <h3 className="truncate font-mono text-[13px] font-semibold" title={w.name}>{w.name} <span className="font-sans font-normal text-text3">· {w.kind}</span></h3>
                      {w.when_to_use && <p className="mt-1 text-xs text-text2 [overflow-wrap:anywhere]">{w.when_to_use}</p>}
                      <div className="mt-2 grid grid-cols-2 gap-2">
                        <figure>
                          <iframe title={`${w.name} as HTML`} sandbox="" loading="lazy" src={fileUrl(k.id, k.version, `widgets/${w.name}/widget.html`)} className="h-28 w-full rounded border border-line bg-white" />
                          <figcaption className="mt-1 text-[11px] text-text3">HTML twin</figcaption>
                        </figure>
                        <figure>
                          {shot ? (
                            // eslint-disable-next-line @next/next/no-img-element
                            <img src={fileUrl(k.id, k.version, `widgets/${w.name}/preview.png`)} alt={`${w.name} in the app`} width={240} height={112} className="h-28 w-full rounded border border-line object-contain" />
                          ) : (
                            <div className="flex h-28 items-center justify-center rounded border border-dashed border-line text-[11px] text-text3">No screenshot</div>
                          )}
                          <figcaption className="mt-1 text-[11px] text-text3">In the app</figcaption>
                        </figure>
                      </div>
                    </li>
                  );
                })}
              </ul>
            )}
          </section>

          {m.patterns.length > 0 && (
            <section aria-labelledby="patterns">
              <MonoLabel as="h2" className="mb-2"><span id="patterns">Patterns ({m.patterns.length})</span></MonoLabel>
              <ul className="flex flex-col gap-2">
                {m.patterns.map((p) => (
                  <li key={p.name} className="rounded-md border border-line p-3 text-[13px]">
                    <span className="font-semibold">{p.name}</span>
                    {p.description && <span className="text-text2"> · {p.description}</span>}
                    {p.widgets.length > 0 && <p className="mt-1 font-mono text-[11px] text-text3 [overflow-wrap:anywhere]">{p.widgets.join(" → ")}</p>}
                  </li>
                ))}
              </ul>
            </section>
          )}

          <section aria-labelledby="edit" className="flex flex-col gap-3">
            <MonoLabel as="h2"><span id="edit">{editable ? "Edit" : "Files"}</span></MonoLabel>
            {tokens === null ? (
              <Skeleton lines={3} label="Loading the files" />
            ) : (
              <>
                <Field label="Rules (one per line: R1 text (from: where))">
                  <Textarea rows={8} value={rules ?? ""} readOnly={!editable} onChange={(e) => setRules(e.target.value)} className="font-mono text-xs" />
                </Field>
                <Field label="Tokens (tokens.json: colours as #RRGGBB, sizes in px)">
                  <Textarea rows={14} value={tokens} readOnly={!editable} onChange={(e) => setTokens(e.target.value)} spellCheck={false} className="font-mono text-xs" />
                </Field>
              </>
            )}
            <div aria-live="polite">
              {error && <ErrorNote>{error}</ErrorNote>}
              {saved && <p className="text-[13px] text-success">{saved}</p>}
            </div>
            {editable && (
              <div className="flex justify-end">
                <Button kind="primary" busy={busy} disabled={tokens === null} onClick={save}>Save as a new version</Button>
              </div>
            )}
          </section>
        </div>
      )}
    </div>
  );
}
