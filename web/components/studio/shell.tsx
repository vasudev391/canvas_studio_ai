"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useEffect, useRef, useState, type ReactNode } from "react";
import { Icon, IconButton, StudioMark, cx, initials, type IconName } from "@/components/ui";
import { Sidebar } from "./sidebar";
import { useOpenChats, useStudio } from "./studio-data";

type Area = "chats" | "projects" | "prototypes" | "history" | "styles" | "kits" | "shared" | "settings" | "admin";

const areaOf = (path: string): Area => {
  for (const a of ["projects", "prototypes", "history", "styles", "kits", "shared", "settings", "admin"] as const) {
    if (path.startsWith(`/${a}`)) return a;
  }
  return "chats";
};

const RAIL: { area: Area; icon: IconName; label: string; href: string }[] = [
  { area: "projects", icon: "folder", label: "Projects", href: "/projects" },
  { area: "prototypes", icon: "phone", label: "Prototypes", href: "/prototypes" },
  { area: "history", icon: "history", label: "Chat history", href: "/history" },
  { area: "styles", icon: "palette", label: "Shared styles", href: "/styles" },
  { area: "kits", icon: "badge", label: "Design kits", href: "/kits" },
  { area: "shared", icon: "people", label: "Shared with me", href: "/shared" },
];

/** The breadcrumb in the title bar for the current page. */
function useCrumb(path: string): string {
  const { chats, projects } = useStudio();
  const seg = path.split("/").filter(Boolean);
  if (seg[0] === "chat" && seg[1]) {
    const chat = chats.data?.chats.find((c) => c.id === seg[1]);
    if (!chat) return "Chat";
    const project = chat.kit_id ? `Kit · ${chat.kit_name ?? ""}` : chat.style_id ? `Style · ${chat.style_name ?? ""}` : (projects.data?.projects.find((p) => p.id === chat.project_id)?.name ?? "No reference");
    return `${project} / ${chat.title}`;
  }
  const names: Record<string, string> = {
    projects: "Projects",
    prototypes: "Prototypes",
    history: "Chat history",
    styles: "Shared styles",
    kits: "Design kits",
    shared: "Shared with me",
    settings: "Settings",
    admin: "Admin panel",
  };
  return seg[0] ? (names[seg[0]] ?? "") : "New chat";
}

/**
 * The signed-in frame around every page. By window width:
 * desktop ≥1100: title bar, activity rail, sidebar on chat pages, page;
 * tablet 700–1100: title bar, rail, page, sidebar in a drawer;
 * phone <700: top bar with a menu, page, bottom tabs, sidebar in a drawer.
 */
export function StudioShell({ children }: { children: ReactNode }) {
  const path = usePathname();
  const area = areaOf(path);
  const crumb = useCrumb(path);
  const chatPage = path.startsWith("/chat/");
  const [drawer, setDrawer] = useState(false);

  return (
    <div className="flex h-dvh flex-col bg-bg0">
      <a href="#main" className="sr-only z-50 rounded bg-accent px-3 py-2 text-on-accent focus:not-sr-only focus:fixed focus:left-2 focus:top-2">
        Skip to content
      </a>
      <header className="flex h-[52px] shrink-0 items-center gap-2.5 border-b border-line bg-bg0 px-1 min-[700px]:h-10 min-[700px]:px-3">
        <IconButton icon="menu" label="Chats and projects" onClick={() => setDrawer(true)} className="min-[1100px]:hidden" />
        <StudioMark />
        <span className="hidden text-xs font-semibold min-[700px]:inline">NJGroup AI UI Studio</span>
        <p className="min-w-0 flex-1 truncate px-3 font-mono text-xs text-text2 min-[700px]:text-center" title={crumb}>
          {crumb}
        </p>
        <span className="hidden w-[140px] min-[700px]:block" />
      </header>
      <div className="flex min-h-0 flex-1">
        <ActivityRail area={area} />
        {chatPage && (
          <div className="hidden w-[264px] shrink-0 min-[1100px]:block">
            <Sidebar />
          </div>
        )}
        <main id="main" tabIndex={-1} className="flex min-w-0 flex-1 flex-col overflow-hidden bg-bg1 outline-none">
          <PasswordBanner />
          <div className="min-h-0 flex-1 overflow-y-auto">{children}</div>
        </main>
      </div>
      <BottomTabs area={area} />
      <Drawer open={drawer} onClose={() => setDrawer(false)} />
    </div>
  );
}

function RailLink({ href, icon, label, selected }: { href: string; icon: IconName; label: string; selected: boolean }) {
  return (
    <Link
      href={href}
      aria-label={label}
      title={label}
      aria-current={selected ? "page" : undefined}
      className={cx(
        "relative flex h-10 w-10 items-center justify-center rounded-md transition-colors",
        selected ? "bg-bg2 text-text before:absolute before:-left-1.5 before:top-2 before:h-6 before:w-0.5 before:rounded before:bg-accent" : "text-text2 hover:bg-bg2 hover:text-text",
      )}
    >
      <Icon name={icon} size={20} />
    </Link>
  );
}

function ActivityRail({ area }: { area: Area }) {
  const { me } = useStudio();
  const chats = useOpenChats();
  const user = me.data;
  const admin = user && (user.role === "admin" || user.role === "super_admin");
  return (
    <nav aria-label="Main" className="hidden w-[52px] shrink-0 flex-col items-center gap-1 border-r border-line bg-bg0 py-2 min-[700px]:flex">
      <RailLink href={chats[0] ? `/chat/${chats[0].id}` : "/"} icon="chat" label="Chats" selected={area === "chats"} />
      {RAIL.map((r) => (
        <RailLink key={r.area} {...r} selected={area === r.area} />
      ))}
      {admin && <RailLink href="/admin" icon="shield" label="Admin panel" selected={area === "admin"} />}
      <span className="flex-1" />
      <RailLink href="/settings" icon="settings" label="Settings" selected={area === "settings"} />
      {user && (
        <Link
          href="/settings"
          title={user.name}
          aria-label={`Account: ${user.name}`}
          className="mt-1 flex h-8 w-8 items-center justify-center rounded-full bg-bg2 font-mono text-[11px] text-text2 hover:text-text"
        >
          {initials(user.name)}
        </Link>
      )}
    </nav>
  );
}

function BottomTabs({ area }: { area: Area }) {
  const chats = useOpenChats();
  const tabs: { area: Area; icon: IconName; label: string; href: string }[] = [
    { area: "chats", icon: "chat", label: "Chats", href: chats[0] ? `/chat/${chats[0].id}` : "/" },
    { area: "projects", icon: "folder", label: "Projects", href: "/projects" },
    { area: "prototypes", icon: "phone", label: "Prototypes", href: "/prototypes" },
    { area: "history", icon: "history", label: "History", href: "/history" },
    { area: "settings", icon: "settings", label: "Settings", href: "/settings" },
  ];
  // Styles and Shared live in the drawer on phones; light up the nearest tab.
  const lit = area === "styles" || area === "kits" ? "projects" : area === "shared" ? "chats" : area;
  return (
    <nav aria-label="Main" className="grid shrink-0 grid-cols-5 border-t border-line bg-bg0 pb-[env(safe-area-inset-bottom)] min-[700px]:hidden">
      {tabs.map((t) => (
        <Link
          key={t.area}
          href={t.href}
          aria-current={lit === t.area ? "page" : undefined}
          className={cx("flex h-14 flex-col items-center justify-center gap-1 text-[11px]", lit === t.area ? "text-accent" : "text-text2")}
        >
          <Icon name={t.icon} size={20} />
          {t.label}
        </Link>
      ))}
    </nav>
  );
}

/** The sidebar as a modal drawer (native <dialog>: focus stays inside, Esc closes). */
function Drawer({ open, onClose }: { open: boolean; onClose: () => void }) {
  const ref = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const d = ref.current;
    if (!d) return;
    if (open && !d.open) d.showModal();
    if (!open && d.open) d.close();
  }, [open]);
  return (
    <dialog
      ref={ref}
      aria-label="Chats and projects"
      onClose={onClose}
      // A click on the backdrop, or on a link inside (it navigates), closes it.
      onClick={(e) => (e.target === e.currentTarget || (e.target as Element).closest("a")) && onClose()}
      className="m-0 h-dvh max-h-none w-[min(300px,80vw)] max-w-none overflow-visible bg-transparent p-0 backdrop:bg-black/50"
    >
      <div className="relative h-full">
        <Sidebar />
        <IconButton icon="close" label="Close" onClick={onClose} size={36} className="absolute -right-11 top-3 bg-bg1 text-text" />
      </div>
    </dialog>
  );
}

function PasswordBanner() {
  const { me } = useStudio();
  const path = usePathname();
  if (!me.data?.must_change_password || path === "/settings/password") return null;
  return (
    <div role="status" className="flex flex-wrap items-center gap-x-3 gap-y-1 border-b border-warning/40 bg-warning/10 px-4 py-2 text-[13px] text-text">
      <Icon name="warning" size={16} className="text-warning" />
      <span className="min-w-0 flex-1">An admin set your password. Choose your own before you go on.</span>
      <Link href="/settings/password" className="font-medium text-warning underline underline-offset-2">
        Change password
      </Link>
    </div>
  );
}
