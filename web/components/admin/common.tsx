"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState, type ReactNode } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, ButtonLink, Icon, Skeleton, cx, type IconName } from "@/components/ui";
import { ErrorNote } from "@/components/ui/field";
import type { Resource } from "@/lib/use-resource";
import { useResource } from "@/lib/use-resource";

export const isAdminRole = (role?: string) => role === "admin" || role === "super_admin";

const SECTIONS: [string, string, IconName][] = [
  ["/admin", "Overview", "chart"],
  ["/admin/users", "Users", "people"],
  ["/admin/limits", "Plans and limits", "calc"],
  ["/admin/prompts", "Prompts", "chat"],
  ["/admin/designs", "Designs", "phone"],
  ["/admin/projects", "Projects", "folder"],
  ["/admin/audit", "Audit log", "receipt"],
  ["/admin/settings", "Settings", "settings"],
];

/** The admin area's frame: section links (a side list when wide, a scrolling row when narrow), and a stop for non-admins. */
export function AdminFrame({ children }: { children: ReactNode }) {
  const { me } = useStudio();
  const path = usePathname();
  const pending = useResource<{ total: number }>(isAdminRole(me.data?.role) ? "/admin/users?status=pending&size=1" : null);
  if (me.loading && !me.data)
    return (
      <div className="p-8">
        <Skeleton lines={3} label="Loading" />
      </div>
    );
  if (!isAdminRole(me.data?.role))
    return (
      <div className="mx-auto flex max-w-md flex-col items-center gap-3 p-10 text-center">
        <Icon name="lock" size={24} className="text-text3" />
        <p className="text-sm text-text2">The admin panel is for admins. Ask one if you need access.</p>
        <ButtonLink href="/">Back to the studio</ButtonLink>
      </div>
    );
  const selected = (href: string) => (href === "/admin" ? path === "/admin" : path.startsWith(href));
  const waiting = pending.data?.total ?? 0;
  const badge = waiting > 0 && (
    <span className="ml-auto rounded-full bg-accent px-1.5 text-[11px] font-semibold text-on-accent" aria-label={`${waiting} waiting for approval`}>
      {waiting}
    </span>
  );
  return (
    <div className="flex h-full min-h-0 flex-col min-[900px]:flex-row">
      <nav aria-label="Admin sections" className="shrink-0 border-b border-line min-[900px]:w-[220px] min-[900px]:border-b-0 min-[900px]:border-r">
        <ul className="flex gap-1 overflow-x-auto px-2 py-2 min-[900px]:flex-col min-[900px]:py-4">
          {SECTIONS.map(([href, label, icon]) => (
            <li key={href} className="shrink-0">
              <Link
                href={href}
                aria-current={selected(href) ? "page" : undefined}
                className={cx(
                  "flex h-9 items-center gap-2.5 rounded-md px-3 text-[13px]",
                  selected(href) ? "bg-bg2 text-text" : "text-text2 hover:bg-bg2/60 hover:text-text",
                )}
              >
                <Icon name={icon} size={15} className="hidden min-[900px]:block" />
                {label}
                {label === "Users" && badge}
              </Link>
            </li>
          ))}
        </ul>
      </nav>
      <div className="min-h-0 min-w-0 flex-1 overflow-y-auto">{children}</div>
    </div>
  );
}

/** Page wrapper for admin sections. */
export const AdminPage = ({ title, sub, action, children }: { title: string; sub?: ReactNode; action?: ReactNode; children: ReactNode }) => (
  <div className="mx-auto w-full max-w-6xl px-4 py-6 sm:px-8">
    <div className="flex flex-wrap items-end gap-3">
      <div className="min-w-0 flex-1">
        <h1 className="text-xl font-semibold">{title}</h1>
        {sub && <p className="mt-1 text-[13px] leading-relaxed text-text2">{sub}</p>}
      </div>
      {action}
    </div>
    <div className="mt-5">{children}</div>
  </div>
);

/** Loading, error and empty states around a resource's content. */
export function Loaded<T>({ res, empty, isEmpty, children }: { res: Resource<T>; empty: ReactNode; isEmpty: (d: T) => boolean; children: (d: T) => ReactNode }) {
  if (res.loading && !res.data) return <Skeleton lines={4} label="Loading" />;
  if (!res.data) return <ErrorNote onRetry={res.reload}>{res.error ?? "Couldn't load this."}</ErrorNote>;
  return (
    <div aria-busy={res.loading}>
      {res.error && (
        <div className="mb-3">
          <ErrorNote onRetry={res.reload}>{res.error}</ErrorNote>
        </div>
      )}
      {isEmpty(res.data) ? <p className="rounded-lg border border-dashed border-line p-6 text-center text-sm text-text3">{empty}</p> : children(res.data)}
    </div>
  );
}

/** A page of a list, with Previous and Next. */
export function usePaged<T>(path: string, params: Record<string, string>, size = 25) {
  const [page, setPage] = useState(1);
  const key = JSON.stringify(params);
  const [lastKey, setLastKey] = useState(key);
  if (key !== lastKey) {
    setLastKey(key);
    setPage(1);
  }
  const q = new URLSearchParams({ ...Object.fromEntries(Object.entries(params).filter(([, v]) => v)), page: String(page), size: String(size) });
  const res = useResource<{ items: T[]; total: number }>(`${path}?${q}`);
  const pages = Math.max(1, Math.ceil((res.data?.total ?? 0) / size));
  const pager = res.data && res.data.total > size && (
    <div className="mt-4 flex items-center justify-end gap-3 text-[13px] text-text2">
      <span>
        Page {page} of {pages} · {res.data.total} in all
      </span>
      <Button dense disabled={page <= 1} onClick={() => setPage(page - 1)}>
        Previous
      </Button>
      <Button dense disabled={page >= pages} onClick={() => setPage(page + 1)}>
        Next
      </Button>
    </div>
  );
  return { res, pager };
}

/** A plain data table that scrolls sideways inside itself on narrow screens. */
export const Table = ({ head, children, label, narrow }: { head: string[]; children: ReactNode; label: string; narrow?: boolean }) => (
  <div className="overflow-x-auto rounded-lg border border-line">
    <table className={cx("w-full text-left text-[13px]", !narrow && "min-w-[640px]")}>
      <caption className="sr-only">{label}</caption>
      <thead className="bg-bg1 text-xs text-text3">
        <tr>
          {head.map((h) => (
            <th key={h} scope="col" className="px-3 py-2 font-medium">
              {h}
            </th>
          ))}
        </tr>
      </thead>
      <tbody className="divide-y divide-line">{children}</tbody>
    </table>
  </div>
);

export const Td = ({ children, className }: { children?: ReactNode; className?: string }) => (
  <td className={cx("px-3 py-2 align-top text-text2 [overflow-wrap:anywhere]", className)}>{children}</td>
);

export const when = (iso: string | null) =>
  iso ? new Date(iso).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }) : "—";

const STATUS_TONE: Record<string, string> = {
  active: "border-success/40 text-success",
  pending: "border-accent/50 text-accent",
  disabled: "border-line text-text3",
  rejected: "border-warning/40 text-warning",
};
export const StatusPill = ({ status }: { status: string }) => (
  <span className={cx("inline-block rounded-full border px-2 py-0.5 text-[11px] capitalize", STATUS_TONE[status] ?? "border-line text-text3")}>{status}</span>
);
