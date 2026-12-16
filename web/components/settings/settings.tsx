"use client";

import { useState, type ReactNode } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, ButtonLink, MonoLabel, Skeleton, cx, initials } from "@/components/ui";
import { Confirm } from "@/components/ui/dialog";
import { ErrorNote, PageHead } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import type { Usage } from "@/lib/api/types";
import { useStored } from "@/lib/stored";
import { useResource } from "@/lib/use-resource";
import { ProviderEditor, type ProviderFull } from "./provider-editor";

const isAdmin = (role?: string) => role === "admin" || role === "super_admin";

/** Account, usage, theme, and (for admins) the AI model servers. */
export function Settings() {
  const { me, signOut } = useStudio();
  const user = me.data;
  return (
    <div className="mx-auto w-full max-w-4xl px-4 py-8 sm:px-8">
      <PageHead title="Settings" />
      <div className="mt-6 flex flex-col gap-4">
        <Card title="Account">
          {!user ? (
            <Skeleton lines={3} label="Loading your account" />
          ) : (
            <>
              <div className="flex items-center gap-3">
                <span className="flex h-11 w-11 items-center justify-center rounded-full bg-bg2 font-mono text-sm text-text2">{initials(user.name)}</span>
                <div className="min-w-0">
                  <p className="truncate font-semibold">{user.name}</p>
                  <p className="truncate font-mono text-xs text-text2">{user.email}</p>
                </div>
              </div>
              <dl className="mt-4 grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-[13px]">
                <dt className="text-text3">Department</dt>
                <dd>{user.department || "—"}</dd>
                <dt className="text-text3">Role</dt>
                <dd className="capitalize">{user.role.replace("_", " ")}</dd>
              </dl>
              <div className="mt-4 flex flex-wrap gap-2">
                <ButtonLink href="/settings/password">Change password</ButtonLink>
                <Button kind="ghost" icon="logout" onClick={signOut}>
                  Sign out
                </Button>
              </div>
            </>
          )}
        </Card>
        <UsageCard />
        <ThemeCard />
        <ModelsCard admin={isAdmin(user?.role)} />
      </div>
    </div>
  );
}

function UsageCard() {
  const usage = useResource<Usage>("/me/usage");
  const bar = (used: number, limit: number, label: string) => {
    const pct = limit ? Math.min(100, Math.round((used / limit) * 100)) : 0;
    return (
      <div>
        <div className="flex justify-between text-[13px]">
          <span>{label}</span>
          <span className="font-mono text-xs text-text2">
            {used} of {limit}
          </span>
        </div>
        <div role="meter" aria-label={label} aria-valuemin={0} aria-valuemax={limit} aria-valuenow={used} className="mt-1.5 h-1.5 overflow-hidden rounded-full bg-bg2">
          <div className={cx("h-full rounded-full", pct >= 90 ? "bg-warning" : "bg-accent")} style={{ width: `${pct}%` }} />
        </div>
      </div>
    );
  };
  return (
    <Card title="Screens you can generate">
      {usage.data ? (
        <div className="grid gap-4 min-[600px]:grid-cols-2">
          {bar(usage.data.day_used, usage.data.day_limit, "Today")}
          {bar(usage.data.month_used, usage.data.month_limit, "This month")}
        </div>
      ) : usage.error ? (
        <ErrorNote onRetry={usage.reload}>Couldn&apos;t load your usage. {usage.error}</ErrorNote>
      ) : (
        <Skeleton lines={2} label="Loading usage" />
      )}
      <p className="mt-3 text-xs text-text3">Plans and answers both count. Ask an admin when you need more.</p>
    </Card>
  );
}

function ThemeCard() {
  const [theme, setTheme] = useStored("nj.theme");
  const current = theme === "dark" || theme === "light" ? theme : "system";
  const choose = (t: "system" | "dark" | "light") => {
    setTheme(t === "system" ? null : t);
    const root = document.documentElement;
    if (t === "system") root.removeAttribute("data-theme");
    else root.setAttribute("data-theme", t);
  };
  return (
    <Card title="Theme">
      <div role="radiogroup" aria-label="Theme" className="inline-flex rounded-md border border-line p-0.5">
        {(["system", "dark", "light"] as const).map((t) => (
          <button
            key={t}
            type="button"
            role="radio"
            aria-checked={current === t}
            onClick={() => choose(t)}
            className={cx("h-8 rounded px-3 text-[13px] capitalize", current === t ? "bg-bg2 text-text" : "text-text3 hover:text-text2")}
          >
            {t === "system" ? "Same as system" : t}
          </button>
        ))}
      </div>
    </Card>
  );
}

function ModelsCard({ admin }: { admin: boolean }) {
  const { providers } = useStudio();
  const [editing, setEditing] = useState<ProviderFull | "new" | null>(null);
  const [removing, setRemoving] = useState<ProviderFull | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const list = (providers.data?.providers ?? []) as ProviderFull[];
  const activeId = providers.data?.active_id;

  async function act(id: string, run: () => Promise<unknown>) {
    setBusy(id);
    setError(null);
    try {
      await run();
      providers.reload();
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  }

  return (
    <Card title="AI model" action={admin && <Button dense icon="plus" onClick={() => setEditing("new")}>Add a server</Button>}>
      {!admin && <p className="mb-3 text-xs text-text3">An admin sets up the model servers. You can see which one builds your screens.</p>}
      {error && (
        <div className="mb-3">
          <ErrorNote>{error}</ErrorNote>
        </div>
      )}
      {providers.loading && !providers.data ? (
        <Skeleton lines={2} label="Loading models" />
      ) : providers.error && !providers.data ? (
        <ErrorNote onRetry={providers.reload}>Couldn&apos;t load the model servers. {providers.error}</ErrorNote>
      ) : list.length === 0 ? (
        <p className="text-[13px] text-warning">No model is set up, so screens can&apos;t be generated yet.{admin ? " Add your Qwen, vLLM or Ollama server." : " Ask an admin to add one."}</p>
      ) : (
        <ul className="flex flex-col gap-2">
          {list.map((p) => (
            <li key={p.id} className={cx("flex flex-wrap items-center gap-x-4 gap-y-2 rounded-md border px-3 py-2.5", p.id === activeId ? "border-accent/50" : "border-line")}>
              <div className="min-w-0 flex-1 basis-56">
                <p className="truncate font-medium">
                  {p.name} {p.id === activeId && <span className="ml-1.5 font-mono text-[10px] text-accent">IN USE</span>}
                </p>
                <p className="truncate font-mono text-[11px] text-text3">
                  {p.model || "no model set"} · {p.base_url}
                </p>
              </div>
              {admin && (
                <div className="flex flex-wrap gap-1">
                  {p.id !== activeId && (
                    <Button dense busy={busy === p.id} onClick={() => act(p.id, () => api("/llm/active", { method: "POST", body: JSON.stringify({ id: p.id }) }))}>
                      Use this
                    </Button>
                  )}
                  <Button dense kind="ghost" onClick={() => setEditing(p)} aria-label={`Edit ${p.name}`}>
                    Edit
                  </Button>
                  <Button dense kind="ghost" onClick={() => setRemoving(p)} aria-label={`Remove ${p.name}`}>
                    Remove
                  </Button>
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
      {editing && (
        <ProviderEditor
          provider={editing === "new" ? null : editing}
          onClose={() => setEditing(null)}
          onSaved={() => {
            setEditing(null);
            providers.reload();
          }}
        />
      )}
      <Confirm
        open={removing !== null}
        onClose={() => setRemoving(null)}
        title={`Remove ${removing?.name ?? ""}?`}
        body="Screens can't be generated with it any more. Chats and screens already made stay."
        action="Remove"
        busy={busy === removing?.id}
        onConfirm={() => removing && act(removing.id, () => api(`/llm/providers/${removing.id}`, { method: "DELETE" })).then(() => setRemoving(null))}
      />
    </Card>
  );
}

function Card({ title, action, children }: { title: string; action?: ReactNode; children: ReactNode }) {
  return (
    <section className="rounded-[10px] border border-line bg-bg1 p-4 sm:p-5">
      <div className="mb-3 flex items-center justify-between gap-3">
        <MonoLabel as="h2">{title}</MonoLabel>
        {action}
      </div>
      {children}
    </section>
  );
}
