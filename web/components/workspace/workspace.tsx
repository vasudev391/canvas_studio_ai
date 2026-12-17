"use client";

import { useParams } from "next/navigation";
import { useCallback, useEffect, useRef, useState } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, ButtonLink, Skeleton, cx } from "@/components/ui";
import { api, apiStream, errorMessage, type StreamStage } from "@/lib/api/client";
import type { Chat, Message } from "@/lib/api/types";
import { toFileIn, type Picked } from "@/lib/files";
import { takePending } from "@/lib/pending";
import { useStored } from "@/lib/stored";
import { useResource } from "@/lib/use-resource";
import { ShareDialog } from "@/components/collab/share-dialog";
import { ChatPanel, type KitControls, type PanelTab } from "./chat-panel";
import { currentScreenPlan } from "./kit-flow";
import { Preview } from "./preview";

export type Busy = null | "plan" | "build";
/** What the model is doing right now, and its answer so far. */
export type LiveAnswer = { stage: StreamStage | null; text: string };

/** One chat: the preview in the centre, the conversation on the right (one at a time when narrow). */
export function Workspace() {
  const { id } = useParams<{ id: string }>();
  const { chats } = useStudio();
  const chat = useResource<Chat>(`/chats/${id}`);
  const [busy, setBusy] = useState<Busy>(null);
  const [live, setLive] = useState<LiveAnswer>({ stage: null, text: "" });
  const stopRef = useRef<AbortController | null>(null);
  const [sent, setSent] = useState<Message[]>([]); // shown until the chat reloads with them
  const [error, setError] = useState<string | null>(null);
  const [shown, setShown] = useState<string | null>(null); // revision label; null: the latest
  const [paneChoice, setPane] = useState<"preview" | "chat" | null>(null);
  const [tab, setTab] = useState<PanelTab>("chat");
  const [sharing, setSharing] = useState(false);
  const [planOff, setPlanOff] = useStored("nj.planOff");
  // Kit chats: the screen in view, the screen being built, and the step being signed off.
  const [screenChoice, setScreen] = useState<string | null>(null);
  const [building, setBuilding] = useState<string | null>(null);
  const [kitBusy, setKitBusy] = useState<null | "approve" | "move">(null);
  const kitChat = Boolean(chat.data?.kit_id);
  const stage = chat.data?.stage ?? "";
  // A kit chat always plans first, until its screen plan is approved.
  const planFirst = kitChat || planOff !== "1";
  const revisions = chat.data?.revisions ?? [];
  // Narrow screens: the preview once there is a screen to see, the chat before that.
  const pane = paneChoice ?? (revisions.length ? "preview" : "chat");
  const reloadChat = chat.reload;
  const reloadList = chats.reload;

  const run = useCallback(
    async (kind: "plan" | "build", path: string, body: object, echo: Message | null) => {
      setBusy(kind);
      setError(null);
      setLive({ stage: null, text: "" });
      if (echo) setSent([echo]);
      const stop = new AbortController();
      stopRef.current = stop;
      try {
        await apiStream(
          path,
          { chat_id: id, ...body },
          { onStatus: (stage) => setLive((l) => ({ ...l, stage })), onText: (text) => setLive((l) => ({ ...l, text })) },
          stop.signal,
        );
        setShown(null);
        if (kind === "build") setPane("preview");
      } catch (e) {
        setError(errorMessage(e));
      } finally {
        stopRef.current = null;
        setBusy(null);
        setLive({ stage: null, text: "" });
        setSent([]);
        reloadChat();
        reloadList();
      }
    },
    [id, reloadChat, reloadList],
  );

  /** Kit chat steps answer with JSON (no streaming): the screen plan, a screen, a sign-off. */
  const kitRun = useCallback(
    async (kind: "plan" | "build", path: string, body: object, after?: () => void) => {
      setBusy(kind);
      setError(null);
      try {
        await api(path, { method: "POST", body: JSON.stringify(body) });
        after?.();
      } catch (e) {
        setError(errorMessage(e));
      } finally {
        setBusy(null);
        setBuilding(null);
        reloadChat();
        reloadList();
      }
    },
    [reloadChat, reloadList],
  );

  const buildScreen = useCallback(
    (name: string, change: string) => {
      setScreen(name);
      setBuilding(name);
      void kitRun("build", `/chats/${id}/screens/build`, { screen: name, change }, () => {
        setShown(null);
        setPane("preview");
      });
    },
    [id, kitRun],
  );

  const send = useCallback(
    (text: string, files: Picked[], hasRevisions: boolean) => {
      const prompt = text.trim() || (files.some((f) => f.kind === "image") ? "Recreate this screen" : "Build the screen described in the attached file");
      const plan = kitChat ? ["requirement", "analysis"].includes(stage) : planFirst && (!hasRevisions || files.length > 0);
      const echo: Message = {
        id: "sending",
        sender: "user",
        text: prompt,
        revision: null,
        attachments: files.map((f) => ({ id: f.id, name: f.name, mime: f.mime, size: f.size })),
        error: false,
        created_at: new Date().toISOString(),
        plan: null,
      };
      void run(plan ? "plan" : "build", plan ? "/plan-ui" : "/generate-ui", { prompt, files: toFileIn(files) }, echo);
    },
    [planFirst, run, kitChat, stage],
  );

  const approve = (messageId: string, answers: string[]) =>
    kitChat
      ? kitRun("plan", "/screen-plan", { chat_id: id, plan_message_id: messageId, answers })
      : run("build", "/generate-ui", { prompt: "", plan_message_id: messageId, answers }, null);

  // Leaving the chat stops the model call.
  useEffect(() => () => stopRef.current?.abort(), []);

  // A request typed on the home page is sent once, as soon as the chat opens.
  const started = useRef(false);
  useEffect(() => {
    if (started.current) return;
    started.current = true;
    const first = takePending(id); // read from this tab's memory, the outside world for React
    if (first) void Promise.resolve().then(() => send(first.prompt, first.files, false));
  }, [id, send]);

  if (chat.loading && !chat.data) {
    return (
      <div className="mx-auto w-full max-w-sm p-10">
        <Skeleton lines={6} label="Loading the chat" />
      </div>
    );
  }
  if (!chat.data) {
    const gone = chat.status === 404;
    return (
      <div className="flex h-full flex-col items-center justify-center gap-3 p-8 text-center">
        <p className="text-text2">{gone ? "This chat doesn't exist any more." : `Couldn't load this chat. ${chat.error ?? ""}`}</p>
        {gone ? (
          <ButtonLink href="/">Start a new chat</ButtonLink>
        ) : (
          <button type="button" onClick={chat.reload} className="text-accent underline underline-offset-2">
            Try again
          </button>
        )}
      </div>
    );
  }

  const data = chat.data;
  // Kit chats: one screen at a time; the preview, versions and code are that screen's.
  const planned = currentScreenPlan(data);
  const screens = planned?.plan.status === "approved" ? planned.plan.screens.map((x) => x.name) : [];
  const screen = screenChoice && screens.includes(screenChoice) ? screenChoice : (screens.find((n) => revisions.some((r) => r.screen === n)) ?? screens[0] ?? null);
  const view = kitChat ? { ...data, revisions: revisions.filter((r) => r.screen === screen) } : data;
  const shownRev = view.revisions.find((r) => r.id === shown) ?? view.revisions.at(-1);
  const kitControls: KitControls | undefined = kitChat
    ? {
        screen,
        shownRev,
        building,
        approving: kitBusy === "approve",
        moving: kitBusy === "move",
        canChange: screen !== null && ["build", "check", "approved"].includes(stage),
        onScreen: (n) => (setScreen(n), setShown(null)),
        onShow: (label) => (setShown(label), setPane("preview")),
        onBuild: (n) => buildScreen(n, ""),
        onChange: (text) => screen && buildScreen(screen, text),
        onApproveScreenPlan: (messageId, decisions) => kitRun("plan", `/screen-plan/${messageId}/approve`, { new_widgets: decisions }),
        onApproveScreen: async (rev) => {
          setKitBusy("approve");
          setError(null);
          try {
            await api(`/revisions/${rev.revision_uuid}/approve`, { method: "POST" });
          } catch (e) {
            setError(errorMessage(e));
          } finally {
            setKitBusy(null);
            reloadChat();
          }
        },
        onMove: async () => {
          setKitBusy("move");
          setError(null);
          try {
            await api(`/chats/${id}/kit/latest`, { method: "POST" });
          } catch (e) {
            setError(errorMessage(e));
          } finally {
            setKitBusy(null);
            reloadChat();
          }
        },
        onShowMessageRevision: (uuid) => {
          const r = revisions.find((x) => x.revision_uuid === uuid);
          if (!r) return;
          setScreen(r.screen ?? null);
          setShown(r.id);
          setPane("preview");
        },
        labelOf: (uuid) => {
          const r = revisions.find((x) => x.revision_uuid === uuid);
          return r ? `${r.screen} ${r.id}` : "";
        },
      }
    : undefined;
  const panel = (
    <ChatPanel
      chat={data}
      sent={sent}
      busy={busy}
      live={live}
      error={error}
      planFirst={planFirst}
      onPlanFirst={(on) => setPlanOff(on ? null : "1")}
      onSend={(text, files) => send(text, files, revisions.length > 0)}
      onApprove={approve}
      onShowRevision={(label) => (setShown(label), setPane("preview"))}
      shown={shown}
      tab={tab}
      onTab={setTab}
      kit={kitControls}
      view={view}
    />
  );
  const preview = (
    <Preview
      chat={view}
      shown={shown}
      onShow={setShown}
      busy={busy}
      actions={
        <Button dense icon="people" onClick={() => setSharing(true)}>
          Share
        </Button>
      }
    />
  );

  return (
    <div className="flex h-full min-h-0 flex-col min-[900px]:flex-row">
      {/* Narrow: one pane at a time. */}
      <div role="tablist" aria-label="View" className="flex shrink-0 items-center gap-1 border-b border-line bg-bg1 px-3 py-2 min-[900px]:hidden">
        {(kitChat ? (["chat", "screens", "preview", "comments"] as const) : (["chat", "preview", "comments"] as const)).map((p) => {
          const on = p === "preview" ? pane === "preview" : pane === "chat" && (p === "chat" ? tab === "chat" || tab === "code" : tab === p);
          return (
            <button
              key={p}
              type="button"
              role="tab"
              aria-selected={on}
              onClick={() => {
                setPane(p === "preview" ? "preview" : "chat");
                if (p !== "preview") setTab(p);
              }}
              className={cx("h-8 rounded-md px-3 text-[13px]", on ? "bg-bg2 text-text" : "text-text2")}
            >
              {p === "chat" ? "Chat" : p === "preview" ? "Preview" : p === "screens" ? "Screens" : "Comments"}
            </button>
          );
        })}
        {busy && <span className="ml-auto text-xs text-text2">{busy === "plan" ? "Planning…" : "Building…"}</span>}
      </div>
      <div className={cx("min-h-0 min-w-0 flex-1", pane === "preview" ? "flex" : "hidden", "min-[900px]:flex")}>{preview}</div>
      <aside
        aria-label="Chat"
        className={cx("min-h-0 w-full flex-1 flex-col border-line bg-bg1 min-[900px]:w-[340px] min-[900px]:flex-none min-[900px]:border-l min-[1300px]:w-[380px]", pane === "chat" ? "flex" : "hidden", "min-[900px]:flex")}
      >
        {panel}
      </aside>
      <ShareDialog chatId={data.id} open={sharing} onClose={() => setSharing(false)} />
    </div>
  );
}
