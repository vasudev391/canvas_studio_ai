"use client";

import { useRouter } from "next/navigation";
import { Diamond, Icon, cx } from "@/components/ui";
import { useStudio } from "./studio-data";

/** Chooses the reference project new chats follow (a native select: keyboard and screen readers for free). */
export function ProjectPicker() {
  const router = useRouter();
  const { projects, activeProjectId, setActiveProjectId, styles, activeStyleId, setActiveStyleId, kits, activeKitId, setActiveKitId } = useStudio();
  const list = projects.data?.projects ?? [];
  const styleList = styles.data?.styles ?? [];
  const style = styleList.find((st) => st.id === activeStyleId);
  const kitList = kits.data?.kits ?? [];
  const kit = kitList.find((k) => k.id === activeKitId);
  const active = list.find((p) => p.id === activeProjectId) ?? (style ? { name: `Style · ${style.name}` } : kit ? { name: `Kit · ${kit.name}` } : undefined);
  return (
    <label
      className={cx(
        "relative inline-flex h-8 max-w-[240px] items-center gap-2 rounded-full border pl-3 pr-7 text-xs has-[select:focus-visible]:outline-2 has-[select:focus-visible]:outline-offset-2 has-[select:focus-visible]:outline-accent",
        active ? "border-reference/50 text-reference" : "border-line text-text2",
      )}
      title="Reference: the project, style or design kit whose colours and widgets new screens follow"
    >
      <Diamond size={7} active={Boolean(active)} />
      <span className="truncate">{active?.name ?? "No reference"}</span>
      <Icon name="down" size={14} className="pointer-events-none absolute right-2 text-text3" />
      <select
        aria-label="Reference project"
        value={activeKitId ? `kit:${activeKitId}` : activeStyleId ? `style:${activeStyleId}` : (activeProjectId ?? "")}
        onChange={(e) => {
          const v = e.target.value;
          if (v === "+") router.push("/projects");
          else if (v === "*") router.push("/styles");
          else if (v === "#") router.push("/kits");
          else if (v.startsWith("kit:")) setActiveKitId(v.slice(4));
          else if (v.startsWith("style:")) setActiveStyleId(v.slice(6));
          else setActiveProjectId(v || null);
        }}
        className="absolute inset-0 cursor-pointer opacity-0"
      >
        <option value="">No reference</option>
        {list.length > 0 && (
          <optgroup label="My projects">
            {list.map((p) => (
              <option key={p.id} value={p.id}>
                {p.name}
              </option>
            ))}
          </optgroup>
        )}
        {styleList.length > 0 && (
          <optgroup label="Shared styles">
            {styleList.slice(0, 12).map((st) => (
              <option key={st.id} value={`style:${st.id}`}>
                {st.name}
                {st.is_official ? " (official)" : ""}
              </option>
            ))}
          </optgroup>
        )}
        {kitList.length > 0 && (
          <optgroup label="Design kits (strict: kit values only)">
            {kitList.slice(0, 20).map((k) => (
              <option key={k.id} value={`kit:${k.id}`}>
                {k.name}
                {k.app ? ` · ${k.app}` : k.module ? ` · ${k.module}` : ""}
                {k.is_official ? " (official)" : ""}
              </option>
            ))}
          </optgroup>
        )}
        <option value="+">Import a project…</option>
        <option value="*">Browse shared styles…</option>
        <option value="#">Browse design kits…</option>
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
