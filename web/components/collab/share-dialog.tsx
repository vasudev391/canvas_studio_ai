"use client";

import { useState, type FormEvent } from "react";
import { Button, Icon, Skeleton } from "@/components/ui";
import { Dialog } from "@/components/ui/dialog";
import { ErrorNote, Field, Input, Select } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import type { Share } from "@/lib/api/types";
import { useResource } from "@/lib/use-resource";

/** The owner gives colleagues access to a chat (view, or view and comment), and takes it back. */
export function ShareDialog({ chatId, open, onClose }: { chatId: string; open: boolean; onClose: () => void }) {
  return (
    <Dialog open={open} onClose={onClose} title="Share this chat">
      <ShareBody chatId={chatId} onClose={onClose} />
    </Dialog>
  );
}

function ShareBody({ chatId, onClose }: { chatId: string; onClose: () => void }) {
  const res = useResource<{ shares: Share[] }>(`/chats/${chatId}/shares`);
  const [email, setEmail] = useState("");
  const [permission, setPermission] = useState<"view" | "comment">("comment");
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  async function add(e: FormEvent) {
    e.preventDefault();
    if (!email.trim()) return;
    setBusy("add");
    setError(null);
    setDone(null);
    try {
      await api(`/chats/${chatId}/shares`, { method: "POST", body: JSON.stringify({ email: email.trim(), permission }) });
      setDone(`Shared with ${email.trim()}.`);
      setEmail("");
      res.reload();
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  }

  async function remove(s: Share) {
    setBusy(s.id);
    setError(null);
    setDone(null);
    try {
      await api(`/shares/${s.id}`, { method: "DELETE" });
      setDone(`${s.name || s.email} no longer has access.`);
      res.set((old) => old && { shares: old.shares.filter((x) => x.id !== s.id) });
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  }

  const shares = res.data?.shares ?? [];
  return (
    <div className="flex flex-col gap-4">
      <p className="text-[13px] leading-relaxed text-text2">People you add see this chat under Shared with me. They need an account in the studio.</p>
      <form onSubmit={add} className="flex flex-col gap-3 sm:flex-row sm:items-end">
        <Field label="Email" className="flex-1">
          <Input type="email" name="email" autoComplete="off" required value={email} onChange={(e) => setEmail(e.target.value)} placeholder="name@company.com" />
        </Field>
        <Field label="Can">
          <Select value={permission} onChange={(e) => setPermission(e.target.value as "view" | "comment")}>
            <option value="comment">View and comment</option>
            <option value="view">View only</option>
          </Select>
        </Field>
        <Button kind="primary" type="submit" busy={busy === "add"} disabled={!email.trim()}>
          Share
        </Button>
      </form>
      {error && <ErrorNote>{error}</ErrorNote>}
      <p role="status" className="text-xs text-success empty:hidden">
        {done}
      </p>

      <div>
        <h3 className="mb-2 text-xs font-medium uppercase tracking-wide text-text3">Who has access</h3>
        {res.loading && !res.data ? (
          <Skeleton lines={2} label="Loading people" />
        ) : res.error ? (
          <ErrorNote onRetry={res.reload}>{res.error}</ErrorNote>
        ) : shares.length === 0 ? (
          <p className="text-[13px] text-text3">Only you, so far.</p>
        ) : (
          <ul className="flex flex-col divide-y divide-line rounded-lg border border-line">
            {shares.map((s) => (
              <li key={s.id} className="flex items-center gap-3 px-3 py-2">
                <div className="min-w-0 flex-1">
                  <p className="truncate text-sm text-text">{s.name || s.email}</p>
                  <p className="truncate text-xs text-text3">
                    {s.name ? `${s.email} · ` : ""}
                    {s.permission === "comment" ? "Can comment" : "View only"}
                  </p>
                </div>
                <Button dense kind="ghost" busy={busy === s.id} onClick={() => remove(s)} aria-label={`Remove access for ${s.name || s.email}`}>
                  <Icon name="close" size={14} /> Remove
                </Button>
              </li>
            ))}
          </ul>
        )}
      </div>
      <div className="flex justify-end">
        <Button onClick={onClose}>Done</Button>
      </div>
    </div>
  );
}
