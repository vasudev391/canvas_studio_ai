import type { Metadata } from "next";
import { Suspense } from "react";
import { StudioMark } from "@/components/ui";
import { LoginForm } from "./login-form";
import { TraceIllustration } from "./trace";

export const metadata: Metadata = { title: "Sign in · NJ Canvas AI Studio" };

/** Sign-in: the drafting-board picture on wide screens, the form on the right. */
export default function LoginPage() {
  return (
    <div className="flex min-h-dvh bg-bg0">
      <section aria-hidden className="drafting-grid relative hidden flex-1 items-center justify-center lg:flex">
        <TraceIllustration />
        <p className="absolute inset-x-12 bottom-10 max-w-xl text-[15px] leading-relaxed text-text2">
          New screens, traced over the project you already ship: its widgets, its colours, its conventions.
        </p>
      </section>
      <main className="flex w-full flex-col bg-bg1 px-6 py-6 sm:px-14 sm:py-11 lg:w-[480px] lg:border-l lg:border-line">
        <div className="flex items-center gap-2.5">
          <StudioMark size={20} />
          <span className="font-semibold">NJGroup AI UI Studio</span>
        </div>
        <div className="flex flex-1 items-center justify-center py-8">
          <Suspense>
            <LoginForm />
          </Suspense>
        </div>
        <p className="font-mono text-[11px] text-text3">5 wrong tries locks the account for 15 min</p>
      </main>
    </div>
  );
}
