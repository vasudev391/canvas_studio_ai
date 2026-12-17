"use client";

import { useId, useState } from "react";
import { Button, Icon, MonoLabel, Spinner, cx } from "@/components/ui";
import type { Chat, Check, Revision, ScreenPlan } from "@/lib/api/types";

/** Kit chats move through these steps; each is signed off by the chat's owner. */
const STEPS = [
  { key: "requirement", label: "Requirement" },
  { key: "analysis", label: "Analysis" },
  { key: "screen_plan", label: "Screen plan" },
  { key: "build", label: "Build" },
  { key: "check", label: "Check" },
] as const;

export const stepIndex = (stage: string) => (stage === "approved" ? STEPS.length : Math.max(0, STEPS.findIndex((s) => s.key === stage)));

export function StageStrip({ stage }: { stage: string }) {
  const at = stepIndex(stage);
  return (
    <ol aria-label="Kit workflow" className="flex flex-wrap items-center gap-x-1 gap-y-1 border-b border-line px-3.5 py-2 text-[11px]">
      {STEPS.map((s, i) => {
        const state = i < at ? "done" : i === at ? "current" : "next";
        return (
          <li key={s.key} className="flex items-center gap-1" aria-current={state === "current" ? "step" : undefined}>
            {i > 0 && <span aria-hidden className="text-text3">·</span>}
            <span className={cx("inline-flex items-center gap-1", state === "done" ? "text-success" : state === "current" ? "font-semibold text-text" : "text-text3")}>
              {state === "done" && <Icon name="check" size={11} />}
              {s.label}
              <span className="sr-only">{state === "done" ? " (done)" : state === "current" ? " (now)" : ""}</span>
            </span>
          </li>
        );
      })}
      {stage === "approved" && <li className="ml-auto font-semibold text-success">All screens approved</li>}
    </ol>
  );
}

/** The current screen plan: the newest one that wasn't replaced by asking again. */
export function currentScreenPlan(chat: Chat): { id: string; plan: ScreenPlan } | null {
  for (const m of [...chat.messages].reverse()) if (m.screen_plan && m.screen_plan.status !== "replaced") return { id: m.id, plan: m.screen_plan };
  return null;
}

/** The screens the model will build and the widgets each uses; new widgets need a yes or no. */
export function ScreenPlanCard({ plan, busy, onApprove }: { plan: ScreenPlan; busy: boolean; onApprove?: (decisions: { name: string; approved: boolean }[]) => void }) {
  const id = useId();
  const waiting = plan.status === "waiting";
  const [decision, setDecision] = useState<Record<string, boolean | undefined>>({});
  const open = plan.new_widgets.filter((n) => decision[n.name] === undefined);
  return (
    <article aria-labelledby={`${id}-h`} className={cx("rounded-lg border bg-bg2 p-3.5", waiting ? "border-accent/45" : "border-line")}>
      <h3 id={`${id}-h`} className="flex items-center gap-2 font-semibold">
        <Icon name={waiting ? "plan" : plan.status === "replaced" ? "close" : "checkCircle"} size={16} className={waiting ? "text-accent" : plan.status === "replaced" ? "text-text3" : "text-success"} />
        {waiting ? "Screen plan · waiting for your approval" : plan.status === "replaced" ? "Screen plan · replaced" : "Screen plan approved"}
      </h3>
      <ol className="mt-2 flex flex-col gap-2.5">
        {plan.screens.map((s, i) => (
          <li key={s.name}>
            <p className="text-[13px]">
              <span className="font-medium">{i + 1}. {s.name}</span>
              {s.purpose && <span className="text-text2"> · {s.purpose}</span>}
            </p>
            <ul aria-label={`Widgets on ${s.name}`} className="mt-1 flex flex-wrap gap-1">
              {s.widgets.map((w) => <li key={w} className="rounded-full border border-line px-2 py-0.5 font-mono text-[10px] text-text2">{w}</li>)}
              {s.new_widgets.map((w) => <li key={w} className="rounded-full border border-dashed border-warning/70 px-2 py-0.5 font-mono text-[10px] text-warning" title="New widget, built from kit values">+ {w}</li>)}
              {s.patterns.map((p) => <li key={p} className="rounded-full bg-bg1 px-2 py-0.5 text-[10px] text-text3">pattern: {p}</li>)}
            </ul>
          </li>
        ))}
      </ol>
      {plan.new_widgets.length > 0 && (
        <div className="mt-3">
          <MonoLabel>New widgets (not in the kit, built from kit colours and sizes)</MonoLabel>
          <ul className="mt-1.5 flex flex-col gap-2">
            {plan.new_widgets.map((n) => {
              const d = waiting ? decision[n.name] : n.status === "approved" ? true : n.status === "rejected" ? false : undefined;
              return (
                <li key={n.name} className="rounded-md border border-line bg-bg1 p-2 text-[13px]">
                  <p>
                    <span className="font-mono font-semibold">{n.name}</span> <span className="text-text3">· {n.kind}</span>
                  </p>
                  {n.why && <p className="text-xs text-text2 [overflow-wrap:anywhere]">{n.why}</p>}
                  {waiting && onApprove ? (
                    <div role="group" aria-label={`Use ${n.name}?`} className="mt-1.5 flex gap-1.5">
                      <Button dense kind={d === true ? "primary" : "default"} aria-pressed={d === true} onClick={() => setDecision((x) => ({ ...x, [n.name]: true }))}>Approve</Button>
                      <Button dense kind={d === false ? "primary" : "default"} aria-pressed={d === false} onClick={() => setDecision((x) => ({ ...x, [n.name]: false }))}>Reject</Button>
                    </div>
                  ) : (
                    <p className={cx("mt-1 text-xs", d ? "text-success" : d === false ? "text-warning" : "text-text3")}>{d ? "Approved" : d === false ? "Rejected" : "Waiting"}</p>
                  )}
                </li>
              );
            })}
          </ul>
        </div>
      )}
      {plan.problems.length > 0 && (
        <ul className="mt-3 list-inside list-disc text-xs text-text3">{plan.problems.map((p, i) => <li key={i} className="[overflow-wrap:anywhere]">{p}</li>)}</ul>
      )}
      {waiting && onApprove && (
        <div className="mt-3 flex items-center justify-end gap-2">
          {open.length > 0 && <span className="text-xs text-text3">Decide on {open.length} new widget{open.length === 1 ? "" : "s"}</span>}
          <Button
            kind="primary"
            dense
            busy={busy}
            disabled={open.length > 0}
            onClick={() => onApprove(plan.new_widgets.map((n) => ({ name: n.name, approved: decision[n.name] === true })))}
          >
            {plan.new_widgets.some((n) => decision[n.name] === false) ? "Ask again without rejected" : "Approve screen plan"}
          </Button>
        </div>
      )}
    </article>
  );
}

/** A kit chat stays on the kit version it started with until the owner moves it. */
export function KitBanner({ chat, busy, onMove }: { chat: Chat; busy: boolean; onMove: () => void }) {
  if (chat.kit_removed) return <p className="border-b border-line bg-warning/10 px-3.5 py-2 text-xs text-warning">The kit {chat.kit_name} was deleted. This chat keeps building on version {chat.kit_version}.</p>;
  const newer = (chat.kit_latest ?? 0) > (chat.kit_version ?? 0);
  return (
    <div className="flex items-center gap-2 border-b border-line px-3.5 py-1.5">
      <p className="min-w-0 flex-1 truncate font-mono text-[11px] text-reference" title={`${chat.kit_name} v${chat.kit_version}`}>◆ Kit · {chat.kit_name} · v{chat.kit_version}</p>
      {newer && (
        <Button dense kind="ghost" busy={busy} onClick={onMove} title={`Version ${chat.kit_latest} is out. Moving re-checks every screen against it.`}>
          Move to v{chat.kit_latest}
        </Button>
      )}
    </div>
  );
}

const STATUS_CLASS = { pass: "text-success", warn: "text-warning", fail: "text-accent" } as const;

/** The kit check of one screen version: failures first, then warnings. */
export function RulesReport({ report }: { report: Check[] }) {
  const order = { fail: 0, warn: 1, pass: 2 };
  const sorted = [...report].sort((a, b) => order[a.status] - order[b.status]);
  const fails = report.filter((c) => c.status === "fail").length;
  const warns = report.filter((c) => c.status === "warn").length;
  return (
    <div>
      <p className={cx("text-[13px] font-semibold", fails ? "text-accent" : "text-success")}>
        {fails ? `${fails} failure${fails === 1 ? "" : "s"}` : "Every value is from the kit"}
        {warns > 0 && <span className="font-normal text-warning"> · {warns} warning{warns === 1 ? "" : "s"}</span>}
      </p>
      <ul aria-label="Kit checks" className="mt-2 flex flex-col gap-1.5">
        {sorted.map((c, i) => (
          <li key={i} className="flex gap-2 text-xs">
            <span className={cx("w-9 shrink-0 font-mono uppercase", STATUS_CLASS[c.status])}>{c.status}</span>
            <span className="min-w-0 [overflow-wrap:anywhere]">
              <span className="text-text3">{c.check}: </span>
              {c.detail}
              {c.where && <span className="block font-mono text-[10px] text-text3">{c.where}</span>}
            </span>
          </li>
        ))}
      </ul>
    </div>
  );
}

/** Kit chats: each planned screen, its versions, its kit check and the owner's sign-off. */
export function ScreensPanel({
  chat,
  screen,
  shown,
  building,
  approving,
  error,
  onScreen,
  onShow,
  onBuild,
  onApprove,
}: {
  chat: Chat;
  screen: string | null;
  shown: Revision | undefined;
  building: string | null;
  approving: boolean;
  error: string | null;
  onScreen: (name: string) => void;
  onShow: (label: string) => void;
  onBuild: (name: string) => void;
  onApprove: (rev: Revision) => void;
}) {
  const current = currentScreenPlan(chat);
  if (!current || current.plan.status !== "approved")
    return <p className="p-6 text-center text-[13px] text-text3">Screens show here once the screen plan is approved.</p>;
  return (
    <div className="min-h-0 flex-1 overflow-y-auto p-3.5">
      <ul aria-label="Screens" className="flex flex-col gap-2">
        {current.plan.screens.map((s) => {
          const versions = chat.revisions.filter((r) => r.screen === s.name);
          const latest = versions.at(-1);
          const approved = versions.find((r) => r.approved);
          const selected = s.name === screen;
          const status = approved ? "Approved" : !latest ? "Not built" : latest.rules_ok ? "Passes the kit" : "Fails the kit";
          return (
            <li key={s.name} className={cx("rounded-md border p-2.5", selected ? "border-accent/60 bg-bg2" : "border-line")}>
              <div className="flex items-center gap-2">
                <button type="button" onClick={() => onScreen(s.name)} aria-pressed={selected} className="min-w-0 flex-1 truncate text-left text-[13px] font-medium hover:underline">
                  {s.name}
                </button>
                <span className={cx("shrink-0 text-[11px]", approved ? "text-success" : !latest ? "text-text3" : latest.rules_ok ? "text-text2" : "text-accent")}>{status}</span>
                <Button dense kind={latest ? "ghost" : "default"} busy={building === s.name} disabled={building !== null} onClick={() => onBuild(s.name)} aria-label={`${latest ? "Rebuild" : "Build"} ${s.name}`}>
                  {latest ? "Rebuild" : "Build"}
                </Button>
              </div>
              {selected && versions.length > 0 && (
                <ul aria-label={`Versions of ${s.name}`} className="mt-1.5 flex flex-wrap gap-1">
                  {versions.map((r) => (
                    <li key={r.revision_uuid ?? r.id}>
                      <button
                        type="button"
                        onClick={() => onShow(r.id)}
                        aria-pressed={shown?.revision_uuid === r.revision_uuid}
                        className={cx("h-6 rounded-full border px-2 font-mono text-[10px]", shown?.revision_uuid === r.revision_uuid ? "border-accent text-text" : "border-line text-text2", r.rules_ok ? "" : "text-accent")}
                        title={r.rules_ok ? "Passes the kit" : "Fails the kit"}
                      >
                        {r.id}{r.approved ? " ✓" : ""}
                      </button>
                    </li>
                  ))}
                </ul>
              )}
            </li>
          );
        })}
      </ul>
      {building && (
        <p role="status" className="mt-3 flex items-center gap-2 text-[13px] text-text2">
          <Spinner size={14} className="text-accent" /> Building {building} and checking it against the kit…
        </p>
      )}
      {error && <p role="alert" className="mt-3 rounded-md border border-accent/40 bg-accent/10 px-2.5 py-2 text-xs">{error}</p>}
      {shown?.report && (
        <section aria-label="Rules" className="mt-4 border-t border-line pt-3">
          <div className="mb-2 flex items-center gap-2">
            <MonoLabel as="h3" className="flex-1">Rules · {shown.screen} {shown.id}</MonoLabel>
            {shown.approved ? (
              <span className="inline-flex items-center gap-1 text-[13px] text-success"><Icon name="checkCircle" size={14} /> Approved</span>
            ) : (
              <Button dense kind="primary" busy={approving} disabled={!shown.rules_ok} onClick={() => onApprove(shown)} title={shown.rules_ok ? undefined : "This screen failed the rules and can't be approved. Ask for a change to fix it."}>
                Approve this screen
              </Button>
            )}
          </div>
          {!shown.rules_ok && <p className="mb-2 text-xs text-text2">This screen failed the rules and can&apos;t be approved. Ask for a change to fix it.</p>}
          <RulesReport report={shown.report} />
        </section>
      )}
    </div>
  );
}
