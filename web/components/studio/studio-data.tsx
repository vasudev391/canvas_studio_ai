"use client";

import { useRouter } from "next/navigation";
import { createContext, useCallback, useContext, useEffect, useMemo, type ReactNode } from "react";
import { api } from "@/lib/api/client";
import type { ChatSummary, Kit, Project, Providers, Style, User } from "@/lib/api/types";
import { useStored } from "@/lib/stored";
import { useResource, type Resource } from "@/lib/use-resource";

type StudioData = {
  me: Resource<User>;
  chats: Resource<{ chats: ChatSummary[] }>;
  projects: Resource<{ projects: Project[] }>;
  providers: Resource<Providers>;
  signOut: () => Promise<void>;
  /** The reference project new chats use (remembered in this browser), or null. */
  activeProjectId: string | null;
  setActiveProjectId: (id: string | null) => void;
  /** Or a shared style new chats follow instead (one or the other). */
  activeStyleId: string | null;
  setActiveStyleId: (id: string | null) => void;
  styles: Resource<{ styles: Style[] }>;
  /** Or a design kit: new chats then follow the strict kit workflow. */
  activeKitId: string | null;
  setActiveKitId: (id: string | null) => void;
  kits: Resource<{ kits: Kit[] }>;
};

const STYLE_KEY = "nj.activeStyle";
const KIT_KEY = "nj.activeKit";

const ACTIVE_KEY = "nj.activeProject";

const Ctx = createContext<StudioData | null>(null);

/** What every signed-in page shares: the user, their chats and projects, and the model servers. */
export function StudioDataProvider({ children }: { children: ReactNode }) {
  const router = useRouter();
  const me = useResource<User>("/me");
  const chats = useResource<{ chats: ChatSummary[] }>("/chats");
  const projects = useResource<{ projects: Project[] }>("/projects");
  const providers = useResource<Providers>("/llm/providers");

  // The session is gone (expired and not refreshable): back to sign-in, then here again.
  const signedOut = me.status === 401;
  useEffect(() => {
    if (signedOut) router.replace(`/login?next=${encodeURIComponent(location.pathname)}`);
  }, [signedOut, router]);

  const signOut = useCallback(async () => {
    await api("/auth/logout", { method: "POST" }).catch(() => undefined);
    router.replace("/login");
  }, [router]);

  const styles = useResource<{ styles: Style[] }>("/styles");
  const [storedProject, setStoredProject] = useStored(ACTIVE_KEY);
  const [storedStyle, setStoredStyle] = useStored(STYLE_KEY);
  const [storedKit, setStoredKit] = useStored(KIT_KEY);
  const kits = useResource<{ kits: Kit[] }>("/kits");
  // One reference at a time: a project, a shared style or a design kit.
  const setActiveProjectId = useCallback(
    (id: string | null) => {
      setStoredProject(id);
      setStoredStyle(null);
      setStoredKit(null);
    },
    [setStoredProject, setStoredStyle, setStoredKit],
  );
  const setActiveStyleId = useCallback(
    (id: string | null) => {
      setStoredStyle(id);
      if (id) {
        setStoredProject(null);
        setStoredKit(null);
      }
    },
    [setStoredProject, setStoredStyle, setStoredKit],
  );
  const setActiveKitId = useCallback(
    (id: string | null) => {
      setStoredKit(id);
      if (id) {
        setStoredProject(null);
        setStoredStyle(null);
      }
    },
    [setStoredProject, setStoredStyle, setStoredKit],
  );
  const activeKitId = storedKit && kits.data?.kits.some((k) => k.id === storedKit) ? storedKit : null;
  const activeStyleId = storedStyle && styles.data?.styles.some((st) => st.id === storedStyle) ? storedStyle : null;
  // A remembered project that was deleted (or belongs to someone else) counts as none.
  const list = projects.data?.projects;
  const activeProjectId = storedProject && list?.some((p) => p.id === storedProject) ? storedProject : null;

  const value = useMemo(
    () => ({ me, chats, projects, providers, signOut, activeProjectId, setActiveProjectId, activeStyleId, setActiveStyleId, styles, activeKitId, setActiveKitId, kits }),
    [me, chats, projects, providers, signOut, activeProjectId, setActiveProjectId, activeStyleId, setActiveStyleId, styles, activeKitId, setActiveKitId, kits],
  );
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

export function useStudio(): StudioData {
  const v = useContext(Ctx);
  if (!v) throw new Error("useStudio outside StudioDataProvider");
  return v;
}

/** Open chats, newest first. */
export function useOpenChats(): ChatSummary[] {
  const { chats } = useStudio();
  return useMemo(() => (chats.data?.chats ?? []).filter((c) => !c.archived).sort((a, b) => b.updated_at.localeCompare(a.updated_at)), [chats.data]);
}
