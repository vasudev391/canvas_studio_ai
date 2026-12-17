"use client";

import { useState, type FormEvent } from "react";
import { Button } from "@/components/ui";
import { Dialog } from "@/components/ui/dialog";
import { ErrorNote, Field, Input, Select, Toggle } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";

export interface ProviderFull {
  id: string;
  name: string;
  kind: string;
  base_url: string;
  model: string;
  has_api_key: boolean;
  vision?: boolean;
  timeout_seconds?: number;
  reasoning_effort?: string;
  temperature?: { questions?: number; html?: number };
}

const KINDS: [string, string, string][] = [
  ["vllm", "vLLM (NJ server)", "http://[server-ip]:8000/v1"],
  ["ollama", "Ollama", "http://localhost:11434/v1"],
  ["lmStudio", "LM Studio", "http://localhost:1234/v1"],
  ["llamaCpp", "llama.cpp server", "http://localhost:8080/v1"],
  ["openAiCompatible", "Custom on-prem server", "http://[server]/v1"],
];

type Probe = { ok: boolean; message?: string; models: string[]; model_found: boolean };

/** Add or edit a model server (admins). Test tries the unsaved settings first. */
export function ProviderEditor({ provider, onClose, onSaved }: { provider: ProviderFull | null; onClose: () => void; onSaved: () => void }) {
  const [form, setForm] = useState({
    name: provider?.name ?? "",
    kind: provider?.kind ?? "vllm",
    base_url: provider?.base_url ?? "",
    model: provider?.model ?? "",
    api_key: "",
    vision: provider?.vision ?? false,
    timeout_seconds: provider?.timeout_seconds ?? 180,
    reasoning_effort: provider?.reasoning_effort ?? "low",
    html_temperature: provider?.temperature?.html ?? 0.15,
  });
  const [busy, setBusy] = useState<"save" | "test" | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [probe, setProbe] = useState<Probe | null>(null);
  const set = <K extends keyof typeof form>(k: K, v: (typeof form)[K]) => setForm((f) => ({ ...f, [k]: v }));

  const body = () => ({
    ...(provider ? { id: provider.id } : {}),
    name: form.name.trim(),
    kind: form.kind,
    base_url: form.base_url.trim(),
    model: form.model.trim(),
    // Blank keeps the saved key.
    ...(form.api_key ? { api_key: form.api_key } : {}),
    vision: form.vision,
    timeout_seconds: Number(form.timeout_seconds),
    reasoning_effort: form.reasoning_effort,
    temperature: { ...(provider?.temperature ?? {}), html: Number(form.html_temperature) },
  });

  async function test() {
    setBusy("test");
    setError(null);
    setProbe(null);
    try {
      setProbe(await api<Probe>("/llm/test", { method: "POST", body: JSON.stringify(body()) }));
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  }

  async function save(e: FormEvent) {
    e.preventDefault();
    setBusy("save");
    setError(null);
    try {
      await api(provider ? `/llm/providers/${provider.id}` : "/llm/providers", { method: provider ? "PATCH" : "POST", body: JSON.stringify(body()) });
      onSaved();
    } catch (err) {
      setError(errorMessage(err));
      setBusy(null);
    }
  }

  return (
    <Dialog open onClose={onClose} title={provider ? `Edit ${provider.name}` : "Add a model server"} wide>
      <form onSubmit={save} className="grid gap-3 min-[600px]:grid-cols-2">
        <Field label="Name">
          <Input value={form.name} onChange={(e) => set("name", e.target.value)} required maxLength={120} placeholder="Qwen on NJ server" />
        </Field>
        <Field label="Server type">
          <Select
            value={form.kind}
            onChange={(e) => {
              const k = KINDS.find(([v]) => v === e.target.value)!;
              set("kind", k[0]);
              if (!form.base_url) set("base_url", k[2]);
            }}
          >
            {KINDS.map(([v, label]) => (
              <option key={v} value={v}>
                {label}
              </option>
            ))}
          </Select>
        </Field>
        <Field label="Server address" className="min-[600px]:col-span-2" hint="The OpenAI-compatible base URL, usually ending in /v1.">
          <Input value={form.base_url} onChange={(e) => set("base_url", e.target.value)} required type="url" placeholder="http://10.0.0.5:8000/v1" />
        </Field>
        <Field label="Model">
          <Input value={form.model} onChange={(e) => set("model", e.target.value)} placeholder="Qwen/Qwen3-32B" list="probe-models" />
        </Field>
        <Field label="API key" hint={provider?.has_api_key ? "Saved. Leave blank to keep it." : "Only if the server asks for one."}>
          <Input value={form.api_key} onChange={(e) => set("api_key", e.target.value)} type="password" autoComplete="new-password" />
        </Field>
        <Field label="Time limit (seconds)" hint="Stops when the model sends nothing for this long.">
          <Input type="number" min={10} max={900} value={form.timeout_seconds} onChange={(e) => set("timeout_seconds", Number(e.target.value))} />
        </Field>
        <Field label="Thinking (Qwen)" hint="For plans and reading documents. Screens are built without it.">
          <Select value={form.reasoning_effort} onChange={(e) => set("reasoning_effort", e.target.value)}>
            <option value="off">Off</option>
            <option value="low">Low (faster)</option>
            <option value="medium">Medium</option>
            <option value="high">High (slower, more careful)</option>
          </Select>
        </Field>
        {/qwen/i.test(form.model) ? (
          <p className="self-end pb-2 text-xs text-text3">Qwen models use Qwen&apos;s recommended sampling settings.</p>
        ) : (
          <Field label="Creativity for screens" hint="0 = the same answer every time, 1 = more varied.">
            <Input type="number" min={0} max={1} step={0.05} value={form.html_temperature} onChange={(e) => set("html_temperature", Number(e.target.value))} />
          </Field>
        )}
        <div className="flex items-end pb-2">
          <Toggle checked={form.vision} onChange={(v) => set("vision", v)} label="Reads images (vision models such as Qwen-VL)" />
        </div>
        <datalist id="probe-models">
          {probe?.models.map((m) => (
            <option key={m} value={m} />
          ))}
        </datalist>

        <div className="min-[600px]:col-span-2" aria-live="polite">
          {probe &&
            (probe.ok ? (
              <p className={probe.model_found ? "text-[13px] text-success" : "text-[13px] text-warning"}>
                {probe.model_found
                  ? `The server answered and serves ${form.model}.`
                  : `The server answered, but doesn't list "${form.model || "(no model)"}". It serves: ${probe.models.slice(0, 6).join(", ") || "nothing"}.`}
              </p>
            ) : (
              <p className="text-[13px] text-warning">{probe.message ?? "The server didn't answer."}</p>
            ))}
          {error && <ErrorNote>{error}</ErrorNote>}
        </div>
        <div className="flex flex-wrap justify-end gap-2 min-[600px]:col-span-2">
          <Button kind="ghost" onClick={onClose}>
            Cancel
          </Button>
          <Button onClick={test} busy={busy === "test"} disabled={!form.base_url}>
            Test connection
          </Button>
          <Button type="submit" kind="primary" busy={busy === "save"}>
            Save
          </Button>
        </div>
      </form>
    </Dialog>
  );
}
