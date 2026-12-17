"use client";

import Link from "next/link";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { useEffect, useRef, useState } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, Icon, Skeleton, Spinner, cx } from "@/components/ui";
import { ErrorNote, Field, PageHead, Select } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import type { DraftPackage, KitDraft, Layer } from "@/lib/api/types";
import { useResource } from "@/lib/use-resource";
import { LAYER_NAMES } from "./kits";

const MAX_TEXT = 40 * 1024 * 1024;
const MAX_BINARY = 30 * 1024 * 1024;
const pathOf = (f: File) => (f as File & { webkitRelativePath?: string }).webkitRelativePath || f.name;
const base = (p: string) => p.split("/").pop() ?? p;
const isText = (f: File) => /\.dart$/.test(f.name) || f.name === "pubspec.yaml";
const isFont = (f: File) => /\.(ttf|otf)$/i.test(f.name);
const isShot = (f: File) => /\.(png|jpe?g|webp)$/i.test(f.name) && /(^|\/)screenshots?\//i.test(pathOf(f));
// Build output and packages fetched by pub are not NJ's code.
const skipped = (p: string) => /(^|\/)(build|\.dart_tool|\.pub-cache|\.git|ios\/Pods)\//.test(p);

const dataUrl = (f: File) =>
  new Promise<string>((resolve, reject) => {
    const r = new FileReader();
    r.onload = () => resolve(String(r.result));
    r.onerror = () => reject(new Error(`Couldn't read ${f.name}.`));
    r.readAsDataURL(f);
  });

/**
 * Stage 0: the model reads NJ's Flutter monorepo (pubspecs, shared, module and app widgets,
 * every screen) and drafts one kit per package. A person checks the draft before it is published.
 */
export function KitNew() {
  const router = useRouter();
  const path = usePathname();
  const draftId = useSearchParams().get("draft");
  return draftId ? <DraftView id={draftId} onDone={() => router.push("/kits")} /> : <PickFolder onStarted={(id) => router.replace(`${path}?draft=${id}`)} />;
}

function PickFolder({ onStarted }: { onStarted: (id: string) => void }) {
  const { providers } = useStudio();
  const [picked, setPicked] = useState<{ text: File[]; fonts: File[]; shots: File[] }>({ text: [], fonts: [], shots: [] });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const folder = useRef<HTMLInputElement>(null);
  const noModel = providers.data && !providers.data.active_id;
  const packages = picked.text.filter((f) => f.name === "pubspec.yaml").length;

  function choose(list: FileList | null) {
    const all = [...(list ?? [])].filter((f) => !skipped(pathOf(f)));
    const next = { text: all.filter(isText), fonts: all.filter(isFont), shots: all.filter(isShot) };
    setPicked(next);
    setError(all.length && !next.text.some((f) => f.name.endsWith(".dart")) ? "No .dart files in that folder. Pick the top folder of the monorepo." : null);
  }

  async function start() {
    const textBytes = picked.text.reduce((n, f) => n + f.size, 0);
    const binBytes = [...picked.fonts, ...picked.shots].reduce((n, f) => n + f.size, 0);
    if (textBytes > MAX_TEXT) return setError("That's more than 40 MB of Dart code. Leave out generated files or pick fewer packages.");
    if (binBytes > MAX_BINARY) return setError("The fonts and screenshots are over 30 MB together. Remove large screenshots from the folder.");
    setBusy(true);
    setError(null);
    try {
      const files = await Promise.all(picked.text.map(async (f) => ({ name: pathOf(f), text: await f.text() })));
      const binaries = await Promise.all([
        ...picked.fonts.map(async (f) => ({ name: `fonts/${base(f.name)}`, data_url: await dataUrl(f) })),
        ...picked.shots.slice(0, 150).map(async (f) => ({ name: `screenshots/${base(f.name)}`, data_url: await dataUrl(f) })),
      ]);
      const r = await api<{ draft_id: string }>("/kits/draft", { method: "POST", body: JSON.stringify({ files, binaries, roles: {} }) });
      onStarted(r.draft_id);
    } catch (e) {
      setError(errorMessage(e));
      setBusy(false);
    }
  }

  return (
    <div className="mx-auto w-full max-w-3xl px-4 py-8 sm:px-8">
      <PageHead title="Make a kit from your code" sub="Pick the top folder of the Flutter monorepo. The model reads each package's colours, text styles and common widgets, and every screen, then drafts one kit per package for you to check." />
      <ol className="mt-5 flex flex-col gap-2 text-[13px] text-text2">
        <li>1. Only .dart files, pubspec.yaml, fonts (.ttf, .otf) and images in a screenshots folder are read. Nothing else leaves your computer.</li>
        <li>2. Shared packages (used by every app), modules and apps each become a kit. Apps build on their modules and the shared kit.</li>
        <li>3. You check the draft and fix roles before anything is published. Nothing is shared until you choose.</li>
      </ol>
      <div className="mt-5 rounded-[10px] border border-line bg-bg1 p-4">
        {/* webkitdirectory lets the browser hand over a whole folder. */}
        <input ref={folder} type="file" multiple className="hidden" aria-label="Monorepo folder" {...{ webkitdirectory: "" }} onChange={(e) => choose(e.target.files)} />
        <div className="flex flex-wrap items-center gap-3">
          <Button icon="folder" onClick={() => folder.current?.click()} disabled={busy}>
            {picked.text.length ? "Pick another folder" : "Pick the monorepo folder"}
          </Button>
          {picked.text.length > 0 && (
            <p className="text-[13px] text-text2" aria-live="polite">
              {picked.text.length} code files · {packages} package{packages === 1 ? "" : "s"} · {picked.fonts.length} font{picked.fonts.length === 1 ? "" : "s"} · {picked.shots.length} screenshot{picked.shots.length === 1 ? "" : "s"}
            </p>
          )}
        </div>
        {packages === 0 && picked.text.length > 0 && <p className="mt-2 text-xs text-warning">No pubspec.yaml found: everything will be read as one package.</p>}
        {noModel && <p className="mt-2 text-xs text-warning">No AI model is set up. An admin picks one in Settings.</p>}
        {error && (
          <div className="mt-3">
            <ErrorNote>{error}</ErrorNote>
          </div>
        )}
        <div className="mt-4 flex justify-end">
          <Button kind="primary" icon="sparkle" busy={busy} disabled={!picked.text.length || Boolean(noModel)} onClick={start}>
            Read the code and draft kits
          </Button>
        </div>
      </div>
    </div>
  );
}

function DraftView({ id, onDone }: { id: string; onDone: () => void }) {
  const { kits } = useStudio();
  const draft = useResource<KitDraft>(`/kits/draft/${id}`);
  const reload = draft.reload;
  const running = draft.data?.status === "running";
  const [choice, setChoice] = useState<Record<string, { include: boolean; role: Layer }>>({});
  const [visibility, setVisibility] = useState<"private" | "everyone">("private");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  // While the model works, ask again every few seconds.
  useEffect(() => {
    if (!running) return;
    const t = setInterval(reload, 2500);
    return () => clearInterval(t);
  }, [running, reload]);

  if (draft.loading && !draft.data) return <div className="mx-auto max-w-3xl p-8"><Skeleton lines={5} label="Loading the draft" /></div>;
  if (!draft.data)
    return (
      <div className="mx-auto max-w-3xl p-8">
        <ErrorNote onRetry={reload}>Couldn&apos;t load the draft. {draft.error}</ErrorNote>
        <p className="mt-3 text-[13px]"><Link href="/kits/new" className="text-accent underline">Start again</Link></p>
      </div>
    );
  const d = draft.data;
  const of = (p: DraftPackage) => choice[p.name] ?? { include: true, role: p.role };
  const set = (p: DraftPackage, v: Partial<{ include: boolean; role: Layer }>) => setChoice((c) => ({ ...c, [p.name]: { ...of(p), ...v } }));
  const included = d.packages.filter((p) => of(p).include);

  async function publish() {
    setBusy(true);
    setError(null);
    try {
      await api(`/kits/draft/${id}/publish`, { method: "POST", body: JSON.stringify({ visibility, packages: d.packages.map((p) => ({ name: p.name, ...of(p) })) }) });
      kits.reload();
      onDone();
    } catch (e) {
      setError(errorMessage(e));
      setBusy(false);
    }
  }

  return (
    <div className="mx-auto w-full max-w-4xl px-4 py-8 sm:px-8">
      <PageHead title="Check the drafted kits" sub="Each package of the monorepo is drafted as one kit. Fix any role the model guessed wrong, leave out packages you don't want, then publish." />
      {d.status === "running" && (
        <div role="status" className="mt-5 rounded-[10px] border border-line bg-bg1 p-4">
          <p className="flex items-center gap-2 text-[13px] text-text2">
            <Spinner size={14} className="text-accent" />
            {d.step || "Reading the code…"}
          </p>
          <progress className="mt-3 h-2 w-full accent-[var(--color-accent)]" max={Math.max(1, d.total)} value={d.done} aria-label="Draft progress" />
          <p className="mt-1 text-xs text-text3">
            {d.done} of {d.total} model calls. You can leave this page; the draft keeps going.
          </p>
        </div>
      )}
      {d.status === "failed" && (
        <div className="mt-5">
          <ErrorNote>The draft stopped: {d.error || "the model failed"}. <Link href="/kits/new" className="underline">Start again</Link></ErrorNote>
        </div>
      )}
      {d.status === "published" && (
        <p className="mt-5 text-[13px] text-success">
          Published as {d.kit_ids.length} kit{d.kit_ids.length === 1 ? "" : "s"}. <Link href="/kits" className="underline">Open design kits</Link>
        </p>
      )}
      {d.packages.length > 0 && (
        <ul className="mt-5 flex flex-col gap-3">
          {d.packages.map((p) => {
            const c = of(p);
            const failing = p.widgets.filter((w) => !w.rules_ok).length;
            return (
              <li key={p.name} className={cx("rounded-[10px] border bg-bg1 p-4", c.include ? "border-line" : "border-line opacity-60")}>
                <div className="flex flex-wrap items-start gap-3">
                  <div className="min-w-0 flex-1">
                    <h2 className="truncate font-semibold" title={p.name}>{p.name}</h2>
                    <p className="truncate font-mono text-[11px] text-text3" title={p.root}>{p.root || "(top folder)"}</p>
                    {p.deps.length > 0 && <p className="mt-1 text-xs text-text3">Uses {p.deps.join(", ")}</p>}
                  </div>
                  <label className="flex items-center gap-2 text-[13px]">
                    <input type="checkbox" checked={c.include} disabled={d.status !== "ready"} onChange={(e) => set(p, { include: e.target.checked })} />
                    Include
                  </label>
                  <label className="flex items-center gap-2 text-[13px]">
                    <span>Role</span>
                    <Select className="h-8 w-28" value={c.role} disabled={d.status !== "ready" || !c.include} onChange={(e) => set(p, { role: e.target.value as Layer })} aria-label={`Role of ${p.name}`}>
                      {(Object.keys(LAYER_NAMES) as Layer[]).map((l) => (
                        <option key={l} value={l}>{LAYER_NAMES[l]}</option>
                      ))}
                    </Select>
                  </label>
                </div>
                <p className="mt-2 text-[13px] text-text2">
                  {p.widgets.length} widget{p.widgets.length === 1 ? "" : "s"}
                  {failing > 0 && <span className="text-warning"> ({failing} with off-kit values)</span>} · {p.screens.length} screen{p.screens.length === 1 ? "" : "s"} read
                </p>
                {p.widgets.length > 0 && (
                  <ul aria-label={`Widgets of ${p.name}`} className="mt-2 flex flex-wrap gap-1">
                    {p.widgets.slice(0, 40).map((w) => (
                      <li key={w.name} className={cx("rounded-full border px-2 py-0.5 font-mono text-[11px]", w.rules_ok ? "border-line text-text2" : "border-warning/60 text-warning")} title={w.rules_ok ? "Uses kit values only" : "Uses values outside the kit"}>
                        {w.name}
                      </li>
                    ))}
                    {p.widgets.length > 40 && <li className="px-1 text-[11px] text-text3">+{p.widgets.length - 40} more</li>}
                  </ul>
                )}
                {p.notes.length > 0 && (
                  <details className="mt-2 text-xs text-text3">
                    <summary className="cursor-pointer">{p.notes.length} note{p.notes.length === 1 ? "" : "s"}</summary>
                    <ul className="mt-1 list-inside list-disc">{p.notes.slice(0, 30).map((n, i) => <li key={i} className="[overflow-wrap:anywhere]">{n}</li>)}</ul>
                  </details>
                )}
              </li>
            );
          })}
        </ul>
      )}
      {d.status === "ready" && (
        <div className="mt-5 flex flex-wrap items-end justify-end gap-3">
          <Field label="Who can use them" className="w-56">
            <Select value={visibility} onChange={(e) => setVisibility(e.target.value as "private" | "everyone")}>
              <option value="private">Only me (share later)</option>
              <option value="everyone">Everyone in the studio</option>
            </Select>
          </Field>
          {error && <ErrorNote>{error}</ErrorNote>}
          <Button kind="primary" icon="check" busy={busy} disabled={!included.length} onClick={publish}>
            Publish {included.length} kit{included.length === 1 ? "" : "s"}
          </Button>
        </div>
      )}
      {d.status === "ready" && !d.packages.length && <p className="mt-5 flex items-center gap-2 text-[13px] text-text3"><Icon name="warning" size={14} /> No packages were found.</p>}
    </div>
  );
}
