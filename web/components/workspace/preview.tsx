"use client";

import { useEffect, useRef, useState, type ReactNode } from "react";
import { Icon, Spinner, cx } from "@/components/ui";
import type { Chat } from "@/lib/api/types";
import { useStored } from "@/lib/stored";
import type { Busy } from "./workspace";

const DEVICES = {
  phone: { label: "Phone", w: 390, h: 844 },
  tablet: { label: "Tablet", w: 820, h: 1180 },
  desktop: { label: "Desktop", w: 1440, h: 900 },
} as const;
type Device = keyof typeof DEVICES;

const toolLink = "inline-flex h-8 shrink-0 items-center gap-1.5 rounded-md px-2.5 text-[13px] text-text2 hover:bg-bg2 hover:text-text";

/**
 * The generated screen in a sandboxed frame (scripts run, but it can't reach this app,
 * its cookies or its storage), scaled to fit the chosen device size.
 */
export function Preview({
  chat,
  shown,
  onShow,
  busy = null,
  actions,
}: {
  chat: Chat;
  shown: string | null;
  onShow: (label: string | null) => void;
  busy?: Busy;
  /** Extra toolbar buttons at the end (Share, Make a copy). */
  actions?: ReactNode;
}) {
  const [stored, setDevice] = useStored("nj.device");
  const device: Device = stored === "tablet" || stored === "desktop" ? stored : "phone";
  const latest = chat.revisions.at(-1);
  const rev = chat.revisions.find((r) => r.id === shown) ?? latest;
  const { w, h } = DEVICES[device];

  // Scale the device to the space there is (never above 100%).
  const box = useRef<HTMLDivElement>(null);
  const [scale, setScale] = useState(1);
  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const fit = () => setScale(Math.min(1, (el.clientWidth - 32) / w, (el.clientHeight - 32) / h));
    fit();
    const ro = new ResizeObserver(fit);
    ro.observe(el);
    return () => ro.disconnect();
  }, [w, h, rev?.revision_id]);

  return (
    <section aria-label="Preview" className="flex min-h-0 min-w-0 flex-1 flex-col">
      <div className="flex h-12 shrink-0 items-center gap-2 overflow-x-auto border-b border-line bg-sheet px-3">
        <div role="radiogroup" aria-label="Device size" className="flex shrink-0 rounded-md border border-line p-0.5">
          {(Object.keys(DEVICES) as Device[]).map((d) => (
            <button
              key={d}
              type="button"
              role="radio"
              aria-checked={device === d}
              onClick={() => setDevice(d)}
              className={cx("h-7 rounded px-2.5 text-xs", device === d ? "bg-bg2 text-text" : "text-text3 hover:text-text2")}
            >
              {DEVICES[d].label}
            </button>
          ))}
        </div>
        <span className="font-mono text-[11px] text-text3">{Math.round(scale * 100)}%</span>
        <span className="flex-1" />
        {rev && (
          <>
            <label className="relative inline-flex h-8 shrink-0 items-center gap-1 rounded-full border border-line pl-3 pr-7 font-mono text-xs has-[select:focus-visible]:outline-2 has-[select:focus-visible]:outline-offset-2 has-[select:focus-visible]:outline-accent">
              <span className={rev.id === latest?.id ? "text-text" : "text-warning"}>REV {rev.id}</span>
              <Icon name="down" size={14} className="pointer-events-none absolute right-2 text-text3" />
              <select
                aria-label="Revision"
                value={rev.id}
                onChange={(e) => onShow(e.target.value === latest?.id ? null : e.target.value)}
                className="absolute inset-0 cursor-pointer opacity-0"
              >
                {[...chat.revisions].reverse().map((r) => (
                  <option key={r.revision_id} value={r.id}>
                    {r.id} · {r.note.slice(0, 60)}
                    {r.id === latest?.id ? " (latest)" : ""}
                  </option>
                ))}
              </select>
            </label>
            <a href={rev.view_url} target="_blank" rel="noopener" className={toolLink} title="Open the screen in a new tab">
              <Icon name="external" size={15} />
              <span className="hidden min-[1200px]:inline">Open</span>
            </a>
            <a href={rev.download_url} download className={toolLink} title={`Download revision ${rev.id} as an HTML file`}>
              <Icon name="download" size={15} />
              <span className="hidden min-[1200px]:inline">Download</span>
            </a>
            {chat.revisions.length > 1 && (
              <a href={`/api/chats/${chat.id}/download`} download className={cx(toolLink, "hidden min-[700px]:inline-flex")} title="Download every revision as a zip">
                All (.zip)
              </a>
            )}
          </>
        )}
        {actions}
      </div>

      <div ref={box} className="drafting-grid relative min-h-0 flex-1 overflow-hidden">
        {rev ? (
          <div className="absolute left-1/2 top-4 origin-top" style={{ width: w, height: h, transform: `translateX(-50%) scale(${scale})` }}>
            <iframe
              key={rev.revision_id}
              src={rev.view_url}
              title={`Preview of revision ${rev.id}: ${rev.note}`}
              sandbox="allow-scripts allow-forms allow-popups allow-modals"
              referrerPolicy="no-referrer"
              className={cx("h-full w-full border border-line-strong bg-white shadow-2xl", device === "phone" ? "rounded-[28px]" : "rounded-lg")}
            />
          </div>
        ) : (
          <div className="flex h-full flex-col items-center justify-center gap-3 p-6 text-center text-text3">
            {busy ? <Spinner size={22} className="text-accent" /> : <Icon name="phone" size={26} />}
            <p className="max-w-xs text-[13px] leading-relaxed">
              {busy === "build" ? "Building your screen…" : busy === "plan" ? "Planning first. Approve the plan to build the screen." : "Your screen appears here once it's built."}
            </p>
          </div>
        )}
        {rev && busy === "build" && (
          <p role="status" className="absolute bottom-3 left-1/2 flex -translate-x-1/2 items-center gap-2 rounded-full border border-line bg-bg1 px-3 py-1.5 text-xs text-text2 shadow">
            <Spinner size={12} className="text-accent" /> Building the next revision…
          </p>
        )}
      </div>
    </section>
  );
}
