"use client";

import { useEffect, useRef, useState, type KeyboardEvent } from "react";
import { Comments } from "@/components/collab/comments";
import { AttachmentChip } from "@/components/studio/attachment-chip";
import { ModelChip } from "@/components/studio/pickers";
import { Button, Icon, Spinner, cx } from "@/components/ui";
import type { Chat, Message, Revision } from "@/lib/api/types";
import { ACCEPT, readFile, type Picked } from "@/lib/files";
import { KitBanner, ScreenPlanCard, ScreensPanel, StageStrip, currentScreenPlan } from "./kit-flow";
import { PlanCard } from "./plan-card";
import type { Busy, LiveAnswer } from "./workspace";

type Props = {
  chat: Chat;
  sent: Message[];
  busy: Busy;
  /** Progress of the running model call. */
  live?: LiveAnswer;
  error: string | null;
  planFirst: boolean;
  onPlanFirst: (on: boolean) => void;
  onSend: (text: string, files: Picked[]) => void;
  onApprove: (messageId: string, answers: string[]) => void;
  onShowRevision: (label: string) => void;
  shown: string | null;
  tab: PanelTab;
  onTab: (t: PanelTab) => void;
  /** Kit chats only: the screen workflow. */
  kit?: KitControls;
  /** The chat as the preview shows it (in kit chats, only the selected screen's versions). */
  view?: Chat;
};

export type KitControls = {
  screen: string | null;
  shownRev: Revision | undefined;
  building: string | null;
  approving: boolean;
  moving: boolean;
  /** A message now asks for a change to the selected screen. */
  canChange: boolean;
  onScreen: (name: string) => void;
  onShow: (label: string) => void;
  onBuild: (name: string) => void;
  onChange: (text: string) => void;
  onApproveScreenPlan: (messageId: string, decisions: { name: string; approved: boolean }[]) => void;
  onApproveScreen: (rev: Revision) => void;
  onMove: () => void;
  onShowMessageRevision: (uuid: string) => void;
  labelOf: (uuid: string) => string;
};

export type PanelTab = "chat" | "screens" | "comments" | "code";
const TAB_NAMES: Record<PanelTab, string> = { chat: "Chat", screens: "Screens", comments: "Comments", code: "Code" };

/** The right panel: the conversation and the composer, and the shown screen's HTML. */
export function ChatPanel(props: Props) {
  const { tab, onTab } = props;
  return (
    <div className="flex min-h-0 flex-1 flex-col">
      {/* Narrow screens pick Chat, Preview or Comments in the workspace's own tabs. */}
      <div role="tablist" aria-label="Panel" className="hidden h-11 shrink-0 items-stretch border-b border-line px-2 min-[900px]:flex">
        {(props.kit ? (["chat", "screens", "comments", "code"] as const) : (["chat", "comments", "code"] as const)).map((t) => (
          <button
            key={t}
            type="button"
            role="tab"
            aria-selected={tab === t}
            onClick={() => onTab(t)}
            className={cx("-mb-px border-b-2 px-2.5 text-sm", tab === t ? "border-accent text-text" : "border-transparent text-text3 hover:text-text2")}
          >
            {TAB_NAMES[t]}
          </button>
        ))}
      </div>
      {props.kit && <StageStrip stage={props.chat.stage ?? ""} />}
      {props.kit && <KitBanner chat={props.chat} busy={props.kit.moving} onMove={props.kit.onMove} />}
      {tab === "screens" && props.kit ? (
        <ScreensPanel
          chat={props.chat}
          screen={props.kit.screen}
          shown={props.kit.shownRev}
          building={props.kit.building}
          approving={props.kit.approving}
          error={props.error}
          onScreen={props.kit.onScreen}
          onShow={props.kit.onShow}
          onBuild={props.kit.onBuild}
          onApprove={props.kit.onApproveScreen}
        />
      ) : tab === "comments" ? (
        <Comments chatId={props.chat.id} canComment isOwner revision={props.shown ?? props.chat.revisions.at(-1)?.id ?? null} />
      ) : (
        <>
          {/* The Code tab is a desktop tool; narrow screens show the conversation instead. */}
          <div className={cx("min-h-0 flex-1 flex-col", tab === "code" ? "flex min-[900px]:hidden" : "flex")}>
            <Conversation {...props} />
          </div>
          {tab === "code" && (
            <div className="hidden min-h-0 flex-1 flex-col min-[900px]:flex">
              <Code chat={props.view ?? props.chat} shown={props.shown} />
            </div>
          )}
        </>
      )}
    </div>
  );
}

function Conversation({ chat, sent, busy, live, error, planFirst, onPlanFirst, onSend, onApprove, onShowRevision, kit }: Props) {
  const [text, setText] = useState("");
  const [files, setFiles] = useState<Picked[]>([]);
  const [fileError, setFileError] = useState<string | null>(null);
  const [reading, setReading] = useState(false);
  const end = useRef<HTMLDivElement>(null);
  const fileRef = useRef<HTMLInputElement>(null);
  const messages = [...chat.messages, ...sent];
  const hasRevisions = chat.revisions.length > 0;
  const stage = chat.stage ?? "";
  // Kit chats: messages plan until the screen plan exists, then ask for changes to one screen.
  const kitChange = Boolean(kit?.canChange);
  const kitLocked = Boolean(kit) && !kitChange && !["requirement", "analysis"].includes(stage);
  const willPlan = kit ? !kitChange : planFirst && (!hasRevisions || files.length > 0);
  const canSend = (text.trim() !== "" || (files.length > 0 && !kitChange)) && !busy && !reading && !kitLocked;
  // The latest plan still waiting is the only one that can be approved.
  const waitingPlan = [...chat.messages].reverse().find((m) => m.plan)?.id;
  const screenPlan = kit ? currentScreenPlan(chat) : null;
  const waitingScreenPlan = screenPlan?.plan.status === "waiting" ? screenPlan.id : undefined;

  // Keep the newest message in view.
  useEffect(() => {
    end.current?.scrollIntoView({ block: "end", behavior: "smooth" });
  }, [messages.length, busy]);

  function send() {
    if (!canSend) return;
    if (kit && kitChange) kit.onChange(text);
    else onSend(text, files);
    setText("");
    setFiles([]);
    setFileError(null);
  }
  const onKey = (e: KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === "Enter" && !e.shiftKey && !e.nativeEvent.isComposing) {
      e.preventDefault();
      send();
    }
  };
  async function attach(list: FileList | null) {
    if (!list?.length) return;
    setReading(true);
    const read = await Promise.all([...list].map(readFile));
    setReading(false);
    setFiles((f) => [...f, ...read.filter((r): r is Picked => !("error" in r))]);
    const bad = read.filter((r): r is { error: string } => "error" in r);
    setFileError(bad.length ? bad.map((b) => b.error).join(" ") : null);
  }

  return (
    <>
      {kit ? null : chat.style_removed ? (
        <p className="border-b border-line bg-warning/10 px-3.5 py-2 text-xs text-warning">The shared style this chat used was deleted. New requests use no reference.</p>
      ) : chat.style_id ? (
        <p className="truncate border-b border-line px-3.5 py-1.5 font-mono text-[11px] text-reference">◆ Style · {chat.style_name}</p>
      ) : null}
      <div className="min-h-0 flex-1 overflow-y-auto p-4" aria-live="polite" aria-busy={busy !== null}>
        {messages.length === 0 && !busy ? (
          <p className="mt-10 text-center leading-normal text-text3">Describe a screen, or attach a screenshot or a document.</p>
        ) : (
          <ol className="flex flex-col gap-4">
            {messages.map((m) => (
              <li key={m.id}>
                <MessageView
                  m={m}
                  busy={busy}
                  canApprove={m.id === waitingPlan && !(kit && stage !== "analysis")}
                  onApprove={onApprove}
                  onShowRevision={kit ? kit.onShowMessageRevision : onShowRevision}
                  revisionLabel={kit?.labelOf}
                  kitChat={Boolean(kit)}
                  onApproveScreenPlan={m.id === waitingScreenPlan && busy === null ? kit?.onApproveScreenPlan : undefined}
                />
              </li>
            ))}
            {busy && (
              <li>
                <LiveStatus busy={busy} live={live ?? { stage: null, text: "" }} />
              </li>
            )}
          </ol>
        )}
        <div ref={end} />
      </div>

      <div className="shrink-0 border-t border-line p-3">
        {error && (
          <p role="alert" className="mb-2 rounded-md border border-accent/40 bg-accent/10 px-2.5 py-2 text-xs leading-snug text-text">
            {error}
          </p>
        )}
        {files.length > 0 && (
          <ul aria-label="Files to send" className="mb-2 flex flex-wrap gap-1.5">
            {files.map((f) => (
              <li key={f.id} className="max-w-full">
                <AttachmentChip name={f.name} size={f.size} image={f.kind === "image"} onRemove={() => setFiles((all) => all.filter((x) => x.id !== f.id))} />
              </li>
            ))}
          </ul>
        )}
        {fileError && <p className="mb-2 text-xs text-warning">{fileError}</p>}
        <label htmlFor="composer" className="mb-1 block text-xs text-text3">
          {kitChange ? `Ask for a change to ${kit!.screen}` : kitLocked ? "Approve the screen plan to start building" : hasRevisions && !kit ? "Ask for a change" : "Describe the screen"}
        </label>
        <textarea
          id="composer"
          value={text}
          onChange={(e) => setText(e.target.value)}
          onKeyDown={onKey}
          rows={2}
          disabled={kitLocked}
          placeholder={kitChange ? "e.g. Put the totals in a card at the top" : hasRevisions && !kit ? "e.g. Make the summary a card with a gradient" : "e.g. A login screen with mobile number and OTP"}
          className="field-sizing-content max-h-40 min-h-14 w-full resize-none rounded-md border border-line bg-bg2 px-2.5 py-2 text-[13px] leading-snug outline-none placeholder:text-text3 focus:border-accent"
        />
        <div className="mt-2 flex items-end gap-2">
          <div className="flex min-w-0 flex-1 flex-wrap items-center gap-1.5">
            <button
              type="button"
              onClick={() => fileRef.current?.click()}
              className="inline-flex h-8 items-center gap-1.5 rounded-full border border-line px-2.5 text-xs text-text2 hover:text-text"
            >
              {reading ? <Spinner size={12} className="text-accent" /> : <Icon name="attach" size={14} />}
              {reading ? "Reading…" : "Attach"}
            </button>
            <input ref={fileRef} type="file" multiple accept={ACCEPT} className="hidden" onChange={(e) => (attach(e.target.files), (e.target.value = ""))} />
            {!kit && (
            <button
              type="button"
              aria-pressed={planFirst}
              onClick={() => onPlanFirst(!planFirst)}
              title="Plan first: get a plan and questions before anything is built"
              className={cx("inline-flex h-8 items-center gap-1.5 rounded-full border px-2.5 text-xs", planFirst ? "border-accent/60 text-text" : "border-line text-text3")}
            >
              <Icon name="plan" size={14} className={planFirst ? "text-accent" : undefined} />
              Plan first
            </button>
            )}
            <ModelChip />
          </div>
          <Button kind="primary" dense busy={busy !== null} disabled={!canSend} onClick={send} title="Enter to send · Shift+Enter for a new line">
            {kitChange ? "Change screen" : willPlan ? "Plan" : "Send"}
          </Button>
        </div>
      </div>
    </>
  );
}

function MessageView({
  m,
  busy,
  canApprove,
  onApprove,
  onShowRevision,
  revisionLabel,
  onApproveScreenPlan,
  kitChat,
}: {
  m: Message;
  busy: Busy;
  canApprove: boolean;
  onApprove: (id: string, answers: string[]) => void;
  onShowRevision: (label: string) => void;
  revisionLabel?: (uuid: string) => string;
  onApproveScreenPlan?: (messageId: string, decisions: { name: string; approved: boolean }[]) => void;
  kitChat?: boolean;
}) {
  if (m.sender === "user") {
    return (
      <div className="ml-6 flex flex-col items-end gap-1.5">
        <p className="max-w-full whitespace-pre-wrap rounded-lg bg-bg2 px-3 py-2 text-[13px] leading-snug [overflow-wrap:anywhere]">{m.text}</p>
        {m.attachments.length > 0 && (
          <ul aria-label="Attached" className="flex flex-wrap justify-end gap-1.5">
            {m.attachments.map((a) => (
              <li key={a.id} className="max-w-full">
                <AttachmentChip name={a.name} size={a.size} image={a.mime.startsWith("image/")} />
              </li>
            ))}
          </ul>
        )}
      </div>
    );
  }
  if (m.screen_plan) return <ScreenPlanCard plan={m.screen_plan} busy={busy !== null} onApprove={onApproveScreenPlan ? (d) => onApproveScreenPlan(m.id, d) : undefined} />;
  if (m.plan) return <PlanCard approveLabel={kitChat ? "Approve and plan screens" : undefined} plan={m.plan} busy={busy === "build"} onApprove={canApprove && busy === null ? (answers) => onApprove(m.id, answers) : undefined} />;
  return (
    <div className="mr-4">
      <p className={cx("whitespace-pre-wrap text-[13px] leading-normal [overflow-wrap:anywhere]", m.error ? "text-warning" : "text-text")}>
        {m.error && <Icon name="warning" size={14} className="mr-1.5 inline align-[-2px]" />}
        {m.text}
      </p>
      {m.revision && (
        <button
          type="button"
          onClick={() => onShowRevision(m.revision!)}
          className="mt-1.5 inline-flex h-7 items-center gap-1.5 rounded-full border border-line px-2.5 font-mono text-[11px] text-text2 hover:border-accent hover:text-text"
        >
          REV {revisionLabel?.(m.revision) || m.revision} · show
        </button>
      )}
    </div>
  );
}

function Code({ chat, shown }: { chat: Chat; shown: string | null }) {
  const rev = chat.revisions.find((r) => r.id === shown) ?? chat.revisions.at(-1);
  const [copied, setCopied] = useState(false);
  if (!rev) return <p className="p-6 text-center text-text3">The HTML of your screen shows here once it is built.</p>;
  const copy = async () => {
    await navigator.clipboard.writeText(rev.html);
    setCopied(true);
    setTimeout(() => setCopied(false), 1500);
  };
  return (
    <div className="flex min-h-0 flex-1 flex-col">
      <div className="flex items-center justify-between gap-2 border-b border-line px-3 py-2">
        <span className="font-mono text-[11px] text-text3">REV {rev.id} · HTML</span>
        <Button dense kind="ghost" icon={copied ? "check" : undefined} onClick={copy}>
          <span aria-live="polite">{copied ? "Copied" : "Copy"}</span>
        </Button>
      </div>
      <pre tabIndex={0} aria-label={`HTML of revision ${rev.id}`} className="min-h-0 flex-1 overflow-auto p-3 font-mono text-[11px] leading-relaxed text-text2">
        {rev.html}
      </pre>
    </div>
  );
}

const STAGES: Record<string, string> = {
  thinking: "Thinking it through…",
  continuing: "The answer hit the length limit. Continuing it…",
  repairing: "Checking the answer and fixing problems…",
};

/** The running call: what the model is doing, and for a screen the last lines it wrote. */
function LiveStatus({ busy, live }: { busy: Exclude<Busy, null>; live: LiveAnswer }) {
  const lines = live.text ? live.text.split("\n") : [];
  const label =
    (live.stage && STAGES[live.stage]) ??
    (live.stage === "writing"
      ? busy === "plan"
        ? "Writing the plan…"
        : `Writing the screen… ${lines.length} line${lines.length === 1 ? "" : "s"} so far`
      : busy === "plan"
        ? "Reading your request and planning…"
        : "Building the screen… this can take a minute or two.");
  const tail = busy === "build" && live.text ? lines.slice(-6).join("\n") : "";
  return (
    <div className="flex flex-col gap-2">
      <p role="status" className="flex items-center gap-2.5 text-[13px] text-text2">
        <Spinner size={14} className="text-accent" />
        {label}
      </p>
      {tail && (
        // The newest lines stay in view: the box fills from the bottom.
        <div aria-hidden className="flex max-h-32 flex-col justify-end overflow-hidden rounded-md border border-line bg-bg2 p-2.5">
          <pre className="whitespace-pre-wrap break-all font-mono text-[11px] leading-snug text-text3">{tail}</pre>
        </div>
      )}
    </div>
  );
}
