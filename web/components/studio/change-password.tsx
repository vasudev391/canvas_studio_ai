"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";
import { Button } from "@/components/ui";
import { api, errorMessage } from "@/lib/api/client";
import { useStudio } from "./studio-data";

const field = "h-11 rounded-md border border-line bg-bg2 px-3 text-[15px] text-text outline-none focus:border-accent";

/** Choose a new password. Signs out every other session. */
export function ChangePassword() {
  const router = useRouter();
  const { me } = useStudio();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const f = new FormData(e.currentTarget);
    if (f.get("new") !== f.get("confirm")) return setError("The two new passwords don't match.");
    setBusy(true);
    setError(null);
    try {
      await api("/auth/change-password", { method: "POST", body: JSON.stringify({ current: f.get("current"), new: f.get("new") }) });
      me.reload();
      router.replace("/");
    } catch (err) {
      setError(errorMessage(err));
      setBusy(false);
    }
  }

  return (
    <div className="mx-auto w-full max-w-md px-6 py-10">
      <h1 className="text-[28px] font-semibold">Change your password</h1>
      <p className="mt-2 text-sm text-text2">Use at least 10 characters with a letter, a number and a symbol. Other devices are signed out.</p>
      <form onSubmit={submit} className="mt-6 flex flex-col gap-3">
        <input type="email" name="username" autoComplete="username" value={me.data?.email ?? ""} readOnly hidden />
        <label className="flex flex-col gap-1.5 text-[13px] text-text2">
          Current password
          <input name="current" type="password" required autoComplete="current-password" className={field} />
        </label>
        <label className="flex flex-col gap-1.5 text-[13px] text-text2">
          New password
          <input name="new" type="password" required minLength={10} autoComplete="new-password" className={field} />
        </label>
        <label className="flex flex-col gap-1.5 text-[13px] text-text2">
          New password again
          <input name="confirm" type="password" required minLength={10} autoComplete="new-password" className={field} />
        </label>
        <Button type="submit" kind="primary" busy={busy} className="mt-2">
          Save new password
        </Button>
        <p role="alert" className="min-h-5 text-[13px] text-accent">
          {error}
        </p>
      </form>
    </div>
  );
}
