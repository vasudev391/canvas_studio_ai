"use client";

import Link from "next/link";
import { useState, type FormEvent } from "react";
import { Button, Icon, Skeleton } from "@/components/ui";
import { ErrorNote } from "@/components/ui/field";
import { api, errorMessage } from "@/lib/api/client";
import type { SignupInfo } from "@/lib/api/types";
import { useResource } from "@/lib/use-resource";

const input = "h-11 rounded-md border border-line bg-bg2 px-3 text-[15px] text-text outline-none focus:border-accent";
const label = "flex flex-col gap-1.5 text-[13px] text-text2";
const backLink = (
  <Link href="/login" className="text-accent underline underline-offset-2">
    Back to sign in
  </Link>
);

/** Asks for an account. The account starts pending; an admin approves it and the person gets an email. */
export function SignupForm() {
  const info = useResource<SignupInfo>("/auth/signup");
  const [show, setShow] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = new FormData(e.currentTarget);
    setBusy(true);
    setError(null);
    try {
      const { detail } = await api<{ detail: string }>("/auth/signup", {
        method: "POST",
        body: JSON.stringify({
          name: form.get("name"),
          email: form.get("email"),
          password: form.get("password"),
          department: form.get("department"),
          reason: form.get("reason"),
        }),
      });
      setDone(detail);
    } catch (err) {
      setError(errorMessage(err));
    } finally {
      setBusy(false);
    }
  }

  let body;
  if (info.loading && !info.data) {
    body = <Skeleton lines={4} label="Checking whether sign-up is open" />;
  } else if (info.error) {
    body = <ErrorNote onRetry={info.reload}>{info.error}</ErrorNote>;
  } else if (!info.data?.open) {
    body = (
      <div className="rounded-md border border-line p-3.5 text-sm leading-relaxed text-text2">
        <p>Sign-up is closed right now. Ask an admin for an account.</p>
        <p className="mt-3">{backLink}</p>
      </div>
    );
  } else if (done) {
    body = (
      <div role="status" className="rounded-md border border-line p-3.5 text-sm leading-relaxed text-text2">
        <p className="flex gap-2 text-text">
          <Icon name="check" size={16} className="mt-0.5 text-accent" />
          Request sent
        </p>
        <p className="mt-1.5">{done}</p>
        <p className="mt-3">{backLink}</p>
      </div>
    );
  } else {
    const domains = info.data.allowed_domains;
    body = (
      <form onSubmit={submit} className="flex flex-col gap-3" aria-describedby={error ? "signup-error" : undefined}>
        <label className={label}>
          Full name
          <input name="name" required maxLength={120} autoFocus autoComplete="name" className={input} />
        </label>
        <div className="flex flex-col gap-1.5">
          <label className={label}>
            Work email
            <input name="email" type="email" required maxLength={254} autoComplete="email" aria-describedby={domains.length ? "email-rule" : undefined} className={input} />
          </label>
          {domains.length > 0 && (
            <span id="email-rule" className="text-xs text-text3">
              Use an address at {domains.join(", ")}.
            </span>
          )}
        </div>
        <div className="flex flex-col gap-1.5">
          <label className={label}>
            Password
            <span className="relative flex">
            <input
              name="password"
              type={show ? "text" : "password"}
              required
              minLength={10}
              maxLength={256}
              autoComplete="new-password"
              aria-describedby="password-rule"
              className={`${input} w-full pr-11`}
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
          <span id="password-rule" className="text-xs text-text3">
            At least 10 characters, with a letter, a number and a symbol.
          </span>
        </div>
        <label className={label}>
          Department <span className="sr-only">(optional)</span>
          <input name="department" maxLength={120} autoComplete="organization-title" placeholder="Optional" className={input} />
        </label>
        <label className={label}>
          Why do you need access? <span className="sr-only">(optional)</span>
          <textarea name="reason" maxLength={1000} rows={3} placeholder="Optional. Helps the admin approve you." className={`${input} h-auto py-2 leading-snug`} />
        </label>
        <Button type="submit" kind="primary" busy={busy} className="mt-2 h-12">
          Request an account
        </Button>
        <p id="signup-error" role="alert" className="min-h-5 text-[13px] text-accent">
          {error}
        </p>
        <p className="text-[13px] text-text2">Already have an account? <Link href="/login" className="text-accent underline underline-offset-2">Sign in</Link></p>
      </form>
    );
  }

  return (
    <div className="w-full max-w-[380px]">
      <h1 className="text-[30px] font-semibold leading-tight">Create an account</h1>
      <p className="mb-5 mt-2 text-sm text-text2">An admin reviews each new account before you can sign in.</p>
      {body}
    </div>
  );
}
