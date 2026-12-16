"use client";

import { useRouter } from "next/navigation";
import { Diamond, Icon, cx } from "@/components/ui";
import { useStudio } from "./studio-data";

/** Chooses the reference project new chats follow (a native select: keyboard and screen readers for free). */
export function ProjectPicker() {
  const router = useRouter();
  const { projects, activeProjectId, setActiveProjectId } = useStudio();
  const list = projects.data?.projects ?? [];
  const active = list.find((p) => p.id === activeProjectId);
  return (
    <label
      className={cx(
        "relative inline-flex h-8 max-w-[240px] items-center gap-2 rounded-full border pl-3 pr-7 text-xs has-[select:focus-visible]:outline-2 has-[select:focus-visible]:outline-offset-2 has-[select:focus-visible]:outline-accent",
        active ? "border-reference/50 text-reference" : "border-line text-text2",
      )}
      title="Reference: the project whose colours and widgets new screens follow"
    >
      <Diamond size={7} active={Boolean(active)} />
      <span className="truncate">{active?.name ?? "No reference"}</span>
      <Icon name="down" size={14} className="pointer-events-none absolute right-2 text-text3" />
      <select
        aria-label="Reference project"
        value={activeProjectId ?? ""}
        onChange={(e) => (e.target.value === "+" ? router.push("/projects") : setActiveProjectId(e.target.value || null))}
        className="absolute inset-0 cursor-pointer opacity-0"
      >
        <option value="">No reference</option>
        {list.map((p) => (
          <option key={p.id} value={p.id}>
            {p.name}
          </option>
        ))}
        <option value="+">Import a project…</option>
      </select>
    </label>
  );
}

/** The model that builds screens (an admin picks it in Settings). */
export function ModelChip() {
  const { providers } = useStudio();
  const active = providers.data?.providers.find((p) => p.id === providers.data?.active_id);
  if (!providers.data) return null;
  return (
    <span
      className={cx("inline-flex h-8 max-w-[220px] items-center gap-2 rounded-full border px-3 text-xs", active ? "border-line text-text2" : "border-warning/60 text-warning")}
      title={active ? `${active.name} · ${active.model}` : "No AI model is set up"}
    >
      <Icon name="chip" size={14} className="shrink-0" />
      <span className="truncate">{active ? active.name : "No model"}</span>
    </span>
  );
}
