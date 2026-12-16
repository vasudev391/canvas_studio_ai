"use client";

import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { useState } from "react";
import { Button } from "@/components/ui";
import { ErrorNote, Input, Select } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import { AdminPage, Loaded, StatusPill, Table, Td, usePaged, when } from "./common";

export type AdminUser = {
  id: string;
  name: string;
  email: string;
  role: string;
  status: string;
  department: string;
  reason: string;
  must_change_password: boolean;
  last_active_at: string | null;
  last_login_at: string | null;
  created_at: string;
  month_used: number;
  month_limit: number;
  day_used: number;
  day_limit: number;
};

export const ROLE_NAMES: Record<string, string> = { user: "User", admin: "Admin", super_admin: "Super admin" };

/** Everyone with an account, people waiting for approval first. Approve or reject right in the list. */
export function AdminUsers() {
  const params = useSearchParams();
  const router = useRouter();
  const status = params.get("status") ?? "";
  const [query, setQuery] = useState("");
  const [q, setQ] = useState("");
  const { res, pager } = usePaged<AdminUser>("/admin/users", { status, q });
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  async function decide(u: AdminUser, what: "approve" | "reject") {
    setBusy(u.id + what);
    setError(null);
    setDone(null);
    try {
      await api(`/admin/users/${u.id}/${what}`, { method: "POST" });
      setDone(`${u.name || u.email} ${what === "approve" ? "approved. They get an email." : "rejected."}`);
      res.reload();
    } catch (e) {
      setError(errorMessage(e));
    } finally {
      setBusy(null);
    }
  }

  return (
    <AdminPage title="Users" sub="Approve people who asked for an account, and open anyone to change their role, limits or password.">
      <form
        className="flex flex-col gap-2 sm:flex-row"
        onSubmit={(e) => {
          e.preventDefault();
          setQ(query.trim());
        }}
      >
        <label className="flex-1">
          <span className="sr-only">Search by name or email</span>
          <Input type="search" value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search by name or email" />
        </label>
        <label>
          <span className="sr-only">Status</span>
          <Select value={status} onChange={(e) => router.replace(e.target.value ? `/admin/users?status=${e.target.value}` : "/admin/users")}>
            <option value="">Everyone</option>
            <option value="pending">Waiting for approval</option>
            <option value="active">Active</option>
            <option value="disabled">Disabled</option>
            <option value="rejected">Rejected</option>
          </Select>
        </label>
        <Button type="submit">Search</Button>
      </form>
      <div className="mt-3 flex flex-col gap-2">
        {error && <ErrorNote>{error}</ErrorNote>}
        <p role="status" className="text-xs text-success empty:hidden">
          {done}
        </p>
      </div>
      <div className="mt-3">
        <Loaded res={res} isEmpty={(d) => d.items.length === 0} empty={q ? `No one matches "${q}".` : status === "pending" ? "No one is waiting for approval." : "No users."}>
          {(d) => (
            <Table head={["Person", "Role", "Status", "This month", "Last active", ""]} label="Users">
              {d.items.map((u) => (
                <tr key={u.id}>
                  <Td>
                    <Link href={`/admin/users/${u.id}`} className="font-medium text-text hover:underline">
                      {u.name || u.email}
                    </Link>
                    <span className="block text-xs text-text3">
                      {u.email}
                      {u.department ? ` · ${u.department}` : ""}
                    </span>
                    {u.status === "pending" && u.reason && <span className="mt-1 block text-xs text-text2">&ldquo;{u.reason}&rdquo;</span>}
                  </Td>
                  <Td>{ROLE_NAMES[u.role] ?? u.role}</Td>
                  <Td>
                    <StatusPill status={u.status} />
                  </Td>
                  <Td className="tabular-nums">
                    {u.month_used} / {u.month_limit}
                  </Td>
                  <Td className="whitespace-nowrap">{when(u.last_active_at)}</Td>
                  <Td>
                    {u.status === "pending" && (
                      <span className="flex gap-1.5">
                        <Button dense kind="primary" busy={busy === u.id + "approve"} disabled={busy !== null} onClick={() => decide(u, "approve")} aria-label={`Approve ${u.name || u.email}`}>
                          Approve
                        </Button>
                        <Button dense kind="ghost" busy={busy === u.id + "reject"} disabled={busy !== null} onClick={() => decide(u, "reject")} aria-label={`Reject ${u.name || u.email}`}>
                          Reject
                        </Button>
                      </span>
                    )}
                  </Td>
                </tr>
              ))}
            </Table>
          )}
        </Loaded>
        {pager}
      </div>
    </AdminPage>
  );
}
