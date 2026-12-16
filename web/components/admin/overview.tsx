"use client";

import Link from "next/link";
import { useState } from "react";
import { cx } from "@/components/ui";
import { useResource } from "@/lib/use-resource";
import { AdminPage, Loaded, Table, Td, when } from "./common";

type Overview = {
  active_today: number;
  active_month: number;
  gens_today: number;
  gens_month: number;
  success_rate: number | null;
  avg_seconds: number | null;
  pending: number;
  users_total: number;
  daily: { date: string; count: number }[];
  top_users: { id: string; name: string; email: string; count: number }[];
  top_models: { model: string; count: number; failed: number; avg_seconds: number }[];
  recent_failures: { user_email: string; model: string; error: string; created_at: string }[];
};

const RANGES = [7, 30, 90];

/** Activity at a glance: people, generations, success rate, the busiest users and models, recent failures. */
export function AdminOverview() {
  const [days, setDays] = useState(30);
  const res = useResource<Overview>(`/admin/overview?days=${days}`);
  return (
    <AdminPage
      title="Overview"
      sub="Generations count successful screens and plans. Months and days follow the studio's time zone."
      action={
        <div role="radiogroup" aria-label="Range" className="flex rounded-md border border-line p-0.5">
          {RANGES.map((d) => (
            <button
              key={d}
              type="button"
              role="radio"
              aria-checked={days === d}
              onClick={() => setDays(d)}
              className={cx("h-7 rounded px-2.5 text-xs", days === d ? "bg-bg2 text-text" : "text-text3 hover:text-text2")}
            >
              {d} days
            </button>
          ))}
        </div>
      }
    >
      <Loaded res={res} empty="" isEmpty={() => false}>
        {(o) => (
          <div className="flex flex-col gap-6">
            <dl className="grid grid-cols-2 gap-3 min-[700px]:grid-cols-4">
              <Stat label="Active today" value={o.active_today} sub={`${o.active_month} this month`} />
              <Stat label="Generations today" value={o.gens_today} sub={`${o.gens_month} this month`} />
              <Stat label="Success rate" value={o.success_rate == null ? "—" : `${Math.round(o.success_rate * 100)}%`} sub={o.avg_seconds == null ? "No runs yet" : `${o.avg_seconds}s on average`} />
              <Stat
                label="People"
                value={o.users_total}
                sub={
                  o.pending ? (
                    <Link href="/admin/users?status=pending" className="text-accent underline underline-offset-2">
                      {o.pending} waiting for approval
                    </Link>
                  ) : (
                    "None waiting"
                  )
                }
              />
            </dl>

            <section aria-labelledby="daily-h" className="rounded-xl border border-line bg-sheet p-4">
              <h2 id="daily-h" className="text-sm font-medium">
                Generations per day
              </h2>
              <Daily daily={o.daily} />
            </section>

            <div className="grid gap-6 min-[1000px]:grid-cols-2">
              <section aria-labelledby="top-users-h">
                <h2 id="top-users-h" className="mb-2 text-sm font-medium">
                  Busiest people this month
                </h2>
                {o.top_users.length ? (
                  <Table head={["Person", "Generations"]} label="Busiest people this month" narrow>
                    {o.top_users.map((u) => (
                      <tr key={u.id}>
                        <Td>
                          <Link href={`/admin/users/${u.id}`} className="text-text hover:underline">
                            {u.name || u.email}
                          </Link>
                          <span className="block text-xs text-text3">{u.email}</span>
                        </Td>
                        <Td className="tabular-nums">{u.count}</Td>
                      </tr>
                    ))}
                  </Table>
                ) : (
                  <p className="text-[13px] text-text3">No generations this month yet.</p>
                )}
              </section>
              <section aria-labelledby="top-models-h">
                <h2 id="top-models-h" className="mb-2 text-sm font-medium">
                  Models in the last {days} days
                </h2>
                {o.top_models.length ? (
                  <Table head={["Model", "Done", "Failed", "Average"]} label="Models" narrow>
                    {o.top_models.map((m) => (
                      <tr key={m.model}>
                        <Td className="font-mono text-xs">{m.model}</Td>
                        <Td className="tabular-nums">{m.count}</Td>
                        <Td className={cx("tabular-nums", m.failed > 0 && "text-warning")}>{m.failed}</Td>
                        <Td className="tabular-nums">{m.avg_seconds}s</Td>
                      </tr>
                    ))}
                  </Table>
                ) : (
                  <p className="text-[13px] text-text3">No runs in this range.</p>
                )}
              </section>
            </div>

            <section aria-labelledby="fail-h">
              <h2 id="fail-h" className="mb-2 text-sm font-medium">
                Recent failures
              </h2>
              {o.recent_failures.length ? (
                <Table head={["When", "Person", "Model", "Error"]} label="Recent failures">
                  {o.recent_failures.map((f, i) => (
                    <tr key={i}>
                      <Td className="whitespace-nowrap">{when(f.created_at)}</Td>
                      <Td>{f.user_email}</Td>
                      <Td className="font-mono text-xs">{f.model}</Td>
                      <Td>{f.error}</Td>
                    </tr>
                  ))}
                </Table>
              ) : (
                <p className="text-[13px] text-text3">No failures in this range.</p>
              )}
            </section>
          </div>
        )}
      </Loaded>
    </AdminPage>
  );
}

const Stat = ({ label, value, sub }: { label: string; value: React.ReactNode; sub: React.ReactNode }) => (
  <div className="rounded-xl border border-line bg-sheet p-4">
    <dt className="text-xs text-text3">{label}</dt>
    <dd className="mt-1 text-2xl font-semibold tabular-nums">{value}</dd>
    <dd className="mt-1 text-xs text-text2">{sub}</dd>
  </div>
);

/** Bars per day; the numbers are also in a hidden table for screen readers. */
function Daily({ daily }: { daily: Overview["daily"] }) {
  const max = Math.max(1, ...daily.map((d) => d.count));
  const total = daily.reduce((s, d) => s + d.count, 0);
  return (
    <>
      <p className="mt-1 text-xs text-text3">
        {total} in all · busiest day {max === 1 && total === 0 ? "—" : max}
      </p>
      <div aria-hidden="true" className="mt-3 flex h-32 items-end gap-[2px]">
        {daily.map((d) => (
          <div key={d.date} title={`${d.date}: ${d.count}`} className="group relative flex h-full min-w-0 flex-1 items-end">
            <div className={cx("w-full rounded-t-sm", d.count ? "bg-accent" : "bg-line")} style={{ height: d.count ? `${Math.max(4, (d.count / max) * 100)}%` : 2 }} />
          </div>
        ))}
      </div>
      <div aria-hidden="true" className="mt-1 flex justify-between text-[11px] text-text3">
        <span>{daily[0]?.date}</span>
        <span>{daily.at(-1)?.date}</span>
      </div>
      <table className="sr-only">
        <caption>Generations per day</caption>
        <tbody>
          {daily.map((d) => (
            <tr key={d.date}>
              <th scope="row">{d.date}</th>
              <td>{d.count}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </>
  );
}
