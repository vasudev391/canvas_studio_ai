"use client";

import { useState, type FormEvent } from "react";
import { Button, Icon } from "@/components/ui";
import { ErrorNote, Field, Input, Textarea, Toggle } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import { useResource } from "@/lib/use-resource";
import { AdminPage, Loaded } from "./common";
import type { Plan } from "./user-detail";

type Draft = Omit<Plan, "id" | "monthly_generations" | "daily_generations" | "max_upload_mb"> & { id: string | null; key: string; monthly: string; daily: string; upload: string };
const toDraft = (p: Plan): Draft => ({ ...p, key: p.id, monthly: String(p.monthly_generations), daily: String(p.daily_generations), upload: String(p.max_upload_mb) });
const n = (v: string) => Math.max(0, Math.floor(Number(v) || 0));

/** Usage plans: how many generations a month and a day, and the largest upload. Exactly one is the default. */
export function AdminLimits() {
  const res = useResource<Plan[]>("/admin/plans");
  return (
    <AdminPage title="Plans and limits" sub="People get the default plan unless you pick another on their page. Overrides and top-ups are set per person.">
      <Loaded res={res} isEmpty={() => false} empty="">
        {(plans) => <PlansForm key={plans.map((p) => p.id).join()} plans={plans} onSaved={res.set} />}
      </Loaded>
    </AdminPage>
  );
}

function PlansForm({ plans, onSaved }: { plans: Plan[]; onSaved: (u: (old: Plan[] | undefined) => Plan[]) => void }) {
  const [drafts, setDrafts] = useState<Draft[]>(plans.map(toDraft));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);
  const edit = (key: string, patch: Partial<Draft>) => setDrafts((ds) => ds.map((d) => (d.key === key ? { ...d, ...patch } : patch.is_default ? { ...d, is_default: false } : d)));

  async function save(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    setDone(null);
    try {
      const body = drafts.map((d) => ({ id: d.id, name: d.name.trim(), monthly_generations: n(d.monthly), daily_generations: n(d.daily), max_upload_mb: Math.max(1, n(d.upload)), is_default: d.is_default }));
      const saved = await api<Plan[]>("/admin/plans", { method: "PUT", body: JSON.stringify(body) });
      onSaved(() => saved);
      setDone("Plans saved.");
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(false);
    }
  }

  return (
    <form onSubmit={save} className="flex flex-col gap-3">
      {drafts.map((d) => (
        <fieldset key={d.key} className="grid gap-3 rounded-xl border border-line bg-sheet p-4 min-[800px]:grid-cols-[2fr_1fr_1fr_1fr_auto] min-[800px]:items-end">
          <legend className="sr-only">{d.name || "New plan"}</legend>
          <Field label="Name">
            <Input value={d.name} required maxLength={60} onChange={(e) => edit(d.key, { name: e.target.value })} />
          </Field>
          <Field label="Per month">
            <Input type="number" min={0} inputMode="numeric" value={d.monthly} onChange={(e) => edit(d.key, { monthly: e.target.value })} />
          </Field>
          <Field label="Per day">
            <Input type="number" min={0} inputMode="numeric" value={d.daily} onChange={(e) => edit(d.key, { daily: e.target.value })} />
          </Field>
          <Field label="Upload (MB)">
            <Input type="number" min={1} inputMode="numeric" value={d.upload} onChange={(e) => edit(d.key, { upload: e.target.value })} />
          </Field>
          <label className="flex h-10 items-center gap-2 text-[13px] text-text2">
            <input type="radio" name="default-plan" checked={d.is_default} onChange={() => edit(d.key, { is_default: true })} className="accent-[var(--color-accent)]" />
            Default
          </label>
        </fieldset>
      ))}
      <div className="flex flex-wrap items-center gap-2">
        <Button
          icon="plus"
          kind="ghost"
          onClick={() => setDrafts((ds) => [...ds, { id: null, key: crypto.randomUUID(), name: "", monthly: "100", daily: "20", upload: "20", is_default: false }])}
        >
          Add a plan
        </Button>
        <span className="flex-1" />
        <p role="status" className="text-xs text-success empty:hidden">
          {done}
        </p>
        <Button type="submit" kind="primary" busy={busy}>
          Save plans
        </Button>
      </div>
      {error && <ErrorNote>{error}</ErrorNote>}
      <p className="text-xs text-text3">Plans can&apos;t be deleted here; rename one or set its limits to 0 if it shouldn&apos;t be used.</p>
    </form>
  );
}

type Settings = { signup_open: boolean; allowed_domains: string[]; retention_days: number };

/** Who can ask for an account, and how long deleted work is kept. */
export function AdminSettings() {
  const res = useResource<Settings>("/admin/settings");
  return (
    <AdminPage title="Settings" sub="These apply to the whole studio.">
      <Loaded res={res} isEmpty={() => false} empty="">
        {(s) => <SettingsForm key={JSON.stringify(s)} s={s} onSaved={(v) => res.set(() => v)} />}
      </Loaded>
    </AdminPage>
  );
}

function SettingsForm({ s, onSaved }: { s: Settings; onSaved: (s: Settings) => void }) {
  const [open, setOpen] = useState(s.signup_open);
  const [domains, setDomains] = useState(s.allowed_domains.join("\n"));
  const [days, setDays] = useState(String(s.retention_days));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  async function save(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    setDone(null);
    try {
      const body = { signup_open: open, allowed_domains: domains.split(/[\s,]+/).filter(Boolean), retention_days: n(days) };
      onSaved(await api<Settings>("/admin/settings", { method: "PUT", body: JSON.stringify(body) }));
      setDone("Settings saved.");
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(false);
    }
  }

  return (
    <form onSubmit={save} className="flex max-w-2xl flex-col gap-5 rounded-xl border border-line bg-sheet p-5">
      <div className="flex items-start gap-3">
        <div className="flex-1">
          <p className="text-sm font-medium">Let people ask for an account</p>
          <p className="mt-1 text-xs text-text3">They appear under Users as waiting for approval. Off: only admins add people.</p>
        </div>
        <Toggle checked={open} onChange={setOpen} label="Let people ask for an account" hideLabel />
      </div>
      <Field label="Allowed email domains" hint="One per line, like company.com. Empty: any domain may ask.">
        <Textarea rows={4} value={domains} onChange={(e) => setDomains(e.target.value)} placeholder="company.com" />
      </Field>
      <Field label="Keep deleted chats for (days)" hint="From 7 to 3650. After that, deleted chats and their files are removed for good.">
        <Input type="number" min={7} max={3650} inputMode="numeric" value={days} onChange={(e) => setDays(e.target.value)} className="w-40" />
      </Field>
      {error && <ErrorNote>{error}</ErrorNote>}
      <div className="flex items-center justify-end gap-3">
        <p role="status" className="flex items-center gap-1 text-xs text-success empty:hidden">
          {done && <Icon name="check" size={12} />}
          {done}
        </p>
        <Button type="submit" kind="primary" busy={busy}>
          Save settings
        </Button>
      </div>
    </form>
  );
}
