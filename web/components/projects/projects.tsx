"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useRef, useState, type FormEvent } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, Diamond, Icon, Skeleton, timeAgo } from "@/components/ui";
import { ErrorNote, Field, Input, PageHead } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import type { FileIn, Project } from "@/lib/api/types";

const MAX_FILES = 3000;
const MAX_BYTES = 30 * 1024 * 1024;
const wanted = (f: File) => /\.dart$/.test(f.name) || f.name === "pubspec.yaml";
const pathOf = (f: File) => (f as File & { webkitRelativePath?: string }).webkitRelativePath || f.name;

/** Reference projects: import one (its Dart files are read for colours and widgets), open, make active. */
export function Projects() {
  const router = useRouter();
  const { projects, activeProjectId, setActiveProjectId } = useStudio();
  const [picked, setPicked] = useState<File[]>([]);
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const folder = useRef<HTMLInputElement>(null);
  const files = useRef<HTMLInputElement>(null);

  function choose(list: FileList | null) {
    const all = [...(list ?? [])];
    const dart = all.filter(wanted);
    setPicked(dart);
    setError(all.length && !dart.length ? "No .dart files in what you chose. Pick the project folder, or its lib folder." : null);
    if (dart.length && !name) {
      const top = pathOf(dart[0]!).split("/")[0];
      if (top && top !== dart[0]!.name) setName(top);
    }
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!picked.length) return setError("Choose the project folder first.");
    const list = picked.slice(0, MAX_FILES);
    const total = list.reduce((n, f) => n + f.size, 0);
    if (total > MAX_BYTES) return setError("That's more than 30 MB of Dart files. Choose the lib folder only.");
    setBusy(true);
    setError(null);
    try {
      const sent: FileIn[] = await Promise.all(list.map(async (f) => ({ name: pathOf(f), mime: "text/plain", text: await f.text() })));
      const p = await api<Project>("/projects", { method: "POST", body: JSON.stringify({ name: name.trim(), files: sent }) });
      projects.reload();
      setActiveProjectId(p.id);
      router.push(`/projects/${p.id}`);
    } catch (err) {
      setError(errorMessage(err));
      setBusy(false);
    }
  }

  const list = projects.data?.projects ?? [];
  return (
    <div className="mx-auto w-full max-w-5xl px-4 py-8 sm:px-8">
      <PageHead title="Reference projects" sub="Import a Flutter project you already ship. Its colours, type, spacing and widgets are read so new screens look like the rest of the app." />

      <form onSubmit={submit} className="mt-6 rounded-[10px] border border-line bg-bg1 p-4" aria-label="Import a project">
        <h2 className="font-semibold">Import a project</h2>
        <p className="mt-1 text-[13px] text-text2">Only .dart files and pubspec.yaml are read, in your browser, then sent as text. Nothing else leaves your computer.</p>
        <div className="mt-4 grid gap-4 min-[700px]:grid-cols-[1fr_auto] min-[700px]:items-end">
          <Field label="Project name">
            <Input value={name} onChange={(e) => setName(e.target.value)} required maxLength={200} placeholder="e.g. NJ Wealth app" />
          </Field>
          <div className="flex flex-wrap gap-2">
            <Button icon="folder" onClick={() => folder.current?.click()}>
              Choose folder
            </Button>
            <Button kind="ghost" onClick={() => files.current?.click()}>
              Or pick files
            </Button>
          </div>
        </div>
        {/* webkitdirectory lets the browser hand over a whole folder. */}
        <input ref={folder} type="file" multiple className="hidden" {...{ webkitdirectory: "" }} onChange={(e) => choose(e.target.files)} />
        <input ref={files} type="file" multiple accept=".dart,.yaml" className="hidden" onChange={(e) => choose(e.target.files)} />
        <div className="mt-3 flex flex-wrap items-center justify-between gap-3">
          <p className="text-[13px] text-text2" aria-live="polite">
            {picked.length ? `${picked.length} Dart file${picked.length === 1 ? "" : "s"} chosen${picked.length > MAX_FILES ? ` (the first ${MAX_FILES} are read)` : ""}.` : "No folder chosen yet."}
          </p>
          <Button type="submit" kind="primary" busy={busy} disabled={!picked.length || !name.trim()}>
            Import and read
          </Button>
        </div>
        {error && (
          <div className="mt-3">
            <ErrorNote>{error}</ErrorNote>
          </div>
        )}
      </form>

      <h2 className="mt-8 font-mono text-[11px] uppercase tracking-[0.08em] text-text3">Your projects</h2>
      <div className="mt-2 rounded-[10px] border border-line">
        {projects.loading && !projects.data ? (
          <div className="p-4">
            <Skeleton lines={3} label="Loading projects" />
          </div>
        ) : projects.error && !projects.data ? (
          <div className="p-4">
            <ErrorNote onRetry={projects.reload}>Couldn&apos;t load your projects. {projects.error}</ErrorNote>
          </div>
        ) : list.length === 0 ? (
          <p className="flex flex-col items-center gap-2 p-8 text-center text-[13px] text-text3">
            <Icon name="folder" size={22} />
            No projects yet. Import one above, or start without a reference.
          </p>
        ) : (
          <ul>
            {list.map((p) => (
              <li key={p.id} className="flex flex-wrap items-center gap-x-4 gap-y-2 border-b border-line/60 px-4 py-3 last:border-b-0">
                <Diamond active={p.id === activeProjectId} />
                <Link href={`/projects/${p.id}`} className="min-w-0 flex-1 basis-48 truncate font-medium hover:underline">
                  {p.name}
                </Link>
                <span className="font-mono text-[11px] text-text3">
                  {p.widget_count} widgets · {p.chat_count} chats · {timeAgo(p.created_at)}
                </span>
                {p.id === activeProjectId ? (
                  <span className="font-mono text-[10px] text-reference">ACTIVE</span>
                ) : (
                  <Button dense kind="ghost" onClick={() => setActiveProjectId(p.id)}>
                    Use for new chats
                  </Button>
                )}
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}
