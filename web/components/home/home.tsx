"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useRef, useState, useSyncExternalStore, type DragEvent, type KeyboardEvent, type ReactNode } from "react";
import { AttachmentChip } from "@/components/studio/attachment-chip";
import { ModelChip, ProjectPicker } from "@/components/studio/pickers";
import { useOpenChats, useStudio } from "@/components/studio/studio-data";
import { Button, ButtonLink, Diamond, Icon, MonoLabel, Skeleton, Spinner, cx, timeAgo, type IconName } from "@/components/ui";
import { api, errorMessage } from "@/lib/api/client";
import type { ChatSummary } from "@/lib/api/types";
import { ACCEPT, DOC_TYPES, IMAGE_TYPES, readFile, type Picked } from "@/lib/files";
import { setPending } from "@/lib/pending";
import { EXAMPLES } from "./examples";

type Mode = "prompt" | "screenshot" | "srs";

const greetingNow = () => {
  const h = new Date().getHours();
  return h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening";
};
const noSubscribe = () => () => {};

/** Home (layout C1, "Grid"): the request box, examples in a grid, recent chats and projects. */
export function Home() {
  const router = useRouter();
  const { me, providers, chats: chatsRes, projects, activeProjectId, activeStyleId, activeKitId } = useStudio();
  const chats = useOpenChats();
  const greeting = useSyncExternalStore(noSubscribe, greetingNow, () => "Hello");
  const [mode, setMode] = useState<Mode>("prompt");
  const [prompt, setPrompt] = useState("");
  const [files, setFiles] = useState<Picked[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [starting, setStarting] = useState(false);
  const [reading, setReading] = useState(false);
  const textRef = useRef<HTMLTextAreaElement>(null);
  const fileRef = useRef<HTMLInputElement>(null);

  const noModel = providers.data !== undefined && providers.data.active_id === null;
  const hasInput = prompt.trim() !== "" || files.length > 0;
  const firstName = me.data?.name.split(" ")[0];

  async function addFiles(list: FileList | null) {
    if (!list?.length) return;
    setReading(true);
    const read = await Promise.all([...list].map(readFile));
    setReading(false);
    const ok = read.filter((r): r is Picked => !("error" in r));
    const bad = read.filter((r): r is { error: string } => "error" in r);
    setFiles((f) => [...f, ...ok]);
    setError(bad.length ? bad.map((b) => b.error).join(" ") : null);
    if (ok.length) {
      setMode("prompt");
      if (!prompt.trim()) setPrompt(ok.some((f) => f.kind === "image") ? "Recreate this screen" : "Build the screens described in the attached file");
      requestAnimationFrame(() => textRef.current?.focus());
    }
  }

  async function start() {
    if (!hasInput || noModel || starting) return;
    setStarting(true);
    setError(null);
    try {
      const text = prompt.trim();
      const chat = await api<ChatSummary>("/chats", {
        method: "POST",
        body: JSON.stringify({ title: (text || files[0]?.name || "Untitled").slice(0, 80), project_id: activeProjectId, style_id: activeStyleId, kit_id: activeKitId, input: files.some((f) => f.kind === "image") ? "screenshot" : "prompt" }),
      });
      setPending(chat.id, { prompt: text, files });
      chatsRes.set((old) => (old ? { chats: [chat, ...old.chats] } : old));
      router.push(`/chat/${chat.id}`);
    } catch (e) {
      setError(errorMessage(e));
      setStarting(false);
    }
  }

  const onKey = (e: KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === "Enter" && (e.ctrlKey || e.metaKey)) {
      e.preventDefault();
      void start();
    }
  };

  const fillExample = (text: string) => {
    setMode("prompt");
    setPrompt(text);
    requestAnimationFrame(() => {
      const t = textRef.current;
      t?.focus();
      t?.setSelectionRange(text.length, text.length);
    });
  };

  return (
    <div className="mx-auto w-full max-w-[1440px] px-4 pb-16 pt-6 sm:px-8 sm:pt-8">
      <div className="flex flex-col gap-4 min-[1000px]:flex-row min-[1000px]:items-end">
        <div className="min-w-0 flex-1">
          <MonoLabel>
            {greeting}
            {firstName ? `, ${firstName}` : ""}
          </MonoLabel>
          <h1 className="mt-2 text-[30px] font-semibold leading-[1.15] sm:text-[38px]">What screen do you need?</h1>
          <p className="mt-1.5 text-[15px] text-text2">Describe it, upload a screenshot or an SRS. Approve the plan, get a working screen.</p>
        </div>
        <StepStrip />
      </div>

      {noModel && (
        <div role="status" className="mt-5 flex flex-wrap items-center gap-3 rounded-[10px] border border-warning/45 bg-warning/10 px-4 py-3">
          <Icon name="chip" size={20} className="text-warning" />
          <div className="min-w-0 flex-1">
            <p className="font-semibold">Connect an AI model to start</p>
            <p className="text-[13px] text-text2">An admin adds your Qwen, vLLM or Ollama server once in Settings. Screens are generated by it.</p>
          </div>
          <ButtonLink href="/settings" kind="primary" dense>
            Set up model
          </ButtonLink>
        </div>
      )}

      <section aria-label="New request" className="mt-5 overflow-hidden rounded-xl border border-line-strong bg-bg1 has-[textarea:focus-visible]:border-accent">
        <div role="tablist" aria-label="How to describe the screen" className="flex overflow-x-auto border-b border-line">
          {(
            [
              ["prompt", "Describe", "edit"],
              ["screenshot", "Screenshot", "image"],
              ["srs", "SRS document", "doc"],
            ] as [Mode, string, IconName][]
          ).map(([m, label, icon]) => (
            <button
              key={m}
              type="button"
              role="tab"
              aria-selected={mode === m}
              onClick={() => setMode(m)}
              className={cx(
                "-mb-px flex h-11 shrink-0 items-center gap-2 border-b-2 px-4 text-sm",
                mode === m ? "border-accent font-semibold text-text" : "border-transparent text-text2 hover:text-text",
              )}
            >
              <Icon name={icon} size={16} className={mode === m ? "text-accent" : "text-text3"} />
              {label}
            </button>
          ))}
        </div>

        {mode === "prompt" ? (
          <div className="px-[18px] pb-2 pt-3.5">
            <label htmlFor="home-prompt" className="sr-only">
              Describe the screen
            </label>
            <textarea
              id="home-prompt"
              ref={textRef}
              value={prompt}
              onChange={(e) => setPrompt(e.target.value)}
              onKeyDown={onKey}
              rows={3}
              autoFocus
              placeholder='Describe the screen, e.g. "A mutual fund details screen with NAV, invested amount, current value, returns and an Invest button. Phone first, bank blue."'
              className="field-sizing-content max-h-[40vh] min-h-[84px] w-full resize-none bg-transparent text-base leading-relaxed outline-none placeholder:text-text3"
            />
            {files.length > 0 && (
              <ul aria-label="Attached files" className="mt-2 flex flex-wrap gap-2">
                {files.map((f) => (
                  <li key={f.id} className="max-w-full">
                    <AttachmentChip name={f.name} size={f.size} image={f.kind === "image"} onRemove={() => setFiles((all) => all.filter((x) => x.id !== f.id))} />
                  </li>
                ))}
              </ul>
            )}
          </div>
        ) : (
          <DropZone
            icon={mode === "screenshot" ? "image" : "doc"}
            title={mode === "screenshot" ? "Upload a screenshot or design reference" : "Upload an SRS / BRD document"}
            sub={mode === "screenshot" ? "PNG, JPG, WEBP · the AI rebuilds it" : "PDF, Word, Excel, PowerPoint, TXT · screens are found for you"}
            accept={mode === "screenshot" ? IMAGE_TYPES : DOC_TYPES}
            onFiles={(l) => addFiles(l)}
            reading={reading}
          />
        )}

        <div className="flex flex-wrap items-center justify-between gap-2.5 border-t border-line px-3 py-2.5">
          <div className="flex flex-wrap items-center gap-2">
            {mode === "prompt" && (
              <>
                <Button kind="ghost" dense icon="attach" busy={reading} onClick={() => fileRef.current?.click()} title="Images, PDF, Word, Excel, PowerPoint, text">
                  Attach
                </Button>
                <input ref={fileRef} type="file" multiple accept={ACCEPT} className="hidden" onChange={(e) => (addFiles(e.target.files), (e.target.value = ""))} />
              </>
            )}
            <ProjectPicker />
            <ModelChip />
          </div>
          {mode === "prompt" && (
            <Button kind="primary" icon="sparkle" busy={starting} disabled={!hasInput || noModel || reading} onClick={start} title={noModel ? "Set up an AI model first" : hasInput ? "Ctrl/⌘ + Enter" : "Describe the screen first"}>
              Generate UI
            </Button>
          )}
        </div>
      </section>
      <p role="alert" className="mt-2 min-h-5 text-[13px] text-accent">
        {error}
      </p>

      <div className="mt-4 flex flex-wrap items-baseline justify-between gap-2">
        <MonoLabel as="h2">Start from an example</MonoLabel>
        <p className="text-xs text-text3">Click one to fill in the request</p>
      </div>
      <ul className="mt-3 grid grid-cols-1 gap-3 min-[560px]:grid-cols-2 min-[900px]:grid-cols-4">
        {EXAMPLES.map((e) => (
          <li key={e.name}>
            <button
              type="button"
              onClick={() => fillExample(e.prompt)}
              className="flex w-full items-center gap-3 rounded-[10px] border border-line bg-bg1 p-3.5 text-left transition-colors hover:border-line-strong hover:bg-bg2"
            >
              <span className="flex h-[38px] w-[38px] shrink-0 items-center justify-center rounded-lg bg-bg2 text-accent">
                <Icon name={e.icon} size={20} />
              </span>
              <span className="min-w-0">
                <span className="block font-semibold">{e.name}</span>
                <span className="block truncate text-[13px] text-text2">{e.detail}</span>
              </span>
            </button>
          </li>
        ))}
      </ul>

      <div className="mt-8 grid grid-cols-1 gap-4 min-[760px]:grid-cols-2">
        <Panel title="Recent chats" action={{ label: "All chats", href: "/history" }}>
          {chatsRes.loading && !chatsRes.data ? (
            <Skeleton lines={3} label="Loading chats" />
          ) : chatsRes.error && !chatsRes.data ? (
            <Empty icon="chat" text={`Couldn't load your chats. ${chatsRes.error}`} action={<Button dense onClick={chatsRes.reload}>Retry</Button>} />
          ) : chats.length === 0 ? (
            <Empty icon="chat" text="No chats yet. Your first request starts one." />
          ) : (
            <ul>
              {chats.slice(0, 5).map((c) => (
                <li key={c.id}>
                  <Link href={`/chat/${c.id}`} className="flex items-center gap-3 border-b border-line/60 px-3 py-3 hover:bg-bg2">
                    <span className="min-w-0 flex-1 truncate">{c.title}</span>
                    <span className="shrink-0 font-mono text-[11px] text-text3">{timeAgo(c.updated_at)}</span>
                  </Link>
                </li>
              ))}
            </ul>
          )}
        </Panel>
        <Panel title="Reference projects" action={{ label: "Import", href: "/projects" }}>
          {projects.loading && !projects.data ? (
            <Skeleton lines={2} label="Loading projects" />
          ) : projects.error && !projects.data ? (
            <Empty icon="folder" text={`Couldn't load your projects. ${projects.error}`} action={<Button dense onClick={projects.reload}>Retry</Button>} />
          ) : !projects.data?.projects.length ? (
            <Empty icon="folder" text="Import your Flutter project so new screens use its colours and widgets." action={<ButtonLink href="/projects" dense>Import a project</ButtonLink>} />
          ) : (
            <ul>
              {projects.data.projects.map((p) => (
                <li key={p.id} className="flex items-center gap-3 border-b border-line/60 px-3 py-3">
                  <Diamond active={p.id === activeProjectId} />
                  <span className="min-w-0 flex-1 truncate">{p.name}</span>
                  <span className="shrink-0 font-mono text-[11px] text-text3">{p.widget_count} widgets</span>
                </li>
              ))}
            </ul>
          )}
        </Panel>
      </div>
    </div>
  );
}

function StepStrip() {
  const steps = ["Describe", "Approve the plan", "Get a screen"];
  return (
    <ol aria-label="How it works" className="flex shrink-0 flex-wrap items-center gap-2 text-[13px] text-text2">
      {steps.map((s, i) => (
        <li key={s} className="flex items-center gap-2">
          <span className="flex h-6 w-6 items-center justify-center rounded-full border border-line-strong font-mono text-[11px] text-text">{i + 1}</span>
          {s}
          {i < steps.length - 1 && <span aria-hidden className="mx-1 h-px w-6 bg-line-strong" />}
        </li>
      ))}
    </ol>
  );
}

function DropZone({ icon, title, sub, accept, onFiles, reading }: { icon: IconName; title: string; sub: string; accept: string; onFiles: (l: FileList | null) => void; reading: boolean }) {
  const input = useRef<HTMLInputElement>(null);
  const [over, setOver] = useState(false);
  const drop = (e: DragEvent) => {
    e.preventDefault();
    setOver(false);
    onFiles(e.dataTransfer.files);
  };
  return (
    <div className="p-4">
      <button
        type="button"
        onClick={() => input.current?.click()}
        onDragOver={(e) => (e.preventDefault(), setOver(true))}
        onDragLeave={() => setOver(false)}
        onDrop={drop}
        className={cx("flex h-[132px] w-full flex-col items-center justify-center gap-1.5 rounded-lg border border-dashed text-center", over ? "border-accent bg-accent-tint" : "border-line-strong hover:bg-bg2")}
      >
        {reading ? <Spinner size={20} className="text-accent" /> : <Icon name={icon} size={22} className="text-text2" />}
        <span className="text-text2">{reading ? "Reading the file…" : title}</span>
        <span className="text-xs text-text3">{sub}</span>
      </button>
      <input ref={input} type="file" accept={accept} className="hidden" onChange={(e) => (onFiles(e.target.files), (e.target.value = ""))} />
    </div>
  );
}

function Panel({ title, action, children }: { title: string; action: { label: string; href: string }; children: ReactNode }) {
  return (
    <section className="rounded-[10px] border border-line bg-bg1">
      <div className="flex items-center justify-between border-b border-line px-3 py-2.5">
        <MonoLabel as="h2">{title}</MonoLabel>
        <Link href={action.href} className="text-xs text-text3 hover:text-text">
          {action.label}
        </Link>
      </div>
      {children}
    </section>
  );
}

function Empty({ icon, text, action }: { icon: IconName; text: string; action?: ReactNode }) {
  return (
    <div className="flex flex-col items-center gap-2.5 px-6 py-8 text-center">
      <Icon name={icon} size={22} className="text-text3" />
      <p className="max-w-sm text-[13px] leading-relaxed text-text3">{text}</p>
      {action}
    </div>
  );
}
