import Link from "next/link";
import type { ButtonHTMLAttributes, ReactNode } from "react";
import { Icon, type IconName } from "./icon";

export { Icon, type IconName };

const cx = (...parts: (string | false | null | undefined)[]) => parts.filter(Boolean).join(" ");
export { cx };

type Kind = "primary" | "default" | "ghost";

const KIND: Record<Kind, string> = {
  primary: "bg-accent text-on-accent hover:brightness-110 disabled:bg-bg2 disabled:text-text3",
  default: "border border-line-strong text-text hover:bg-bg2 disabled:text-text3",
  ghost: "text-text2 hover:bg-bg2 hover:text-text disabled:text-text3 disabled:hover:bg-transparent",
};

type ButtonProps = ButtonHTMLAttributes<HTMLButtonElement> & { kind?: Kind; icon?: IconName; dense?: boolean; busy?: boolean };

/** The studio button (StudioButton in the Flutter app). `busy` shows a spinner and blocks a second press. */
export function Button({ kind = "default", icon, dense, busy, className, children, disabled, type = "button", ...rest }: ButtonProps) {
  return (
    <button
      type={type}
      disabled={disabled || busy}
      aria-busy={busy || undefined}
      className={cx(
        "inline-flex shrink-0 items-center justify-center gap-2 rounded-md font-medium transition-[background-color,filter,color] disabled:cursor-not-allowed",
        dense ? "h-8 px-3 text-[13px]" : "h-10 px-4 text-sm",
        KIND[kind],
        className,
      )}
      {...rest}
    >
      {busy ? <Spinner size={14} /> : icon ? <Icon name={icon} size={dense ? 15 : 17} /> : null}
      {children}
    </button>
  );
}

/** Icon-only button. `label` is its accessible name and its tooltip, so say what and which. */
export function IconButton({
  icon,
  label,
  selected,
  size = 36,
  className,
  ...rest
}: Omit<ButtonHTMLAttributes<HTMLButtonElement>, "children"> & { icon: IconName; label: string; selected?: boolean; size?: number }) {
  return (
    <button
      type="button"
      aria-label={label}
      title={label}
      className={cx(
        "inline-flex shrink-0 items-center justify-center rounded-md transition-colors disabled:cursor-not-allowed disabled:opacity-40",
        selected ? "bg-bg2 text-text" : "text-text2 hover:bg-bg2 hover:text-text",
        className,
      )}
      style={{ width: size, height: size }}
      {...rest}
    >
      <Icon name={icon} size={Math.round(size * 0.5)} />
    </button>
  );
}

export const ButtonLink = ({ href, children, kind = "default", dense, icon }: { href: string; children: ReactNode; kind?: Kind; dense?: boolean; icon?: IconName }) => (
  <Link
    href={href}
    className={cx(
      "inline-flex shrink-0 items-center justify-center gap-2 rounded-md font-medium transition-[background-color,filter]",
      dense ? "h-8 px-3 text-[13px]" : "h-10 px-4 text-sm",
      KIND[kind],
    )}
  >
    {icon && <Icon name={icon} size={dense ? 15 : 17} />}
    {children}
  </Link>
);

/** Small upper-case mono label used above sections. */
export const MonoLabel = ({ children, className, as: Tag = "p" }: { children: ReactNode; className?: string; as?: "p" | "h2" | "h3" | "span" }) => (
  <Tag className={cx("font-mono text-[11px] font-normal uppercase tracking-[0.08em] text-text3", className)}>{children}</Tag>
);

/** The reference marker: filled when active, blue for things from a reference project. */
export const Diamond = ({ active, reference = true, size = 9 }: { active?: boolean; reference?: boolean; size?: number }) => (
  <span
    aria-hidden
    className={cx("inline-block shrink-0 rotate-45 border", reference ? "border-reference" : "border-text3", active && (reference ? "bg-reference" : "bg-text3"))}
    style={{ width: size, height: size }}
  />
);

export const Spinner = ({ size = 18, className }: { size?: number; className?: string }) => (
  <span
    aria-hidden
    className={cx("inline-block shrink-0 animate-spin rounded-full border-2 border-current border-t-transparent motion-reduce:animate-none", className)}
    style={{ width: size, height: size }}
  />
);

/** Placeholder lines while a list loads. */
export const Skeleton = ({ lines = 3, label = "Loading" }: { lines?: number; label?: string }) => (
  <div role="status" aria-label={label} className="flex flex-col gap-2 py-2">
    {Array.from({ length: lines }, (_, i) => (
      <span key={i} className="h-4 animate-pulse rounded bg-bg2 motion-reduce:animate-none" style={{ width: `${88 - i * 14}%` }} />
    ))}
  </div>
);

/** The studio's mark: a reference square with a traced square over it. */
export const StudioMark = ({ size = 18 }: { size?: number }) => (
  <svg width={size} height={size} viewBox="0 0 20 20" aria-hidden className="shrink-0">
    <rect x="1.5" y="1.5" width="11" height="11" rx="2" fill="none" stroke="var(--reference)" strokeWidth="1.5" />
    <rect x="7.5" y="7.5" width="11" height="11" rx="2" fill="none" stroke="var(--accent)" strokeWidth="1.5" />
  </svg>
);

export const initials = (name: string) =>
  name
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((w) => w[0]!.toUpperCase())
    .join("") || "?";

/** "just now", "5 min ago", "3 h ago", "2 d ago", or a date. */
export function timeAgo(iso: string, now = Date.now()): string {
  const s = Math.max(0, (now - new Date(iso).getTime()) / 1000);
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  if (s < 7 * 86400) return `${Math.floor(s / 86400)} d ago`;
  return new Date(iso).toLocaleDateString(undefined, { day: "numeric", month: "short" });
}
