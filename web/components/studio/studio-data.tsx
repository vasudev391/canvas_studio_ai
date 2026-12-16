"use client";

import { useRouter } from "next/navigation";
import { createContext, useCallback, useContext, useEffect, useMemo, type ReactNode } from "react";
import { api } from "@/lib/api/client";
import type { ChatSummary, Project, Providers, Style, User } from "@/lib/api/types";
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
};

const STYLE_KEY = "nj.activeStyle";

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
  const setActiveProjectId = useCallback(
    (id: string | null) => {
      setStoredProject(id);
      setStoredStyle(null);
    },
    [setStoredProject, setStoredStyle],
  );
  const setActiveStyleId = useCallback(
    (id: string | null) => {
      setStoredStyle(id);
      if (id) setStoredProject(null);
    },
    [setStoredProject, setStoredStyle],
  );
  const activeStyleId = storedStyle && styles.data?.styles.some((st) => st.id === storedStyle) ? storedStyle : null;
  // A remembered project that was deleted (or belongs to someone else) counts as none.
  const list = projects.data?.projects;
  const activeProjectId = storedProject && list?.some((p) => p.id === storedProject) ? storedProject : null;

  const value = useMemo(
    () => ({ me, chats, projects, providers, signOut, activeProjectId, setActiveProjectId, activeStyleId, setActiveStyleId, styles }),
    [me, chats, projects, providers, signOut, activeProjectId, setActiveProjectId, activeStyleId, setActiveStyleId, styles],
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
