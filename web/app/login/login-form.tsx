"use client";

import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { useState, type FormEvent } from "react";
import { Button, Icon, cx } from "@/components/ui";
import { api, errorMessage } from "@/lib/api/client";
import type { SignupInfo, User } from "@/lib/api/types";
import { useResource } from "@/lib/use-resource";

/** Only same-site paths: a ?next= pointing elsewhere is ignored. */
const safeNext = (next: string | null) => (next && next.startsWith("/") && !next.startsWith("//") ? next : "/");

export function LoginForm() {
  const router = useRouter();
  const params = useSearchParams();
  const [admin, setAdmin] = useState(false);
  const [show, setShow] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const signupOpen = useResource<SignupInfo>("/auth/signup").data?.open === true;

  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = new FormData(e.currentTarget);
    setBusy(true);
    setError(null);
    try {
      const { user } = await api<{ user: User }>("/auth/login", {
        method: "POST",
        body: JSON.stringify({ email: form.get("email"), password: form.get("password"), as_admin: admin, set_cookie: true }),
      });
      router.replace(user.must_change_password ? "/settings/password" : safeNext(params.get("next")));
      router.refresh();
    } catch (err) {
      setError(errorMessage(err));
      setBusy(false);
    }
  }

  const tab = (on: boolean, label: string, select: () => void) => (
    <button
      type="button"
      role="tab"
      aria-selected={on}
      onClick={select}
      className={cx("-mb-px h-11 border-b-2 px-4 text-sm", on ? "border-accent text-text" : "border-transparent text-text3 hover:text-text2")}
    >
      {label}
    </button>
  );

  return (
    <div className="w-full max-w-[380px]">
      <h1 className="text-[30px] font-semibold leading-tight">Sign in to NJ Canvas AI</h1>
      <div role="tablist" aria-label="Account type" className="mt-5 flex border-b border-line">
        {tab(!admin, "User login", () => setAdmin(false))}
        {tab(admin, "Admin login", () => setAdmin(true))}
      </div>
      <form onSubmit={submit} className="mt-5 flex flex-col gap-3" aria-describedby={error ? "login-error" : undefined}>
        <label className="flex flex-col gap-1.5 text-[13px] text-text2">
          Work email
          <input
            name="email"
            type="email"
            required
            autoFocus
            autoComplete="username"
            className="h-11 rounded-md border border-line bg-bg2 px-3 text-[15px] text-text outline-none focus:border-accent"
          />
        </label>
        <label className="flex flex-col gap-1.5 text-[13px] text-text2">
          Password
          <span className="relative flex">
            <input
              name="password"
              type={show ? "text" : "password"}
              required
              autoComplete="current-password"
              className="h-11 w-full rounded-md border border-line bg-bg2 pl-3 pr-11 text-[15px] text-text outline-none focus:border-accent"
            />
            <button
              type="button"
              onClick={() => setShow((s) => !s)}
              aria-label={show ? "Hide password" : "Show password"}
              aria-pressed={show}
              className="absolute inset-y-0 right-0 flex w-11 items-center justify-center text-text3 hover:text-text"
            >
              <Icon name={show ? "eyeOff" : "eye"} />
            </button>
          </span>
        </label>
        {admin && (
          <p className="flex gap-2 rounded-md border border-reference/40 bg-reference/5 p-3 text-xs leading-relaxed text-text2">
            <Icon name="shield" size={16} className="mt-px text-reference" />
            Admin accounts only. You&apos;ll open the admin panel to approve people, set limits and see usage.
          </p>
        )}
        <Button type="submit" kind="primary" busy={busy} className="mt-2 h-12">
          {admin ? "Sign in to admin panel" : "Sign in"}
        </Button>
        <p id="login-error" role="alert" className="min-h-5 text-[13px] text-accent">
          {error}
        </p>
      </form>
      <div className="mt-2 rounded-md border border-line p-3.5">
        <p className="font-mono text-[11px] uppercase tracking-[0.08em] text-text3">New here?</p>
        {signupOpen ? (
          <p className="mt-1.5 text-xs leading-relaxed text-text2">
            <Link href="/signup" className="text-accent underline underline-offset-2">
              Create an account
            </Link>
            . An admin approves new people and sets how many screens you can make.
          </p>
        ) : (
          <p className="mt-1.5 text-xs leading-relaxed text-text2">Ask an admin for an account. They approve new people and set how many screens you can make.</p>
        )}
      </div>
    </div>
  );
}
