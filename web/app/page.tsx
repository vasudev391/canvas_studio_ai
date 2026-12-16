import { ApiStatus } from "./api-status";

/** Phase 0 placeholder: proves the shell, tokens and /api rewrite work. Phase 1 replaces it with login and the app shell. */
export default function Home() {
  return (
    <div className="flex flex-1">
      <nav aria-label="Main" className="w-14 shrink-0 border-r border-line bg-bg0" />
      <main className="mx-auto flex w-full max-w-[1440px] flex-1 flex-col gap-4 px-8 py-10">
        <p className="font-mono text-xs uppercase tracking-wider text-text3">Next.js migration · phase 0</p>
        <h1 className="text-[38px] font-semibold leading-tight">NJ Canvas AI Studio</h1>
        <p className="max-w-prose text-text2">
          This is the new web app scaffold. Screens arrive phase by phase; the Flutter app stays the reference until
          cutover.
        </p>
        <ApiStatus />
      </main>
    </div>
  );
}
