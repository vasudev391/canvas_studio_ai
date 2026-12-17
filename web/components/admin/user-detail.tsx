"use client";

import Link from "next/link";
import { useParams } from "next/navigation";
import { useState, type FormEvent, type ReactNode } from "react";
import { useStudio } from "@/components/studio/studio-data";
import { Button, Skeleton, cx } from "@/components/ui";
import { Confirm, Dialog } from "@/components/ui/dialog";
import { ErrorNote, Field, Input, Select } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import { useResource } from "@/lib/use-resource";
import { Loaded, StatusPill, Table, Td, usePaged, when } from "./common";
import { ROLE_NAMES, type AdminUser } from "./users";

type Detail = AdminUser & {
  usage: { month_used: number; month_limit: number; day_used: number; day_limit: number };
  limits: {
    plan_id: string | null;
    monthly_override: number | null;
    daily_override: number | null;
    /** Models this person may use; null or empty: every model. */
    allowed_provider_ids: string[] | null;
    topups: { extra_generations: number; reason: string; created_at: string }[] };
};
export type Plan = { id: string; name: string; monthly_generations: number; daily_generations: number; max_upload_mb: number; is_default: boolean };

/** One person: account and role, status, password reset, limits and top-ups, and what they made (viewing that is audited). */
export function AdminUserDetail() {
  const { uid } = useParams<{ uid: string }>();
  const { me } = useStudio();
  const res = useResource<Detail>(`/admin/users/${uid}`);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const [confirm, setConfirm] = useState<"disable" | "reset" | null>(null);
  const [temp, setTemp] = useState<string | null>(null);

  async function act(key: string, run: () => Promise<unknown>, message: string) {
    setBusy(key);
    setError(null);
    setDone(null);
    try {
      await run();
      setDone(message);
      res.reload();
      return true;
    } catch (e) {
      setError(errorMessage(e));
      return false;
    } finally {
      setBusy(null);
      setConfirm(null);
    }
  }

  if (res.loading && !res.data)
    return (
      <div className="p-8">
        <Skeleton lines={5} label="Loading this person" />
      </div>
    );
  if (!res.data)
    return (
      <div className="mx-auto max-w-6xl px-4 py-6 sm:px-8">
        <ErrorNote onRetry={res.status === 404 ? undefined : res.reload}>{res.error}</ErrorNote>
        <Link href="/admin/users" className="mt-3 inline-block text-sm text-accent underline underline-offset-2">
          Back to users
        </Link>
      </div>
    );

  const u = res.data;
  const self = me.data?.id === u.id;
  const name = u.name || u.email;
  const post = (path: string) => () => api(`/admin/users/${u.id}/${path}`, { method: "POST" });

  return (
    <div className="mx-auto w-full max-w-6xl px-4 py-6 sm:px-8">
      <Link href="/admin/users" className="text-xs text-text3 hover:text-text2">
        ← Users
      </Link>
      <div className="mt-2 flex flex-wrap items-center gap-3">
        <h1 className="min-w-0 text-xl font-semibold [overflow-wrap:anywhere]">{name}</h1>
        <StatusPill status={u.status} />
        <span className="text-xs text-text3">{ROLE_NAMES[u.role] ?? u.role}</span>
      </div>
      <p className="mt-1 text-[13px] text-text2">
        {u.email} · joined {when(u.created_at)} · last signed in {when(u.last_login_at)}
      </p>

      <div className="mt-3 flex flex-wrap gap-2">
        {u.status === "pending" && (
          <>
            <Button dense kind="primary" busy={busy === "approve"} onClick={() => act("approve", post("approve"), `${name} approved.`)}>
              Approve
            </Button>
            <Button dense busy={busy === "reject"} onClick={() => act("reject", post("reject"), `${name} rejected.`)}>
              Reject
            </Button>
          </>
        )}
        {u.status === "active" && !self && (
          <Button dense onClick={() => setConfirm("disable")}>
            Disable account
          </Button>
        )}
        {(u.status === "disabled" || u.status === "rejected") && (
          <Button dense busy={busy === "enable"} onClick={() => act("enable", post("enable"), `${name} can sign in again.`)}>
            Enable account
          </Button>
        )}
        {!self && (
          <Button dense onClick={() => setConfirm("reset")}>
            Reset password
          </Button>
        )}
      </div>
      <div className="mt-3 flex flex-col gap-2">
        {error && <ErrorNote>{error}</ErrorNote>}
        <p role="status" className="text-xs text-success empty:hidden">
          {done}
        </p>
      </div>

      <div className="mt-4 grid gap-4 min-[1000px]:grid-cols-2">
        <AccountCard u={u} canRole={me.data?.role === "super_admin" && !self} onSaved={(m) => (setDone(m), res.reload())} />
        <LimitsCard u={u} onSaved={(m) => (setDone(m), res.reload())} />
      </div>

      <History uid={u.id} />

      <Confirm
        open={confirm === "disable"}
        onClose={() => setConfirm(null)}
        title={`Disable ${name}?`}
        body="They are signed out everywhere and can't sign in until an admin enables the account again. Their chats are kept."
        action="Disable"
        busy={busy === "disable"}
        onConfirm={() => act("disable", post("disable"), `${name} is disabled and signed out.`)}
      />
      <Confirm
        open={confirm === "reset"}
        onClose={() => setConfirm(null)}
        title={`Reset ${name}'s password?`}
        body="Their current password stops working and they are signed out. You get a one-time password to give them; they choose a new one after signing in."
        action="Reset password"
        busy={busy === "reset"}
        onConfirm={() =>
          act(
            "reset",
            async () => setTemp((await api<{ temp_password: string }>(`/admin/users/${u.id}/reset-password`, { method: "POST" })).temp_password),
            "Password reset.",
          )
        }
      />
      <Dialog open={temp !== null} onClose={() => setTemp(null)} title="One-time password">
        <p className="text-[13px] leading-relaxed text-text2">Give this to {name} privately. It works once; they choose a new one after signing in. It isn&apos;t shown again.</p>
        <p className="mt-3 select-all rounded-md border border-line bg-bg2 px-3 py-2 font-mono text-sm">{temp}</p>
        <div className="mt-4 flex justify-end gap-2">
          <Button onClick={() => temp && navigator.clipboard?.writeText(temp)}>Copy</Button>
          <Button kind="primary" onClick={() => setTemp(null)}>
            Done
          </Button>
        </div>
      </Dialog>
    </div>
  );
}

const Card = ({ title, children }: { title: string; children: ReactNode }) => (
  <section className="rounded-xl border border-line bg-sheet p-4">
    <h2 className="text-sm font-medium">{title}</h2>
    <div className="mt-3">{children}</div>
  </section>
);

function AccountCard({ u, canRole, onSaved }: { u: Detail; canRole: boolean; onSaved: (m: string) => void }) {
  const [name, setName] = useState(u.name);
  const [department, setDepartment] = useState(u.department);
  const [role, setRole] = useState(u.role);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const changed = name !== u.name || department !== u.department || role !== u.role;

  async function save(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      await api(`/admin/users/${u.id}`, { method: "PATCH", body: JSON.stringify({ name, department, role: role !== u.role ? role : undefined }) });
      onSaved(role !== u.role ? "Saved. The new role applies when they next sign in." : "Saved.");
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(false);
    }
  }
  return (
    <Card title="Account">
      <form onSubmit={save} className="flex flex-col gap-3">
        <Field label="Name">
          <Input value={name} onChange={(e) => setName(e.target.value)} required maxLength={120} autoComplete="off" />
        </Field>
        <Field label="Department">
          <Input value={department} onChange={(e) => setDepartment(e.target.value)} maxLength={120} autoComplete="off" />
        </Field>
        <Field label="Role" hint={canRole ? undefined : "Only a super admin can change roles, and not their own."}>
          <Select value={role} onChange={(e) => setRole(e.target.value)} disabled={!canRole}>
            {Object.entries(ROLE_NAMES).map(([v, l]) => (
              <option key={v} value={v}>
                {l}
              </option>
            ))}
          </Select>
        </Field>
        {error && <ErrorNote>{error}</ErrorNote>}
        <div className="flex justify-end">
          <Button type="submit" kind="primary" dense busy={busy} disabled={!changed}>
            Save
          </Button>
        </div>
      </form>
    </Card>
  );
}

const num = (v: string) => (v.trim() === "" ? null : Math.max(0, Math.floor(Number(v))));

function LimitsCard({ u, onSaved }: { u: Detail; onSaved: (m: string) => void }) {
  const plans = useResource<Plan[]>("/admin/plans");
  const { providers } = useStudio();
  const [models, setModels] = useState<string[]>(u.limits.allowed_provider_ids ?? []);
  const [plan, setPlan] = useState(u.limits.plan_id ?? "");
  const [monthly, setMonthly] = useState(u.limits.monthly_override?.toString() ?? "");
  const [daily, setDaily] = useState(u.limits.daily_override?.toString() ?? "");
  const [extra, setExtra] = useState("");
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const usage = u.usage;

  async function run(key: string, call: () => Promise<unknown>, message: string) {
    setBusy(key);
    setError(null);
    try {
      await call();
      onSaved(message);
      return true;
    } catch (e) {
      setError(errorMessage(e));
      return false;
    } finally {
      setBusy(null);
    }
  }
  const def = plans.data?.find((p) => p.is_default);

  return (
    <Card title="Limits">
      <div className="grid grid-cols-2 gap-3">
        <Meter label="This month" used={usage.month_used} limit={usage.month_limit} />
        <Meter label="Today" used={usage.day_used} limit={usage.day_limit} />
      </div>
      <form
        className="mt-4 flex flex-col gap-3"
        onSubmit={(e) => {
          e.preventDefault();
          // Drop models that were deleted since; an empty list means every model.
          const ids = providers.data?.providers.map((p) => p.id);
          const allowed = ids ? models.filter((id) => ids.includes(id)) : models;
          run("limits", () => api(`/admin/users/${u.id}/limits`, { method: "PUT", body: JSON.stringify({ plan_id: plan || null, monthly_override: num(monthly), daily_override: num(daily), allowed_provider_ids: allowed.length ? allowed : null }) }), "Limits saved.");
        }}
      >
        <Field label="Plan">
          <Select value={plan} onChange={(e) => setPlan(e.target.value)}>
            <option value="">{def ? `The default plan (now ${def.name})` : "The default plan"}</option>
            {plans.data?.map((p) => (
              <option key={p.id} value={p.id}>
                {p.name} · {p.monthly_generations}/month, {p.daily_generations}/day
              </option>
            ))}
          </Select>
        </Field>
        <div className="grid grid-cols-2 gap-3">
          <Field label="Monthly limit" hint="Empty: the plan's">
            <Input type="number" min={0} inputMode="numeric" value={monthly} onChange={(e) => setMonthly(e.target.value)} />
          </Field>
          <Field label="Daily limit" hint="Empty: the plan's">
            <Input type="number" min={0} inputMode="numeric" value={daily} onChange={(e) => setDaily(e.target.value)} />
          </Field>
        </div>
        <ModelPicker list={providers.data?.providers} loading={providers.loading} chosen={models} onChange={setModels} />
        <div className="flex flex-wrap justify-end gap-2">
          <Button dense kind="ghost" busy={busy === "today"} onClick={() => run("today", () => api(`/admin/users/${u.id}/reset-today`, { method: "POST" }), "Today's count starts again from 0.")}>
            Reset today&apos;s count
          </Button>
          <Button dense kind="primary" type="submit" busy={busy === "limits"}>
            Save limits
          </Button>
        </div>
      </form>

      <form
        className="mt-4 flex flex-col gap-3 border-t border-line pt-4"
        onSubmit={async (e) => {
          e.preventDefault();
          const n = num(extra);
          if (!n) return;
          if (await run("topup", () => api(`/admin/users/${u.id}/topups`, { method: "POST", body: JSON.stringify({ extra_generations: n, reason }) }), `Added ${n} generations for this month.`)) {
            setExtra("");
            setReason("");
          }
        }}
      >
        <h3 className="text-xs font-medium text-text2">Top-up for this month</h3>
        <div className="flex flex-col gap-2 sm:flex-row sm:items-end">
          <Field label="Extra generations" className="sm:w-40">
            <Input type="number" min={1} inputMode="numeric" value={extra} onChange={(e) => setExtra(e.target.value)} />
          </Field>
          <Field label="Reason" className="flex-1">
            <Input value={reason} maxLength={255} onChange={(e) => setReason(e.target.value)} placeholder="Optional" />
          </Field>
          <Button type="submit" busy={busy === "topup"} disabled={!num(extra)}>
            Add
          </Button>
        </div>
        {u.limits.topups.length > 0 && (
          <ul className="text-xs text-text3">
            {u.limits.topups.map((t, i) => (
              <li key={i}>
                +{t.extra_generations} on {when(t.created_at)}
                {t.reason ? ` · ${t.reason}` : ""}
              </li>
            ))}
          </ul>
        )}
      </form>
      {error && (
        <div className="mt-3">
          <ErrorNote>{error}</ErrorNote>
        </div>
      )}
    </Card>
  );
}

/** Which AI models this person may use. Nothing ticked: every model, including ones added later. */
function ModelPicker({
  list,
  loading,
  chosen,
  onChange,
}: {
  list: { id: string; name: string; model: string }[] | undefined;
  loading: boolean;
  chosen: string[];
  onChange: (ids: string[]) => void;
}) {
  const known = new Set(list?.map((p) => p.id));
  const gone = chosen.filter((id) => list && !known.has(id)).length;
  return (
    <fieldset className="flex flex-col gap-1.5">
      <legend className="text-[13px] text-text2">AI models</legend>
      {loading && !list ? (
        <Skeleton lines={2} label="Loading AI models" />
      ) : !list?.length ? (
        <p className="text-xs text-text3">No AI models are set up yet.</p>
      ) : (
        <ul className="flex flex-col gap-1">
          {list.map((p) => (
            <li key={p.id}>
              <label className="inline-flex cursor-pointer items-center gap-2 text-sm text-text">
                <input
                  type="checkbox"
                  className="h-4 w-4 accent-accent"
                  checked={chosen.includes(p.id)}
                  onChange={(e) => onChange(e.target.checked ? [...chosen, p.id] : chosen.filter((id) => id !== p.id))}
                />
                {p.name} <span className="text-text3">· {p.model}</span>
              </label>
            </li>
          ))}
        </ul>
      )}
      <span className="text-xs text-text3">
        {chosen.length === 0 ? "None ticked: this person can use every model." : "This person can only use the ticked models."}
        {gone > 0 && ` ${gone} removed model${gone === 1 ? " is" : "s are"} still listed and will be dropped when you save.`}
      </span>
    </fieldset>
  );
}

function Meter({ label, used, limit }: { label: string; used: number; limit: number }) {
  const ratio = limit ? Math.min(1, used / limit) : 1;
  return (
    <div>
      <p className="flex justify-between text-xs text-text2">
        <span>{label}</span>
        <span className="tabular-nums">
          {used} / {limit}
        </span>
      </p>
      <div className="mt-1 h-1.5 rounded-full bg-bg2" role="meter" aria-label={label} aria-valuemin={0} aria-valuemax={limit} aria-valuenow={used}>
        <div className={cx("h-full rounded-full", ratio >= 0.9 ? "bg-warning" : "bg-accent")} style={{ width: `${ratio * 100}%` }} />
      </div>
    </div>
  );
}

const TABS = { chats: "Chats", designs: "Designs", logins: "Sign-ins" } as const;
type Tab = keyof typeof TABS;

function History({ uid }: { uid: string }) {
  const [tab, setTab] = useState<Tab | null>(null);
  return (
    <section aria-labelledby="hist-h" className="mt-6">
      <h2 id="hist-h" className="text-sm font-medium">
        What they made
      </h2>
      <p className="mt-1 text-xs text-text3">Opening chats or designs is recorded in the audit log.</p>
      <div role="tablist" aria-label="History" className="mt-3 flex gap-1 border-b border-line">
        {(Object.keys(TABS) as Tab[]).map((t) => (
          <button
            key={t}
            type="button"
            role="tab"
            aria-selected={tab === t}
            onClick={() => setTab(t)}
            className={cx("-mb-px border-b-2 px-3 py-2 text-sm", tab === t ? "border-accent text-text" : "border-transparent text-text3 hover:text-text2")}
          >
            {TABS[t]}
          </button>
        ))}
      </div>
      <div className="mt-3">
        {tab === null ? <p className="text-[13px] text-text3">Pick a tab to load it.</p> : tab === "chats" ? <Chats uid={uid} /> : tab === "designs" ? <Designs uid={uid} /> : <Logins uid={uid} />}
      </div>
    </section>
  );
}

function Chats({ uid }: { uid: string }) {
  const { res, pager } = usePaged<{ id: string; title: string; updated_at: string; deleted: boolean; revisions?: unknown[] }>(`/admin/users/${uid}/chats`, {}, 20);
  return (
    <>
      <Loaded res={res} isEmpty={(d) => !d.items.length} empty="No chats yet.">
        {(d) => (
          <Table head={["Chat", "Updated", ""]} label="Chats">
            {d.items.map((c) => (
              <tr key={c.id}>
                <Td className="text-text">{c.title}</Td>
                <Td className="whitespace-nowrap">{when(c.updated_at)}</Td>
                <Td>{c.deleted && <span className="text-xs text-text3">Deleted</span>}</Td>
              </tr>
            ))}
          </Table>
        )}
      </Loaded>
      {pager}
    </>
  );
}

export type Design = { chat_id: string; chat_title: string; user_email: string; user_name: string; label: string; model: string; created_at: string; view_url: string; download_url: string };

export function DesignRows({ items, showUser }: { items: Design[]; showUser?: boolean }) {
  return (
    <Table head={["Chat", ...(showUser ? ["Person"] : []), "Revision", "Model", "Made", ""]} label="Designs">
      {items.map((d) => (
        <tr key={d.chat_id + d.label}>
          <Td className="text-text">{d.chat_title}</Td>
          {showUser && <Td>{d.user_name || d.user_email}</Td>}
          <Td className="font-mono text-xs">{d.label}</Td>
          <Td className="font-mono text-xs">{d.model}</Td>
          <Td className="whitespace-nowrap">{when(d.created_at)}</Td>
          <Td>
            <span className="flex gap-3 whitespace-nowrap">
              <a href={d.view_url} target="_blank" rel="noopener" className="text-accent hover:underline" aria-label={`Open ${d.chat_title}, revision ${d.label}`}>
                Open
              </a>
              <a href={d.download_url} download className="text-accent hover:underline" aria-label={`Download ${d.chat_title}, revision ${d.label}`}>
                Download
              </a>
            </span>
          </Td>
        </tr>
      ))}
    </Table>
  );
}

function Designs({ uid }: { uid: string }) {
  const { res, pager } = usePaged<Design>(`/admin/users/${uid}/designs`, {}, 20);
  return (
    <>
      <Loaded res={res} isEmpty={(d) => !d.items.length} empty="No screens yet.">
        {(d) => <DesignRows items={d.items} />}
      </Loaded>
      {pager}
    </>
  );
}

function Logins({ uid }: { uid: string }) {
  const { res, pager } = usePaged<{ success: boolean; reason: string; ip: string; user_agent: string; created_at: string }>(`/admin/users/${uid}/logins`, {}, 20);
  return (
    <>
      <Loaded res={res} isEmpty={(d) => !d.items.length} empty="Never signed in.">
        {(d) => (
          <Table head={["When", "Result", "IP", "Browser"]} label="Sign-ins">
            {d.items.map((e, i) => (
              <tr key={i}>
                <Td className="whitespace-nowrap">{when(e.created_at)}</Td>
                <Td>
                  <span className={e.success ? "text-success" : "text-warning"}>{e.success ? "Signed in" : e.reason || "Failed"}</span>
                </Td>
                <Td className="font-mono text-xs">{e.ip}</Td>
                <Td className="text-xs">{e.user_agent}</Td>
              </tr>
            ))}
          </Table>
        )}
      </Loaded>
      {pager}
    </>
  );
}
